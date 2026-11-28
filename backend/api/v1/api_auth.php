<?php
// auth.php (FULL FIXED VERSION)

header('Content-Type: application/json');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
  http_response_code(200);
  exit;
}

$raw = file_get_contents("php://input");
$data = json_decode($raw);
if (!$data)
  $data = (object) [];

$action = $_GET['action'] ?? $_POST['action'] ?? $data->action ?? '';

include_once 'db_connect.php';

function ensure_auth_schema(PDO $db): void
{
  try {
    $db->exec("CREATE TABLE IF NOT EXISTS user_auth_tokens (
      id BIGINT AUTO_INCREMENT PRIMARY KEY,
      user_id INT NOT NULL,
      token VARCHAR(64) NOT NULL,
      device_name VARCHAR(100) DEFAULT NULL,
      platform VARCHAR(20) DEFAULT NULL,
      app_version VARCHAR(30) DEFAULT NULL,
      user_agent VARCHAR(255) DEFAULT NULL,
      ip_address VARCHAR(45) DEFAULT NULL,
      created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
      last_used_at DATETIME DEFAULT NULL,
      revoked_at DATETIME DEFAULT NULL,
      revoke_reason VARCHAR(255) DEFAULT NULL,
      UNIQUE KEY uniq_token (token),
      KEY idx_user (user_id),
      KEY idx_user_revoked (user_id, revoked_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_general_ci");
  } catch (Throwable $e) {
  }

  $cols = [];
  try {
    $st = $db->query('SHOW COLUMNS FROM users');
    while ($r = $st->fetch(PDO::FETCH_ASSOC))
      $cols[] = $r['Field'];
  } catch (Throwable $e) {
  }

  if (!in_array('delete_requested_at', $cols, true)) {
    try {
      $db->exec('ALTER TABLE users ADD COLUMN delete_requested_at DATETIME NULL');
    } catch (Throwable $e) {
    }
  }
  if (!in_array('delete_scheduled_at', $cols, true)) {
    try {
      $db->exec('ALTER TABLE users ADD COLUMN delete_scheduled_at DATETIME NULL');
    } catch (Throwable $e) {
    }
  }
}

function users_cols(PDO $db): array
{
  $cols = [];
  try {
    $st = $db->query('SHOW COLUMNS FROM users');
    while ($r = $st->fetch(PDO::FETCH_ASSOC))
      $cols[] = $r['Field'];
  } catch (Throwable $e) {
  }
  return $cols;
}

function append_ban_select(string $sel, array $cols): string
{
  if (in_array('is_banned', $cols, true)) {
    $sel .= ', is_banned';
    $sel .= in_array('ban_reason', $cols, true) ? ', ban_reason' : ", '' AS ban_reason";
    $sel .= in_array('banned_at', $cols, true) ? ', banned_at' : ', NULL AS banned_at';
  } else {
    $sel .= ', 0 AS is_banned, "" AS ban_reason, NULL AS banned_at';
  }
  return $sel;
}

function issue_token(PDO $db, int $userId): string
{
  $token = bin2hex(random_bytes(32));

  // legacy token still updated (compat)
  try {
    $db->prepare('UPDATE users SET api_token = :token WHERE id = :id')
      ->execute([":token" => $token, ":id" => $userId]);
  } catch (Throwable $e) {
  }

  // multi-device sessions
  try {
    $device = $_SERVER['HTTP_X_DEVICE_NAME'] ?? ($_SERVER['HTTP_X_DEVICE'] ?? null);
    $platform = $_SERVER['HTTP_X_PLATFORM'] ?? null;
    $appVersion = $_SERVER['HTTP_X_APP_VERSION'] ?? null;
    $ua = $_SERVER['HTTP_USER_AGENT'] ?? null;
    $ip = $_SERVER['REMOTE_ADDR'] ?? null;

    $db->prepare('INSERT INTO user_auth_tokens (user_id, token, device_name, platform, app_version, user_agent, ip_address, created_at, last_used_at)
                  VALUES (?,?,?,?,?,?,?,?,NOW())')
      ->execute([$userId, $token, $device, $platform, $appVersion, $ua, $ip, date('Y-m-d H:i:s')]);
  } catch (Throwable $e) {
  }

  return $token;
}

try {
  $database = new Database();
  $db = $database->connect();

  ensure_auth_schema($db);

  // REGISTER
  if ($action === 'register') {
    if (!isset($data->name) || !isset($data->email) || !isset($data->password)) {
      echo json_encode(["status" => "error", "message" => "Missing required fields"]);
      exit;
    }

    $name = htmlspecialchars(strip_tags($data->name));
    $email = htmlspecialchars(strip_tags($data->email));
    $pass = password_hash($data->password, PASSWORD_BCRYPT);

    $check = $db->prepare("SELECT id FROM users WHERE email = ?");
    $check->execute([$email]);
    if ($check->rowCount() > 0) {
      echo json_encode(["status" => "error", "message" => "Email already exists"]);
      exit;
    }

    $stmt = $db->prepare("INSERT INTO users (name, email, password_hash) VALUES (:name, :email, :pass)");
    $ok = $stmt->execute([':name' => $name, ':email' => $email, ':pass' => $pass]);

    echo json_encode(
      $ok
      ? ["status" => "success", "message" => "User registered successfully"]
      : ["status" => "error", "message" => "Registration failed"]
    );
    exit;
  }

  // LOGIN
  if ($action === 'login') {
    if (!isset($data->email) || !isset($data->password)) {
      echo json_encode(["status" => "error", "message" => "Missing credentials"]);
      exit;
    }

    $email = htmlspecialchars(strip_tags($data->email));
    $password = $data->password;

    $cols = users_cols($db);
    $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);

    $sel = 'id, name, email, password_hash, profile_pic, subscription_status';
    $sel = append_ban_select($sel, $cols);
    if ($hasDel)
      $sel .= ', delete_requested_at, delete_scheduled_at';

    $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email");
    $stmt->execute([':email' => $email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if ($user && password_verify($password, $user['password_hash'])) {
      if ((int) ($user['is_banned'] ?? 0) === 1) {
        http_response_code(403);
        echo json_encode([
          'status' => 'banned',
          'message' => 'Your account has been banned.',
          'ban_reason' => $user['ban_reason'] ?? '',
          'banned_at' => $user['banned_at'] ?? ''
        ]);
        exit;
      }

      // If pending deletion, do NOT login (app can show recover)
      if ($hasDel && !empty($user['delete_requested_at']) && !empty($user['delete_scheduled_at'])) {
        try {
          $now = new DateTime('now');
          $sched = new DateTime((string) $user['delete_scheduled_at']);
          if ($sched > $now) {
            echo json_encode([
              'status' => 'pending_delete',
              'message' => 'Account scheduled for deletion. You can recover within 30 days.',
              'delete_scheduled_at' => (string) $user['delete_scheduled_at'],
              'can_restore' => true
            ]);
            exit;
          }
        } catch (Throwable $e) {
        }
      }

      $token = issue_token($db, (int) $user['id']);
      unset($user['password_hash']);

      echo json_encode([
        "status" => "success",
        "data" => ["token" => $token, "user" => $user]
      ]);
      exit;
    }

    http_response_code(401);
    echo json_encode(["status" => "error", "message" => "Invalid credentials"]);
    exit;
  }

  // GOOGLE LOGIN
  if ($action === 'google') {
    if (!isset($data->id_token) || empty($data->id_token)) {
      echo json_encode(["status" => "error", "message" => "Missing id_token"]);
      exit;
    }

    $verifyUrl = "https://oauth2.googleapis.com/tokeninfo?id_token=" . urlencode($data->id_token);
    $resp = @file_get_contents($verifyUrl);
    if ($resp === false) {
      http_response_code(401);
      echo json_encode(["status" => "error", "message" => "Failed to verify Google token"]);
      exit;
    }

    $tokenInfo = json_decode($resp, true);
    if (!isset($tokenInfo["email"])) {
      http_response_code(401);
      echo json_encode(["status" => "error", "message" => "Invalid Google token"]);
      exit;
    }

    $email = $tokenInfo["email"];
    $name = $tokenInfo["name"] ?? "Google User";
    $picture = $tokenInfo["picture"] ?? null;

    $cols = users_cols($db);
    $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);

    $sel = 'id, name, email, profile_pic, subscription_status';
    if ($hasDel)
      $sel .= ', delete_requested_at, delete_scheduled_at';

    $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email");
    $stmt->execute([":email" => $email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if (!$user) {
      $randomPass = password_hash(bin2hex(random_bytes(16)), PASSWORD_BCRYPT);
      $db->prepare("INSERT INTO users (name, email, password_hash, profile_pic) VALUES (:name,:email,:pass,:pic)")
        ->execute([":name" => $name, ":email" => $email, ":pass" => $randomPass, ":pic" => $picture]);

      $newId = (int) $db->lastInsertId();
      $stmt = $db->prepare("SELECT id, name, email, profile_pic FROM users WHERE id = :id");
      $stmt->execute([":id" => $newId]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC);
    }

    // If pending deletion, auto-restore for Google users
    if ($hasDel && !empty($user['delete_requested_at']) && !empty($user['delete_scheduled_at'])) {
      try {
        $db->prepare('UPDATE users SET delete_requested_at = NULL, delete_scheduled_at = NULL WHERE id = ?')
          ->execute([(int) $user['id']]);
      } catch (Throwable $e) {
      }
    }

    $token = issue_token($db, (int) $user['id']);

    echo json_encode([
      "status" => "success",
      "data" => ["token" => $token, "user" => $user]
    ]);
    exit;
  }

  // UPDATE FCM TOKEN
  if ($action === 'update_fcm_token' || $action === 'manual_log') {
    $logFile = __DIR__ . '/uploads/fcm_sync_debug.log';
    $headers = function_exists('getallheaders') ? getallheaders() : [];
    $allHeaders = json_encode($headers);

    $logMsg = date('[Y-m-d H:i:s] ') . "Action: $action | Headers: $allHeaders\n";
    file_put_contents($logFile, $logMsg, FILE_APPEND);

    $authHeader = $headers['Authorization'] ?? $headers['authorization'] ?? $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
    $token = trim(str_replace('Bearer', '', $authHeader));

    if (empty($token)) {
      file_put_contents($logFile, "  Error: token is empty after extraction. AuthHeader was: [$authHeader]\n", FILE_APPEND);
      http_response_code(401);
      echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
      exit;
    }

    // Check legacy api_token column first
    $stmt = $db->prepare('SELECT id FROM users WHERE api_token = ?');
    $stmt->execute([$token]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    // If not found, check user_auth_tokens table
    if (!$user) {
      $stmt = $db->prepare('SELECT user_id as id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL');
      $stmt->execute([$token]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC);
      if ($user)
        file_put_contents($logFile, "  Found user in user_auth_tokens: " . $user['id'] . "\n", FILE_APPEND);
    } else {
      file_put_contents($logFile, "  Found user in users: " . $user['id'] . "\n", FILE_APPEND);
    }

    if (!$user) {
      file_put_contents($logFile, "  Error: Invalid token\n", FILE_APPEND);
      http_response_code(401);
      echo json_encode(['status' => 'error', 'message' => 'Invalid token']);
      exit;
    }

    $fcmToken = $_POST['fcm_token'] ?? $data->fcm_token ?? '';

    $newToken = $fcmToken !== '' ? $fcmToken : null;
    // Remove this token from any other account so only one account receives notifications per device
    if ($newToken !== null) {
        $db->prepare('UPDATE users SET fcm_token = NULL WHERE fcm_token = ? AND id != ?')->execute([$newToken, $user['id']]);
    }
    $db->prepare('UPDATE users SET fcm_token = ? WHERE id = ?')->execute([$newToken, $user['id']]);
    if ($fcmToken === '') {
        $db->prepare('UPDATE users SET latitude = NULL, longitude = NULL, location_updated_at = NULL WHERE id = ?')->execute([$user['id']]);
    }
    file_put_contents($logFile, "  Success: FCM token updated for userId " . $user['id'] . "
", FILE_APPEND);
    echo json_encode(['status' => 'success', 'message' => 'FCM token updated']);

    exit;
  }

  // UPDATE ONESIGNAL PLAYER ID
  if ($action === 'update_onesignal_player_id') {
    $authHeader = '';
    if (function_exists('getallheaders')) {
      $h = getallheaders();
      $authHeader = $h['Authorization'] ?? $h['authorization'] ?? '';
    }
    if (empty($authHeader)) {
      $authHeader = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
    }
    $token = trim(str_replace('Bearer', '', $authHeader));

    if (empty($token)) {
      http_response_code(401);
      echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
      exit;
    }

    $stmt = $db->prepare('SELECT id FROM users WHERE api_token = ?');
    $stmt->execute([$token]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);
    if (!$user) {
      $stmt = $db->prepare('SELECT user_id as id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL');
      $stmt->execute([$token]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC);
    }

    if (!$user) {
      http_response_code(401);
      echo json_encode(['status' => 'error', 'message' => 'Invalid token']);
      exit;
    }

    $playerId = $_POST['player_id'] ?? $data->player_id ?? '';
    if (!empty($playerId)) {
      // Add column if it doesn't exist yet (safe migration)
      try {
        $db->exec("ALTER TABLE users ADD COLUMN onesignal_player_id VARCHAR(255) NULL DEFAULT NULL");
      } catch (PDOException $_) { /* column already exists */
      }
      $db->prepare('UPDATE users SET onesignal_player_id = ? WHERE id = ?')->execute([$playerId, $user['id']]);
      echo json_encode(['status' => 'success', 'message' => 'OneSignal player ID updated']);
    } else {
      echo json_encode(['status' => 'error', 'message' => 'No player_id provided']);
    }
    exit;
  }

  // RESTORE (cancel deletion + issue token)
  if ($action === 'restore') {
    if (!isset($data->email) || !isset($data->password)) {
      echo json_encode(["status" => "error", "message" => "Missing credentials"]);
      exit;
    }

    $email = htmlspecialchars(strip_tags($data->email));
    $password = $data->password;

    $cols = users_cols($db);
    $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);

    $sel = 'id, name, email, password_hash, profile_pic, subscription_status';
    if ($hasDel)
      $sel .= ', delete_requested_at, delete_scheduled_at';

    $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email");
    $stmt->execute([':email' => $email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if (!$user || !password_verify($password, $user['password_hash'])) {
      http_response_code(401);
      echo json_encode(["status" => "error", "message" => "Invalid credentials"]);
      exit;
    }

    if ($hasDel) {
      $db->prepare('UPDATE users SET delete_requested_at = NULL, delete_scheduled_at = NULL WHERE id = ?')
        ->execute([(int) $user['id']]);
    }

    $token = issue_token($db, (int) $user['id']);
    unset($user['password_hash']);

    echo json_encode(['status' => 'success', 'data' => ['token' => $token, 'user' => $user]]);
    exit;
  }


// ── Session helpers ───────────────────────────────────────────────────────
// The bearer token of this request (Apache can hide the header from
// getallheaders(), so the $_SERVER copies are checked too).
function goreto_request_token(): string
{
    $h = function_exists('getallheaders') ? getallheaders() : [];
    $a = $h['Authorization'] ?? $h['authorization'] ?? $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
    $a = trim((string) $a);
    if (stripos($a, 'Bearer ') === 0) $a = trim(substr($a, 7));
    return $a;
}

// Who is calling, and make sure this login is a row in user_auth_tokens.
// Logins that only exist in users.api_token (older code paths) are adopted
// as a session so the current device always shows up in the list. Device
// name / platform / version come from the app's X-Device-* headers.
// Returns [userId, token] or [0, ''] when the token is not valid.
function goreto_session_user(PDO $db): array
{
    $tok = goreto_request_token();
    if ($tok === '' || strlen($tok) > 64) return [0, ''];
    $device = substr((string) ($_SERVER['HTTP_X_DEVICE_NAME'] ?? ''), 0, 100) ?: null;
    $platform = substr((string) ($_SERVER['HTTP_X_PLATFORM'] ?? ''), 0, 20) ?: null;
    $ver = substr((string) ($_SERVER['HTTP_X_APP_VERSION'] ?? ''), 0, 30) ?: null;

    $st = $db->prepare('SELECT user_id, revoked_at FROM user_auth_tokens WHERE token = ? LIMIT 1');
    $st->execute([$tok]);
    $row = $st->fetch(PDO::FETCH_ASSOC);
    if ($row) {
        if ($row['revoked_at'] !== null) return [0, ''];
        $db->prepare('UPDATE user_auth_tokens SET last_used_at = NOW(),
                        device_name = COALESCE(?, device_name),
                        platform = COALESCE(?, platform),
                        app_version = COALESCE(?, app_version),
                        ip_address = ?
                      WHERE token = ?')
           ->execute([$device, $platform, $ver, $_SERVER['REMOTE_ADDR'] ?? null, $tok]);
        return [(int) $row['user_id'], $tok];
    }

    $st = $db->prepare('SELECT id FROM users WHERE api_token = ? LIMIT 1');
    $st->execute([$tok]);
    $uid = (int) ($st->fetchColumn() ?: 0);
    if (!$uid) return [0, ''];
    try {
        $db->prepare('INSERT INTO user_auth_tokens (user_id, token, device_name, platform, app_version, user_agent, ip_address, created_at, last_used_at)
                      VALUES (?,?,?,?,?,?,?,NOW(),NOW())')
           ->execute([$uid, $tok, $device, $platform, $ver,
                      substr((string) ($_SERVER['HTTP_USER_AGENT'] ?? ''), 0, 255) ?: null,
                      $_SERVER['REMOTE_ADDR'] ?? null]);
    } catch (Throwable $e) {
    }
    return [$uid, $tok];
}

function goreto_session_label(array $r): string
{
    $device = trim((string) ($r['device_name'] ?? ''));
    $platform = trim((string) ($r['platform'] ?? ''));
    if ($device === '') {
        $ua = (string) ($r['user_agent'] ?? '');
        if (stripos($ua, 'dart') !== false || $ua === '') $device = 'Goreto app';
        elseif (stripos($ua, 'iphone') !== false) $device = 'iPhone';
        elseif (stripos($ua, 'android') !== false) $device = 'Android phone';
        else $device = 'Web browser';
    }
    if ($platform !== '' && stripos($device, $platform) === false) $device .= ' · ' . $platform;
    return $device;
}

// ── ACTIVE SESSIONS ───────────────────────────────────────────────────────
if ($action === 'sessions') {
    [$me, $currentToken] = goreto_session_user($db);
    if (!$me) { http_response_code(401); echo json_encode(['status' => false, 'message' => 'Unauthorized']); exit; }

    $st = $db->prepare("
        SELECT id, device_name, platform, app_version, user_agent, ip_address,
               created_at, last_used_at, token
        FROM user_auth_tokens
        WHERE user_id = ? AND revoked_at IS NULL
        ORDER BY (token = ?) DESC, COALESCE(last_used_at, created_at) DESC
        LIMIT 20
    ");
    $st->execute([$me, $currentToken]);
    $rows = $st->fetchAll(PDO::FETCH_ASSOC);

    $sessions = array_map(function($r) use ($currentToken) {
        $ts = $r['last_used_at'] ?? $r['created_at'] ?? '';
        return [
            'id'          => $r['id'],
            'device'      => goreto_session_label($r),
            'app_version' => $r['app_version'] ?? '',
            'ip'          => $r['ip_address'] ?? '',
            // UTC with a Z so the app shows the right local time.
            'last_active' => $ts ? str_replace(' ', 'T', $ts) . 'Z' : '',
            'created_at'  => $r['created_at'] ? str_replace(' ', 'T', $r['created_at']) . 'Z' : '',
            'is_current'  => hash_equals((string) $r['token'], $currentToken),
        ];
    }, $rows);

    http_response_code(200); echo json_encode(['status' => true, 'sessions' => $sessions]); exit;
}

// ── TERMINATE SESSION ──────────────────────────────────────────────────────
if ($action === 'terminate_session') {
    [$me, $currentToken] = goreto_session_user($db);
    if (!$me) { http_response_code(401); echo json_encode(['status' => false, 'message' => 'Unauthorized']); exit; }

    $body = json_decode(file_get_contents('php://input'), true) ?? $_POST;
    $sessionId = (int)($body['session_id'] ?? 0);
    if ($sessionId <= 0) { http_response_code(400); echo json_encode(['status' => false, 'message' => 'session_id required']); exit; }

    $st = $db->prepare("UPDATE user_auth_tokens SET revoked_at = NOW(), revoke_reason = 'terminated' WHERE id = ? AND user_id = ? AND token != ? AND revoked_at IS NULL");
    $st->execute([$sessionId, $me, $currentToken]);
    if ($st->rowCount() > 0) {
        http_response_code(200); echo json_encode(['status' => true, 'message' => 'Session terminated']); exit;
    } else {
        http_response_code(404); echo json_encode(['status' => false, 'message' => 'Session not found']); exit;
    }
}

// ── LOGOUT (this device) ───────────────────────────────────────────────────
// Ends only the session making the request, so it leaves Active Sessions.
if ($action === 'logout') {
    $tok = goreto_request_token();
    if ($tok !== '') {
        $db->prepare("UPDATE user_auth_tokens SET revoked_at = NOW(), revoke_reason = 'logout' WHERE token = ? AND revoked_at IS NULL")
           ->execute([$tok]);
        $db->prepare('UPDATE users SET api_token = NULL WHERE api_token = ?')->execute([$tok]);
    }
    http_response_code(200); echo json_encode(['status' => true]); exit;
}

// ── LOGOUT ALL OTHER SESSIONS ──────────────────────────────────────────────
if ($action === 'logout_all') {
    [$me, $currentToken] = goreto_session_user($db);
    if (!$me) { http_response_code(401); echo json_encode(['status' => false, 'message' => 'Unauthorized']); exit; }

    $st = $db->prepare("UPDATE user_auth_tokens SET revoked_at = NOW(), revoke_reason = 'logout_all' WHERE user_id = ? AND token != ? AND revoked_at IS NULL");
    $st->execute([$me, $currentToken]);
    $revoked = $st->rowCount();
    // Clear stale location so this account no longer appears in nearby results
    $db->prepare('UPDATE users SET latitude = NULL, longitude = NULL, location_updated_at = NULL WHERE id = ?')->execute([$me]);
    http_response_code(200); echo json_encode(['status' => true, 'revoked' => $revoked]); exit;
}

  http_response_code(400);
  echo json_encode(["status" => "error", "message" => "Invalid action"]);
  exit;

} catch (Exception $e) {
  http_response_code(500);
  echo json_encode(["status" => "error", "message" => "Server error", "details" => $e->getMessage()]);
  exit;
}