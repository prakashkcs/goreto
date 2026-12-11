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
        $host    = $_SERVER['HTTP_HOST'] ?? 'goreto.org';
        $siteUrl = $proto . '://' . $host;

        // ── Ranking ───────────────────────────────────────────────────────
        // Which live shows first. Each stream gets a score; higher first.
        //   audience   log-scaled viewers (10 → 100 is not 10x better)
        //   heat       coins gifted in this stream, last 15 min weighted more
        //   fresh      a new stream gets a boost for ~10 min so it can be found
        //   friends    viewer follows the host / they are friends / host follows viewer
        //   nearby     host within 5 / 25 / 100 km of the viewer
        //   match      host's gender differs from the viewer's (dating app)
        //   trust      KYC-verified host, real profile photo
        //   reports    pending reports against the host in the last 7 days
        //   long run   gentle decay after 3 h so the top doesn't freeze
        //   rotation   tiny per-viewer jitter that changes every 10 min, so
        //              equal streams take turns at the top
        // Blocked either way, banned hosts and stale streams are left out.
        // Viewer is optional and must never turn this public list into a 401
        // (requireUser exits on a bad token), so look the token up directly.
        $viewerId = 0;
        try {
            $tok = normalize_token(getBearerToken());
            if ($tok) {
                $q = $pdo->prepare("SELECT user_id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL LIMIT 1");
                $q->execute([$tok]);
                $viewerId = (int) ($q->fetchColumn() ?: 0);
                if ($viewerId === 0) {
                    $q = $pdo->prepare("SELECT id FROM users WHERE api_token = ? LIMIT 1");
                    $q->execute([$tok]);
                    $viewerId = (int) ($q->fetchColumn() ?: 0);
                }
            }
        } catch (Throwable $e) { $viewerId = 0; }

        $vLat = null; $vLng = null; $vGender = '';
        if ($viewerId > 0) {
            try {
                $vs = $pdo->prepare("SELECT latitude, longitude, gender FROM users WHERE id = ?");
                $vs->execute([$viewerId]);
                if ($vr = $vs->fetch(PDO::FETCH_ASSOC)) {
                    $vLat = is_numeric($vr['latitude'] ?? null) ? (float) $vr['latitude'] : null;
                    $vLng = is_numeric($vr['longitude'] ?? null) ? (float) $vr['longitude'] : null;
                    $vGender = strtolower(trim((string) ($vr['gender'] ?? '')));
                }
            } catch (Throwable $e) {}
        }

        $stmt = $pdo->query("
            SELECT ls.user_id, ls.user_name, ls.viewer_count, ls.started_at,
                   TIMESTAMPDIFF(SECOND, ls.started_at, NOW()) AS age_s,
                   COALESCE(u.profile_pic, ls.avatar) AS avatar,
                   COALESCE(u.name, u.username, ls.user_name) AS display_name,
                   u.gender, u.latitude, u.longitude, u.kyc_status,
                   COALESCE(u.is_banned, 0) AS is_banned
            FROM   live_streams ls
            LEFT   JOIN users u ON u.id = ls.user_id
            WHERE  ls.last_heartbeat > DATE_SUB(NOW(), INTERVAL 45 SECOND)
        ");
        $rows = $stmt->fetchAll(PDO::FETCH_ASSOC);
        $hostIds = array_map(fn($r) => (int) $r['user_id'], $rows);

        // Per-host lookups in one query each (no N+1).
        $in = $hostIds ? implode(',', array_map('intval', $hostIds)) : '0';
        $coinsAll = []; $coinsRecent = []; $reports = [];
        $iFollow = []; $followsMe = []; $blocked = [];
        try {
            foreach ($pdo->query("
                SELECT gt.receiver_id AS h,
                       SUM(gt.coins) AS all_c,
                       SUM(CASE WHEN gt.created_at >= NOW() - INTERVAL 15 MINUTE THEN gt.coins ELSE 0 END) AS recent_c
                FROM gift_transactions gt
                JOIN live_streams ls ON ls.user_id = gt.receiver_id
                WHERE gt.context_type = 'live' AND gt.receiver_id IN ($in)
                  AND gt.created_at >= ls.started_at
                GROUP BY gt.receiver_id") as $g) {
                $coinsAll[(int) $g['h']] = (int) $g['all_c'];
                $coinsRecent[(int) $g['h']] = (int) $g['recent_c'];
            }
        } catch (Throwable $e) {}
        try {
            foreach ($pdo->query("
                SELECT reported_id AS h, COUNT(*) AS n FROM user_reports
                WHERE reported_id IN ($in) AND status = 'pending'
                  AND created_at >= NOW() - INTERVAL 7 DAY
                GROUP BY reported_id") as $r) {
                $reports[(int) $r['h']] = (int) $r['n'];
            }
        } catch (Throwable $e) {}
        if ($viewerId > 0) {
            try {
                $q = $pdo->prepare("SELECT following_id FROM follows WHERE follower_id = ? AND following_id IN ($in)");
                $q->execute([$viewerId]);
                foreach ($q->fetchAll(PDO::FETCH_COLUMN) as $h) $iFollow[(int) $h] = true;
                $q = $pdo->prepare("SELECT follower_id FROM follows WHERE following_id = ? AND follower_id IN ($in)");
                $q->execute([$viewerId]);
                foreach ($q->fetchAll(PDO::FETCH_COLUMN) as $h) $followsMe[(int) $h] = true;
            } catch (Throwable $e) {}
            try {
                $q = $pdo->prepare("
                    SELECT CASE WHEN blocker_id = ? THEN blocked_id ELSE blocker_id END
                    FROM user_blocks
                    WHERE (blocker_id = ? AND blocked_id IN ($in)) OR (blocked_id = ? AND blocker_id IN ($in))");
                $q->execute([$viewerId, $viewerId, $viewerId]);
                foreach ($q->fetchAll(PDO::FETCH_COLUMN) as $h) $blocked[(int) $h] = true;
            } catch (Throwable $e) {}
        }

        $km = function (?float $aLat, ?float $aLng, $bLat, $bLng): ?float {
            if ($aLat === null || $aLng === null || !is_numeric($bLat) || !is_numeric($bLng)) return null;
            $bLat = (float) $bLat; $bLng = (float) $bLng;
            if (($aLat == 0 && $aLng == 0) || ($bLat == 0 && $bLng == 0)) return null;
            $dLat = deg2rad($bLat - $aLat); $dLng = deg2rad($bLng - $aLng);
            $h = sin($dLat / 2) ** 2 + cos(deg2rad($aLat)) * cos(deg2rad($bLat)) * sin($dLng / 2) ** 2;
            return 6371 * 2 * asin(min(1, sqrt($h)));
        };
        $bucket = intdiv(time(), 600);

        $scored = [];
        foreach ($rows as $r) {
            $h = (int) $r['user_id'];
            if (!empty($blocked[$h]) || (int) $r['is_banned'] === 1) continue;

            $viewers = max(0, (int) $r['viewer_count']);
            $ageMin  = max(0, (int) $r['age_s']) / 60;
            $score   = 0.0;

            $score += 14 * log(1 + $viewers, 2);                       // audience
            $score += 6 * log(1 + ($coinsAll[$h] ?? 0), 10)             // heat
                    + 9 * log(1 + ($coinsRecent[$h] ?? 0), 10);
            if ($ageMin < 10) $score += 18 * (1 - $ageMin / 10);         // fresh
            if ($ageMin > 180) $score -= min(15, ($ageMin - 180) / 20);  // long run

            if ($viewerId > 0 && $h !== $viewerId) {
                $f = !empty($iFollow[$h]); $fm = !empty($followsMe[$h]);
                if ($f && $fm)      $score += 40;                        // friends
                elseif ($f)         $score += 28;
                elseif ($fm)        $score += 8;

                $d = $km($vLat, $vLng, $r['latitude'], $r['longitude']);
                if ($d !== null) {                                       // nearby
                    if ($d <= 5)        $score += 16;
                    elseif ($d <= 25)   $score += 11;
                    elseif ($d <= 100)  $score += 6;
                }
                $hg = strtolower(trim((string) ($r['gender'] ?? '')));
                if ($vGender !== '' && $hg !== '' && $hg !== $vGender) $score += 6; // match
            }

            if (in_array(strtolower((string) ($r['kyc_status'] ?? '')), ['approved', 'verified', 'full', 'basic'], true)) {
                $score += 5;                                             // trust
            }
            $av = (string) ($r['avatar'] ?? '');
            if ($av !== '') $score += 3;

            $score -= min(45, 15 * ($reports[$h] ?? 0));                 // reports

            $score += (crc32($viewerId . ':' . $h . ':' . $bucket) % 400) / 100; // rotation 0–4

            $scored[] = [$score, $r];
        }
        usort($scored, fn($a, $b) => $b[0] <=> $a[0]);

        $profiles = [];
        foreach ($scored as [$score, $r]) {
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
