<?php
// Shared NSFW check for uploads that the original per-file scans missed
// (custom thumbnails, profile/cover photos, text and sticker layers, group and
// collection covers). Calls the local scanner (_vps_deploy/nsfw_scanner).
//
// nsfw_guard_check() returns normally when the file is fine or the scanner is
// unreachable. When the file is clear nudity it records a violation, deletes
// the file(s), answers 403 and exits.

if (!function_exists('nsfw_guard_scan')) {

function nsfw_guard_scan(string $path, string $kind = 'image'): ?array
{
    if ($path === '' || !is_file($path)) return null;
    $ch = curl_init('http://127.0.0.1:8000/scan/local');
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_POST => true,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_POSTFIELDS => json_encode(['path' => realpath($path) ?: $path, 'kind' => $kind]),
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 35,
    ]);
    $resp = curl_exec($ch);
    $code = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    if ($resp === false || $code !== 200) return null;
    $j = json_decode((string) $resp, true);
    return is_array($j) ? $j : null;
}

/**
 * @param string   $what       label stored in nsfw_violations.content_type
 *                             (thumbnail, avatar, cover, overlay, ...)
 * @param string[] $alsoDelete other files from the same upload to remove
 */
function nsfw_guard_check(PDO $pdo, int $userId, string $path, string $what,
                          array $alsoDelete = [], string $kind = 'image'): void
{
    $r = nsfw_guard_scan($path, $kind);
    if (!is_array($r) || ($r['status'] ?? '') !== 'rejected') return;

    try {
        $pdo->prepare('INSERT INTO nsfw_violations (user_id, content_type, reason, details) VALUES (?,?,?,?)')
            ->execute([$userId, substr($what, 0, 30), $r['reason'] ?? 'nsfw', json_encode($r['detections'] ?? [])]);
        $pdo->prepare('UPDATE users SET nsfw_strikes = nsfw_strikes + 1 WHERE id = ?')->execute([$userId]);
    } catch (Throwable $e) {}

    @unlink($path);
    foreach ($alsoDelete as $f) {
        if (is_string($f) && $f !== '') @unlink($f);
    }

    http_response_code(403);
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode([
        'status' => 'error',
        'error_code' => 'nsfw_rejected',
        'message' => 'Your upload was removed for violating our content policy. Repeated violations may lead to your account being banned.',
    ]);
    exit;
}

}
