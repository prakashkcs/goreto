<?php
header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Access-Control-Allow-Methods: GET, OPTIONS');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    echo json_encode(['status' => true]);
    exit;
}

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/auth_middleware.php';
require_once __DIR__ . '/wallet_earned_lib.php';

try {
    $viewer = requireUser($pdo);

    $methods = [];
    try {
        $methods = $pdo->query(
            "SELECT name, type, instructions AS account_hint FROM wallet_payment_methods WHERE is_active=1 AND type IN ('withdraw','both') ORDER BY sort_order ASC, id ASC"
        )->fetchAll(PDO::FETCH_ASSOC);
    } catch (Throwable $_) {}

    $settings = [];
    try {
        foreach ($pdo->query("SELECT setting_key, setting_value FROM wallet_settings")->fetchAll() as $r)
            $settings[$r['setting_key']] = $r['setting_value'];
    } catch (Throwable $_) {}

    echo json_encode([
        'status'  => true,
        'methods' => $methods,
        'settings' => [
            'withdrawal_enabled' => ($settings['withdraw_enabled'] ?? '1') === '1',
            'min_coins'          => (int) ($settings['min_withdraw_coins'] ?? 100),
            'max_coins'          => (int) ($settings['max_withdraw_coins'] ?? 100000),
            'coin_rate_npr'      => (float) ($settings['coin_rate_npr'] ?? 0.1), // 10 coins = Rs 1
            // Only earned coins can be redeemed (not bought / bonus coins).
            'redeemable_coins'   => earned_redeemable($pdo, (int) ($viewer['id'] ?? 0)),
        ],
    ], JSON_UNESCAPED_UNICODE);
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['status' => false, 'message' => 'Server error']);
}
