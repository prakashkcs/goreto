<?php
// Random video call safety: shared helpers for call_safety.php (frame scan)
// and signaling.php (keeping banned users out of random calls).
//
// When the safety scan finds nudity in someone's camera during a random call,
// that person gets an NSFW strike and may not use random calls until
// users.random_call_ban_until. Repeat offenders are kept out longer.

if (!function_exists('cs_ensure_schema')) {

define('CS_BAN_FIRST_DAYS', 7);
define('CS_BAN_REPEAT_DAYS', 90);

function cs_ensure_schema(PDO $pdo): void
{
    static $done = false;
    if ($done) return;
    $done = true;
    try {
        $pdo->exec("ALTER TABLE users ADD COLUMN IF NOT EXISTS random_call_ban_until DATETIME NULL DEFAULT NULL");
    } catch (Throwable $e) { /* ignore */ }
    try {
        $pdo->exec("CREATE TABLE IF NOT EXISTS call_scan_log (
            call_id INT NOT NULL,
            user_id INT NOT NULL,
            scans INT NOT NULL DEFAULT 0,
            last_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            PRIMARY KEY (call_id, user_id)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    } catch (Throwable $e) { /* ignore */ }
}

/** The end of [userId]'s random-call ban, or null when they may use it. */
function cs_random_call_ban_until(PDO $pdo, int $userId): ?string
{
    try {
        $st = $pdo->prepare("SELECT random_call_ban_until FROM users WHERE id = ? AND random_call_ban_until > NOW() LIMIT 1");
        $st->execute([$userId]);
        $v = $st->fetchColumn();
        return $v ? (string) $v : null;
    } catch (Throwable $e) {
        return null; // column not created yet: nobody is banned
    }
}

/** SQL that drops users with an active random-call ban (alias of users). */
function cs_not_banned_sql(string $alias = 'u'): string
{
    return " AND ($alias.random_call_ban_until IS NULL OR $alias.random_call_ban_until <= NOW())";
}

}
