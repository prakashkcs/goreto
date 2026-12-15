<?php
// Small on/off switches the admin panel controls and the app reads
// (app_flags.php). Missing flags fall back to the defaults below.

const APP_FLAG_DEFAULTS = [
    // KYC submissions: closed ("Coming soon") until an admin opens them.
    'kyc_open' => '0',
    // Random video calls on iPhone. Off until App Store review is through
    // (Guideline 1.2 names "Chatroulette-style" apps). While off, iPhones
    // cannot start a random call, are never rung by one and do not see
    // random-call broadcasts. Android is not affected.
    'random_call_ios' => '1',
];

function app_flags_ensure(PDO $pdo): void
{
    $pdo->exec("CREATE TABLE IF NOT EXISTS app_flags (
        flag_key   VARCHAR(64)  NOT NULL PRIMARY KEY,
        flag_value VARCHAR(255) NOT NULL DEFAULT '',
        updated_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
}

function app_flag(PDO $pdo, string $key): string
{
    try {
        $st = $pdo->prepare("SELECT flag_value FROM app_flags WHERE flag_key = ? LIMIT 1");
        $st->execute([$key]);
        $v = $st->fetchColumn();
        if ($v !== false) return (string) $v;
    } catch (Throwable $e) { /* table not created yet */ }
    return APP_FLAG_DEFAULTS[$key] ?? '';
}

function app_flag_on(PDO $pdo, string $key): bool
{
    return app_flag($pdo, $key) === '1';
}

function app_flag_set(PDO $pdo, string $key, string $value): void
{
    app_flags_ensure($pdo);
    $pdo->prepare("INSERT INTO app_flags (flag_key, flag_value) VALUES (?, ?)
                   ON DUPLICATE KEY UPDATE flag_value = VALUES(flag_value)")
        ->execute([$key, $value]);
}

/** True when this request comes from the iPhone / iPad app (X-Platform header). */
function app_request_is_ios(): bool
{
    return stripos((string) ($_SERVER['HTTP_X_PLATFORM'] ?? ''), 'ios') === 0;
}

/** Random video calls are switched off for this request's device. */
function app_random_call_blocked(PDO $pdo): bool
{
    return app_request_is_ios() && !app_flag_on($pdo, 'random_call_ios');
}

/**
 * SQL condition that leaves out users signed in on an iPhone while random
 * calls are off there ($alias = the users table alias).
 */
function app_random_call_ios_sql(PDO $pdo, string $alias = 'u'): string
{
    if (app_flag_on($pdo, 'random_call_ios')) return '';
    return " AND NOT EXISTS (SELECT 1 FROM user_devices ud_ios WHERE ud_ios.user_id = $alias.id AND ud_ios.platform LIKE 'iOS%')";
}
