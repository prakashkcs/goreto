<?php
/**
 * Abuse protection shared by the auth endpoints:
 *
 *  - Rate limits (sliding window, stored hashed in `rate_hits`).
 *    IP limits are generous on purpose: mobile carriers in Nepal put many
 *    real users behind one IP, so IPs mostly trigger a captcha, not a block.
 *  - Captcha: server-made image challenge (`captcha_challenges`), single use,
 *    10-minute life. Required for email sign-up, and for login after a few
 *    wrong passwords.
 *  - Device bans: the app sends a stable device id (X-Device-Id). Only its
 *    SHA-256 is stored. A banned device can't sign up, log in, or keep using
 *    any account.
 */

const GUARD_CAPTCHA_TTL = 600;

function guard_tables(PDO $pdo): void
{
    $marker = rtrim(sys_get_temp_dir(), '/\\') . '/goreto_guard_schema_v1';
    if (is_file($marker)) return;
    $pdo->exec("CREATE TABLE IF NOT EXISTS rate_hits (
        id BIGINT AUTO_INCREMENT PRIMARY KEY,
        bucket VARCHAR(24) NOT NULL,
        k CHAR(64) NOT NULL,
        created_at DATETIME NOT NULL,
        KEY idx_bucket_key (bucket, k, created_at),
        KEY idx_created (created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=ascii");
    $pdo->exec("CREATE TABLE IF NOT EXISTS captcha_challenges (
        id CHAR(32) PRIMARY KEY,
        answer_hash CHAR(64) NOT NULL,
        ip VARCHAR(45) NULL,
        created_at DATETIME NOT NULL,
        KEY idx_created (created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=ascii");
    $pdo->exec("CREATE TABLE IF NOT EXISTS device_bans (
        device_hash CHAR(64) PRIMARY KEY,
        user_id INT NULL,
        reason VARCHAR(255) NULL,
        created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
        KEY idx_user (user_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS user_devices (
        user_id INT NOT NULL,
        device_hash CHAR(64) NOT NULL,
        device_name VARCHAR(100) NULL,
        platform VARCHAR(20) NULL,
        first_seen DATETIME DEFAULT CURRENT_TIMESTAMP,
        PRIMARY KEY (user_id, device_hash),
        KEY idx_device (device_hash)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    @touch($marker);
}

function guard_ip(): string
{
    return substr((string) ($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
}

// ── Rate limits ─────────────────────────────────────────────────────────────

function guard_key(string $raw): string
{
    return hash('sha256', strtolower(trim($raw)));
}

/** Hits for $bucket/$raw within the last $window seconds. */
function guard_count(PDO $pdo, string $bucket, string $raw, int $window): int
{
    if ($raw === '') return 0;
    $st = $pdo->prepare("SELECT COUNT(*) FROM rate_hits WHERE bucket=? AND k=? AND created_at > NOW() - INTERVAL ? SECOND");
    $st->execute([$bucket, guard_key($raw), $window]);
    return (int) $st->fetchColumn();
}

function guard_hit(PDO $pdo, string $bucket, string $raw): void
{
    if ($raw === '') return;
    $pdo->prepare("INSERT INTO rate_hits (bucket, k, created_at) VALUES (?, ?, NOW())")->execute([$bucket, guard_key($raw)]);
    // Housekeeping now and then instead of a cron job.
    if (random_int(1, 300) === 1) {
        $pdo->exec("DELETE FROM rate_hits WHERE created_at < NOW() - INTERVAL 2 DAY LIMIT 5000");
        $pdo->exec("DELETE FROM captcha_challenges WHERE created_at < NOW() - INTERVAL 1 DAY LIMIT 5000");
    }
}

function guard_clear(PDO $pdo, string $bucket, string $raw): void
{
    if ($raw === '') return;
    $pdo->prepare("DELETE FROM rate_hits WHERE bucket=? AND k=?")->execute([$bucket, guard_key($raw)]);
}

/** Ends the request with 429 and a human wait time. */
function guard_too_many(string $message, int $retryAfter): void
{
    http_response_code(429);
    header('Retry-After: ' . $retryAfter);
    echo json_encode(['status' => 'error', 'error_code' => 'rate_limited', 'message' => $message, 'retry_after' => $retryAfter]);
    exit;
}

// ── Captcha ─────────────────────────────────────────────────────────────────

/** Creates a challenge. Returns ['id' => ..., 'image' => 'data:image/png;base64,...']. */
function guard_captcha_new(PDO $pdo): array
{
    $chars = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'; // no 0/O, 1/I/L
    $code = '';
    for ($i = 0; $i < 5; $i++) $code .= $chars[random_int(0, strlen($chars) - 1)];
    $id = bin2hex(random_bytes(16));
    $pdo->prepare("INSERT INTO captcha_challenges (id, answer_hash, ip, created_at) VALUES (?, ?, ?, NOW())")
        ->execute([$id, hash('sha256', $code), guard_ip()]);

    $w = 220; $h = 76;
    $im = imagecreatetruecolor($w, $h);
    imagefill($im, 0, 0, imagecolorallocate($im, 24, 18, 38));
    // Background noise
    for ($i = 0; $i < 900; $i++) {
        $c = imagecolorallocate($im, random_int(40, 110), random_int(30, 90), random_int(60, 140));
        imagesetpixel($im, random_int(0, $w - 1), random_int(0, $h - 1), $c);
    }
    for ($i = 0; $i < 6; $i++) {
        $c = imagecolorallocate($im, random_int(90, 200), random_int(60, 160), random_int(120, 230));
        imagesetthickness($im, random_int(1, 2));
        imageline($im, random_int(0, $w), random_int(0, $h), random_int(0, $w), random_int(0, $h), $c);
    }
    // Characters: built-in font scaled up, each tilted and shifted
    $x = 14;
    for ($i = 0; $i < 5; $i++) {
        $glyph = imagecreatetruecolor(20, 24);
        $bg = imagecolorallocatealpha($glyph, 0, 0, 0, 127);
        imagealphablending($glyph, false);
        imagefill($glyph, 0, 0, $bg);
        imagesavealpha($glyph, true);
        $fg = imagecolorallocate($glyph, random_int(220, 255), random_int(170, 255), random_int(200, 255));
        imagestring($glyph, 5, 5, 4, $code[$i], $fg);
        $rot = imagerotate($glyph, random_int(-28, 28), $bg);
        imagealphablending($rot, true);
        $size = random_int(50, 60);
        imagecopyresampled($im, $rot, $x, random_int(4, 16), 0, 0, (int) ($size * 0.8), $size, imagesx($rot), imagesy($rot));
        imagedestroy($glyph);
        imagedestroy($rot);
        $x += random_int(36, 42);
    }
    // A line through the text
    $c = imagecolorallocate($im, 255, 120, 200);
    imagesetthickness($im, 2);
    imageline($im, 0, random_int(25, 50), $w, random_int(25, 50), $c);

    ob_start();
    imagepng($im);
    $png = ob_get_clean();
    imagedestroy($im);
    return ['id' => $id, 'image' => 'data:image/png;base64,' . base64_encode($png)];
}

/** Checks and uses up a challenge. Wrong answers use it up too. */
function guard_captcha_ok(PDO $pdo, string $id, string $answer): bool
{
    $id = preg_replace('/[^a-f0-9]/', '', strtolower($id));
    $answer = strtoupper(preg_replace('/\s+/', '', $answer));
    if (strlen($id) !== 32 || $answer === '') return false;
    $st = $pdo->prepare("SELECT answer_hash FROM captcha_challenges WHERE id=? AND created_at > NOW() - INTERVAL ? SECOND");
    $st->execute([$id, GUARD_CAPTCHA_TTL]);
    $hash = $st->fetchColumn();
    $pdo->prepare("DELETE FROM captcha_challenges WHERE id=?")->execute([$id]);
    return $hash !== false && hash_equals((string) $hash, hash('sha256', $answer));
}

/**
 * Ends the request asking for a captcha unless a valid one came with it.
 * $input may be an object (json_decode) or array.
 */
function guard_require_captcha(PDO $pdo, $input, string $why = 'Please complete the security check.'): void
{
    $id = is_object($input) ? ($input->captcha_id ?? '') : ($input['captcha_id'] ?? '');
    $ans = is_object($input) ? ($input->captcha_answer ?? '') : ($input['captcha_answer'] ?? '');
    $id = (string) ($id ?: ($_POST['captcha_id'] ?? ''));
    $ans = (string) ($ans ?: ($_POST['captcha_answer'] ?? ''));
    if ($id !== '' && guard_captcha_ok($pdo, $id, $ans)) return;
    http_response_code(400);
    echo json_encode([
        'status' => 'error',
        'error_code' => $id !== '' ? 'captcha_invalid' : 'captcha_required',
        'message' => $id !== '' ? 'Wrong security code. Please try again.' : $why,
        'captcha' => guard_captcha_new($pdo),
    ]);
    exit;
}

// ── Devices ─────────────────────────────────────────────────────────────────

/** SHA-256 of the app's device id header, or '' when the app didn't send one. */
function guard_device_hash(): string
{
    $raw = trim((string) ($_SERVER['HTTP_X_DEVICE_ID'] ?? ''));
    if ($raw === '' || strlen($raw) < 8 || strlen($raw) > 128) return '';
    return hash('sha256', 'goreto-device:' . $raw);
}

function guard_device_banned(PDO $pdo, string $hash): ?array
{
    if ($hash === '') return null;
    $st = $pdo->prepare("SELECT reason, created_at FROM device_bans WHERE device_hash=?");
    $st->execute([$hash]);
    $r = $st->fetch(PDO::FETCH_ASSOC);
    return $r ?: null;
}

/** Ends the request when this device is banned. */
function guard_block_banned_device(PDO $pdo): void
{
    $ban = guard_device_banned($pdo, guard_device_hash());
    if (!$ban) return;
    http_response_code(403);
    echo json_encode([
        'status' => 'device_banned',
        'error_code' => 'device_banned',
        'message' => 'This device has been banned from Goreto.',
        'ban_reason' => $ban['reason'] ?? '',
        'banned_at' => $ban['created_at'] ?? '',
    ]);
    exit;
}

function guard_record_device(PDO $pdo, int $userId): void
{
    $hash = guard_device_hash();
    if ($hash === '' || $userId <= 0) return;
    try {
        $pdo->prepare("INSERT IGNORE INTO user_devices (user_id, device_hash, device_name, platform) VALUES (?, ?, ?, ?)")
            ->execute([$userId, $hash,
                substr((string) ($_SERVER['HTTP_X_DEVICE_NAME'] ?? ''), 0, 100) ?: null,
                substr((string) ($_SERVER['HTTP_X_PLATFORM'] ?? ''), 0, 20) ?: null]);
    } catch (Throwable $e) {}
}
