<?php
/**
 * invite.php — referral invite link: https://goreto.org/ekloadmin/invite.php?ref=CODE
 *
 * Records the click, then sends the phone to its store:
 *  - Android: Play Store with the Install Referrer "ref_CODE" (the app reads it
 *    on first launch and applies the code after sign-in).
 *  - iPhone:  App Store. iOS has no install referrer, so the click (IP + iOS
 *    version) is matched when the new account signs in
 *    (api_referral.php?action=claim_install).
 *  - Anything else: a page with the code and both store buttons.
 */
require_once __DIR__ . '/api/v1/db_connect.php';

const PLAY_URL = 'https://play.google.com/store/apps/details?id=com.nex.ekloapp';
const APPSTORE_URL = 'https://apps.apple.com/app/id6835568733';

$code = strtoupper(preg_replace('/[^A-Za-z0-9_-]/', '', (string) ($_GET['ref'] ?? '')));
$code = substr($code, 0, 20);
$ua = (string) ($_SERVER['HTTP_USER_AGENT'] ?? '');
$platform = preg_match('/iPhone|iPad|iPod/i', $ua) ? 'ios' : (preg_match('/Android/i', $ua) ? 'android' : 'web');

// iOS version from Safari's UA ("iPhone OS 18_1 like Mac OS X") → "18.1".
$osVersion = '';
if ($platform === 'ios' && preg_match('/OS (\d+)[_.](\d+)/', $ua, $m)) {
    $osVersion = $m[1] . '.' . $m[2];
}

$inviter = '';
if ($code !== '') {
    try {
        $pdo->exec("CREATE TABLE IF NOT EXISTS referral_clicks (
            id BIGINT AUTO_INCREMENT PRIMARY KEY,
            code VARCHAR(20) NOT NULL,
            ip VARCHAR(45) NOT NULL,
            platform VARCHAR(10) NOT NULL,
            os_version VARCHAR(10) NOT NULL DEFAULT '',
            user_agent VARCHAR(255) NOT NULL DEFAULT '',
            created_at DATETIME NOT NULL DEFAULT CURRENT_TIMESTAMP,
            claimed_by INT NULL,
            claimed_at DATETIME NULL,
            INDEX idx_match (ip, platform, created_at),
            INDEX idx_code (code)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");

        $st = $pdo->prepare("SELECT name FROM users WHERE UPPER(referral_code) = ? AND COALESCE(is_banned, 0) = 0 LIMIT 1");
        $st->execute([$code]);
        $inviter = (string) ($st->fetchColumn() ?: '');

        if ($inviter !== '') {
            $ip = (string) ($_SERVER['HTTP_CF_CONNECTING_IP'] ?? $_SERVER['REMOTE_ADDR'] ?? '');
            $pdo->prepare("INSERT INTO referral_clicks (code, ip, platform, os_version, user_agent) VALUES (?, ?, ?, ?, ?)")
                ->execute([$code, substr($ip, 0, 45), $platform, $osVersion, substr($ua, 0, 255)]);
        }
    } catch (Throwable $e) { /* the redirect still works */ }
}

$playLink = PLAY_URL . ($inviter !== '' ? '&referrer=' . rawurlencode('ref_' . $code) : '');
$target = $platform === 'android' ? $playLink : ($platform === 'ios' ? APPSTORE_URL : '');

$first = $inviter !== '' ? explode(' ', trim($inviter))[0] : '';
header('Content-Type: text/html; charset=utf-8');
?>
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= $first !== '' ? htmlspecialchars($first) . ' invited you to Goreto' : 'Join Goreto' ?></title>
<meta property="og:title" content="<?= $first !== '' ? htmlspecialchars($first) . ' invited you to Goreto' : 'Join Goreto' ?>">
<meta property="og:description" content="Goreto - Nepali Dating App. Join with an invite and you both get bonus coins.">
<meta property="og:image" content="https://goreto.org/icon-512.png">
<?php if ($target !== ''): ?><meta http-equiv="refresh" content="1;url=<?= htmlspecialchars($target) ?>"><?php endif; ?>
<style>
  body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:radial-gradient(circle at 50% 0%,#3a0f3a 0%,#0b0911 60%);font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Roboto,sans-serif;color:#fff}
  .card{width:min(420px,92vw);padding:28px 24px;border-radius:26px;background:#15111f;border:1px solid rgba(255,255,255,.08);text-align:center;box-shadow:0 20px 60px rgba(255,0,127,.18)}
  img{width:72px;height:72px;border-radius:50%}
  h1{font-size:22px;margin:14px 0 6px}
  p{color:rgba(255,255,255,.65);margin:0 0 18px;line-height:1.45}
  .code{display:inline-block;padding:10px 18px;border-radius:14px;background:linear-gradient(90deg,#ff007f,#d946ef);font-weight:800;letter-spacing:2px;font-size:20px;margin-bottom:20px}
  a.btn{display:block;margin:10px 0;padding:14px;border-radius:16px;background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.14);color:#fff;text-decoration:none;font-weight:700}
  small{color:rgba(255,255,255,.4)}
</style>
</head>
<body>
  <div class="card">
    <img src="https://goreto.org/icon-192.png" alt="Goreto">
    <h1><?= $first !== '' ? htmlspecialchars($first) . ' invited you to Goreto' : 'Join Goreto' ?></h1>
    <p>Goreto - Nepali Dating App. Sign up with this invite and you both get bonus coins.</p>
    <?php if ($inviter !== ''): ?><div class="code"><?= htmlspecialchars($code) ?></div><?php endif; ?>
    <a class="btn" href="<?= htmlspecialchars($playLink) ?>">Get it on Google Play</a>
    <a class="btn" href="<?= APPSTORE_URL ?>">Download on the App Store</a>
    <?php if ($target !== ''): ?><small>Opening the store…</small><?php else: ?><small>Open this link on your phone.</small><?php endif; ?>
  </div>
</body>
</html>
