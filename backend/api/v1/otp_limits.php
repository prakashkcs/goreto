<?php
/**
 * Limits for emailed codes (sign-in 2FA, password reset, 2FA on/off).
 *
 * Sending — per email address (all kinds together):
 *   1 per minute, 5 per hour, 10 per day.
 * Sending — per IP address: 20 per hour (one device spraying many emails).
 * Guessing — 5 wrong codes per email in 15 minutes, then wait.
 *
 * Emails are stored as a SHA-256 hash only.
 */

const OTP_GAP_SECONDS = 60;
const OTP_PER_HOUR = 5;
const OTP_PER_DAY = 10;
const OTP_IP_PER_HOUR = 20;
const OTP_FAILS_MAX = 5;
const OTP_FAILS_WINDOW_MIN = 15;

function otp_limits_table(PDO $pdo): void
{
    static $done = false;
    if ($done) return;
    $pdo->exec("CREATE TABLE IF NOT EXISTS otp_send_log (
        id BIGINT AUTO_INCREMENT PRIMARY KEY,
        kind VARCHAR(20) NOT NULL,
        email_hash CHAR(64) NOT NULL,
        ip VARCHAR(45) DEFAULT NULL,
        created_at DATETIME NOT NULL,
        KEY idx_email (email_hash, created_at),
        KEY idx_ip (ip, created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $done = true;
}

function otp_email_hash(string $email): string
{
    return hash('sha256', strtolower(trim($email)));
}

function otp_client_ip(): string
{
    return substr((string) ($_SERVER['REMOTE_ADDR'] ?? ''), 0, 45);
}

function otp_wait_text(int $seconds): string
{
    if ($seconds < 60) return $seconds . ' second' . ($seconds === 1 ? '' : 's');
    $m = (int) ceil($seconds / 60);
    if ($m < 60) return $m . ' minute' . ($m === 1 ? '' : 's');
    $h = (int) ceil($m / 60);
    return $h . ' hour' . ($h === 1 ? '' : 's');
}

/**
 * May a new code be sent to $email now? null = yes, otherwise
 * ['message' => ..., 'retry_after' => seconds].
 */
function otp_send_blocked(PDO $pdo, string $email): ?array
{
    try {
        otp_limits_table($pdo);
        $h = otp_email_hash($email);
        $st = $pdo->prepare("SELECT
                TIMESTAMPDIFF(SECOND, MAX(created_at), UTC_TIMESTAMP()) AS since_last,
                SUM(created_at > UTC_TIMESTAMP() - INTERVAL 1 HOUR) AS hour_n,
                MIN(CASE WHEN created_at > UTC_TIMESTAMP() - INTERVAL 1 HOUR THEN created_at END) AS hour_first,
                COUNT(*) AS day_n,
                MIN(created_at) AS day_first
            FROM otp_send_log
            WHERE kind <> 'fail' AND email_hash = ? AND created_at > UTC_TIMESTAMP() - INTERVAL 1 DAY");
        $st->execute([$h]);
        $r = $st->fetch(PDO::FETCH_ASSOC) ?: [];
        $now = time();
        if ($r && $r['since_last'] !== null && (int) $r['since_last'] < OTP_GAP_SECONDS) {
            $w = OTP_GAP_SECONDS - (int) $r['since_last'];
            return ['message' => 'Please wait ' . otp_wait_text($w) . ' before requesting another code.', 'retry_after' => $w];
        }
        if ((int) ($r['day_n'] ?? 0) >= OTP_PER_DAY) {
            $w = max(60, strtotime($r['day_first'] . ' UTC') + 86400 - $now);
            return ['message' => 'Too many codes requested today. Try again in ' . otp_wait_text($w) . '.', 'retry_after' => $w];
        }
        if ((int) ($r['hour_n'] ?? 0) >= OTP_PER_HOUR) {
            $w = max(60, strtotime($r['hour_first'] . ' UTC') + 3600 - $now);
            return ['message' => 'Too many codes requested. Try again in ' . otp_wait_text($w) . '.', 'retry_after' => $w];
        }
        $ip = otp_client_ip();
        if ($ip !== '') {
            $st = $pdo->prepare("SELECT COUNT(*), MIN(created_at) FROM otp_send_log
                                  WHERE kind <> 'fail' AND ip = ? AND created_at > UTC_TIMESTAMP() - INTERVAL 1 HOUR");
            $st->execute([$ip]);
            [$n, $first] = $st->fetch(PDO::FETCH_NUM) ?: [0, null];
            if ((int) $n >= OTP_IP_PER_HOUR) {
                $w = max(60, strtotime($first . ' UTC') + 3600 - $now);
                return ['message' => 'Too many codes requested from this network. Try again in ' . otp_wait_text($w) . '.', 'retry_after' => $w];
            }
        }
    } catch (Throwable $e) {
        error_log('otp_send_blocked: ' . $e->getMessage());
    }
    return null;
}

/** Remember that a code was sent (call right after sending). */
function otp_send_record(PDO $pdo, string $kind, string $email): void
{
    try {
        otp_limits_table($pdo);
        $pdo->prepare('INSERT INTO otp_send_log (kind, email_hash, ip, created_at) VALUES (?, ?, ?, UTC_TIMESTAMP())')
            ->execute([substr($kind, 0, 20), otp_email_hash($email), otp_client_ip() ?: null]);
    } catch (Throwable $e) {
        error_log('otp_send_record: ' . $e->getMessage());
    }
}

/** Too many wrong codes for $email lately? null = may try. */
function otp_verify_blocked(PDO $pdo, string $email): ?array
{
    try {
        otp_limits_table($pdo);
        $st = $pdo->prepare("SELECT COUNT(*), MIN(created_at) FROM otp_send_log
                              WHERE kind = 'fail' AND email_hash = ?
                                AND created_at > UTC_TIMESTAMP() - INTERVAL " . OTP_FAILS_WINDOW_MIN . " MINUTE");
        $st->execute([otp_email_hash($email)]);
        [$n, $first] = $st->fetch(PDO::FETCH_NUM) ?: [0, null];
        if ((int) $n >= OTP_FAILS_MAX) {
            $w = max(60, strtotime($first . ' UTC') + OTP_FAILS_WINDOW_MIN * 60 - time());
            return ['message' => 'Too many wrong codes. Try again in ' . otp_wait_text($w) . '.', 'retry_after' => $w];
        }
    } catch (Throwable $e) {
        error_log('otp_verify_blocked: ' . $e->getMessage());
    }
    return null;
}

function otp_verify_failed(PDO $pdo, string $email): void
{
    otp_send_record($pdo, 'fail', $email);
}

/** After a correct code: forget the wrong guesses. */
function otp_verify_ok(PDO $pdo, string $email): void
{
    try {
        otp_limits_table($pdo);
        $pdo->prepare("DELETE FROM otp_send_log WHERE kind = 'fail' AND email_hash = ?")->execute([otp_email_hash($email)]);
    } catch (Throwable $e) {
    }
}
