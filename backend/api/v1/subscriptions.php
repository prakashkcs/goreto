<?php
header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    echo json_encode(['status' => 'success']);
    exit;
}

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/auth_middleware.php';
require_once __DIR__ . '/wallet_earned_lib.php';

function out_json(int $code, array $payload): void
{
    http_response_code($code);
    echo json_encode($payload);
    exit;
}

// ── Auto-migration ──────────────────────────────────────────────────────────
try {
    $pdo->exec("CREATE TABLE IF NOT EXISTS `subscription_plans` (
        `id` INT AUTO_INCREMENT PRIMARY KEY,
        `creator_id` INT NOT NULL,
        `name` VARCHAR(100) NOT NULL,
        `price_coins` INT NOT NULL DEFAULT 0,
        `duration_days` INT NOT NULL DEFAULT 30,
        `custom_features` TEXT NULL,
        `can_message_first` TINYINT(1) DEFAULT 0,
        `is_active` TINYINT(1) NOT NULL DEFAULT 1,
        `created_at` DATETIME DEFAULT CURRENT_TIMESTAMP,
        KEY `idx_creator` (`creator_id`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;");

    // Ensure columns exist for older tables
    try {
        $pdo->exec("ALTER TABLE `subscription_plans` ADD COLUMN `custom_features` TEXT NULL");
    }
    catch (Throwable $e) {
    }
    try {
        $pdo->exec("ALTER TABLE `subscription_plans` ADD COLUMN `can_message_first` TINYINT(1) DEFAULT 0");
    }
    catch (Throwable $e) {
    }

    $pdo->exec("CREATE TABLE IF NOT EXISTS `user_subscriptions` (
        `id` INT AUTO_INCREMENT PRIMARY KEY,
        `subscriber_id` INT NOT NULL,
        `creator_id` INT NOT NULL,
        `plan_id` INT NOT NULL,
        `started_at` DATETIME DEFAULT CURRENT_TIMESTAMP,
        `expires_at` DATETIME NOT NULL,
        `status` VARCHAR(20) NOT NULL DEFAULT 'active',
        KEY `idx_subscriber` (`subscriber_id`),
        KEY `idx_creator` (`creator_id`),
        UNIQUE KEY `uq_active_sub` (`subscriber_id`, `creator_id`, `status`)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4;");

    // What the subscriber actually paid; the plan price can change later.
    try {
        $pdo->exec("ALTER TABLE `user_subscriptions` ADD COLUMN `price_paid` INT NULL");
    }
    catch (Throwable $e) {
    }
}
catch (Throwable $e) {
// Tables may already exist — ignore
}

// ── Router ──────────────────────────────────────────────────────────────────
try {
    $action = strtolower(trim($_REQUEST['action'] ?? ''));

    // ──────────────── PUBLIC GET: get_plans ────────────────
    if ($_SERVER['REQUEST_METHOD'] === 'GET' && $action === 'get_plans') {
        $creatorId = intval($_GET['creator_id'] ?? 0);
        if ($creatorId <= 0)
            out_json(400, ['status' => 'error', 'message' => 'creator_id required']);

        $st = $pdo->prepare("SELECT * FROM subscription_plans WHERE creator_id = ? AND is_active = 1 ORDER BY price_coins ASC");
        $st->execute([$creatorId]);
        $plans = $st->fetchAll(PDO::FETCH_ASSOC);
        out_json(200, ['status' => 'success', 'plans' => $plans]);
    }

    // Everything below requires auth
    $viewer = requireUser($pdo);
    $userId = (int)$viewer['id'];

    // ──────────────── GET: my_plans ────────────────
    if ($_SERVER['REQUEST_METHOD'] === 'GET' && ($action === 'my_plans' || $action === '')) {
        $st = $pdo->prepare("SELECT * FROM subscription_plans WHERE creator_id = ? AND is_active = 1 ORDER BY id ASC");
        $st->execute([$userId]);
        $plans = $st->fetchAll(PDO::FETCH_ASSOC);
        out_json(200, ['status' => 'success', 'plans' => $plans]);
    }

    // ──────────────── GET: check ────────────────
    if ($_SERVER['REQUEST_METHOD'] === 'GET' && $action === 'check') {
        $creatorId = intval($_GET['creator_id'] ?? 0);
        if ($creatorId <= 0)
            out_json(400, ['status' => 'error', 'message' => 'creator_id required']);

        // Self-check always true
        if ($creatorId === $userId) {
            out_json(200, ['status' => 'success', 'is_subscribed' => true, 'plan' => null]);
        }

        $st = $pdo->prepare("SELECT us.*, sp.name AS plan_name, sp.price_coins
            FROM user_subscriptions us
            JOIN subscription_plans sp ON sp.id = us.plan_id
            WHERE us.subscriber_id = ? AND us.creator_id = ? AND us.status = 'active' AND us.expires_at > NOW()
            LIMIT 1");
        $st->execute([$userId, $creatorId]);
        $sub = $st->fetch(PDO::FETCH_ASSOC);

        out_json(200, [
            'status' => 'success',
            'is_subscribed' => $sub ? true : false,
            'subscription' => $sub ?: null,
        ]);
    }

    // ──────────────── GET: my_subscriptions ────────────────
    if ($_SERVER['REQUEST_METHOD'] === 'GET' && ($action === 'my_subscriptions' || $action === 'subscriptions')) {
        $st = $pdo->prepare("
            SELECT us.*, sp.name AS plan_name, sp.price_coins, u.name AS creator_name, u.profile_pic AS creator_avatar
            FROM user_subscriptions us
            JOIN subscription_plans sp ON sp.id = us.plan_id
            JOIN users u ON u.id = us.creator_id
            WHERE us.subscriber_id = ? AND us.status = 'active' AND us.expires_at > NOW()
            ORDER BY us.started_at DESC
        ");
        $st->execute([$userId]);
        $subs = $st->fetchAll(PDO::FETCH_ASSOC);
        out_json(200, ['status' => 'success', 'subscriptions' => $subs]);
    }

    // ──────────────── GET: my_subscribers (creator-side) ────────────────
    if ($_SERVER['REQUEST_METHOD'] === 'GET' && $action === 'my_subscribers') {
        $st = $pdo->prepare("
            SELECT us.id AS subscription_id, us.subscriber_id, us.started_at, us.expires_at,
                   us.plan_id, sp.name AS plan_name, sp.duration_days,
                   COALESCE(us.price_paid, sp.price_coins, 0) AS price_coins,
                   u.name, u.username, u.profile_pic
            FROM user_subscriptions us
            JOIN users u ON u.id = us.subscriber_id
            LEFT JOIN subscription_plans sp ON sp.id = us.plan_id
            WHERE us.creator_id = ? AND us.status = 'active' AND us.expires_at > NOW()
            ORDER BY us.started_at DESC
        ");
        $st->execute([$userId]);
        $subs = [];
        foreach ($st->fetchAll(PDO::FETCH_ASSOC) as $r) {
            $p = trim((string)$r['profile_pic']);
            if ($p !== '' && !preg_match('~^https?://~i', $p)) {
                $p = 'https://goreto.org/ekloadmin/' . ltrim($p, '/');
            }
            $subs[] = [
                'id' => (int)$r['subscriber_id'],
                'subscription_id' => (int)$r['subscription_id'],
                'name' => $r['name'],
                'username' => $r['username'],
                'avatar' => $p,
                'plan_id' => (int)$r['plan_id'],
                'plan_name' => $r['plan_name'] ?? 'Plan',
                'price_coins' => (int)$r['price_coins'],
                'duration_days' => (int)($r['duration_days'] ?? 30),
                'subscribe_time' => $r['started_at'],
                'expires_at' => $r['expires_at'],
            ];
        }
        out_json(200, ['status' => 'success', 'subscribers' => $subs]);
    }

    // ──────────────── POST actions ────────────────
    if ($_SERVER['REQUEST_METHOD'] === 'POST') {
        $body = json_decode(file_get_contents('php://input'), true) ?? $_POST;

        // ── create_plan ──
        if ($action === 'create_plan') {
            // Check limit (max 2)
            $countSt = $pdo->prepare("SELECT COUNT(*) FROM subscription_plans WHERE creator_id = ? AND is_active = 1");
            $countSt->execute([$userId]);
            if ($countSt->fetchColumn() >= 2) {
                out_json(400, ['status' => 'error', 'message' => 'Maximum 2 plans allowed']);
            }

            $name = trim($body['name'] ?? '');
            $priceCoins = intval($body['price_coins'] ?? 0);
            $durationDays = intval($body['duration_days'] ?? 30);
            $customFeatures = $body['custom_features'] ?? null;
            if (is_array($customFeatures))
                $customFeatures = json_encode($customFeatures);
            $canMsg = (isset($body['can_message_first']) && ($body['can_message_first'] == '1' || $body['can_message_first'] == true)) ? 1 : 0;

            if ($name === '')
                out_json(400, ['status' => 'error', 'message' => 'Plan name is required']);
            if ($priceCoins <= 0)
                out_json(400, ['status' => 'error', 'message' => 'Price must be greater than 0']);
            if ($durationDays <= 0)
                $durationDays = 30;

            $st = $pdo->prepare("INSERT INTO subscription_plans (creator_id, name, price_coins, duration_days, custom_features, can_message_first) VALUES (?, ?, ?, ?, ?, ?)");
            $st->execute([$userId, $name, $priceCoins, $durationDays, $customFeatures, $canMsg]);
            $planId = $pdo->lastInsertId();

            $fetchSt = $pdo->prepare("SELECT * FROM subscription_plans WHERE id = ?");
            $fetchSt->execute([$planId]);
            out_json(200, ['status' => 'success', 'message' => 'Plan created', 'plan' => $fetchSt->fetch(PDO::FETCH_ASSOC)]);
        }

        // ── update_plan ──
        if ($action === 'update_plan') {
            $planId = intval($body['plan_id'] ?? $body['id'] ?? 0);
            if ($planId <= 0)
                out_json(400, ['status' => 'error', 'message' => 'plan_id required']);

            // Verify ownership
            $chk = $pdo->prepare("SELECT * FROM subscription_plans WHERE id = ? AND creator_id = ?");
            $chk->execute([$planId, $userId]);
            if (!$chk->fetch())
                out_json(403, ['status' => 'error', 'message' => 'Not your plan']);

            $sets = [];
            $params = [];
            if (isset($body['name']) && trim($body['name']) !== '') {
                $sets[] = "name = ?";
                $params[] = trim($body['name']);
            }
            if (isset($body['price_coins'])) {
                $sets[] = "price_coins = ?";
                $params[] = intval($body['price_coins']);
            }
            if (isset($body['duration_days'])) {
                $sets[] = "duration_days = ?";
                $params[] = intval($body['duration_days']);
            }
            if (isset($body['custom_features'])) {
                $f = $body['custom_features'];
                if (is_array($f))
                    $f = json_encode($f);
                $sets[] = "custom_features = ?";
                $params[] = $f;
            }
            if (isset($body['can_message_first'])) {
                $sets[] = "can_message_first = ?";
                $params[] = ($body['can_message_first'] == '1' || $body['can_message_first'] == true) ? 1 : 0;
            }
            if (empty($sets))
                out_json(400, ['status' => 'error', 'message' => 'Nothing to update']);

            $params[] = $planId;
            $pdo->prepare("UPDATE subscription_plans SET " . implode(', ', $sets) . " WHERE id = ?")->execute($params);

            $fetchSt = $pdo->prepare("SELECT * FROM subscription_plans WHERE id = ?");
            $fetchSt->execute([$planId]);
            out_json(200, ['status' => 'success', 'message' => 'Plan updated', 'plan' => $fetchSt->fetch(PDO::FETCH_ASSOC)]);
        }

        // ── delete_plan ──
        if ($action === 'delete_plan') {
            $planId = intval($body['plan_id'] ?? $body['id'] ?? 0);
            if ($planId <= 0)
                out_json(400, ['status' => 'error', 'message' => 'plan_id required']);

            $chk = $pdo->prepare("SELECT * FROM subscription_plans WHERE id = ? AND creator_id = ?");
            $chk->execute([$planId, $userId]);
            if (!$chk->fetch())
                out_json(403, ['status' => 'error', 'message' => 'Not your plan']);

            // Soft-delete
            $pdo->prepare("UPDATE subscription_plans SET is_active = 0 WHERE id = ?")->execute([$planId]);
            out_json(200, ['status' => 'success', 'message' => 'Plan deleted']);
        }

        // ── subscribe ──
        if ($action === 'subscribe') {
            $planId = intval($body['plan_id'] ?? 0);
            if ($planId <= 0)
                out_json(400, ['status' => 'error', 'message' => 'plan_id required']);

            // Get plan
            $planSt = $pdo->prepare("SELECT * FROM subscription_plans WHERE id = ? AND is_active = 1");
            $planSt->execute([$planId]);
            $plan = $planSt->fetch(PDO::FETCH_ASSOC);
            if (!$plan)
                out_json(404, ['status' => 'error', 'message' => 'Plan not found']);

            $creatorId = intval($plan['creator_id']);
            if ($creatorId === $userId)
                out_json(400, ['status' => 'error', 'message' => 'Cannot subscribe to yourself']);

            // Check existing active subscription
            $existSt = $pdo->prepare("SELECT id FROM user_subscriptions WHERE subscriber_id = ? AND creator_id = ? AND status = 'active' AND expires_at > NOW()");
            $existSt->execute([$userId, $creatorId]);
            if ($existSt->fetch())
                out_json(400, ['status' => 'error', 'message' => 'Already subscribed to this creator']);

            // Deduct coins from wallet
            $walletSt = $pdo->prepare("SELECT balance_coins FROM user_wallets WHERE user_id = ?");
            $walletSt->execute([$userId]);
            $currentCoins = intval($walletSt->fetchColumn());
            $price = intval($plan['price_coins']);

            if ($currentCoins < $price) {
                out_json(400, ['status' => 'error', 'message' => 'Insufficient coins. You need ' . $price . ' coins.']);
            }

            // Deduct
            $pdo->prepare("UPDATE user_wallets SET balance_coins = balance_coins - ? WHERE user_id = ?")->execute([$price, $userId]);

            // Credit creator
            $pdo->prepare("INSERT INTO user_wallets (user_id, balance_coins, locked_coins) VALUES (?, ?, 0) ON DUPLICATE KEY UPDATE balance_coins = balance_coins + ?")->execute([$creatorId, $price, $price]);
            earned_add($pdo, (int) $creatorId, (int) $price);

            // Create subscription
            $durationDays = intval($plan['duration_days']);
            $pdo->prepare("INSERT INTO user_subscriptions (subscriber_id, creator_id, plan_id, expires_at, status, price_paid) VALUES (?, ?, ?, DATE_ADD(NOW(), INTERVAL ? DAY), 'active', ?)")
                ->execute([$userId, $creatorId, $planId, $durationDays, $price]);

            out_json(200, ['status' => 'success', 'message' => 'Subscribed successfully! ' . $price . ' coins deducted.']);
        }

        // ── refund_subscriber (creator-side): return the coins and end it ──
        if ($action === 'refund_subscriber') {
            $subId = intval($body['subscription_id'] ?? 0);
            if ($subId <= 0)
                out_json(400, ['status' => 'error', 'message' => 'subscription_id required']);

            $pdo->beginTransaction();
            try {
                $chk = $pdo->prepare("SELECT us.*, sp.price_coins AS plan_price
                    FROM user_subscriptions us
                    LEFT JOIN subscription_plans sp ON sp.id = us.plan_id
                    WHERE us.id = ? AND us.creator_id = ? AND us.status = 'active'
                    FOR UPDATE");
                $chk->execute([$subId, $userId]);
                $row = $chk->fetch(PDO::FETCH_ASSOC);
                if (!$row) {
                    $pdo->rollBack();
                    out_json(403, ['status' => 'error', 'message' => 'Not your active subscriber']);
                }
                $amount = (int)($row['price_paid'] ?? $row['plan_price'] ?? 0);
                $subscriberId = (int)$row['subscriber_id'];

                if ($amount > 0) {
                    $w = $pdo->prepare("SELECT balance_coins FROM user_wallets WHERE user_id = ? FOR UPDATE");
                    $w->execute([$userId]);
                    if ((int)$w->fetchColumn() < $amount) {
                        $pdo->rollBack();
                        out_json(400, ['status' => 'error', 'message' => 'You need ' . $amount . ' coins in your wallet to refund']);
                    }
                    $pdo->prepare("UPDATE user_wallets SET balance_coins = balance_coins - ? WHERE user_id = ?")
                        ->execute([$amount, $userId]);
                    earned_sub($pdo, (int) $userId, (int) $amount); // creator refunds earnings
                    $pdo->prepare("INSERT INTO user_wallets (user_id, balance_coins, locked_coins) VALUES (?, ?, 0) ON DUPLICATE KEY UPDATE balance_coins = balance_coins + ?")
                        ->execute([$subscriberId, $amount, $amount]);
                    $tx = $pdo->prepare("INSERT INTO wallet_transactions (user_id, type, direction, coins, status, reference, note) VALUES (?, 'subscription_refund', ?, ?, 'completed', ?, ?)");
                    $tx->execute([$userId, 'debit', $amount, 'sub:' . $subId, 'Refund to subscriber #' . $subscriberId]);
                    $tx->execute([$subscriberId, 'credit', $amount, 'sub:' . $subId, 'Refund from creator #' . $userId]);
                }

                // uq_active_sub covers status, so an older refunded row for
                // this pair would block the update; its coins are logged above.
                $pdo->prepare("DELETE FROM user_subscriptions WHERE subscriber_id = ? AND creator_id = ? AND status = 'refunded' AND id <> ?")
                    ->execute([$subscriberId, $userId, $subId]);
                $pdo->prepare("UPDATE user_subscriptions SET status = 'refunded' WHERE id = ?")
                    ->execute([$subId]);
                $pdo->commit();
            } catch (Throwable $e) {
                if ($pdo->inTransaction()) $pdo->rollBack();
                throw $e;
            }
            out_json(200, ['status' => 'success', 'message' => $amount . ' coins refunded', 'refunded_coins' => $amount]);
        }

        // ── cancel (subscriber-side) or terminate (creator-side) ──
        if ($action === 'cancel' || $action === 'cancel_subscription' || $action === 'terminate_subscriber') {
            $subId = intval($body['subscription_id'] ?? $body['id'] ?? 0);
            if ($subId <= 0)
                out_json(400, ['status' => 'error', 'message' => 'subscription_id required']);

            // Allow either the subscriber themselves OR the creator of the
            // plan (so creators can terminate a misbehaving subscriber).
            $chk = $pdo->prepare("SELECT * FROM user_subscriptions WHERE id = ? AND (subscriber_id = ? OR creator_id = ?)");
            $chk->execute([$subId, $userId, $userId]);
            $row = $chk->fetch(PDO::FETCH_ASSOC);
            if (!$row)
                out_json(403, ['status' => 'error', 'message' => 'Not your subscription']);

            $isCreatorTerminate = ((int)$row['creator_id'] === (int)$userId) &&
                ((int)$row['subscriber_id'] !== (int)$userId);

            $newStatus = $isCreatorTerminate ? 'terminated' : 'cancelled';
            $pdo->prepare("UPDATE user_subscriptions SET status = ? WHERE id = ?")
                ->execute([$newStatus, $subId]);
            out_json(200, [
                'status' => 'success',
                'message' => $isCreatorTerminate
                    ? 'Subscriber terminated'
                    : 'Subscription cancelled',
            ]);
        }

        out_json(400, ['status' => 'error', 'message' => 'Unknown action']);
    }

    out_json(400, ['status' => 'error', 'message' => 'Unknown action']);

}
catch (Throwable $e) {
    out_json(500, ['status' => 'error', 'message' => 'Server error', 'detail' => $e->getMessage()]);
}
?>
