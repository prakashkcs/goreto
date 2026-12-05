<?php
// Small on/off switches the admin panel controls and the app reads
// (app_flags.php). Missing flags fall back to the defaults below.

const APP_FLAG_DEFAULTS = [
    // KYC submissions: closed ("Coming soon") until an admin opens them.
    'kyc_open' => '0',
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
