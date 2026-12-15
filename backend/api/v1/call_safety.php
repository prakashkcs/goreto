<?php
// Random video call safety scan.
//
// During a random video call each phone sends a frame of the OTHER person's
// video every few seconds. The frame is checked by the local NudeNet scanner
// (_vps_deploy/nsfw_scanner) and deleted straight away; frames are never kept.
// On clear nudity: the call is ended, the person on camera gets an NSFW strike
// and a random-call ban, and an automatic report lands in the admin queue.
//
// POST action=scan_frame  call_uuid=<uuid>  frame=<jpeg>
//   -> {"status":"success","verdict":"ok"|"rejected"|"skipped"}

header('Content-Type: application/json; charset=utf-8');

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/auth_middleware.php';
require_once __DIR__ . '/nsfw_guard.php';
require_once __DIR__ . '/call_safety_lib.php';

function cs_out(array $body, int $code = 200): void
{
    http_response_code($code);
    echo json_encode($body);
    exit;
}

try {
    $viewer = requireUser($pdo);
    $userId = (int) $viewer['id'];
    $action = $_REQUEST['action'] ?? '';

    if ($action !== 'scan_frame' || $_SERVER['REQUEST_METHOD'] !== 'POST') {
        cs_out(['status' => 'error', 'message' => 'Unknown action'], 400);
    }

    cs_ensure_schema($pdo);

    $uuid = substr(trim((string) ($_POST['call_uuid'] ?? '')), 0, 64);
    if ($uuid === '') cs_out(['status' => 'error', 'message' => 'call_uuid required'], 400);

    // Only the two people in a recent call may send frames for it.
    $st = $pdo->prepare("SELECT id, caller_id, receiver_id, status FROM calls
                         WHERE call_uuid = ? AND (caller_id = ? OR receiver_id = ?)
                           AND created_at > NOW() - INTERVAL 3 HOUR LIMIT 1");
    $st->execute([$uuid, $userId, $userId]);
    $call = $st->fetch(PDO::FETCH_ASSOC);
    if (!$call) cs_out(['status' => 'error', 'message' => 'Call not found'], 404);

    $callId = (int) $call['id'];
    $other = (int) $call['caller_id'] === $userId ? (int) $call['receiver_id'] : (int) $call['caller_id'];
    if ($other <= 0) cs_out(['status' => 'success', 'verdict' => 'skipped']);

    // At most one frame every 4 seconds per person per call, 1500 per call.
    $lg = $pdo->prepare("SELECT scans, TIMESTAMPDIFF(SECOND, last_at, NOW()) AS ago FROM call_scan_log WHERE call_id = ? AND user_id = ?");
    $lg->execute([$callId, $userId]);
    $log = $lg->fetch(PDO::FETCH_ASSOC);
    if ($log && ((int) $log['ago'] < 4 || (int) $log['scans'] >= 1500)) {
        cs_out(['status' => 'success', 'verdict' => 'skipped']);
    }
    $pdo->prepare("INSERT INTO call_scan_log (call_id, user_id, scans, last_at) VALUES (?, ?, 1, NOW())
                   ON DUPLICATE KEY UPDATE scans = scans + 1, last_at = NOW()")
        ->execute([$callId, $userId]);

    $f = $_FILES['frame'] ?? null;
    if (!$f || ($f['error'] ?? 1) !== UPLOAD_ERR_OK || ($f['size'] ?? 0) <= 0 || $f['size'] > 3 * 1024 * 1024) {
        cs_out(['status' => 'error', 'message' => 'Bad frame'], 400);
    }
    $info = @getimagesize($f['tmp_name']);
    if (!$info || !in_array($info[2], [IMAGETYPE_JPEG, IMAGETYPE_PNG], true)) {
        cs_out(['status' => 'error', 'message' => 'Bad frame'], 400);
    }

    // The scanner only reads files under the web root, so the frame is moved
    // there for the scan and removed right after.
    $dir = __DIR__ . '/uploads/call_scan';
    if (!is_dir($dir)) @mkdir($dir, 0750, true);
    $path = $dir . '/' . bin2hex(random_bytes(12)) . ($info[2] === IMAGETYPE_PNG ? '.png' : '.jpg');
    if (!@move_uploaded_file($f['tmp_name'], $path)) {
        cs_out(['status' => 'success', 'verdict' => 'skipped']);
    }
    try {
        $r = nsfw_guard_scan($path, 'image');
    } finally {
        @unlink($path);
    }

    if (!is_array($r) || ($r['status'] ?? '') !== 'rejected') {
        cs_out(['status' => 'success', 'verdict' => is_array($r) ? 'ok' : 'skipped']);
    }

    // ── Nudity on the other person's camera ──
    try {
        $pdo->prepare("UPDATE calls SET status = 'ended' WHERE id = ?")->execute([$callId]);
    } catch (Throwable $e) {}
    try {
        $pdo->prepare('INSERT INTO nsfw_violations (user_id, content_type, reason, details) VALUES (?,?,?,?)')
            ->execute([$other, 'random_call', $r['reason'] ?? 'nsfw', json_encode($r['detections'] ?? [])]);
        $pdo->prepare('UPDATE users SET nsfw_strikes = nsfw_strikes + 1 WHERE id = ?')->execute([$other]);
    } catch (Throwable $e) {}
    try {
        $sk = $pdo->prepare('SELECT COALESCE(nsfw_strikes, 0) FROM users WHERE id = ?');
        $sk->execute([$other]);
        $days = ((int) $sk->fetchColumn()) >= 3 ? CS_BAN_REPEAT_DAYS : CS_BAN_FIRST_DAYS;
        $pdo->prepare("UPDATE users SET random_call_ban_until = GREATEST(COALESCE(random_call_ban_until, NOW()), NOW() + INTERVAL $days DAY) WHERE id = ?")
            ->execute([$other]);
    } catch (Throwable $e) {}
    try {
        // One automatic report per call for the moderation queue.
        $dup = $pdo->prepare("SELECT COUNT(*) FROM user_reports WHERE reported_id = ? AND details LIKE ? ");
        $tag = '[Random video call #' . $callId . ']%';
        $dup->execute([$other, $tag]);
        if ((int) $dup->fetchColumn() === 0) {
            $pdo->prepare("INSERT INTO user_reports (reporter_id, reported_id, report_type, reason, details, is_csae, status, created_at, updated_at)
                           VALUES (?, ?, 'user', 'Nudity or sexual content', ?, 0, 'pending', NOW(), NOW())")
                ->execute([$userId, $other, '[Random video call #' . $callId . '] Automatic safety scan detected ' . ($r['reason'] ?? 'nudity') . '. Call ended, random calls suspended.']);
        }
    } catch (Throwable $e) {}

    cs_out(['status' => 'success', 'verdict' => 'rejected']);
} catch (Throwable $e) {
    error_log('call_safety: ' . $e->getMessage());
    cs_out(['status' => 'error', 'message' => 'Server error'], 500);
}
