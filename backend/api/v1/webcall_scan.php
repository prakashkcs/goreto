<?php
// Safety scan for the website's random video chat (goreto.org landing page).
//
// The page sends a snapshot of the OTHER person's video every few seconds:
//   POST frame=<jpeg> room=<room id> sid=<the sender's socket id>
//   -> {"status":"success","verdict":"ok"|"rejected"|"skipped"}
//
// Nobody is logged in here, so the socket server (127.0.0.1:3001) confirms
// that sid really is in that room with a partner before anything is scanned.
// On nudity it tells the socket server, which ends the chat and bans the
// person on camera for an hour. Frames are deleted right after the scan.

header('Content-Type: application/json; charset=utf-8');
header('Cache-Control: no-store');

require_once __DIR__ . '/nsfw_guard.php';

function wc_out(array $body, int $code = 200): void
{
    http_response_code($code);
    echo json_encode($body);
    exit;
}

function wc_socket(string $path, string $room, string $sid): bool
{
    $ch = curl_init('http://127.0.0.1:3001' . $path);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_POST => true,
        CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
        CURLOPT_POSTFIELDS => json_encode(['room' => $room, 'sid' => $sid]),
        CURLOPT_CONNECTTIMEOUT => 2,
        CURLOPT_TIMEOUT => 4,
    ]);
    $resp = curl_exec($ch);
    curl_close($ch);
    $j = json_decode((string) $resp, true);
    return is_array($j) && !empty($j['ok']);
}

// Simple file-based limits: one frame per 3 s per chat side, 60 per minute
// per IP (mobile carriers share IPs, so this is generous).
function wc_limited(string $key, int $minGapSec, int $perMinute): bool
{
    $dir = sys_get_temp_dir() . '/webcall_rl';
    if (!is_dir($dir)) @mkdir($dir, 0700, true);
    $f = $dir . '/' . sha1($key);
    $now = time();
    $data = @json_decode((string) @file_get_contents($f), true);
    if (!is_array($data)) $data = ['last' => 0, 'win' => $now, 'n' => 0];
    if ($minGapSec > 0 && $now - (int) $data['last'] < $minGapSec) return true;
    if ($now - (int) $data['win'] >= 60) { $data['win'] = $now; $data['n'] = 0; }
    if ($perMinute > 0 && (int) $data['n'] >= $perMinute) return true;
    $data['last'] = $now;
    $data['n'] = (int) $data['n'] + 1;
    @file_put_contents($f, json_encode($data), LOCK_EX);
    return false;
}

if ($_SERVER['REQUEST_METHOD'] !== 'POST') wc_out(['status' => 'error', 'message' => 'POST only'], 405);

$room = preg_replace('/[^a-f0-9]/', '', (string) ($_POST['room'] ?? ''));
$sid = preg_replace('/[^A-Za-z0-9_-]/', '', (string) ($_POST['sid'] ?? ''));
if (strlen($room) < 8 || strlen($sid) < 8 || strlen($sid) > 64) wc_out(['status' => 'error', 'message' => 'Bad request'], 400);

$ip = (string) ($_SERVER['REMOTE_ADDR'] ?? '');
if (wc_limited('ip:' . $ip, 0, 60) || wc_limited('sid:' . $sid, 3, 0)) {
    wc_out(['status' => 'success', 'verdict' => 'skipped']);
}

$f = $_FILES['frame'] ?? null;
if (!$f || ($f['error'] ?? 1) !== UPLOAD_ERR_OK || ($f['size'] ?? 0) <= 0 || $f['size'] > 1024 * 1024) {
    wc_out(['status' => 'error', 'message' => 'Bad frame'], 400);
}
$info = @getimagesize($f['tmp_name']);
if (!$info || $info[2] !== IMAGETYPE_JPEG) wc_out(['status' => 'error', 'message' => 'Bad frame'], 400);

if (!wc_socket('/internal/webcall/check', $room, $sid)) {
    wc_out(['status' => 'success', 'verdict' => 'skipped']);
}

// The scanner only reads files under the web root.
$dir = __DIR__ . '/uploads/call_scan';
if (!is_dir($dir)) @mkdir($dir, 0750, true);
$path = $dir . '/w_' . bin2hex(random_bytes(12)) . '.jpg';
if (!@move_uploaded_file($f['tmp_name'], $path)) wc_out(['status' => 'success', 'verdict' => 'skipped']);
try {
    $r = nsfw_guard_scan($path, 'image');
} finally {
    @unlink($path);
}

if (!is_array($r)) wc_out(['status' => 'success', 'verdict' => 'skipped']);
if (($r['status'] ?? '') === 'rejected') {
    wc_socket('/internal/webcall/nsfw', $room, $sid);
    wc_out(['status' => 'success', 'verdict' => 'rejected']);
}
wc_out(['status' => 'success', 'verdict' => 'ok']);
