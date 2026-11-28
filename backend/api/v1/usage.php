<?php
// usage.php — app usage heartbeat (sessions, time per screen, active hours).
//
// The app posts every ~60 s while in the foreground, and once more when it
// goes to the background (final=1):
//   { action: "heartbeat", session_id, platform, app_version, final,
//     screens: { "<screen>": seconds, ... }, views: { "<screen>": count } }
//
// Storage (schema in docs/USAGE-ANALYTICS.md):
//   app_sessions        one row per app session (UTC timestamps)
//   app_screen_daily    seconds + views per user, screen and Nepal-time day
//   app_active_hourly   seconds per user per Nepal-time hour (heatmaps, DAU)
header('Content-Type: application/json; charset=utf-8');
if (($_SERVER['REQUEST_METHOD'] ?? '') === 'OPTIONS') { http_response_code(200); exit; }

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/auth_middleware.php';

function usage_out(int $code, array $arr): void
{
    http_response_code($code);
    echo json_encode($arr);
    exit;
}

$raw  = file_get_contents('php://input');
$json = json_decode($raw ?: '[]', true);
$data = array_merge($_POST, is_array($json) ? $json : []);
$action = $data['action'] ?? $_GET['action'] ?? '';

if ($action !== 'heartbeat') usage_out(400, ['status' => false, 'message' => 'Invalid action']);

$user = requireUser($pdo); // 401 + exit when the token is missing/invalid
$uid  = (int) $user['id'];

$sid = (string) ($data['session_id'] ?? '');
if (!preg_match('/^[A-Za-z0-9-]{8,40}$/', $sid)) usage_out(400, ['status' => false, 'message' => 'session_id required']);

$platform = strtolower(substr(preg_replace('/[^A-Za-z]/', '', (string) ($data['platform'] ?? '')), 0, 12));
$version  = substr(preg_replace('/[^0-9A-Za-z.+\-]/', '', (string) ($data['app_version'] ?? '')), 0, 20);
$final    = !empty($data['final']);

// Screens: names the app reports (widget/tab names), seconds per screen.
$screens = is_array($data['screens'] ?? null) ? $data['screens'] : [];
$views   = is_array($data['views'] ?? null) ? $data['views'] : [];
$clean = [];
foreach ($screens as $name => $sec) {
    $name = trim((string) $name);
    if ($name === '' || !preg_match('/^[A-Za-z0-9 :_\-]{1,64}$/', $name)) continue;
    $sec = (int) $sec;
    if ($sec > 0) $clean[$name] = ['s' => $sec, 'v' => 0];
}
foreach ($views as $name => $n) {
    $name = trim((string) $name);
    if ($name === '' || !preg_match('/^[A-Za-z0-9 :_\-]{1,64}$/', $name)) continue;
    $n = max(0, min(200, (int) $n));
    if ($n > 0) { $clean[$name] = $clean[$name] ?? ['s' => 0, 'v' => 0]; $clean[$name]['v'] = $n; }
}
if (count($clean) > 40) $clean = array_slice($clean, 0, 40, true);

// One heartbeat can't claim more than 15 minutes (offline backlog is capped
// in the app too); scale down proportionally if it does.
$total = array_sum(array_column($clean, 's'));
$cap = 900;
if ($total > $cap) {
    foreach ($clean as $k => $c) $clean[$k]['s'] = (int) floor($c['s'] * $cap / $total);
    $total = array_sum(array_column($clean, 's'));
}
$viewCount = array_sum(array_column($clean, 'v'));

// Days and hours are bucketed in Nepal time (the admin's time zone).
$npt  = new DateTime('now', new DateTimeZone('Asia/Kathmandu'));
$day  = $npt->format('Y-m-d');
$hour = (int) $npt->format('G');

try {
    $pdo->beginTransaction();

    $pdo->prepare(
        "INSERT INTO app_sessions (user_id, session_id, platform, app_version, started_at, last_seen_at, ended_at, active_sec, screen_views)
         VALUES (?, ?, ?, ?, UTC_TIMESTAMP(), UTC_TIMESTAMP(), ?, ?, ?)
         ON DUPLICATE KEY UPDATE
             last_seen_at = UTC_TIMESTAMP(),
             ended_at     = VALUES(ended_at),
             active_sec   = active_sec + VALUES(active_sec),
             screen_views = screen_views + VALUES(screen_views),
             platform     = IF(VALUES(platform) = '', platform, VALUES(platform)),
             app_version  = IF(VALUES(app_version) = '', app_version, VALUES(app_version))"
    )->execute([$uid, $sid, $platform, $version, $final ? gmdate('Y-m-d H:i:s') : null, $total, $viewCount]);

    if ($clean) {
        $st = $pdo->prepare(
            "INSERT INTO app_screen_daily (day, user_id, screen, seconds, views) VALUES (?, ?, ?, ?, ?)
             ON DUPLICATE KEY UPDATE seconds = seconds + VALUES(seconds), views = views + VALUES(views)"
        );
        foreach ($clean as $name => $c) $st->execute([$day, $uid, $name, $c['s'], $c['v']]);
    }

    // Any heartbeat marks the user active in this hour, even with 0 seconds.
    $pdo->prepare(
        "INSERT INTO app_active_hourly (day, hour, user_id, seconds) VALUES (?, ?, ?, ?)
         ON DUPLICATE KEY UPDATE seconds = seconds + VALUES(seconds)"
    )->execute([$day, $hour, $uid, $total]);

    $pdo->commit();
} catch (Throwable $e) {
    if ($pdo->inTransaction()) $pdo->rollBack();
    error_log('usage heartbeat: ' . $e->getMessage());
    usage_out(500, ['status' => false, 'message' => 'Could not record usage']);
}

usage_out(200, ['status' => true]);
