<?php
// auth_middleware.php
// Token auth + ban enforcement + (optional) multi-device sessions + (optional) pending-delete lock.

header('Content-Type: application/json; charset=utf-8');

// ---------------------------------------------
// Header / token helpers
// ---------------------------------------------

function getBearerToken(): ?string
{
    $headers = function_exists('getallheaders') ? getallheaders() : [];
    if (!$headers)
        return null;
    if (isset($headers['Authorization']))
        return (string) $headers['Authorization'];
    if (isset($headers['authorization']))
        return (string) $headers['authorization'];
    return null;
}

function normalize_token(?string $authHeader): ?string
{
    if ($authHeader === null)
        return null;
    $token = trim($authHeader);
    if (stripos($token, 'Bearer ') === 0)
        $token = trim(substr($token, 7));
    return $token === '' ? null : $token;
}

// ---------------------------------------------
// DB schema helpers
// ---------------------------------------------

function table_exists(PDO $pdo, string $table): bool
{
    static $cache = [];
    if (isset($cache[$table])) return $cache[$table];
    try {
        $st = $pdo->prepare('SHOW TABLES LIKE ?');
        $st->execute([$table]);
        $cache[$table] = (bool) $st->fetchColumn();
    } catch (Throwable $e) {
        $cache[$table] = false;
    }
    return $cache[$table];
}

function user_table_columns(PDO $pdo): array
{
    static $cached = null;
    if (is_array($cached))
        return $cached;

    $cols = [];
    try {
        $st = $pdo->query('SHOW COLUMNS FROM users');
        while ($r = $st->fetch(PDO::FETCH_ASSOC))
            $cols[] = $r['Field'];
    } catch (Throwable $e) {
    }
    $cached = $cols;
    return $cols;
}

function has_col(PDO $pdo, string $col): bool
{
    $cols = user_table_columns($pdo);
    return in_array($col, $cols, true);
}

// ---------------------------------------------
// Block helper (A blocked B OR B blocked A)
// ---------------------------------------------

function is_blocked_between(PDO $pdo, int $a, int $b): bool
{
    if ($a <= 0 || $b <= 0)
        return false;
    if ($a === $b)
        return false;
    if (!table_exists($pdo, 'user_blocks'))
        return false;
    try {
        $st = $pdo->prepare('SELECT 1 FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1');
        $st->execute([$a, $b, $b, $a]);
        return (bool) $st->fetchColumn();
    } catch (Throwable $e) {
        return false;
    }
}

// ---------------------------------------------
// Main auth middleware
// ---------------------------------------------

/**
 * Resolve the caller only if they supplied credentials.
 *
 * requireUser() answers 401 and exits, so wrapping it in try/catch never means
 * "anonymous is acceptable" -- endpoints guests are allowed to read need this
 * instead. A token that is present but invalid is still rejected.
 */
function optionalUser(PDO $pdo): ?array
{
    if (!getBearerToken()) {
        return null;
    }
    return requireUser($pdo);
}

function requireUser(PDO $pdo): array
{
    $auth = getBearerToken();
    if (!$auth) {
        http_response_code(401);
        echo json_encode(['status' => 'error', 'message' => 'Missing Authorization header']);
        exit;
    }

    $token = normalize_token($auth);
    if (!$token) {
        http_response_code(401);
        echo json_encode(['status' => 'error', 'message' => 'Empty token']);
        exit;
    }

    // Build SELECT safely (avoid unknown column crash)
    $select = ['u.id', 'u.name', 'u.email', 'u.profile_pic'];

    // Ban fields
    $banEnabled = has_col($pdo, 'is_banned');
    if ($banEnabled) {
        $select[] = 'u.is_banned';
        $select[] = has_col($pdo, 'ban_reason') ? 'u.ban_reason' : "'' AS ban_reason";
        $select[] = has_col($pdo, 'banned_at') ? 'u.banned_at' : 'NULL AS banned_at';
    } else {
        $select[] = '0 AS is_banned';
        $select[] = "'' AS ban_reason";
        $select[] = 'NULL AS banned_at';
    }

    // Device ban fields
    $deviceBanEnabled = has_col($pdo, 'device_ban');
    if ($deviceBanEnabled) {
        $select[] = 'u.device_ban';
        $select[] = has_col($pdo, 'device_ban_reason') ? 'u.device_ban_reason' : "'' AS device_ban_reason";
        $select[] = has_col($pdo, 'device_banned_at') ? 'u.device_banned_at' : 'NULL AS device_banned_at';
    } else {
        $select[] = '0 AS device_ban';
        $select[] = "'' AS device_ban_reason";
        $select[] = 'NULL AS device_banned_at';
    }

    // Deactivation fields (temporary deactivate)
    $deactEnabled = has_col($pdo, 'deactivated_until') && has_col($pdo, 'deactivated_type');
    if ($deactEnabled) {
        $select[] = 'u.deactivated_until';
        $select[] = 'u.deactivated_type';
    } else {
        $select[] = 'NULL AS deactivated_until';
        $select[] = 'NULL AS deactivated_type';
    }

    // Pending-delete fields (30 days recover)
    $delEnabled = has_col($pdo, 'delete_requested_at') && has_col($pdo, 'delete_scheduled_at');
    if ($delEnabled) {
        $select[] = 'u.delete_requested_at';
        $select[] = 'u.delete_scheduled_at';
    } else {
        $select[] = 'NULL AS delete_requested_at';
        $select[] = 'NULL AS delete_scheduled_at';
    }

    $user = null;

    // Prefer multi-session token table if present
    if (table_exists($pdo, 'user_auth_tokens')) {
        $sql = 'SELECT ' . implode(', ', $select) . ' FROM user_auth_tokens t JOIN users u ON u.id = t.user_id WHERE t.token = :t AND t.revoked_at IS NULL LIMIT 1';
        $stmt = $pdo->prepare($sql);
        $stmt->execute([':t' => $token]);
        $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;

        // update last_used_at (best effort)
        if ($user) {
            try {
                $pdo->prepare('UPDATE user_auth_tokens SET last_used_at = NOW() WHERE token = :t')->execute([':t' => $token]);
            } catch (Throwable $e) {
            }
        }
    }

    // Legacy fallback (users.api_token)
    if (!$user) {
        $sql = 'SELECT ' . implode(', ', $select) . ' FROM users u WHERE u.api_token = :t'
            . (table_exists($pdo, 'user_auth_tokens')
                ? ' AND NOT EXISTS (SELECT 1 FROM user_auth_tokens rt WHERE rt.token = u.api_token AND rt.revoked_at IS NOT NULL)'
                : '')
            . ' LIMIT 1';
        $stmt = $pdo->prepare($sql);
        $stmt->execute([':t' => $token]);
        $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }

    if (!$user) {
        http_response_code(401);
        echo json_encode(['status' => 'account_deleted', 'message' => 'Account not found. Please log in again.']);
        exit;
    }

    // Account ban enforcement
    if ($banEnabled && intval($user['is_banned'] ?? 0) === 1) {
        http_response_code(403);
        echo json_encode([
            'status' => 'banned',
            'message' => 'Your account has been suspended.',
            'ban_reason' => $user['ban_reason'] ?? '',
            'banned_at' => $user['banned_at'] ?? ''
        ]);
        exit;
    }

    // Phone-level ban: blocks every account used on a banned device, and
    // remembers which devices each account uses (so admins can ban them).
    // An account with the device-ban flag bans the phone it is used on.
    try {
        require_once __DIR__ . '/abuse_guard.php';
        guard_tables($pdo);
        $devHash = guard_device_hash();
        if ($devHash !== '' && $deviceBanEnabled && intval($user['device_ban'] ?? 0) === 1) {
            $pdo->prepare("INSERT IGNORE INTO device_bans (device_hash, user_id, reason) VALUES (?, ?, ?)")
                ->execute([$devHash, (int) $user['id'], (string) ($user['device_ban_reason'] ?? '') ?: 'Device banned by admin']);
        }
        guard_block_banned_device($pdo);
        guard_record_device($pdo, (int) ($user['id'] ?? 0));
    } catch (Throwable $e) {
        // Never lock everyone out because of this check.
    }

    // Device ban enforcement
    if ($deviceBanEnabled && intval($user['device_ban'] ?? 0) === 1) {
        http_response_code(403);
        echo json_encode([
            'status' => 'device_banned',
            'message' => 'This device has been banned.',
            'ban_reason' => $user['device_ban_reason'] ?? '',
            'banned_at' => $user['device_banned_at'] ?? ''
        ]);
        exit;
    }

    // Pending delete enforcement (recoverable within 30 days)
    try {
        $dr = $user['delete_requested_at'] ?? null;
        $ds = $user['delete_scheduled_at'] ?? null;
        if ($dr && $ds) {
            $now = new DateTime('now');
            $sched = new DateTime((string) $ds);
            if ($sched > $now) {
                http_response_code(403);
                echo json_encode([
                    'status' => 'pending_delete',
                    'message' => 'Account scheduled for deletion.',
                    'delete_scheduled_at' => (string) $ds
                ]);
                exit;
            }
        }
    } catch (Throwable $e) {
    }

    // Deactivation: auto-reactivate if timed period has passed
    try {
        $deactType  = $user['deactivated_type']  ?? null;
        $deactUntil = $user['deactivated_until'] ?? null;
        if ($deactType !== null && $deactType !== 'login' && $deactUntil !== null) {
            $now = new DateTime('now');
            $until = new DateTime((string)$deactUntil);
            if ($until <= $now) {
                // Period expired — silently reactivate
                $pdo->prepare('UPDATE users SET deactivated_until=NULL, deactivated_type=NULL WHERE id=?')
                    ->execute([$user['id']]);
                $user['deactivated_until'] = null;
                $user['deactivated_type']  = null;
            }
        }
    } catch (Throwable $e) {}

    return $user;
}
