<?php
require_once __DIR__ . '/_core.php';
require_once __DIR__ . '/_cascade.php';
require_once __DIR__ . '/_moderation.php';
admin_require_login();
$pageTitle = 'Moderation Queue';
$activeNav = 'moderation_queue';

/*
 * Unified content-moderation queue.
 *  - Merges user_reports, post_reports and sound_reports into one list
 *  - Shows what was reported: the post's photo/video and caption, both
 *    people (photo, name, username, ban state), where the report came from
 *    (live, group, call, comment) and how many other reports the target has
 *  - Flags CSAE / child-safety reports to the top (Google Play requirement)
 *  - 24-hour SLA badge (Nepal Social Media Directives 2080)
 *  - Actions: delete post, ban / unban user, resolve, dismiss
 *  - Live-stream moderation: force-end an active stream
 */

const MQ_TABLES = ['user' => 'user_reports', 'post' => 'post_reports', 'sound' => 'sound_reports'];

function mq_h($s): string
{
    return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
}

function csae_expr(string $col): string
{
    return "($col LIKE '%CSAE%' OR $col LIKE '%child%' OR $col LIKE '%exploitation%' OR $col LIKE '%underage%')";
}

function mq_set_status(PDO $pdo, string $table, int $rid, string $status): void
{
    try {
        $pdo->prepare("UPDATE `$table` SET status=?, updated_at=NOW() WHERE id=?")->execute([$status, $rid]);
    } catch (Throwable $e) {
        // post_reports has no updated_at column
        $pdo->prepare("UPDATE `$table` SET status=? WHERE id=?")->execute([$status, $rid]);
    }
}

/** User id the report is about (post owner for post/sound reports). */
function mq_target_user(PDO $pdo, string $src, int $rid): int
{
    if ($src === 'sound') {
        $q = "SELECT post_user_id FROM sound_reports WHERE id=?";
    } elseif ($src === 'post') {
        $q = "SELECT p.user_id FROM post_reports r JOIN posts p ON p.id = r.post_id WHERE r.id=?";
    } else {
        $q = "SELECT reported_id FROM user_reports WHERE id=?";
    }
    $st = $pdo->prepare($q);
    $st->execute([$rid]);
    return (int) ($st->fetchColumn() ?: 0);
}

function mq_media_url(?string $raw): string
{
    $raw = trim((string) $raw);
    if ($raw === '') return '';
    if (preg_match('~^https?://~i', $raw)) return $raw;
    return 'https://goreto.org/ekloadmin/api/v1/' . ltrim($raw, '/');
}

function mq_avatar(?string $raw): string
{
    $raw = trim((string) $raw);
    if ($raw === '') return '';
    if (preg_match('~^https?://~i', $raw)) return $raw;
    return 'https://goreto.org/ekloadmin/' . ltrim($raw, '/');
}

// ── AJAX actions ───────────────────────────────────────────────────────────
if (isset($_GET['ajax'])) {
    header('Content-Type: application/json');
    $act = $_GET['ajax'];
    $rid = (int) ($_POST['report_id'] ?? 0);
    $src = $_POST['source'] ?? 'user';
    if (!isset(MQ_TABLES[$src])) $src = 'user';
    $table = MQ_TABLES[$src];

    try {
        if ($act === 'resolve' || $act === 'dismiss') {
            mq_set_status($pdo, $table, $rid, $act === 'resolve' ? 'resolved' : 'dismissed');
            echo json_encode(['status' => 'success', 'message' => $act === 'resolve' ? 'Resolved' : 'Dismissed']);
            exit;
        }

        if ($act === 'delete_post') {
            $st = $pdo->prepare("SELECT post_id FROM `$table` WHERE id=?");
            $st->execute([$rid]);
            $postId = (int) ($st->fetchColumn() ?: 0);
            if ($postId > 0) {
                // Clears every table that references this post as well.
                cascade_delete_post($pdo, $postId);
            }
            mq_set_status($pdo, $table, $rid, 'resolved');
            // Other open reports about the same post are settled by this too.
            if ($postId > 0) {
                foreach (MQ_TABLES as $t) {
                    try {
                        $pdo->prepare("UPDATE `$t` SET status='resolved' WHERE post_id=? AND status='pending'")->execute([$postId]);
                    } catch (Throwable $e) {}
                }
            }
            echo json_encode(['status' => 'success', 'message' => "Post #$postId deleted"]);
            exit;
        }

        if ($act === 'ban_user' || $act === 'unban_user') {
            $target = mq_target_user($pdo, $src, $rid);
            if ($target <= 0) {
                echo json_encode(['status' => 'error', 'message' => 'No user is attached to this report']);
                exit;
            }
            if ($act === 'ban_user') {
                $reason = mod_reason_from_post($_POST, 'Content policy violation');
                $sent = mod_ban_user($pdo, $target, $reason);
                mq_set_status($pdo, $table, $rid, 'resolved');
                echo json_encode(['status' => 'success',
                    'message' => "User #$target banned ($reason)" . ($sent ? ' · user notified' : ' · notification failed')]);
            } else {
                $sent = mod_unban_user($pdo, $target);
                echo json_encode(['status' => 'success',
                    'message' => "User #$target unbanned" . ($sent ? ' · user notified' : ' · notification failed')]);
            }
            exit;
        }

        if ($act === 'force_end_live') {
            $uid = (int) ($_POST['user_id'] ?? 0);
            if ($uid > 0) {
                $pdo->prepare("DELETE FROM live_streams WHERE user_id=?")->execute([$uid]);
                try {
                    admin_send_notification($pdo, [
                        'target'    => 'user',
                        'user_id'   => $uid,
                        'title'     => 'Live stream ended',
                        'body'      => 'Your live stream was ended by a moderator for violating our content policy.',
                        'type'      => 'force_end_live',
                        'important' => true,
                    ]);
                } catch (Throwable $e) {}
            }
            echo json_encode(['status' => 'success', 'message' => 'Stream ended']);
            exit;
        }

        echo json_encode(['status' => 'error', 'message' => 'Unknown action']);
        exit;
    } catch (Throwable $e) {
        echo json_encode(['status' => 'error', 'message' => $e->getMessage()]);
        exit;
    }
}

// ── Load reports ────────────────────────────────────────────────────────────
$filter = in_array($_GET['filter'] ?? '', ['pending', 'csae', 'all'], true) ? $_GET['filter'] : 'pending';
$statusCond = $filter === 'all' ? "1=1" : "status = 'pending'";

$err = '';
$rows = [];
$queries = [
    'user' => "SELECT 'user' AS source, id AS rid, reporter_id, reported_id AS target_user_id, post_id,
                      reason, details, image_url, status, report_type AS rtype, created_at
               FROM user_reports WHERE $statusCond",
    'post' => "SELECT 'post' AS source, r.id AS rid, r.reporter_id, p.user_id AS target_user_id, r.post_id,
                      r.reason, r.details, NULL AS image_url, r.status, 'post' AS rtype, r.created_at
               FROM post_reports r LEFT JOIN posts p ON p.id = r.post_id WHERE r.$statusCond",
    'sound' => "SELECT 'sound' AS source, id AS rid, reporter_id, post_user_id AS target_user_id, post_id,
                      CONCAT(reason, IF(sound_name <> '', CONCAT(' (sound: ', sound_name, ')'), '')) AS reason,
                      details, NULL AS image_url, status, 'sound' AS rtype, created_at
               FROM sound_reports WHERE $statusCond",
];
foreach ($queries as $q) {
    try {
        // rid, not id: the post query joins posts, so a bare id is ambiguous.
        foreach ($pdo->query($q . ' ORDER BY rid DESC LIMIT 300')->fetchAll(PDO::FETCH_ASSOC) as $r) $rows[] = $r;
    } catch (Throwable $e) {
        $err .= $e->getMessage() . ' ';
    }
}

foreach ($rows as &$r) {
    $txt = strtolower(($r['reason'] ?? '') . ' ' . ($r['details'] ?? ''));
    $r['is_csae'] = preg_match('/csae|child|exploitation|underage/', $txt) ? 1 : 0;
}
unset($r);
if ($filter === 'csae') $rows = array_values(array_filter($rows, fn($r) => $r['is_csae']));
usort($rows, function ($a, $b) {
    if ($a['is_csae'] !== $b['is_csae']) return $b['is_csae'] <=> $a['is_csae'];
    return strcmp($a['created_at'], $b['created_at']); // oldest first: SLA order
});

// People and posts in one go each.
$userIds = [];
$postIds = [];
foreach ($rows as $r) {
    foreach (['reporter_id', 'target_user_id'] as $k) if ((int) $r[$k] > 0) $userIds[(int) $r[$k]] = true;
    if ((int) $r['post_id'] > 0) $postIds[(int) $r['post_id']] = true;
}
$users = [];
if ($userIds) {
    $in = implode(',', array_keys($userIds));
    try {
        foreach ($pdo->query("SELECT id, name, username, profile_pic, email, gender, is_banned, ban_reason,
                                     nsfw_strikes, created_at FROM users WHERE id IN ($in)")->fetchAll(PDO::FETCH_ASSOC) as $u) {
            $users[(int) $u['id']] = $u;
        }
    } catch (Throwable $e) {
        $err .= $e->getMessage() . ' ';
    }
}
$posts = [];
if ($postIds) {
    $in = implode(',', array_keys($postIds));
    try {
        foreach ($pdo->query("SELECT id, user_id, type, caption, file_url, thumbnail_url, likes_count, comments_count,
                                     view_count, created_at FROM posts WHERE id IN ($in)")->fetchAll(PDO::FETCH_ASSOC) as $p) {
            $posts[(int) $p['id']] = $p;
        }
    } catch (Throwable $e) {
        $err .= $e->getMessage() . ' ';
    }
}
// How often each target has been reported overall.
$reportCounts = [];
if ($userIds) {
    $in = implode(',', array_keys($userIds));
    try {
        foreach ($pdo->query("SELECT uid, COUNT(*) c FROM (
                SELECT reported_id AS uid FROM user_reports WHERE reported_id IN ($in)
                UNION ALL SELECT p.user_id FROM post_reports r JOIN posts p ON p.id = r.post_id WHERE p.user_id IN ($in)
                UNION ALL SELECT post_user_id FROM sound_reports WHERE post_user_id IN ($in)
            ) x GROUP BY uid")->fetchAll(PDO::FETCH_ASSOC) as $c) {
            $reportCounts[(int) $c['uid']] = (int) $c['c'];
        }
    } catch (Throwable $e) {}
}

// Active live streams
$lives = [];
try {
    $lives = $pdo->query("SELECT user_id, user_name, avatar, viewer_count, started_at
                          FROM live_streams ORDER BY started_at DESC LIMIT 100")->fetchAll(PDO::FETCH_ASSOC);
} catch (Throwable $e) {}

$pendingCount = 0;
$csaeCount = 0;
foreach ($rows as $r) {
    if ($r['status'] === 'pending') $pendingCount++;
    if ($r['is_csae'] && $r['status'] === 'pending') $csaeCount++;
}

/** Report origin from the "[Where] ..." prefix the app writes, or the type. */
function mq_origin(array $r): string
{
    $d = (string) ($r['details'] ?? '');
    if (preg_match('/^\[([^\]]{2,60})\]/', $d, $m)) return $m[1];
    if (stripos($d, 'Comment ') === 0) return 'Comment';
    if (stripos($d, 'Group "') === 0) return 'Group chat';
    if ($r['source'] === 'sound') return 'Sound';
    if ($r['source'] === 'post' || (int) $r['post_id'] > 0) return 'Post';
    if (($r['rtype'] ?? '') === 'system') return 'App feedback';
    return 'Profile';
}

/** Preselects a ban reason that matches what was reported. */
function mq_suggest_reason(array $r): string
{
    $t = strtolower(($r['reason'] ?? '') . ' ' . ($r['details'] ?? ''));
    $map = [
        'underage' => 'underage', 'child' => 'underage', 'csae' => 'underage',
        'nud' => 'nudity', 'sex' => 'nudity', 'inappropriate' => 'nudity',
        'harass' => 'harassment', 'bully' => 'harassment',
        'hate' => 'hate', 'violen' => 'violence', 'threat' => 'violence',
        'scam' => 'scam', 'fraud' => 'scam', 'spam' => 'spam',
        'fake' => 'fake', 'impersonat' => 'fake',
    ];
    foreach ($map as $needle => $key) {
        if (strpos($t, $needle) !== false) return $key;
    }
    return '';
}

function mq_reason_label(string $reason): string
{
    $reason = trim($reason);
    if ($reason === '') return 'No reason given';
    return ucfirst(str_replace('_', ' ', $reason));
}

function mq_person(?array $u, int $id, string $role, array $reportCounts): string
{
    if ($id <= 0) {
        return '<div class="mq-person"><div class="mq-av">?</div><div><div class="mq-role">' . mq_h($role) .
            '</div><div class="mq-pname">—</div></div></div>';
    }
    $name = $u['name'] ?? ('User #' . $id);
    $pic = mq_avatar($u['profile_pic'] ?? '');
    $av = $pic !== ''
        ? '<img class="mq-av" src="' . mq_h($pic) . '" alt="" loading="lazy">'
        : '<div class="mq-av">' . mq_h(mb_strtoupper(mb_substr($name, 0, 1))) . '</div>';
    $tags = '';
    if (!$u) $tags .= '<span class="badge danger">account deleted</span>';
    if (!empty($u['is_banned'])) $tags .= '<span class="badge danger" title="' . mq_h($u['ban_reason'] ?? '') . '">BANNED</span>';
    if ($role === 'Reported' && !empty($reportCounts[$id]) && $reportCounts[$id] > 1) {
        $tags .= '<span class="badge warn">' . (int) $reportCounts[$id] . ' reports total</span>';
    }
    if ((int) ($u['nsfw_strikes'] ?? 0) > 0) $tags .= '<span class="badge warn">' . (int) $u['nsfw_strikes'] . ' NSFW strikes</span>';
    $uname = !empty($u['username']) ? '@' . $u['username'] : '';
    return '<div class="mq-person">' . $av . '<div style="min-width:0">' .
        '<div class="mq-role">' . mq_h($role) . '</div>' .
        '<div class="mq-pname"><a href="users.php?edit=' . $id . '" target="_blank">' . mq_h($name) . '</a> ' .
        '<span class="mq-sub">' . mq_h($uname) . ' · #' . $id . '</span></div>' .
        '<div class="mq-sub">' . mq_h($u['email'] ?? '') .
        (!empty($u['created_at']) ? ' · joined ' . mq_h(substr($u['created_at'], 0, 10)) : '') .
        ' · <a href="https://goreto.org/profile.php?id=' . $id . '" target="_blank">public profile ↗</a></div>' .
        ($tags ? '<div style="margin-top:4px">' . $tags . '</div>' : '') .
        '</div></div>';
}

require __DIR__ . '/_layout_header.php';
?>
<style>
  .mq-tabs { display:flex; gap:8px; margin-bottom:16px; flex-wrap:wrap; }
  .mq-tab { padding:8px 14px; border-radius:8px; background:#1c1c28; color:#bbb; text-decoration:none; font-size:13px; border:1px solid #2a2a3a; }
  .mq-tab.active { background:#D946EF; color:#fff; border-color:#D946EF; }
  .mq-card { background:#15151f; border:1px solid #262636; border-radius:14px; padding:16px; margin-bottom:14px; }
  .mq-card.csae { border-color:#ff2d55; box-shadow:0 0 0 1px #ff2d5544; }
  .mq-card.done { opacity:.45; }
  .mq-head { display:flex; justify-content:space-between; gap:10px; flex-wrap:wrap; align-items:flex-start; }
  .mq-reason { font-weight:800; color:#fff; font-size:16px; }
  .mq-meta { color:#8a8aa0; font-size:12px; margin-top:5px; display:flex; gap:6px; flex-wrap:wrap; align-items:center; }
  .mq-details { color:#e6e6f0; font-size:13.5px; margin-top:10px; white-space:pre-wrap; word-break:break-word;
                background:#0e0e16; border:1px solid #23233a; border-radius:10px; padding:10px 12px; }
  .mq-details b { color:#8a8aa0; font-weight:600; font-size:11.5px; display:block; margin-bottom:3px; letter-spacing:.4px; }
  .mq-grid { display:grid; grid-template-columns: 1fr 1fr; gap:10px; margin-top:12px; }
  @media (max-width: 760px) { .mq-grid { grid-template-columns: 1fr; } }
  .mq-person { display:flex; gap:10px; align-items:flex-start; background:#0e0e16; border:1px solid #23233a; border-radius:10px; padding:10px; }
  .mq-av { width:44px; height:44px; flex:0 0 44px; border-radius:50%; object-fit:cover; background:#2a2040;
           display:flex; align-items:center; justify-content:center; font-weight:800; color:#fff; }
  .mq-role { color:#8a8aa0; font-size:10.5px; text-transform:uppercase; letter-spacing:.8px; font-weight:700; }
  .mq-pname { color:#fff; font-weight:700; font-size:14px; }
  .mq-pname a { color:#fff; text-decoration:none; }
  .mq-pname a:hover { text-decoration:underline; }
  .mq-sub { color:#8a8aa0; font-size:12px; font-weight:400; word-break:break-all; }
  .mq-sub a { color:#c4a6ff; text-decoration:none; }
  .mq-post { display:flex; gap:12px; margin-top:12px; background:#0e0e16; border:1px solid #23233a; border-radius:10px; padding:10px; }
  .mq-post .media { width:170px; flex:0 0 170px; }
  .mq-post img, .mq-post video { width:170px; max-height:300px; object-fit:contain; border-radius:8px; background:#000; display:block; }
  .mq-post .cap { color:#e6e6f0; font-size:13.5px; white-space:pre-wrap; word-break:break-word; }
  .mq-shot { margin-top:10px; max-width:240px; border-radius:8px; display:block; }
  .badge { display:inline-block; padding:2px 8px; border-radius:20px; font-size:11px; font-weight:700; margin-right:4px; }
  .badge.csae, .badge.danger { background:#ff2d55; color:#fff; }
  .badge.warn { background:#7a4b00; color:#ffd89a; }
  .badge.sla-ok { background:#1f7a3f; color:#fff; }
  .badge.sla-over { background:#b30000; color:#fff; }
  .badge.src { background:#3b2a5a; color:#e3d4ff; }
  .badge.status { background:#333; color:#ddd; }
  .mq-actions { display:flex; gap:8px; margin-top:14px; flex-wrap:wrap; align-items:center; }
  .mq-btn { padding:8px 13px; border:none; border-radius:8px; font-size:12.5px; cursor:pointer; font-weight:700; text-decoration:none; display:inline-block; }
  .mq-btn.del { background:#b30000; color:#fff; }
  .mq-btn.ban { background:#ff6b00; color:#fff; }
  .mq-btn.unban { background:#2563eb; color:#fff; }
  .mq-btn.resolve { background:#1f7a3f; color:#fff; }
  .mq-btn.dismiss { background:#3a3a4a; color:#ddd; }
  .mq-btn.link { background:#23233a; color:#ddd; }
  .mq-btn:disabled { opacity:.5; cursor:default; }
  .mq-result { color:#1fd17a; font-weight:700; font-size:13px; }
  .mq-banbox { flex-basis:100%; background:#1e1208; border:1px solid #7a3d00; border-radius:10px; padding:10px; }
  .mq-section-title { color:#fff; font-size:18px; font-weight:800; margin:24px 0 12px; }
</style>

<div style="max-width:1050px;">
  <h1 style="color:#fff;font-size:24px;font-weight:800;margin-bottom:4px;">Moderation Queue</h1>
  <p style="color:#8a8aa0;font-size:13px;margin-bottom:16px;">
    Every report from the app: posts, reels, profiles, live streams, calls, groups, comments and sounds.
    CSAE reports come first. Target: act on every report within <strong>24 hours</strong>.
  </p>

  <?php if ($err): ?>
    <div style="background:#3a0000;color:#ffb3b3;padding:10px 14px;border-radius:8px;margin-bottom:12px;font-size:13px;">
      <?= mq_h($err) ?>
    </div>
  <?php endif; ?>

  <div class="mq-tabs">
    <a class="mq-tab <?= $filter === 'pending' ? 'active' : '' ?>" href="?filter=pending">Pending (<?= $pendingCount ?>)</a>
    <a class="mq-tab <?= $filter === 'csae' ? 'active' : '' ?>" href="?filter=csae">⚠ CSAE (<?= $csaeCount ?>)</a>
    <a class="mq-tab <?= $filter === 'all' ? 'active' : '' ?>" href="?filter=all">All (incl. handled)</a>
  </div>

  <?php if (empty($rows)): ?>
    <div class="mq-card"><span style="color:#8a8aa0;">No reports in this view. 🎉</span></div>
  <?php endif; ?>

  <?php foreach ($rows as $r):
      $src = $r['source'];
      $rid = (int) $r['rid'];
      $isCsae = (bool) $r['is_csae'];
      $hoursOld = max(0, (time() - strtotime($r['created_at'])) / 3600);
      $overdue = $r['status'] === 'pending' && $hoursOld > 24;
      $target = (int) $r['target_user_id'];
      $tUser = $users[$target] ?? null;
      $post = (int) $r['post_id'] > 0 ? ($posts[(int) $r['post_id']] ?? null) : null;
      $age = $hoursOld < 1 ? round($hoursOld * 60) . ' min' : ($hoursOld < 48 ? round($hoursOld, 1) . ' h' : round($hoursOld / 24) . ' days');
      $details = trim((string) ($r['details'] ?? ''));
      ?>
    <div class="mq-card <?= $isCsae ? 'csae' : '' ?>" id="rep-<?= mq_h($src) ?>-<?= $rid ?>">
      <div class="mq-head">
        <div>
          <div class="mq-reason">
            <?php if ($isCsae): ?><span class="badge csae">CSAE</span><?php endif; ?>
            <?= mq_h(mq_reason_label((string) $r['reason'])) ?>
          </div>
          <div class="mq-meta">
            <span class="badge src"><?= mq_h(mq_origin($r)) ?></span>
            <span class="badge status"><?= mq_h($r['status']) ?></span>
            <?php if ($r['status'] === 'pending'): ?>
              <span class="badge <?= $overdue ? 'sla-over' : 'sla-ok' ?>"><?= $overdue ? 'OVERDUE' : 'SLA' ?> · <?= mq_h($age) ?> old</span>
            <?php endif; ?>
            <span>Report #<?= mq_h($src) ?>-<?= $rid ?> · <?= mq_h($r['created_at']) ?></span>
          </div>
        </div>
      </div>

      <?php if ($details !== ''): ?>
        <div class="mq-details"><b>WHAT THE REPORTER WROTE</b><?= mq_h($details) ?></div>
      <?php endif; ?>
      <?php if (!empty($r['image_url'])): ?>
        <a href="<?= mq_h(mq_media_url($r['image_url'])) ?>" target="_blank"><img class="mq-shot" src="<?= mq_h(mq_media_url($r['image_url'])) ?>" alt="Screenshot"></a>
      <?php endif; ?>

      <?php if ((int) $r['post_id'] > 0): ?>
        <div class="mq-post">
          <?php if ($post):
              $file = mq_media_url($post['file_url'] ?? '');
              $thumb = mq_media_url($post['thumbnail_url'] ?? '');
              $isVideo = in_array(strtolower((string) $post['type']), ['video', 'reel'], true)
                  || preg_match('/\.(mp4|mov|m4v|webm)(\?|$)/i', $file);
              ?>
            <div class="media">
              <?php if ($file === ''): ?>
                <div class="mq-sub">No media</div>
              <?php elseif ($isVideo): ?>
                <video src="<?= mq_h($file) ?>" <?= $thumb ? 'poster="' . mq_h($thumb) . '"' : '' ?> controls preload="none" playsinline></video>
              <?php else: ?>
                <a href="<?= mq_h($file) ?>" target="_blank"><img src="<?= mq_h($file) ?>" alt="" loading="lazy"></a>
              <?php endif; ?>
            </div>
            <div style="min-width:0">
              <div class="mq-role">Reported <?= mq_h($post['type']) ?> · Post #<?= (int) $post['id'] ?></div>
              <div class="cap" style="margin-top:4px"><?= trim((string) $post['caption']) !== '' ? mq_h($post['caption']) : '<span class="mq-sub">No caption</span>' ?></div>
              <div class="mq-sub" style="margin-top:6px">
                ❤ <?= (int) $post['likes_count'] ?> · 💬 <?= (int) $post['comments_count'] ?> · 👁 <?= (int) $post['view_count'] ?>
                · posted <?= mq_h($post['created_at']) ?>
                · <a href="https://goreto.org/post.php?id=<?= (int) $post['id'] ?>" target="_blank">open post ↗</a>
                <?php if ($file): ?> · <a href="<?= mq_h($file) ?>" target="_blank">open file ↗</a><?php endif; ?>
              </div>
            </div>
          <?php else: ?>
            <div class="mq-sub">Post #<?= (int) $r['post_id'] ?> no longer exists (already deleted).</div>
          <?php endif; ?>
        </div>
      <?php endif; ?>

      <div class="mq-grid">
        <?= mq_person($tUser, $target, 'Reported', $reportCounts) ?>
        <?= mq_person($users[(int) $r['reporter_id']] ?? null, (int) $r['reporter_id'], 'Reported by', $reportCounts) ?>
      </div>

      <div class="mq-actions" data-src="<?= mq_h($src) ?>" data-rid="<?= $rid ?>">
        <?php if ($post): ?>
          <button class="mq-btn del" data-act="delete_post" data-confirm="Delete post #<?= (int) $post['id'] ?> for everyone? This cannot be undone.">Delete post</button>
        <?php endif; ?>
        <?php if ($target > 0 && $tUser): ?>
          <?php if (!empty($tUser['is_banned'])): ?>
            <button class="mq-btn unban" data-act="unban_user" data-confirm="Unban <?= mq_h($tUser['name'] ?? ('#' . $target)) ?>?">Unban user</button>
          <?php else: ?>
            <button class="mq-btn ban" data-toggle-ban>Ban user…</button>
          <?php endif; ?>
          <a class="mq-btn link" href="users.php?edit=<?= $target ?>" target="_blank">Open user</a>
        <?php endif; ?>
        <?php if ($r['status'] === 'pending' || $r['status'] === 'reviewed'): ?>
          <button class="mq-btn resolve" data-act="resolve">Resolve</button>
          <button class="mq-btn dismiss" data-act="dismiss">Dismiss</button>
        <?php endif; ?>
        <span class="mq-result"></span>
        <?php if ($target > 0 && $tUser && empty($tUser['is_banned'])): ?>
          <div class="mq-banbox" hidden>
            <div class="mq-role" style="margin-bottom:6px">Ban <?= mq_h($tUser['name'] ?? ('#' . $target)) ?> · the reason is sent to them</div>
            <div style="display:flex;gap:8px;flex-wrap:wrap">
              <?= mod_reason_picker(mq_suggest_reason($r)) ?>
              <button class="mq-btn ban" data-act="ban_user">Confirm ban</button>
            </div>
          </div>
        <?php endif; ?>
      </div>
    </div>
  <?php endforeach; ?>

  <div class="mq-section-title">Live Streams</div>
  <?php if (empty($lives)): ?>
    <div class="mq-card"><span style="color:#8a8aa0;">No active live streams.</span></div>
  <?php endif; ?>
  <?php foreach ($lives as $lv): ?>
    <div class="mq-card" id="live-<?= (int) $lv['user_id'] ?>">
      <div class="mq-head">
        <div class="mq-person" style="border:none;padding:0;background:none">
          <?php $lp = mq_avatar($lv['avatar'] ?? ''); ?>
          <?php if ($lp): ?><img class="mq-av" src="<?= mq_h($lp) ?>" alt=""><?php else: ?><div class="mq-av">L</div><?php endif; ?>
          <div>
            <div class="mq-pname"><a href="users.php?edit=<?= (int) $lv['user_id'] ?>" target="_blank"><?= mq_h($lv['user_name'] ?? ('User #' . $lv['user_id'])) ?></a></div>
            <div class="mq-sub">User #<?= (int) $lv['user_id'] ?> · <?= (int) ($lv['viewer_count'] ?? 0) ?> viewers · started <?= mq_h($lv['started_at'] ?? '') ?></div>
          </div>
        </div>
        <button class="mq-btn del" data-live="<?= (int) $lv['user_id'] ?>">Force end</button>
      </div>
    </div>
  <?php endforeach; ?>
</div>

<script>
(function () {
  function post(act, data) {
    var fd = new FormData();
    Object.keys(data).forEach(function (k) { fd.append(k, data[k]); });
    return fetch('?ajax=' + act, { method: 'POST', body: fd, credentials: 'same-origin' })
      .then(function (r) { return r.json(); });
  }
  document.addEventListener('click', function (e) {
    var tog = e.target.closest('button[data-toggle-ban]');
    if (tog) {
      var bb = tog.closest('.mq-actions').querySelector('.mq-banbox');
      if (bb) bb.hidden = !bb.hidden;
      return;
    }
    var btn = e.target.closest('button[data-act]');
    if (btn) {
      var box = btn.closest('.mq-actions');
      var data = { report_id: box.dataset.rid, source: box.dataset.src };
      if (btn.dataset.confirm && !confirm(btn.dataset.confirm)) return;
      if (btn.dataset.act === 'ban_user') {
        var sel = box.querySelector('select[name=ban_preset]');
        var note = box.querySelector('input[name=ban_reason]');
        if (!sel.value) { alert('Choose a ban reason first.'); sel.focus(); return; }
        data.ban_preset = sel.value;
        data.ban_reason = note.value;
        if (!confirm('Ban this user? They will be signed out and told the reason.')) return;
      }
      btn.disabled = true;
      post(btn.dataset.act, data).then(function (d) {
        if (d.status === 'success') {
          box.querySelectorAll('button').forEach(function (b) { b.disabled = true; });
          box.querySelector('.mq-result').textContent = '✓ ' + (d.message || 'Done');
          if (btn.dataset.act !== 'unban_user') box.closest('.mq-card').classList.add('done');
        } else {
          btn.disabled = false;
          alert('Error: ' + (d.message || 'Unknown'));
        }
      }).catch(function () { btn.disabled = false; alert('Network error.'); });
      return;
    }
    var live = e.target.closest('button[data-live]');
    if (live) {
      if (!confirm('Force-end this live stream?')) return;
      live.disabled = true;
      post('force_end_live', { user_id: live.dataset.live }).then(function (d) {
        if (d.status === 'success') {
          live.outerHTML = '<span class="mq-result">✓ ended</span>';
        } else { live.disabled = false; alert('Error: ' + (d.message || 'Unknown')); }
      }).catch(function () { live.disabled = false; alert('Network error.'); });
    }
  });
})();
</script>

<?php require __DIR__ . '/_layout_footer.php'; ?>
