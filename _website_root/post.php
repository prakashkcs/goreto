<?php
/**
 * Shared-post landing page.
 *
 * Reached through the share links the app builds:
 *   /ekloadmin/view_post.php?id={postId}
 *   /ekloadmin/api/v1/view_post.php?id={postId}
 * Both are one-line shims that require this file from the document root.
 *
 * Its job is to be what a recipient opens in a browser: Open Graph tags so the
 * link previews in WhatsApp/Messenger, the media itself, and a button that
 * hands off to the app via goreto://post/{id} (the scheme DeepLinkService
 * already handles).
 */

declare(strict_types=1);

require __DIR__ . '/share_common.php';

$config  = @require '/var/www/html/ekloadmin/config/config.php';
$baseUrl = rtrim((string) ($config['base_url'] ?? 'https://goreto.org/ekloadmin'), '/');
$siteUrl = preg_replace('~/ekloadmin/?$~', '', $baseUrl) ?: 'https://goreto.org';

$postId = (int) ($_GET['id'] ?? 0);

$post = null;
if ($postId > 0 && is_array($config) && !empty($config['db'])) {
    try {
        $db  = $config['db'];
        $pdo = new PDO(
            "mysql:host={$db['host']};dbname={$db['name']};charset=utf8mb4",
            $db['user'],
            $db['pass'],
            [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_DEFAULT_FETCH_MODE => PDO::FETCH_ASSOC]
        );
        $st = $pdo->prepare("
            SELECT p.id, p.caption, p.type, p.file_url, p.thumbnail_url,
                   p.likes_count, p.comments_count, p.created_at,
                   u.name AS author_name, u.username AS author_username,
                   u.profile_pic AS author_avatar
            FROM posts p
            JOIN users u ON u.id = p.user_id
            WHERE p.id = ? AND p.is_flagged = 0
            LIMIT 1
        ");
        $st->execute([$postId]);
        $post = $st->fetch() ?: null;
    } catch (Throwable $e) {
        // Fall through to the not-found page rather than showing a stack trace.
        $post = null;
    }
}

/** Make a stored path absolute; stored values may already be full URLs. */
function abs_url(?string $url, string $baseUrl): string
{
    $url = trim((string) $url);
    if ($url === '') return '';
    if (preg_match('~^https?://~i', $url)) return $url;
    return rtrim($baseUrl, '/') . '/' . ltrim($url, '/');
}

function e(?string $s): string
{
    return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
}

if (!$post) {
    http_response_code(404);
    $title = 'Post not found — Goreto';
    $desc  = 'This post is no longer available.';
} else {
    $author = $post['author_name'] ?: ($post['author_username'] ?: 'Someone');
    $title  = $author . ' on Goreto';
    $desc   = trim((string) $post['caption']);
    if ($desc === '') $desc = 'See this post on Goreto.';
    if (mb_strlen($desc) > 160) $desc = mb_substr($desc, 0, 157) . '…';
}

$media  = $post ? abs_url($post['file_url'] ?? '', $baseUrl) : '';
$thumb  = $post ? abs_url($post['thumbnail_url'] ?? '', $baseUrl) : '';
$avatar = $post ? abs_url($post['author_avatar'] ?? '', $baseUrl) : '';
$isVideo = $post && in_array(strtolower((string) $post['type']), ['video', 'reel'], true);
$preview = $thumb !== '' ? $thumb : ($isVideo ? '' : $media);
$handle  = $post ? (string) ($post['author_username'] ?? '') : '';
$pageUrl = $handle !== '' ? $siteUrl . '/' . rawurlencode($handle) . '/' . $postId
                         : $siteUrl . '/post.php?id=' . $postId;
if ($preview === '') $preview = $siteUrl . '/og-image.jpg';
$appLink = 'goreto://post/' . $postId;
?>
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title><?= e($title) ?></title>
<meta name="description" content="<?= e($desc) ?>">
<meta property="og:site_name" content="Goreto — Nepali Dating App">
<meta property="og:type" content="<?= $isVideo ? 'video.other' : 'article' ?>">
<meta property="og:title" content="<?= e($title) ?>">
<meta property="og:description" content="<?= e($desc) ?>">
<meta property="og:url" content="<?= e($pageUrl) ?>">
<meta property="og:image" content="<?= e($preview) ?>">
<?php if ($isVideo && $media !== ''): ?>
<meta property="og:video" content="<?= e($media) ?>">
<?php endif; ?>
<meta name="twitter:card" content="summary_large_image">
<?php gs_head(); ?>
<style>
  .head { display: flex; align-items: center; gap: 11px; padding: 14px 16px; }
  .avatar { width: 40px; height: 40px; border-radius: 50%; object-fit: cover; flex: none;
            background: #2a2140; border: 2px solid #ff2e93; }
  .who { min-width: 0; }
  .name { font-weight: 800; font-size: 15px; }
  .handle { color: #c79bff; font-size: 13px; }
  .media { width: 100%; display: block; background: #000; max-height: 68vh; object-fit: contain; }
  .caption { padding: 14px 16px 6px; font-size: 15px; line-height: 1.55; white-space: pre-wrap; word-wrap: break-word; }
  .stats { display: flex; gap: 16px; padding: 10px 16px 16px; color: rgba(255,255,255,.6); font-size: 13.5px; font-weight: 600; }
</style>
</head>
<body>
<?php gs_brand(); ?>

<?php if (!$post): ?>
  <div class="card"><div class="empty">
    <h2>Post not found</h2>
    <p>It may have been deleted or made private.</p>
  </div></div>
<?php gs_footer(null); ?>
<?php else: ?>
  <div class="card">
    <div class="head">
      <?php if ($avatar !== ''): ?>
        <img class="avatar" src="<?= e($avatar) ?>" alt="">
      <?php else: ?>
        <div class="avatar"></div>
      <?php endif; ?>
      <div class="who">
        <div class="name"><?= e($post['author_name']) ?></div>
        <?php if (!empty($post['author_username'])): ?>
          <div class="handle">@<?= e($post['author_username']) ?></div>
        <?php endif; ?>
      </div>
    </div>

    <?php if ($isVideo && $media !== ''): ?>
      <video class="media" controls playsinline preload="metadata"
             <?= $thumb !== '' ? 'poster="' . e($thumb) . '"' : '' ?>>
        <source src="<?= e($media) ?>">
      </video>
    <?php elseif ($media !== ''): ?>
      <img class="media" src="<?= e($media) ?>" alt="">
    <?php endif; ?>

    <?php if (trim((string) $post['caption']) !== ''): ?>
      <div class="caption"><?= e($post['caption']) ?></div>
    <?php endif; ?>

    <div class="stats">
      <span>❤️ <?= (int) $post['likes_count'] ?></span>
      <span>💬 <?= (int) $post['comments_count'] ?></span>
    </div>
  </div>
<?php gs_footer('post/' . $postId, 'Open post in Goreto'); ?>
<?php endif; ?>
</body>
</html>
