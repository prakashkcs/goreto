<?php
/**
 * GET captcha.php → {"status":"success","captcha":{"id":"…","image":"data:image/png;base64,…"}}
 * A fresh security-check image for sign-up / login. Answers are checked by
 * auth.php (captcha_id + captcha_answer).
 */
header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/abuse_guard.php';

try {
    $pdo = $pdo ?? $db ?? null;
    if (!$pdo instanceof PDO) throw new RuntimeException('Database unavailable');
    guard_tables($pdo);

    // 40 images per 10 minutes per IP is plenty for people, not for bots.
    $ip = guard_ip();
    if (guard_count($pdo, 'captcha_ip', $ip, 600) >= 40) {
        guard_too_many('Too many requests. Please wait a few minutes.', 600);
    }
    guard_hit($pdo, 'captcha_ip', $ip);

    echo json_encode(['status' => 'success', 'captcha' => guard_captcha_new($pdo)]);
} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => 'Could not create the security check']);
}
