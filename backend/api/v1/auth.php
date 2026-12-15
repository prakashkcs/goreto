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
require_once __DIR__ . '/otp_limits.php';
require_once __DIR__ . '/abuse_guard.php';

// ── Sign in with Apple: verify the native identity token (RS256 JWT) ──────────
// Apple has no "tokeninfo" REST endpoint like Google, so this verifies the
// signature ourselves against Apple's published JWKS.
function apple_b64url_decode(string $s): string
{
  $s = strtr($s, '-_', '+/');
  $pad = strlen($s) % 4;
  if ($pad) $s .= str_repeat('=', 4 - $pad);
  return base64_decode($s);
}

function apple_fetch_jwks(): array
{
  static $cache = null;
  if ($cache !== null) return $cache;
  $ch = curl_init('https://appleid.apple.com/auth/keys');
  curl_setopt_array($ch, [
    CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 10, CURLOPT_SSL_VERIFYPEER => true,
  ]);
  $resp = curl_exec($ch);
  curl_close($ch);
  $json = $resp !== false ? json_decode($resp, true) : null;
  $cache = $json['keys'] ?? [];
  return $cache;
}

function apple_asn1_length(int $len): string
{
  if ($len < 128) return chr($len);
  $bytes = '';
  while ($len > 0) { $bytes = chr($len & 0xFF) . $bytes; $len >>= 8; }
  return chr(0x80 | strlen($bytes)) . $bytes;
}

function apple_asn1_integer(string $bin): string
{
  if ($bin === '' || ord($bin[0]) > 0x7F) $bin = "\x00" . $bin;
  return "\x02" . apple_asn1_length(strlen($bin)) . $bin;
}

function apple_asn1_sequence(string $bin): string
{
  return "\x30" . apple_asn1_length(strlen($bin)) . $bin;
}

function apple_asn1_bitstring(string $bin): string
{
  $bin = "\x00" . $bin; // 0 unused bits
  return "\x03" . apple_asn1_length(strlen($bin)) . $bin;
}

// Builds a PEM public key from a JWK's RSA (n, e) components -- PHP has no
// built-in "JWK to key" helper, so this hand-encodes the minimal ASN.1
// SubjectPublicKeyInfo structure openssl needs.
function apple_jwk_to_pem(array $jwk): ?string
{
  if (!isset($jwk['n'], $jwk['e'])) return null;
  $modulus = apple_asn1_integer(apple_b64url_decode($jwk['n']));
  $exponent = apple_asn1_integer(apple_b64url_decode($jwk['e']));
  $rsaPublicKey = apple_asn1_sequence($modulus . $exponent);
  // SEQUENCE { OID 1.2.840.113549.1.1.1 (rsaEncryption), NULL }
  $algIdentifier = "\x30\x0D\x06\x09\x2A\x86\x48\x86\xF7\x0D\x01\x01\x01\x05\x00";
  $publicKeyInfo = apple_asn1_sequence($algIdentifier . apple_asn1_bitstring($rsaPublicKey));
  return "-----BEGIN PUBLIC KEY-----\n" . chunk_split(base64_encode($publicKeyInfo), 64, "\n") . "-----END PUBLIC KEY-----\n";
}

// Verifies signature + standard claims (iss/aud/exp) and returns the decoded
// payload, or null if the token is missing, malformed, or fails verification.
function verify_apple_identity_token(string $jwt, string $expectedAud): ?array
{
  $parts = explode('.', $jwt);
  if (count($parts) !== 3) return null;
  [$h64, $p64, $s64] = $parts;

  $header = json_decode(apple_b64url_decode($h64), true);
  $payload = json_decode(apple_b64url_decode($p64), true);
  $signature = apple_b64url_decode($s64);
  if (!is_array($header) || !is_array($payload) || ($header['alg'] ?? '') !== 'RS256') return null;

  $jwk = null;
  foreach (apple_fetch_jwks() as $k) {
    if (($k['kid'] ?? null) === ($header['kid'] ?? null)) { $jwk = $k; break; }
  }
  if (!$jwk) return null;

  $pem = apple_jwk_to_pem($jwk);
  $pubKey = $pem ? openssl_pkey_get_public($pem) : false;
  if (!$pubKey) return null;

  $ok = openssl_verify($h64 . '.' . $p64, $signature, $pubKey, OPENSSL_ALGO_SHA256);
  if ($ok !== 1) return null;

  if (($payload['iss'] ?? '') !== 'https://appleid.apple.com') return null;
  if (($payload['aud'] ?? null) !== $expectedAud) return null;
  if (((int) ($payload['exp'] ?? 0)) < time()) return null;

  return $payload;
}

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

  if (!in_array('username', $cols, true)) {
    try {
      $db->exec('ALTER TABLE users ADD COLUMN username VARCHAR(100) NULL UNIQUE');
    } catch (Throwable $e) {
    }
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

// Sign-in 2FA: email a code unless the send limit is hit. When limited, the
// last code stays valid (not invalidated) and the message says how long to
// wait, so the person can still sign in with the code they already have.
function goreto_login_2fa(PDO $db, array $user, string $via): string
{
  $email = (string) $user['email'];
  $limit = otp_send_blocked($db, $email);
  if ($limit !== null) {
    return 'Use the code we already emailed you. ' . $limit['message'];
  }
  try {
    $db->exec("CREATE TABLE IF NOT EXISTS twofa_otps (id INT AUTO_INCREMENT PRIMARY KEY, user_id INT NOT NULL, email VARCHAR(255) NOT NULL, code VARCHAR(10) NOT NULL, expires_at DATETIME NOT NULL, used_at DATETIME DEFAULT NULL, created_at DATETIME DEFAULT CURRENT_TIMESTAMP, INDEX idx_user (user_id), INDEX idx_email (email)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $db->prepare('UPDATE twofa_otps SET used_at = NOW() WHERE user_id = ? AND used_at IS NULL')->execute([(int) $user['id']]);
    $otpCode = str_pad((string) random_int(0, 999999), 6, '0', STR_PAD_LEFT);
    $db->prepare('INSERT INTO twofa_otps (user_id, email, code, expires_at) VALUES (?,?,?, DATE_ADD(UTC_TIMESTAMP(), INTERVAL 10 MINUTE))')->execute([(int) $user['id'], $email, $otpCode]);
    require_once __DIR__ . '/email_helper.php';
    (new EmailHelper())->sendOtp($email, $otpCode, (string) ($user['name'] ?? ''), 'sign in');
    otp_send_record($db, 'login_2fa', $email);
  } catch (Throwable $e) {
    error_log('2FA(' . $via . ') send error: ' . $e->getMessage());
  }
  return 'Enter the 6-digit code we emailed you.';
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

    guard_record_device($db, $userId);
    // Signing in to a device-banned account bans the phone too.
    try {
      $dbSt = $db->prepare("SELECT device_ban, device_ban_reason FROM users WHERE id=?");
      $dbSt->execute([$userId]);
      $dbRow = $dbSt->fetch(PDO::FETCH_ASSOC);
      if ($dbRow && (int) $dbRow['device_ban'] === 1 && guard_device_hash() !== '') {
        $db->prepare("INSERT IGNORE INTO device_bans (device_hash, user_id, reason) VALUES (?, ?, ?)")
          ->execute([guard_device_hash(), $userId, (string) ($dbRow['device_ban_reason'] ?: 'Device banned by admin')]);
      }
    } catch (Throwable $e) {}
    guard_block_banned_device($db);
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
  guard_tables($db);

  // A banned phone can't sign up or sign in with any account.
  if (in_array($action, ['register', 'login', 'verify_2fa', 'google', 'apple', 'restore'], true)) {
    guard_block_banned_device($db);
  }

  // VALIDATE — lightweight token check called on every cold start
  // GET /auth.php?action=validate  with  Authorization: Bearer <token>
  if ($action === 'validate') {
    $authHeader = $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    $token = '';
    if (preg_match('/Bearer\s+(.+)/i', $authHeader, $m)) {
      $token = trim($m[1]);
    }
    if ($token === '') {
      http_response_code(401);
      echo json_encode(['status' => 'error', 'message' => 'No token']);
      exit;
    }

    // Check user_auth_tokens table first (multi-device sessions)
    try {
      $st = $db->prepare(
        'SELECT t.user_id, u.is_banned
           FROM user_auth_tokens t
           JOIN users u ON u.id = t.user_id
          WHERE t.token = ? AND t.revoked_at IS NULL
          LIMIT 1'
      );
      $st->execute([$token]);
      $row = $st->fetch(PDO::FETCH_ASSOC);
    } catch (Throwable $e) {
      $row = false;
    }

    // Fallback: legacy api_token column
    if (!$row) {
      try {
        $st = $db->prepare('SELECT id AS user_id, is_banned FROM users WHERE api_token = ? LIMIT 1');
        $st->execute([$token]);
        $row = $st->fetch(PDO::FETCH_ASSOC);
      } catch (Throwable $e) {
        $row = false;
      }
    }

    if (!$row) {
      http_response_code(401);
      echo json_encode(['status' => 'error', 'message' => 'Invalid token']);
      exit;
    }

    // Device ban: record this phone for the account, ban it if the account is
    // device-flagged, and refuse any phone that is already banned.
    try {
      $vUid = (int) $row['user_id'];
      guard_record_device($db, $vUid);
      $vSt = $db->prepare("SELECT device_ban, device_ban_reason FROM users WHERE id=?");
      $vSt->execute([$vUid]);
      $vRow = $vSt->fetch(PDO::FETCH_ASSOC);
      if ($vRow && (int) $vRow['device_ban'] === 1 && guard_device_hash() !== '') {
        $db->prepare("INSERT IGNORE INTO device_bans (device_hash, user_id, reason) VALUES (?, ?, ?)")
          ->execute([guard_device_hash(), $vUid, (string) ($vRow['device_ban_reason'] ?: 'Device banned by admin')]);
      }
    } catch (Throwable $e) {}
    guard_block_banned_device($db);

    if (!empty($row['is_banned'])) {
      http_response_code(403);
      echo json_encode(['status' => 'error', 'message' => 'Account banned']);
      exit;
    }

    // Touch last_used_at (fire-and-forget, ignore errors)
    try {
      $db->prepare('UPDATE user_auth_tokens SET last_used_at = NOW() WHERE token = ?')
        ->execute([$token]);
    } catch (Throwable $e) {
    }

    echo json_encode(['status' => 'success', 'user_id' => (int) $row['user_id']]);
    exit;
  }

  // REGISTER
  if ($action === 'register') {
    if (!isset($data->name) || !isset($data->email) || !isset($data->password)) {
      echo json_encode(["status" => "error", "message" => "Missing required fields"]);
      exit;
    }

    $name = htmlspecialchars(strip_tags(trim((string) $data->name)));
    $email = htmlspecialchars(strip_tags(strtolower(trim((string) $data->email))));
    $rawPass = (string) $data->password;

    if (!filter_var($email, FILTER_VALIDATE_EMAIL) || strlen($email) > 190) {
      echo json_encode(["status" => "error", "message" => "Please enter a valid email address"]);
      exit;
    }
    if (mb_strlen($name) < 1 || mb_strlen($name) > 60) {
      echo json_encode(["status" => "error", "message" => "Please enter your name (up to 60 characters)"]);
      exit;
    }
    if (strlen($rawPass) < 6 || strlen($rawPass) > 128) {
      echo json_encode(["status" => "error", "message" => "Password must be 6 to 128 characters"]);
      exit;
    }

    // Sign-up limits: per network (generous, carriers share IPs) and per phone.
    $suIp = guard_ip();
    $suDev = guard_device_hash();
    if (guard_count($db, 'signup_ip', $suIp, 3600) >= 10 || guard_count($db, 'signup_ip', $suIp, 86400) >= 40) {
      guard_too_many('Too many new accounts from this network. Please try again later.', 3600);
    }
    if ($suDev !== '' && guard_count($db, 'signup_dev', $suDev, 86400) >= 3) {
      guard_too_many('Too many accounts were created on this phone today. Please try again tomorrow.', 86400);
    }

    $check = $db->prepare("SELECT id FROM users WHERE email = ?");
    $check->execute([$email]);
    if ($check->rowCount() > 0) {
      echo json_encode(["status" => "error", "message" => "Email already exists"]);
      exit;
    }

    // Every email sign-up needs the security check (bots go for this one).
    guard_require_captcha($db, $data, 'Please complete the security check to create your account.');

    $pass = password_hash($rawPass, PASSWORD_BCRYPT);

    // Generate unique username (5-15 chars)
    $baseUname = preg_replace('/[^a-zA-Z0-9]/', '', strtolower($name));
    if (strlen($baseUname) < 5)
      $baseUname = str_pad($baseUname, 5, 'u');
    if (strlen($baseUname) > 10)
      $baseUname = substr($baseUname, 0, 10);

    $username = '';
    for ($i = 0; $i < 20; $i++) {
      $temp = $baseUname . rand(100, 9999);
      if (strlen($temp) > 15)
        $temp = substr($temp, 0, 15);
      $chk = $db->prepare("SELECT id FROM users WHERE username = ?");
      $chk->execute([$temp]);
      if ($chk->rowCount() === 0) {
        $username = $temp;
        break;
      }
    }
    if (!$username)
      $username = substr($baseUname, 0, 5) . time();

    $stmt = $db->prepare("INSERT INTO users (name, email, username, password_hash) VALUES (:name, :email, :uname, :pass)");
    $ok = $stmt->execute([':name' => $name, ':email' => $email, ':uname' => $username, ':pass' => $pass]);

    if ($ok) {
      $newId = (int) $db->lastInsertId();
      guard_hit($db, 'signup_ip', $suIp);
      guard_hit($db, 'signup_dev', $suDev);

      // Fetch the newly created user without the password hash
      $cols = users_cols($db);
      $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);
      $sel = 'id, name, email, username, profile_pic, subscription_status';
      $sel = append_ban_select($sel, $cols);
      if ($hasDel)
        $sel .= ', delete_requested_at, delete_scheduled_at';

      $userStmt = $db->prepare("SELECT $sel FROM users WHERE id = :id");
      $userStmt->execute([':id' => $newId]);
      $user = $userStmt->fetch(PDO::FETCH_ASSOC);

      $token = issue_token($db, $newId);

      echo json_encode([
        "status" => "success",
        "message" => "User registered successfully",
        "data" => ["token" => $token, "user" => $user]
      ]);
    } else {
      echo json_encode(["status" => "error", "message" => "Registration failed"]);
    }
    exit;
  }

  // LOGIN
  if ($action === 'verify_2fa') {
    $email = isset($data->email) ? htmlspecialchars(strip_tags($data->email)) : '';
    $code = isset($data->code) ? trim((string) $data->code) : '';
    if ($email === '' || $code === '') { echo json_encode(['status' => 'error', 'message' => 'Email and code are required']); exit; }
    $cols = users_cols($db);
    $sel = 'id, name, email, username, profile_pic, subscription_status';
    $sel = append_ban_select($sel, $cols);
    $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email");
    $stmt->execute([':email' => $email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);
    $tooMany = otp_verify_blocked($db, $email);
    if ($tooMany !== null) { http_response_code(429); echo json_encode(['status' => 'error', 'message' => $tooMany['message'], 'retry_after' => $tooMany['retry_after']]); exit; }
    if (!$user) { otp_verify_failed($db, $email); echo json_encode(['status' => 'error', 'message' => 'Invalid code']); exit; }
    if ((int) ($user['is_banned'] ?? 0) === 1) { http_response_code(403); echo json_encode(['status' => 'banned', 'message' => 'Your account has been banned.']); exit; }
    $st = $db->prepare('SELECT id FROM twofa_otps WHERE user_id = ? AND code = ? AND used_at IS NULL AND expires_at > UTC_TIMESTAMP() ORDER BY created_at DESC LIMIT 1');
    $st->execute([(int) $user['id'], $code]);
    $otp = $st->fetch(PDO::FETCH_ASSOC);
    if (!$otp) { otp_verify_failed($db, $email); echo json_encode(['status' => 'error', 'message' => 'Invalid or expired code']); exit; }
    otp_verify_ok($db, $email);
    $db->prepare('UPDATE twofa_otps SET used_at = NOW() WHERE id = ?')->execute([(int) $otp['id']]);
    $token = issue_token($db, (int) $user['id']);
    echo json_encode(['status' => 'success', 'data' => ['token' => $token, 'user' => $user]]);
    exit;
  }

  if ($action === 'login') {
    if (!isset($data->email) || !isset($data->password)) {
      echo json_encode(["status" => "error", "message" => "Missing credentials"]);
      exit;
    }

    $email = htmlspecialchars(strip_tags(trim((string) $data->email)));
    $password = (string) $data->password;

    // Brute-force protection. Wrong passwords are counted per email and per
    // network: a few mistakes bring up a captcha, many lock the email for a
    // while. Every check costs a bcrypt hash, so this also protects the CPU.
    $lgIp = guard_ip();
    $emailFails = guard_count($db, 'login_fail_email', $email, 900);
    $ipFails = guard_count($db, 'login_fail_ip', $lgIp, 900);
    if ($emailFails >= 10) {
      guard_too_many('Too many wrong passwords for this account. Try again in 15 minutes or reset your password.', 900);
    }
    if ($ipFails >= 100) {
      guard_too_many('Too many failed sign-ins from this network. Please wait 15 minutes.', 900);
    }
    if ($emailFails >= 3 || $ipFails >= 20) {
      guard_require_captcha($db, $data, 'Too many wrong passwords. Please complete the security check.');
    }

    $cols = users_cols($db);
    $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);

    $sel = 'id, name, email, username, password_hash, profile_pic, subscription_status';
    $sel = append_ban_select($sel, $cols);
    if ($hasDel)
      $sel .= ', delete_requested_at, delete_scheduled_at';
    if (in_array('deactivated_type', $cols, true))
      $sel .= ', deactivated_type, deactivated_until';
    if (in_array('twofa_enabled', $cols, true))
      $sel .= ', twofa_enabled';

    $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email");
    $stmt->execute([':email' => $email]);
    $user = $stmt->fetch(PDO::FETCH_ASSOC);

    if ($user && password_verify($password, $user['password_hash'])) {
      guard_clear($db, 'login_fail_email', $email);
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

      try {
        if (!empty($user['deactivated_type'])) {
          $db->prepare('UPDATE users SET deactivated_until=NULL, deactivated_type=NULL WHERE id=?')->execute([(int) $user['id']]);
        }
      } catch (Throwable $e) {}

      if (in_array('twofa_enabled', $cols, true) && (int) ($user['twofa_enabled'] ?? 0) === 1) {
        $twofaMsg = goreto_login_2fa($db, $user, 'password');
        echo json_encode(['status' => '2fa_required', 'message' => $twofaMsg, 'email' => $user['email']]);
        exit;
      }

      $token = issue_token($db, (int) $user['id']);
      unset($user['password_hash']);

      echo json_encode([
        "status" => "success",
        "data" => ["token" => $token, "user" => $user]
      ]);
      exit;
    }

    guard_hit($db, 'login_fail_email', $email);
    guard_hit($db, 'login_fail_ip', $lgIp);
    http_response_code(401);
    $left = 10 - ($emailFails + 1);
    echo json_encode(["status" => "error", "message" => $left <= 3 && $left > 0
      ? "Invalid credentials. $left attempt" . ($left === 1 ? '' : 's') . " left before this account is locked for 15 minutes."
      : "Invalid credentials"]);
    exit;
  }

  // GOOGLE LOGIN
  if ($action === 'google') {
    if (!isset($data->id_token) || empty($data->id_token)) {
      echo json_encode(["status" => "error", "message" => "Missing id_token"]);
      exit;
    }

    $verifyUrl = "https://oauth2.googleapis.com/tokeninfo?id_token=" . urlencode($data->id_token);
    $ch = curl_init($verifyUrl);
    curl_setopt($ch, CURLOPT_RETURNTRANSFER, true);
    curl_setopt($ch, CURLOPT_TIMEOUT, 10);
    curl_setopt($ch, CURLOPT_SSL_VERIFYPEER, true);
    $resp = curl_exec($ch);
    $curlError = curl_error($ch);
    $httpCode = curl_getinfo($ch, CURLINFO_HTTP_CODE);
    curl_close($ch);
    if ($resp === false || $httpCode !== 200) {
      http_response_code(401);
      echo json_encode(["status" => "error", "message" => "Failed to verify Google token" . ($curlError ? ": $curlError" : "")]);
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
    $googleSub = isset($tokenInfo["sub"]) ? (string) $tokenInfo["sub"] : null;

    $cols = users_cols($db);
    $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);

    if (!in_array('google_sub', $cols, true)) {
      try { $db->exec("ALTER TABLE users ADD COLUMN google_sub VARCHAR(64) NULL"); $cols[] = 'google_sub'; } catch (Throwable $e) {}
    }
    if (!in_array('google_email', $cols, true)) {
      try { $db->exec("ALTER TABLE users ADD COLUMN google_email VARCHAR(255) NULL"); $cols[] = 'google_email'; } catch (Throwable $e) {}
    }
    $hasSub = in_array('google_sub', $cols, true);
    $hasGEmail = in_array('google_email', $cols, true);
    $googleEmail = $email; // immutable Google address; survives account-email changes
    $sel = 'id, name, email, username, profile_pic, subscription_status';
    if ($hasDel)
      $sel .= ', delete_requested_at, delete_scheduled_at';
    if (in_array('deactivated_type', $cols, true))
      $sel .= ', deactivated_type, deactivated_until';
    if (in_array('twofa_enabled', $cols, true))
      $sel .= ', twofa_enabled';

    // Resolve account by stable Google identity (sub -> google_email -> email)
    // so changing the account email never spawns a duplicate.
    $user = null;
    if ($hasSub && $googleSub) {
      $stmt = $db->prepare("SELECT $sel FROM users WHERE google_sub = :sub LIMIT 1");
      $stmt->execute([":sub" => $googleSub]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }
    if (!$user && $hasGEmail) {
      $stmt = $db->prepare("SELECT $sel FROM users WHERE google_email = :gem LIMIT 1");
      $stmt->execute([":gem" => $googleEmail]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }
    if (!$user) {
      $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email LIMIT 1");
      $stmt->execute([":email" => $email]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }
    if ($user) {
      try {
        $db->prepare("UPDATE users SET google_sub = COALESCE(NULLIF(google_sub, ''), ?), google_email = COALESCE(NULLIF(google_email, ''), ?) WHERE id = ?")->execute([$googleSub, $googleEmail, (int) $user['id']]);
      } catch (Throwable $e) {}
    }
    $isNewUser = !$user; // true when no existing account found

    if (!$user) {
      // New-account limits, same as email sign-up (Google already proves a human).
      $suIp = guard_ip();
      $suDev = guard_device_hash();
      if (guard_count($db, 'signup_ip', $suIp, 86400) >= 40) {
        guard_too_many('Too many new accounts from this network. Please try again later.', 3600);
      }
      if ($suDev !== '' && guard_count($db, 'signup_dev', $suDev, 86400) >= 3) {
        guard_too_many('Too many accounts were created on this phone today. Please try again tomorrow.', 86400);
      }
      guard_hit($db, 'signup_ip', $suIp);
      guard_hit($db, 'signup_dev', $suDev);
      $randomPass = password_hash(bin2hex(random_bytes(16)), PASSWORD_BCRYPT);

      // Generate unique username (5-15 chars)
      $baseUname = preg_replace('/[^a-zA-Z0-9]/', '', strtolower($name));
      if (strlen($baseUname) < 5)
        $baseUname = str_pad($baseUname, 5, 'u');
      if (strlen($baseUname) > 10)
        $baseUname = substr($baseUname, 0, 10);

      $username = '';
      for ($i = 0; $i < 20; $i++) {
        $temp = $baseUname . rand(100, 9999);
        if (strlen($temp) > 15)
          $temp = substr($temp, 0, 15);
        $chk = $db->prepare("SELECT id FROM users WHERE username = ?");
        $chk->execute([$temp]);
        if ($chk->rowCount() === 0) {
          $username = $temp;
          break;
        }
      }
      if (!$username)
        $username = substr($baseUname, 0, 5) . time();

      $db->prepare("INSERT INTO users (name, email, username, password_hash, profile_pic) VALUES (:name,:email,:uname,:pass,:pic)")
        ->execute([":name" => $name, ":email" => $email, ":uname" => $username, ":pass" => $randomPass, ":pic" => $picture]);

      $newId = (int) $db->lastInsertId();
      try { $db->prepare("UPDATE users SET google_sub = ?, google_email = ? WHERE id = ?")->execute([$googleSub, $googleEmail, $newId]); } catch (Throwable $e) {}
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

    if (!$isNewUser && in_array('twofa_enabled', $cols, true) && (int) ($user['twofa_enabled'] ?? 0) === 1) {
      $twofaMsg = goreto_login_2fa($db, $user, 'google');
      echo json_encode(['status' => '2fa_required', 'message' => $twofaMsg, 'email' => $user['email']]);
      exit;
    }

    $token = issue_token($db, (int) $user['id']);

    echo json_encode([
      "status" => "success",
      "is_new_user" => $isNewUser,
      "data" => ["token" => $token, "user" => $user]
    ]);
    exit;
  }

  if ($action === 'apple') {
    if (!isset($data->identity_token) || empty($data->identity_token)) {
      echo json_encode(["status" => "error", "message" => "Missing identity_token"]);
      exit;
    }

    // Native Sign in with Apple on iOS uses the app's bundle ID as the token audience.
    $claims = verify_apple_identity_token($data->identity_token, 'com.nex.ekloapp');
    if (!$claims) {
      http_response_code(401);
      echo json_encode(["status" => "error", "message" => "Invalid Apple identity token"]);
      exit;
    }

    $appleSub = (string) $claims['sub'];
    // Apple only sends the email in the token; the display name (if the user
    // shared it) is only sent ONCE, in the client's authorization payload,
    // never inside the token itself -- so it's accepted as a separate field.
    $email = $claims['email'] ?? null;
    $name = trim((string) ($data->full_name ?? '')) ?: 'Apple User';
    // Apple's "Hide My Email" relay addresses end in @privaterelay.appleid.com --
    // still a real, usable inbox, just routed through Apple.

    $cols = users_cols($db);
    $hasDel = in_array('delete_requested_at', $cols, true) && in_array('delete_scheduled_at', $cols, true);

    if (!in_array('apple_sub', $cols, true)) {
      try { $db->exec("ALTER TABLE users ADD COLUMN apple_sub VARCHAR(64) NULL"); $cols[] = 'apple_sub'; } catch (Throwable $e) {}
    }
    if (!in_array('apple_email', $cols, true)) {
      try { $db->exec("ALTER TABLE users ADD COLUMN apple_email VARCHAR(255) NULL"); $cols[] = 'apple_email'; } catch (Throwable $e) {}
    }
    $hasSub = in_array('apple_sub', $cols, true);
    $hasAEmail = in_array('apple_email', $cols, true);
    $sel = 'id, name, email, username, profile_pic, subscription_status';
    if ($hasDel)
      $sel .= ', delete_requested_at, delete_scheduled_at';
    if (in_array('deactivated_type', $cols, true))
      $sel .= ', deactivated_type, deactivated_until';
    if (in_array('twofa_enabled', $cols, true))
      $sel .= ', twofa_enabled';

    // Resolve account by stable Apple identity (sub -> apple_email -> email)
    // so a later email change on Apple's side never spawns a duplicate account.
    $user = null;
    if ($hasSub && $appleSub) {
      $stmt = $db->prepare("SELECT $sel FROM users WHERE apple_sub = :sub LIMIT 1");
      $stmt->execute([":sub" => $appleSub]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }
    if (!$user && $hasAEmail && $email) {
      $stmt = $db->prepare("SELECT $sel FROM users WHERE apple_email = :aem LIMIT 1");
      $stmt->execute([":aem" => $email]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }
    if (!$user && $email) {
      $stmt = $db->prepare("SELECT $sel FROM users WHERE email = :email LIMIT 1");
      $stmt->execute([":email" => $email]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC) ?: null;
    }
    if ($user) {
      try {
        $db->prepare("UPDATE users SET apple_sub = COALESCE(NULLIF(apple_sub, ''), ?), apple_email = COALESCE(NULLIF(apple_email, ''), ?) WHERE id = ?")->execute([$appleSub, $email, (int) $user['id']]);
      } catch (Throwable $e) {}
    }
    $isNewUser = !$user;

    if (!$user) {
      if (!$email) {
        // First-time sign-in with no email at all (should not normally happen --
        // Apple always supplies either a real or private-relay address).
        http_response_code(400);
        echo json_encode(["status" => "error", "message" => "Apple did not provide an email for this account."]);
        exit;
      }
      $suIp = guard_ip();
      $suDev = guard_device_hash();
      if (guard_count($db, 'signup_ip', $suIp, 86400) >= 40) {
        guard_too_many('Too many new accounts from this network. Please try again later.', 3600);
      }
      if ($suDev !== '' && guard_count($db, 'signup_dev', $suDev, 86400) >= 3) {
        guard_too_many('Too many accounts were created on this phone today. Please try again tomorrow.', 86400);
      }
      guard_hit($db, 'signup_ip', $suIp);
      guard_hit($db, 'signup_dev', $suDev);
      $randomPass = password_hash(bin2hex(random_bytes(16)), PASSWORD_BCRYPT);

      $baseUname = preg_replace('/[^a-zA-Z0-9]/', '', strtolower($name));
      if (strlen($baseUname) < 5) $baseUname = str_pad($baseUname, 5, 'u');
      if (strlen($baseUname) > 10) $baseUname = substr($baseUname, 0, 10);

      $username = '';
      for ($i = 0; $i < 20; $i++) {
        $temp = $baseUname . rand(100, 9999);
        if (strlen($temp) > 15) $temp = substr($temp, 0, 15);
        $chk = $db->prepare("SELECT id FROM users WHERE username = ?");
        $chk->execute([$temp]);
        if ($chk->rowCount() === 0) { $username = $temp; break; }
      }
      if (!$username) $username = substr($baseUname, 0, 5) . time();

      $db->prepare("INSERT INTO users (name, email, username, password_hash) VALUES (:name,:email,:uname,:pass)")
        ->execute([":name" => $name, ":email" => $email, ":uname" => $username, ":pass" => $randomPass]);

      $newId = (int) $db->lastInsertId();
      try { $db->prepare("UPDATE users SET apple_sub = ?, apple_email = ? WHERE id = ?")->execute([$appleSub, $email, $newId]); } catch (Throwable $e) {}
      $stmt = $db->prepare("SELECT id, name, email, profile_pic FROM users WHERE id = :id");
      $stmt->execute([":id" => $newId]);
      $user = $stmt->fetch(PDO::FETCH_ASSOC);
    }

    if ($hasDel && !empty($user['delete_requested_at']) && !empty($user['delete_scheduled_at'])) {
      try {
        $db->prepare('UPDATE users SET delete_requested_at = NULL, delete_scheduled_at = NULL WHERE id = ?')
          ->execute([(int) $user['id']]);
      } catch (Throwable $e) {}
    }

    if (!$isNewUser && in_array('twofa_enabled', $cols, true) && (int) ($user['twofa_enabled'] ?? 0) === 1) {
      $twofaMsg = goreto_login_2fa($db, $user, 'apple');
      echo json_encode(['status' => '2fa_required', 'message' => $twofaMsg, 'email' => $user['email']]);
      exit;
    }

    $token = issue_token($db, (int) $user['id']);

    echo json_encode([
      "status" => "success",
      "is_new_user" => $isNewUser,
      "data" => ["token" => $token, "user" => $user]
    ]);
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

  http_response_code(400);
  echo json_encode(["status" => "error", "message" => "Invalid action"]);
  exit;

} catch (Exception $e) {
  http_response_code(500);
  echo json_encode(["status" => "error", "message" => "Server error", "details" => $e->getMessage()]);
  exit;
}