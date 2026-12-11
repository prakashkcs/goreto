<?php
/**
 * /profile.php — public profile preview page
 * Served at goreto.org/{username} or goreto.org/profile.php?id=X
 *
 * Also a JSON resolver when ?format=json is passed (the app's deep-link
 * service uses it to turn a username into a user id).
 */

require __DIR__ . '/share_common.php';

$config = require __DIR__ . '/ekloadmin/config/config.php';
$db = $config['db'];
try {
    $pdo = new PDO(
        "mysql:host={$db['host']};dbname={$db['name']};charset=utf8mb4",
        $db['user'], $db['pass'],
        [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION,
         PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
    );
} catch (Throwable $e) {
    $pdo = null;
}

$format = $_GET['format'] ?? 'html';
if ($format === 'json') {
    header('Content-Type: application/json; charset=utf-8');
    header('Access-Control-Allow-Origin: *');
}

// ── Resolve user ──────────────────────────────────────────────────────────────
$user = null;
if ($pdo) {
    try {
        if (!empty($_GET['id'])) {
            $s = $pdo->prepare('SELECT id, name, username, profile_pic, bio FROM users WHERE id = ? LIMIT 1');
            $s->execute([(int) $_GET['id']]);
            $user = $s->fetch() ?: null;
        } elseif (!empty($_GET['username'])) {
            $s = $pdo->prepare('SELECT id, name, username, profile_pic, bio FROM users WHERE username = ? LIMIT 1');
            $s->execute([trim((string) $_GET['username'])]);
            $user = $s->fetch() ?: null;
        }
    } catch (Throwable $e) {}
}

if ($format === 'json') {
    if (!$user) {
        http_response_code(404);
        echo json_encode(['status' => 'error', 'message' => 'User not found']);
    } else {
        echo json_encode(['status' => 'success', 'user_id' => (string) $user['id']]);
    }
    exit;
}

// ── Stats ─────────────────────────────────────────────────────────────────────
$followers = 0; $following = 0; $posts = 0;
if ($user && $pdo) {
    try {
        $s = $pdo->prepare('SELECT COUNT(*) FROM follows WHERE following_id = ?');
        $s->execute([$user['id']]); $followers = (int) $s->fetchColumn();
        $s = $pdo->prepare('SELECT COUNT(*) FROM follows WHERE follower_id = ?');
        $s->execute([$user['id']]); $following = (int) $s->fetchColumn();
        $s = $pdo->prepare('SELECT COUNT(*) FROM posts WHERE user_id = ?');
        $s->execute([$user['id']]); $posts = (int) $s->fetchColumn();
    } catch (Throwable $e) {}
}

if (!$user) http_response_code(404);

$userId  = $user ? (int) $user['id'] : 0;
$name    = $user ? ($user['name'] ?: 'Goreto User') : 'Goreto User';
$uname   = $user ? (string) ($user['username'] ?? '') : '';
$bio     = $user ? trim((string) ($user['bio'] ?? '')) : '';
$rawPic  = $user ? trim((string) ($user['profile_pic'] ?? '')) : '';
$avatar  = $rawPic === '' ? ''
    : (preg_match('~^https?://~i', $rawPic) ? $rawPic
        : 'https://goreto.org/ekloadmin/api/v1/uploads/' . ltrim($rawPic, '/'));
$pageUrl = $uname !== '' ? "https://goreto.org/$uname" : "https://goreto.org/profile.php?id=$userId";
$desc    = $bio !== '' ? $bio : "$name is on Goreto, the Nepali dating app. Follow to see their posts and stories.";
$ogImage = $avatar !== '' ? $avatar : 'https://goreto.org/og-image.jpg';

function fmt_count(int $n): string
{
    if ($n >= 1000000) return rtrim(rtrim(number_format($n / 1000000, 1), '0'), '.') . 'M';
    if ($n >= 1000) return rtrim(rtrim(number_format($n / 1000, 1), '0'), '.') . 'K';
    return (string) $n;
}
?><!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title><?= gs_e($user ? "$name on Goreto" : 'Profile not found — Goreto') ?></title>
<meta name="description" content="<?= gs_e($desc) ?>">
<meta property="og:type" content="profile">
<meta property="og:site_name" content="Goreto — Nepali Dating App">
<meta property="og:title" content="<?= gs_e("$name on Goreto") ?>">
<meta property="og:description" content="<?= gs_e($desc) ?>">
<meta property="og:image" content="<?= gs_e($ogImage) ?>">
<meta property="og:url" content="<?= gs_e($pageUrl) ?>">
<meta name="twitter:card" content="summary">
<?php gs_head(); ?>
<style>
  .cover { height: 92px; background: linear-gradient(135deg, #ff2e93 0%, #b04dff 55%, #00e5ff 100%); opacity: .9; }
  .body { padding: 0 22px 24px; display: flex; flex-direction: column; align-items: center; }
  .av { width: 112px; height: 112px; margin-top: -56px; border-radius: 50%; padding: 4px;
        background: linear-gradient(135deg, #ff2e93, #b04dff); box-shadow: 0 0 30px rgba(242,2,138,.5); }
  .av img, .av div { width: 100%; height: 100%; border-radius: 50%; object-fit: cover; display: flex;
        align-items: center; justify-content: center; background: #1d1530; border: 3px solid #140e22;
        font-size: 42px; font-weight: 900; }
  .name { margin-top: 14px; font-size: 24px; font-weight: 800; text-align: center; letter-spacing: -.3px; }
  .handle { margin-top: 3px; font-size: 14.5px; color: #c79bff; }
  .bio { margin-top: 12px; font-size: 14px; line-height: 1.6; color: rgba(255,255,255,.7);
         text-align: center; white-space: pre-wrap; word-wrap: break-word; }
  .stats { display: flex; width: 100%; margin-top: 20px; border-radius: 18px; overflow: hidden;
           background: rgba(255,255,255,.04); border: 1px solid rgba(255,255,255,.07); }
  .stat { flex: 1; padding: 14px 6px; text-align: center; }
  .stat + .stat { border-left: 1px solid rgba(255,255,255,.07); }
  .stat b { display: block; font-size: 19px; font-weight: 800; }
  .stat span { font-size: 11px; color: rgba(255,255,255,.45); text-transform: uppercase; letter-spacing: .6px; }
</style>
</head>
<body>
<?php gs_brand(); ?>

<?php if (!$user): ?>
  <div class="card"><div class="empty">
    <h2>Profile not found</h2>
    <p>This account may not exist or was removed.</p>
  </div></div>
<?php gs_footer(null); ?>
<?php else: ?>
  <div class="card">
    <div class="cover"></div>
    <div class="body">
      <div class="av">
        <?php if ($avatar !== ''): ?>
          <img src="<?= gs_e($avatar) ?>" alt="<?= gs_e($name) ?>"
               onerror="this.style.display='none';this.nextElementSibling.style.display='flex'">
          <div style="display:none"><?= gs_e(mb_strtoupper(mb_substr($name, 0, 1))) ?></div>
        <?php else: ?>
          <div><?= gs_e(mb_strtoupper(mb_substr($name, 0, 1))) ?></div>
        <?php endif; ?>
      </div>
      <div class="name"><?= gs_e($name) ?></div>
      <?php if ($uname !== ''): ?><div class="handle">@<?= gs_e($uname) ?></div><?php endif; ?>
      <?php if ($bio !== ''): ?><div class="bio"><?= gs_e($bio) ?></div><?php endif; ?>
      <div class="stats">
        <div class="stat"><b><?= fmt_count($posts) ?></b><span>Posts</span></div>
        <div class="stat"><b><?= fmt_count($followers) ?></b><span>Followers</span></div>
        <div class="stat"><b><?= fmt_count($following) ?></b><span>Following</span></div>
      </div>
    </div>
  </div>
<?php gs_footer("profile/$userId", 'Open profile in Goreto'); ?>
<?php endif; ?>
</body>
</html>
