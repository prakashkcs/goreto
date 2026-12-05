<?php
header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    echo json_encode(['status' => true]);
    exit;
}

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/auth_middleware.php';
require_once __DIR__ . '/wallet_earned_lib.php';

function out_json(int $code, array $payload): void
{
    http_response_code($code);
    echo json_encode($payload, JSON_UNESCAPED_UNICODE);
    exit;
}

try {
    foreach ([
        "CREATE TABLE IF NOT EXISTS wallet_requests (
            id BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY,
            user_id INT NOT NULL,
            req_type ENUM('deposit','withdraw') NOT NULL,
            coins BIGINT NOT NULL,
            currency_amount DECIMAL(18,4) NULL,
            currency_code VARCHAR(10) NULL,
            method VARCHAR(50) NULL,
            proof_url VARCHAR(255) NULL,
            status ENUM('pending','approved','rejected') NOT NULL DEFAULT 'pending',
            admin_note VARCHAR(255) NULL,
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            decided_at DATETIME NULL,
            INDEX (user_id), INDEX (req_type), INDEX (status)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4",
        "CREATE TABLE IF NOT EXISTS user_wallets (
            user_id INT NOT NULL PRIMARY KEY,
            balance_coins BIGINT NOT NULL DEFAULT 0,
            locked_coins BIGINT NOT NULL DEFAULT 0,
            updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4",
    ] as $ddl) { try { $pdo->exec($ddl); } catch (Throwable $_) {} }

    $viewer = requireUser($pdo);
    $user_id = (int)$viewer['id'];

    // Ensure wallet exists
    try { $pdo->prepare("INSERT IGNORE INTO user_wallets (user_id,balance_coins,locked_coins) VALUES (?,0,0)")->execute([$user_id]); } catch (Throwable $_) {}

    if ($_SERVER['REQUEST_METHOD'] === 'POST') {
        $raw = file_get_contents('php://input');
        $body = json_decode($raw, true) ?? $_POST;

        $coins = (int)($body['coins'] ?? 0);
        $paymentMethod = trim((string)($body['payment_method'] ?? ''));
        $paymentDetails = trim((string)($body['payment_details'] ?? ''));

        // Load settings
        $settings = [];
        try {
            foreach ($pdo->query("SELECT setting_key, setting_value FROM wallet_settings")->fetchAll() as $r)
                $settings[$r['setting_key']] = $r['setting_value'];
        } catch (Throwable $_) {}

        $minCoins = (int)($settings['min_withdraw_coins'] ?? 100);
        $coinRateNpr = (float)($settings['coin_rate_npr'] ?? 0.1); // 10 coins = Rs 1
        $withdrawEnabled = ($settings['withdraw_enabled'] ?? '1') === '1';

        if (!$withdrawEnabled) {
            out_json(400, ['status' => false, 'message' => 'Withdrawals are temporarily disabled']);
        }
        if ($coins < $minCoins) {
            out_json(400, ['status' => false, 'message' => "Minimum withdrawal is $minCoins coins"]);
        }
        if (empty($paymentMethod) || empty($paymentDetails)) {
            out_json(400, ['status' => false, 'message' => 'Payment method and details are required']);
        }
        if (!preg_match('/^9[78]\d{8}$/', $paymentDetails)) {
            out_json(400, ['status' => false, 'message' => 'Enter a valid 10-digit phone number']);
        }

        // Check pending requests (max 3 at a time)
        $pendingCount = (int)$pdo->prepare("SELECT COUNT(*) FROM wallet_requests WHERE user_id=? AND req_type='withdraw' AND status='pending'")
            ->execute([$user_id]) ? $pdo->query("SELECT COUNT(*) FROM wallet_requests WHERE user_id=$user_id AND req_type='withdraw' AND status='pending'")->fetchColumn() : 0;
        if ($pendingCount >= 3) {
            out_json(400, ['status' => false, 'message' => 'You already have 3 pending requests. Wait for them to be processed.']);
        }

        $pdo->beginTransaction();

        $st = $pdo->prepare("SELECT balance_coins, COALESCE(earned_coins, 0) AS earned FROM user_wallets WHERE user_id=? LIMIT 1 FOR UPDATE");
        $st->execute([$user_id]);
        $wRow = $st->fetch(PDO::FETCH_ASSOC) ?: [];
        $balance = (int)($wRow['balance_coins'] ?? 0);
        $earned = min($balance, (int)($wRow['earned'] ?? 0));

        if ($balance < $coins) {
            $pdo->rollBack();
            out_json(400, ['status' => false, 'message' => 'Insufficient coin balance']);
        }
        // Only earned coins (gifts, paid chat, subscriptions) can be redeemed;
        // coins bought in the app or given as bonuses cannot.
        if ($earned < $coins) {
            $pdo->rollBack();
            out_json(400, ['status' => false, 'error_code' => 'not_earned', 'redeemable_coins' => $earned,
                'message' => "You can redeem up to $earned earned coins. Coins you bought or got as bonuses can't be redeemed."]);
        }

        $nprAmount = round($coins * $coinRateNpr, 2);

        // Insert withdrawal request into wallet_requests (admin sees this)
        $pdo->prepare("INSERT INTO wallet_requests (user_id, req_type, coins, currency_amount, currency_code, method, proof_url, status)
                       VALUES (?, 'withdraw', ?, ?, 'NPR', ?, ?, 'pending')")
            ->execute([$user_id, $coins, $nprAmount, $paymentMethod, $paymentDetails]);

        // Lock coins so they can't be spent while pending
        $pdo->prepare("UPDATE user_wallets SET balance_coins = balance_coins - ?, locked_coins = locked_coins + ?, earned_coins = GREATEST(0, earned_coins - ?), updated_at = NOW() WHERE user_id = ?")
            ->execute([$coins, $coins, $coins, $user_id]);

        $pdo->commit();

        try {
            $pdo->prepare("INSERT INTO app_notifications (user_id, title, body) VALUES (?, ?, ?)")
                ->execute([$user_id, 'Recharge Request Submitted', "Your request to redeem {$coins} coins (Rs {$nprAmount}) is pending review."]);
        } catch (Throwable $_) {}

        out_json(200, ['status' => true, 'message' => 'Recharge request submitted!', 'balance' => $balance - $coins]);
    }

    if ($_SERVER['REQUEST_METHOD'] === 'GET') {
        $st = $pdo->prepare("SELECT id, coins, currency_amount, currency_code, method, proof_url AS phone, status, admin_note, created_at, decided_at
                             FROM wallet_requests WHERE user_id=? AND req_type='withdraw' ORDER BY created_at DESC LIMIT 50");
        $st->execute([$user_id]);
        out_json(200, ['status' => true, 'data' => $st->fetchAll(PDO::FETCH_ASSOC)]);
    }

} catch (Throwable $e) {
    if ($pdo && $pdo->inTransaction()) $pdo->rollBack();
    out_json(500, ['status' => false, 'message' => 'Server error']);
}
