<?php
/**
 * /group.php — public preview page for a group chat
 * Served at goreto.org/g/{username} or goreto.org/group.php?id=X
 *
 * Public group: name, description, member count and a few recent messages.
 * Private group: name and member count only; the chat is a blurred
 * placeholder (no real messages are sent to the browser).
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

const GS_API_FILES = 'https://goreto.org/ekloadmin/api/v1/';

/** Group files are stored relative to api/v1 (or as full URLs). */
function gs_group_file(?string $raw): string
{
    $raw = trim((string) $raw);
    if ($raw === '') return '';
    if (preg_match('~^https?://~i', $raw)) return $raw;
    return GS_API_FILES . ltrim($raw, '/');
}

function gs_user_pic(?string $raw): string
{
    $raw = trim((string) $raw);
    if ($raw === '') return '';
    if (preg_match('~^https?://~i', $raw)) return $raw;
    return 'https://goreto.org/ekloadmin/' . ltrim($raw, '/');
}

function gs_count(int $n): string
{
    if ($n >= 1000000) return rtrim(rtrim(number_format($n / 1000000, 1), '0'), '.') . 'M';
    if ($n >= 1000) return rtrim(rtrim(number_format($n / 1000, 1), '0'), '.') . 'K';
    return (string) $n;
}

// ── Resolve group ─────────────────────────────────────────────────────────────
$group = null;
if ($pdo) {
    try {
        $sql = 'SELECT g.id, g.name, g.username, g.avatar, g.bio, g.is_private, g.join_fee,
                       (SELECT COUNT(*) FROM chat_group_members cm JOIN users cu ON cu.id = cm.user_id
                        WHERE cm.group_id = g.id) AS member_count
                FROM chat_groups g ';
        if (!empty($_GET['id'])) {
            $s = $pdo->prepare($sql . 'WHERE g.id = ? LIMIT 1');
            $s->execute([(int) $_GET['id']]);
            $group = $s->fetch() ?: null;
        } elseif (!empty($_GET['u'])) {
            $s = $pdo->prepare($sql . 'WHERE g.username = ? LIMIT 1');
            $s->execute([strtolower(ltrim(trim((string) $_GET['u']), '@'))]);
            $group = $s->fetch() ?: null;
        }
    } catch (Throwable $e) {}
}

$isPrivate = $group ? ((int) $group['is_private'] === 1) : false;

// Recent messages, public groups only.
$messages = [];
if ($group && !$isPrivate && $pdo) {
    try {
        $s = $pdo->prepare("SELECT m.type, m.message, m.created_at, u.name AS sender, u.profile_pic AS pic
            FROM chat_group_messages m
            LEFT JOIN users u ON u.id = m.sender_id
            WHERE m.group_id = ? AND m.type IN ('text','image','video','audio')
              AND COALESCE(m.is_deleted, 0) = 0
            ORDER BY m.id DESC LIMIT 6");
        $s->execute([(int) $group['id']]);
        $messages = array_reverse($s->fetchAll());
    } catch (Throwable $e) {
        // Older schema without is_deleted
        try {
            $s = $pdo->prepare("SELECT m.type, m.message, m.created_at, u.name AS sender, u.profile_pic AS pic
                FROM chat_group_messages m LEFT JOIN users u ON u.id = m.sender_id
                WHERE m.group_id = ? AND m.type IN ('text','image','video','audio')
                ORDER BY m.id DESC LIMIT 6");
            $s->execute([(int) $group['id']]);
            $messages = array_reverse($s->fetchAll());
        } catch (Throwable $e2) {}
    }
}

if (!$group) http_response_code(404);

$gid     = $group ? (int) $group['id'] : 0;
$name    = $group ? ($group['name'] ?: 'Goreto group') : 'Group not found';
$uname   = $group ? (string) ($group['username'] ?? '') : '';
$bio     = ($group && !$isPrivate) ? trim((string) ($group['bio'] ?? '')) : '';
$avatar  = $group ? gs_group_file($group['avatar'] ?? '') : '';
$members = $group ? (int) $group['member_count'] : 0;
$pageUrl = $uname !== '' ? "https://goreto.org/g/$uname" : "https://goreto.org/group.php?id=$gid";
$ogImage = $avatar !== '' ? $avatar : 'https://goreto.org/og-image.jpg';
$desc    = $group
    ? ($isPrivate
        ? "Private group on Goreto · " . gs_count($members) . " members. Join in the app to see the chat."
        : ($bio !== '' ? mb_substr($bio, 0, 150) : "Group chat on Goreto · " . gs_count($members) . " members."))
    : 'This group does not exist or was deleted.';
$initial = mb_strtoupper(mb_substr($name, 0, 1));
?><!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title><?= gs_e($name) ?> · Goreto group</title>
<meta name="description" content="<?= gs_e($desc) ?>">
<meta name="robots" content="noindex">
<link rel="canonical" href="<?= gs_e($pageUrl) ?>">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Goreto">
<meta property="og:title" content="<?= gs_e($name) ?> · Goreto group">
<meta property="og:description" content="<?= gs_e($desc) ?>">
<meta property="og:url" content="<?= gs_e($pageUrl) ?>">
<meta property="og:image" content="<?= gs_e($ogImage) ?>">
<meta name="twitter:card" content="summary">
<?php gs_head(); ?>
<style>
  .gtop { padding: 26px 22px 18px; text-align: center;
          background: radial-gradient(120% 90% at 50% 0%, rgba(242,2,138,.28), transparent 70%); }
  .gav { position: relative; width: 104px; height: 104px; margin: 0 auto; border-radius: 50%; padding: 3px;
         background: linear-gradient(135deg, #ff2e93, #b04dff); box-shadow: 0 0 34px rgba(176,77,255,.45); }
  .gav img, .gav div { width: 100%; height: 100%; border-radius: 50%; object-fit: cover; display: flex;
         align-items: center; justify-content: center; background: #1d1530; font-size: 40px; font-weight: 900; }
  .gav .lock { position: absolute; right: -2px; bottom: -2px; width: 32px; height: 32px; border-radius: 50%;
         background: linear-gradient(135deg, #ff2e93, #b04dff); display: flex; align-items: center;
         justify-content: center; font-size: 15px; border: 3px solid #160f24; }
  .gname { margin-top: 14px; font-size: 22px; font-weight: 900; letter-spacing: -.3px; }
  .guser { margin-top: 3px; color: #e879f9; font-size: 14px; font-weight: 600; }
  .gmeta { margin-top: 10px; display: inline-flex; gap: 8px; flex-wrap: wrap; justify-content: center; }
  .chip { padding: 5px 11px; border-radius: 20px; font-size: 12.5px; font-weight: 700;
          background: rgba(255,255,255,.07); border: 1px solid rgba(255,255,255,.1); }
  .gbio { margin-top: 12px; color: rgba(255,255,255,.75); font-size: 14px; line-height: 1.55; white-space: pre-line; }
  .chat { padding: 6px 16px 18px; position: relative; }
  .chat h3 { font-size: 11.5px; letter-spacing: 1.2px; color: rgba(255,255,255,.45); margin: 8px 4px 10px; }
  .msg { display: flex; gap: 9px; margin-bottom: 10px; align-items: flex-end; }
  .msg .pic { width: 30px; height: 30px; border-radius: 50%; flex: 0 0 30px; object-fit: cover;
              background: #2a2040; display: flex; align-items: center; justify-content: center;
              font-size: 13px; font-weight: 800; }
  .bub { max-width: 80%; padding: 8px 12px 9px; border-radius: 18px 18px 18px 6px;
         background: linear-gradient(180deg, #1f1a2e, #1a1626); border: 1px solid rgba(255,255,255,.07); }
  .bub b { display: block; font-size: 12px; color: #e879f9; margin-bottom: 2px; }
  .bub span { font-size: 14px; line-height: 1.4; word-wrap: break-word; }
  .bub i { color: rgba(255,255,255,.6); font-style: normal; }
  .blurwrap { position: relative; padding: 8px 16px 20px; min-height: 230px; }
  .fake { filter: blur(7px); opacity: .9; }
  .fake div { height: 36px; border-radius: 18px; margin: 9px 0; background: rgba(255,255,255,.1); }
  .fake div.r { margin-left: auto; background: rgba(139,92,246,.5); }
  .lockmsg { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center;
             justify-content: center; text-align: center; padding: 20px 30px; }
  .lockmsg .ic { width: 54px; height: 54px; border-radius: 50%; display: flex; align-items: center;
                 justify-content: center; font-size: 24px; background: linear-gradient(135deg, #ff2e93, #b04dff);
                 box-shadow: 0 0 28px rgba(242,2,138,.45); }
  .lockmsg b { margin-top: 12px; font-size: 16px; }
  .lockmsg p { margin-top: 5px; color: rgba(255,255,255,.6); font-size: 13.5px; line-height: 1.5; }
  .more { text-align: center; color: rgba(255,255,255,.5); font-size: 12.5px; padding: 2px 0 6px; }
</style>
</head>
<body>
<?php gs_brand(); ?>

<div class="card">
<?php if (!$group): ?>
  <div class="empty">
    <h2>Group not found</h2>
    <p>This group may have been deleted or the link is wrong.</p>
  </div>
<?php else: ?>
  <div class="gtop">
    <div class="gav">
      <?php if ($avatar !== ''): ?>
        <img src="<?= gs_e($avatar) ?>" alt="" onerror="this.style.display='none';this.nextElementSibling.style.display='flex'">
        <div style="display:none"><?= gs_e($initial) ?></div>
      <?php else: ?>
        <div><?= gs_e($initial) ?></div>
      <?php endif; ?>
      <?php if ($isPrivate): ?><span class="lock">🔒</span><?php endif; ?>
    </div>
    <div class="gname"><?= gs_e($name) ?></div>
    <?php if ($uname !== ''): ?><div class="guser">@<?= gs_e($uname) ?></div><?php endif; ?>
    <div class="gmeta">
      <span class="chip">👥 <?= gs_e(gs_count($members)) ?> member<?= $members === 1 ? '' : 's' ?></span>
      <span class="chip"><?= $isPrivate ? '🔒 Private group' : '🌐 Public group' ?></span>
      <?php if ((int) ($group['join_fee'] ?? 0) > 0): ?>
        <span class="chip">🪙 <?= (int) $group['join_fee'] ?> coins to join</span>
      <?php endif; ?>
    </div>
    <?php if ($bio !== ''): ?><div class="gbio"><?= gs_e($bio) ?></div><?php endif; ?>
  </div>

  <?php if ($isPrivate): ?>
    <div class="blurwrap">
      <div class="fake">
        <div style="width:62%"></div><div class="r" style="width:44%"></div>
        <div style="width:78%"></div><div style="width:50%"></div>
        <div class="r" style="width:66%"></div>
      </div>
      <div class="lockmsg">
        <div class="ic">🔒</div>
        <b>This is a private group</b>
        <p>Only members can see the chat. Open Goreto and ask to join.</p>
      </div>
    </div>
  <?php elseif ($messages): ?>
    <div class="chat">
      <h3>RECENT MESSAGES</h3>
      <?php foreach ($messages as $m):
          $sender = $m['sender'] ?: 'Member';
          $pic = gs_user_pic($m['pic'] ?? '');
          $t = $m['type'];
          $body = $t === 'image' ? '<i>📷 Photo</i>'
              : ($t === 'video' ? '<i>🎬 Video</i>'
              : ($t === 'audio' ? '<i>🎤 Voice message</i>'
              : gs_e(mb_strimwidth((string) $m['message'], 0, 220, '…'))));
      ?>
      <div class="msg">
        <?php if ($pic !== ''): ?>
          <img class="pic" src="<?= gs_e($pic) ?>" alt="" loading="lazy">
        <?php else: ?>
          <div class="pic"><?= gs_e(mb_strtoupper(mb_substr($sender, 0, 1))) ?></div>
        <?php endif; ?>
        <div class="bub"><b><?= gs_e($sender) ?></b><span><?= $body ?></span></div>
      </div>
      <?php endforeach; ?>
      <div class="more">Open Goreto to see the full chat</div>
    </div>
  <?php else: ?>
    <div class="empty" style="padding:26px 24px 30px">
      <p>No messages yet. Be the first to say hi!</p>
    </div>
  <?php endif; ?>
<?php endif; ?>
</div>

<?php gs_footer($group ? "group/$gid" : null, $group ? 'Open group in Goreto' : 'Open Goreto'); ?>
</body>
</html>
