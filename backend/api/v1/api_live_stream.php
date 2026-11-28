<?php
header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(200);
    echo json_encode(['status' => 'ok']);
    exit;
}

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/auth_middleware.php';

// Ensure live_streams table and all required columns exist
try {
    $pdo->exec("
        CREATE TABLE IF NOT EXISTS live_streams (
            user_id        INT NOT NULL PRIMARY KEY,
            user_name      VARCHAR(100) DEFAULT '',
            avatar         VARCHAR(255) DEFAULT '',
            started_at     DATETIME NOT NULL,
            last_heartbeat DATETIME NOT NULL,
            viewer_count   INT DEFAULT 0
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4
    ");
} catch (Throwable $e) {}

// Add any columns that may be missing in older schema
foreach ([
    "ALTER TABLE live_streams ADD COLUMN user_name      VARCHAR(100) DEFAULT ''",
    "ALTER TABLE live_streams ADD COLUMN avatar         VARCHAR(255) DEFAULT ''",
    "ALTER TABLE live_streams ADD COLUMN started_at     DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP",
    "ALTER TABLE live_streams ADD COLUMN last_heartbeat DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP",
    "ALTER TABLE live_streams ADD COLUMN viewer_count   INT          DEFAULT 0",
] as $_sql) {
    try { $pdo->exec($_sql); } catch (Throwable $e) {}
}

// Auto-cleanup stale streams
try {
    $pdo->exec("DELETE FROM live_streams WHERE last_heartbeat < DATE_SUB(NOW(), INTERVAL 60 SECOND)");
} catch (Throwable $e) {}

// Parse JSON body (Flutter Dio sends application/json)
$_rawBody = file_get_contents('php://input');
if (!empty($_rawBody)) {
    $_jsonBody = json_decode($_rawBody, true);
    if (is_array($_jsonBody)) {
        $_REQUEST = array_merge($_REQUEST, $_jsonBody);
        $_POST    = array_merge($_POST,    $_jsonBody);
    }
}

try {
    $action = $_REQUEST['action'] ?? '';

    // ── GET LIVE USERS (no auth required) ──────────────────────────────────
    if ($action === 'get_live_users') {
        $proto   = (!empty($_SERVER['HTTPS']) && $_SERVER['HTTPS'] !== 'off') ? 'https' : 'http';
        $host    = $_SERVER['HTTP_HOST'] ?? 'coinzop.com';
        $siteUrl = $proto . '://' . $host;

        $stmt = $pdo->query("
            SELECT ls.user_id, ls.user_name, ls.viewer_count, ls.started_at,
                   COALESCE(u.profile_pic, ls.avatar) AS avatar,
                   COALESCE(u.name, u.username, ls.user_name) AS display_name
            FROM   live_streams ls
            LEFT   JOIN users u ON u.id = ls.user_id
            WHERE  ls.last_heartbeat > DATE_SUB(NOW(), INTERVAL 45 SECOND)
            ORDER  BY ls.viewer_count DESC, ls.started_at ASC
        ");
        $rows = $stmt->fetchAll(PDO::FETCH_ASSOC);

        $profiles = [];
        foreach ($rows as $r) {
            $av = (string)($r['avatar'] ?? '');
            if ($av !== '' && strpos($av, 'http') !== 0) {
                $av = $siteUrl . '/' . ltrim($av, '/');
            }
            $profiles[] = [
                'user_id'    => (string)$r['user_id'],
                'name'       => $r['display_name'] ?: $r['user_name'],
                'avatar'     => $av,
                'viewers'    => (int)$r['viewer_count'],
                'started_at' => $r['started_at'],
            ];
        }

        echo json_encode(['status' => 'success', 'profiles' => $profiles]);
        exit;
    }

    // All mutating actions require auth
    $user   = requireUser($pdo);
    $userId = (int)$user['id'];
    $name   = $user['name'] ?? $user['username'] ?? 'User';
    $avatar = $user['profile_pic'] ?? $user['avatar'] ?? '';

    // ── START LIVE ──────────────────────────────────────────────────────────
    if ($action === 'start_live') {
        $stmt = $pdo->prepare("
            INSERT INTO live_streams (user_id, user_name, avatar, started_at, last_heartbeat, viewer_count)
            VALUES (?, ?, ?, NOW(), NOW(), 0)
            ON DUPLICATE KEY UPDATE
                user_name      = VALUES(user_name),
                avatar         = VALUES(avatar),
                last_heartbeat = NOW(),
                started_at     = IF(last_heartbeat < DATE_SUB(NOW(), INTERVAL 60 SECOND), NOW(), started_at)
        ");
        $stmt->execute([$userId, $name, $avatar]);

        // Notify followers that this user is now live
        try {
            require_once __DIR__ . '/notification_helper.php';
            $fStmt = $pdo->prepare(
                "SELECT follower_id FROM follows WHERE following_id = ? LIMIT 500"
            );
            $fStmt->execute([$userId]);
            foreach ($fStmt->fetchAll(PDO::FETCH_COLUMN) as $fid) {
                $fid = (int)$fid;
                if ($fid > 0 && $fid !== $userId) {
                    send_app_notification(
                        $pdo, $fid, $userId,
                        'live_start',
                        "$name is Live Now! 🔴",
                        "Tap to join the live stream.",
                        $userId
                    );
                }
            }
        } catch (Throwable $e) { /* non-fatal */ }

        echo json_encode(['status' => 'success', 'live_id' => 'live_' . $userId]);
        exit;
    }

    // ── END LIVE ────────────────────────────────────────────────────────────
    if ($action === 'end_live') {
        $stmt = $pdo->prepare("DELETE FROM live_streams WHERE user_id = ?");
        $stmt->execute([$userId]);
        echo json_encode(['status' => 'success']);
        exit;
    }

    // ── HEARTBEAT ───────────────────────────────────────────────────────────
    if ($action === 'heartbeat') {
        $stmt = $pdo->prepare("UPDATE live_streams SET last_heartbeat = NOW() WHERE user_id = ?");
        $stmt->execute([$userId]);
        if ($stmt->rowCount() === 0) {
            // Race condition: auto-register
            $ins = $pdo->prepare("
                INSERT IGNORE INTO live_streams (user_id, user_name, avatar, started_at, last_heartbeat)
                VALUES (?, ?, ?, NOW(), NOW())
            ");
            $ins->execute([$userId, $name, $avatar]);
        }
        echo json_encode(['status' => 'success']);
        exit;
    }

    // ── UPDATE VIEWER COUNT ─────────────────────────────────────────────────
    if ($action === 'update_viewers') {
        $count = max(0, (int)($_REQUEST['count'] ?? 0));
        $stmt  = $pdo->prepare("UPDATE live_streams SET viewer_count = ? WHERE user_id = ?");
        $stmt->execute([$count, $userId]);
        echo json_encode(['status' => 'success']);
        exit;
    }

    // ── INVITE TO LIVE ──────────────────────────────────────────────────────
    if ($action === 'invite_to_live') {
        require_once __DIR__ . '/notification_helper.php';
        $input   = json_decode(file_get_contents('php://input'), true) ?: $_POST;
        $rawIds  = $input['user_ids'] ?? $_REQUEST['user_ids'] ?? '';
        $userIds = array_filter(array_map('intval',
            is_array($rawIds) ? $rawIds : explode(',', (string)$rawIds)));
        $sent = 0;
        foreach ($userIds as $inviteeId) {
            if ($inviteeId <= 0 || $inviteeId === $userId) continue;
            send_app_notification(
                $pdo, $inviteeId, $userId,
                'live_invite',
                "$name is live now!",
                "Tap to join the live stream",
                $userId
            );
            $sent++;
        }
        echo json_encode(['status' => 'success', 'sent' => $sent]);
        exit;
    }

    // ── GUEST (co-host) flow, delivered by push so it reaches the person
    //    whether they are inside the live or not ─────────────────────────
    //   cohost_invite  {target_id}           host  -> viewer
    //   cohost_request {host_id}             viewer -> host
    //   cohost_respond {user_id, accept}     host  -> requester
    $isLive = function (int $hostId) use ($pdo): bool {
        $st = $pdo->prepare("SELECT 1 FROM live_streams WHERE user_id = ? LIMIT 1");
        $st->execute([$hostId]);
        return (bool) $st->fetchColumn();
    };
    if ($action === 'cohost_invite') {
        require_once __DIR__ . '/notification_helper.php';
        $target = (int) ($_REQUEST['target_id'] ?? 0);
        if ($target <= 0 || $target === $userId) { echo json_encode(['status' => 'error', 'message' => 'Invalid user']); exit; }
        if (!$isLive($userId)) { echo json_encode(['status' => 'error', 'message' => 'You are not live']); exit; }
        send_app_notification($pdo, $target, $userId, 'cohost_invite',
            "$name invited you to join as a guest",
            'Tap to join their live', $userId, true,
            ['host_id' => (string) $userId, 'host_name' => $name, 'host_avatar' => (string) $avatar]);
        echo json_encode(['status' => 'success']);
        exit;
    }
    if ($action === 'cohost_request') {
        require_once __DIR__ . '/notification_helper.php';
        $hostId = (int) ($_REQUEST['host_id'] ?? 0);
        if ($hostId <= 0 || $hostId === $userId) { echo json_encode(['status' => 'error', 'message' => 'Invalid live']); exit; }
        if (!$isLive($hostId)) { echo json_encode(['status' => 'error', 'message' => 'This live has ended']); exit; }
        send_app_notification($pdo, $hostId, $userId, 'cohost_request',
            "$name wants to join your live as a guest",
            'Open your live to accept', $userId, true,
            ['requester_id' => (string) $userId, 'requester_name' => $name, 'requester_avatar' => (string) $avatar]);
        echo json_encode(['status' => 'success']);
        exit;
    }
    if ($action === 'cohost_respond') {
        require_once __DIR__ . '/notification_helper.php';
        $requester = (int) ($_REQUEST['user_id'] ?? 0);
        $accept = filter_var($_REQUEST['accept'] ?? false, FILTER_VALIDATE_BOOLEAN);
        if ($requester <= 0) { echo json_encode(['status' => 'error', 'message' => 'Invalid user']); exit; }
        if (!$isLive($userId)) { echo json_encode(['status' => 'error', 'message' => 'You are not live']); exit; }
        send_app_notification($pdo, $requester, $userId,
            $accept ? 'cohost_accepted' : 'cohost_declined',
            $accept ? "$name accepted your guest request" : "$name declined your guest request",
            $accept ? 'Joining the live as a guest' : 'Maybe next time', $userId, true,
            ['host_id' => (string) $userId, 'host_name' => $name]);
        echo json_encode(['status' => 'success']);
        exit;
    }

    echo json_encode(['status' => 'error', 'message' => 'Unknown action']);

} catch (Throwable $e) {
    http_response_code(500);
    echo json_encode(['status' => 'error', 'message' => $e->getMessage()]);
}
?>
