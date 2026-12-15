<?php
require_once __DIR__ . '/_core.php';
require_once __DIR__ . '/_moderation.php';
admin_require_login();
$pageTitle = 'NSFW Review';
$activeNav = 'nsfw_review';

function nr_h($s): string
{
    return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
}

$flash = '';
$flashErr = false;
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $uid = (int) ($_POST['user_id'] ?? 0);
    $act = $_POST['act'] ?? '';
    if ($uid > 0) {
        try {
            if ($act === 'give_chance') {
                // Unblock uploads, count the chance, reset strikes, clear flags.
                $pdo->prepare('UPDATE users SET upload_blocked=0, nsfw_chances_given=nsfw_chances_given+1, nsfw_strikes=0 WHERE id=?')->execute([$uid]);
                $pdo->prepare("UPDATE nsfw_violations SET status='cleared' WHERE user_id=? AND status IN ('flagged','pending')")->execute([$uid]);
                $sent = mod_notify($pdo, $uid, 'Uploads turned back on',
                    'You can post photos and videos again. Please follow the community guidelines: another violation can lead to a ban.',
                    'uploads_unblocked');
                $flash = "User #$uid: uploads re-enabled" . ($sent ? ' · user notified' : ' · notification failed');
            } elseif ($act === 'block_uploads') {
                $pdo->prepare('UPDATE users SET upload_blocked=1 WHERE id=?')->execute([$uid]);
                $sent = mod_notify($pdo, $uid, 'Uploads paused',
                    'Your uploads are paused because of content that breaks our community guidelines.',
                    'uploads_blocked');
                $flash = "User #$uid: uploads paused" . ($sent ? ' · user notified' : ' · notification failed');
            } elseif ($act === 'ban') {
                $reason = mod_reason_from_post($_POST, 'Nudity or sexual content');
                $sent = mod_ban_user($pdo, $uid, $reason);
                $pdo->prepare("UPDATE nsfw_violations SET status='banned' WHERE user_id=?")->execute([$uid]);
                $flash = "User #$uid banned ($reason)" . ($sent ? ' · user notified' : ' · notification failed');
            } elseif ($act === 'unban') {
                $sent = mod_unban_user($pdo, $uid);
                $flash = "User #$uid unbanned" . ($sent ? ' · user notified' : ' · notification failed');
            }
        } catch (Throwable $e) {
            $flash = 'Error: ' . $e->getMessage();
            $flashErr = true;
        }
    }
}

// ── Scanner health ──────────────────────────────────────────────────────────
// Uploads are checked by a local scanner. If it is down, uploads are let
// through unchecked, so make that impossible to miss.
$scannerUp = false;
$scannerInfo = '';
$ch = curl_init('http://127.0.0.1:8000/health');
curl_setopt_array($ch, [CURLOPT_RETURNTRANSFER => true, CURLOPT_TIMEOUT => 3, CURLOPT_CONNECTTIMEOUT => 2]);
$resp = curl_exec($ch);
$code = (int) curl_getinfo($ch, CURLINFO_HTTP_CODE);
curl_close($ch);
if ($resp !== false && $code === 200) {
    $scannerUp = true;
    $j = json_decode((string) $resp, true);
    $scannerInfo = is_array($j) ? trim(($j['model'] ?? '') . ' ' . ($j['version'] ?? '')) : '';
}

// ── Stats ───────────────────────────────────────────────────────────────────
$stats = ['total' => 0, 'users' => 0, 'today' => 0, 'week' => 0, 'blocked' => 0, 'banned' => 0];
$byType = [];
$byReason = [];
try {
    $r = $pdo->query("SELECT COUNT(*) total, COUNT(DISTINCT user_id) users,
                             SUM(created_at >= CURDATE()) today,
                             SUM(created_at >= NOW() - INTERVAL 7 DAY) week
                      FROM nsfw_violations")->fetch(PDO::FETCH_ASSOC);
    foreach (['total', 'users', 'today', 'week'] as $k) $stats[$k] = (int) ($r[$k] ?? 0);
    $stats['blocked'] = (int) $pdo->query("SELECT COUNT(*) FROM users WHERE upload_blocked=1")->fetchColumn();
    $stats['banned'] = (int) $pdo->query("SELECT COUNT(DISTINCT v.user_id) FROM nsfw_violations v JOIN users u ON u.id=v.user_id WHERE u.is_banned=1")->fetchColumn();
    $byType = $pdo->query("SELECT COALESCE(content_type,'unknown') t, COUNT(*) c FROM nsfw_violations GROUP BY t ORDER BY c DESC")->fetchAll(PDO::FETCH_KEY_PAIR);
    $byReason = $pdo->query("SELECT COALESCE(reason,'unknown') r, COUNT(*) c FROM nsfw_violations GROUP BY r ORDER BY c DESC LIMIT 8")->fetchAll(PDO::FETCH_KEY_PAIR);
} catch (Throwable $e) {}

// ── Users with violations ───────────────────────────────────────────────────
$rows = [];
try {
    $rows = $pdo->query("
        SELECT u.id, u.name, u.username, u.email, u.profile_pic, u.nsfw_strikes, u.is_banned, u.ban_reason,
               COALESCE(u.upload_blocked,0) AS upload_blocked,
               COALESCE(u.nsfw_chances_given,0) AS chances,
               COUNT(v.id) AS vcount,
               SUM(v.created_at >= NOW() - INTERVAL 7 DAY) AS v7,
               MIN(v.created_at) AS first_at, MAX(v.created_at) AS last_at,
               GROUP_CONCAT(DISTINCT v.content_type ORDER BY v.content_type SEPARATOR ', ') AS types
        FROM users u
        JOIN nsfw_violations v ON v.user_id = u.id
        GROUP BY u.id
        ORDER BY COALESCE(u.upload_blocked,0) DESC, u.is_banned ASC, vcount DESC, last_at DESC
    ")->fetchAll(PDO::FETCH_ASSOC);
} catch (Throwable $e) {}

$history = [];
$onlyUser = (int) ($_GET['user'] ?? 0);
try {
    $sql = "SELECT v.id, v.user_id, u.name, u.username, v.content_type, v.reason, v.details, v.status, v.created_at
            FROM nsfw_violations v LEFT JOIN users u ON u.id = v.user_id";
    if ($onlyUser > 0) {
        $st = $pdo->prepare("$sql WHERE v.user_id = ? ORDER BY v.created_at DESC LIMIT 300");
        $st->execute([$onlyUser]);
        $history = $st->fetchAll(PDO::FETCH_ASSOC);
    } else {
        $history = $pdo->query("$sql ORDER BY v.created_at DESC LIMIT 300")->fetchAll(PDO::FETCH_ASSOC);
    }
} catch (Throwable $e) {}

/** Short, readable version of the scanner's detections JSON. */
function nr_detections(?string $json): string
{
    $d = json_decode((string) $json, true);
    if (!is_array($d) || !$d) return trim((string) $json) !== '' ? mb_strimwidth((string) $json, 0, 160, '…') : '';
    $parts = [];
    foreach ($d as $k => $v) {
        if (is_array($v) && isset($v['class'])) {
            $parts[] = str_replace('_', ' ', strtolower($v['class'])) . (isset($v['score']) ? ' ' . round($v['score'] * 100) . '%' : '');
        } elseif (is_array($v) && isset($v['label'])) {
            $parts[] = $v['label'] . (isset($v['score']) ? ' ' . round($v['score'] * 100) . '%' : '');
        } elseif (!is_array($v)) {
            $parts[] = (is_string($k) ? "$k: " : '') . $v;
        }
        if (count($parts) >= 5) break;
    }
    return implode(', ', $parts);
}

include __DIR__ . '/_layout_header.php';
?>
<style>
  .nr-stats { display:grid; grid-template-columns:repeat(auto-fit,minmax(140px,1fr)); gap:10px; margin:12px 0 4px; }
  .nr-stat { background:#0e1526; border:1px solid #223a66; border-radius:12px; padding:12px; }
  .nr-stat b { display:block; font-size:24px; color:#fff; }
  .nr-stat span { color:#94a3b8; font-size:12px; }
  .nr-chip { display:inline-block; padding:3px 9px; border-radius:20px; background:#1e293b; color:#cbd5e1; font-size:12px; margin:3px 4px 0 0; }
  .nr-user { display:flex; gap:10px; align-items:center; }
  .nr-user img, .nr-user .ph { width:38px; height:38px; border-radius:50%; object-fit:cover; background:#334155;
                               display:flex; align-items:center; justify-content:center; color:#fff; font-weight:800; flex:0 0 38px; }
  .nr-ban { display:none; margin-top:8px; gap:6px; flex-wrap:wrap; }
  .nr-ban.open { display:flex; }
  .nr-alert { padding:12px 14px; border-radius:10px; margin-bottom:14px; font-size:14px; }
</style>

<?php if (!$scannerUp): ?>
  <div class="nr-alert" style="background:#450a0a;border:1px solid #b91c1c;color:#fecaca">
    <strong>⚠ The NSFW scanner is not running.</strong> Photos and videos are being published <strong>without</strong>
    an adult-content check, so nothing gets blocked automatically and this page stays empty.
  </div>
<?php else: ?>
  <div class="nr-alert" style="background:#052e16;border:1px solid #15803d;color:#bbf7d0">
    ✓ NSFW scanner is running<?= $scannerInfo ? ' · ' . nr_h($scannerInfo) : '' ?>. New posts, reels, stories and chat media are checked automatically.
  </div>
<?php endif; ?>

<?php if ($flash): ?>
  <div class="nr-alert" style="background:<?= $flashErr ? '#3a0000;color:#ffb3b3' : '#1e293b;color:#a7f3d0' ?>"><?= nr_h($flash) ?></div>
<?php endif; ?>

<div class="card">
  <h2 style="margin-top:0">NSFW overview</h2>
  <div class="nr-stats">
    <div class="nr-stat"><b><?= $stats['total'] ?></b><span>blocked uploads (all time)</span></div>
    <div class="nr-stat"><b><?= $stats['today'] ?></b><span>today</span></div>
    <div class="nr-stat"><b><?= $stats['week'] ?></b><span>last 7 days</span></div>
    <div class="nr-stat"><b><?= $stats['users'] ?></b><span>users with violations</span></div>
    <div class="nr-stat"><b><?= $stats['blocked'] ?></b><span>users with uploads paused</span></div>
    <div class="nr-stat"><b><?= $stats['banned'] ?></b><span>of them banned</span></div>
  </div>
  <?php if ($byType): ?>
    <div style="margin-top:10px;color:#94a3b8;font-size:13px">Where:
      <?php foreach ($byType as $t => $c): ?><span class="nr-chip"><?= nr_h($t) ?> · <?= (int) $c ?></span><?php endforeach; ?>
    </div>
  <?php endif; ?>
  <?php if ($byReason): ?>
    <div style="margin-top:6px;color:#94a3b8;font-size:13px">Why:
      <?php foreach ($byReason as $t => $c): ?><span class="nr-chip"><?= nr_h($t) ?> · <?= (int) $c ?></span><?php endforeach; ?>
    </div>
  <?php endif; ?>
</div>

<div class="card" style="margin-top:18px">
  <h2 style="margin-top:0">Users with violations</h2>
  <p style="color:#94a3b8">Each blocked upload is one violation and <strong>pauses all uploads</strong> for that user until you
    <strong>Give chance</strong>. "Chances" counts how many times the user has been forgiven. Every action notifies the user.</p>
  <?php if (!$rows): ?>
    <p style="color:#64748b">No violations recorded.</p>
  <?php else: ?>
  <table class="log-table">
    <thead><tr><th>User</th><th>Violations</th><th>Uploads</th><th>Chances</th><th>First / last</th><th>Account</th><th>Actions</th></tr></thead>
    <tbody>
    <?php foreach ($rows as $r):
        $uid = (int) $r['id'];
        $pic = trim((string) $r['profile_pic']);
        if ($pic !== '' && !preg_match('~^https?://~i', $pic)) $pic = 'https://goreto.org/ekloadmin/' . ltrim($pic, '/');
        ?>
      <tr>
        <td>
          <div class="nr-user">
            <?php if ($pic): ?><img src="<?= nr_h($pic) ?>" alt=""><?php else: ?><div class="ph"><?= nr_h(mb_strtoupper(mb_substr($r['name'] ?: 'U', 0, 1))) ?></div><?php endif; ?>
            <div>
              <a href="users.php?edit=<?= $uid ?>" style="color:#fff;font-weight:700;text-decoration:none"><?= nr_h($r['name'] ?: 'User') ?></a><br>
              <span style="color:#64748b">@<?= nr_h($r['username'] ?: '') ?> · #<?= $uid ?></span>
            </div>
          </div>
        </td>
        <td>
          <b style="font-size:18px;color:<?= (int) $r['vcount'] >= 3 ? '#ef4444' : '#f59e0b' ?>"><?= (int) $r['vcount'] ?></b>
          <span style="color:#94a3b8">(<?= (int) $r['v7'] ?> this week)</span><br>
          <span style="color:#64748b;font-size:12px"><?= nr_h($r['types'] ?: '') ?> · strikes <?= (int) $r['nsfw_strikes'] ?></span><br>
          <a href="?user=<?= $uid ?>#history" style="font-size:12px;color:#c4b5fd">see each one</a>
        </td>
        <td><?= ((int) $r['upload_blocked'] === 1) ? '<span style="color:#ef4444;font-weight:700">PAUSED</span>' : '<span style="color:#22c55e">allowed</span>' ?></td>
        <td style="text-align:center;font-weight:700"><?= (int) $r['chances'] ?></td>
        <td style="color:#94a3b8;font-size:12px"><?= nr_h($r['first_at']) ?><br><?= nr_h($r['last_at']) ?></td>
        <td><?= $r['is_banned'] ? '<span style="color:#ef4444;font-weight:700" title="' . nr_h($r['ban_reason']) . '">BANNED</span>' : '<span style="color:#22c55e">active</span>' ?></td>
        <td>
          <?php if (!$r['is_banned']): ?>
            <?php if ((int) $r['upload_blocked'] === 1): ?>
              <form method="post" style="display:inline" onsubmit="return confirm('Give this user another chance? Uploads will be re-enabled.')">
                <input type="hidden" name="user_id" value="<?= $uid ?>"><input type="hidden" name="act" value="give_chance">
                <button class="btn" type="submit">Give chance</button>
              </form>
            <?php else: ?>
              <form method="post" style="display:inline" onsubmit="return confirm('Pause all uploads for this user?')">
                <input type="hidden" name="user_id" value="<?= $uid ?>"><input type="hidden" name="act" value="block_uploads">
                <button class="btn" type="submit">Pause uploads</button>
              </form>
            <?php endif; ?>
            <button class="btn danger" type="button" onclick="this.nextElementSibling.classList.toggle('open')">Ban…</button>
            <form method="post" class="nr-ban" onsubmit="return confirm('Ban this user? They will be signed out and told the reason.')">
              <input type="hidden" name="user_id" value="<?= $uid ?>"><input type="hidden" name="act" value="ban">
              <?= mod_reason_picker('nudity') ?>
              <button class="btn danger" type="submit">Confirm ban</button>
            </form>
          <?php else: ?>
            <form method="post" style="display:inline" onsubmit="return confirm('Unban this user?')">
              <input type="hidden" name="user_id" value="<?= $uid ?>"><input type="hidden" name="act" value="unban">
              <button class="btn" type="submit">Unban</button>
            </form>
          <?php endif; ?>
        </td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table>
  <?php endif; ?>
</div>

<div class="card" style="margin-top:18px" id="history">
  <h2 style="margin-top:0">Violation history<?= $onlyUser ? ' · user #' . $onlyUser . ' <a href="nsfw_review.php#history" style="font-size:13px;color:#c4b5fd">(show all)</a>' : '' ?></h2>
  <p style="color:#94a3b8">Every blocked upload, newest first. The file itself is deleted when it is blocked.</p>
  <?php if (!$history): ?>
    <p style="color:#64748b">No history yet.</p>
  <?php else: ?>
  <table class="log-table">
    <thead><tr><th>When</th><th>User</th><th>Where</th><th>Reason</th><th>What the scanner saw</th><th>Status</th></tr></thead>
    <tbody>
    <?php foreach ($history as $h): ?>
      <tr>
        <td style="color:#94a3b8;white-space:nowrap"><?= nr_h($h['created_at']) ?></td>
        <td><a href="?user=<?= (int) $h['user_id'] ?>#history" style="color:#fff;text-decoration:none"><?= nr_h($h['name'] ?: ('#' . $h['user_id'])) ?></a>
            <span style="color:#64748b">@<?= nr_h($h['username'] ?: '') ?> #<?= (int) $h['user_id'] ?></span></td>
        <td><?= nr_h($h['content_type'] ?: '') ?></td>
        <td style="color:#fca5a5"><?= nr_h($h['reason'] ?: '') ?></td>
        <td style="color:#cbd5e1;font-size:12px;max-width:320px"><?= nr_h(nr_detections($h['details'])) ?></td>
        <td><?= nr_h($h['status'] ?: '') ?></td>
      </tr>
    <?php endforeach; ?>
    </tbody>
  </table>
  <?php endif; ?>
</div>
<?php include __DIR__ . '/_layout_footer.php'; ?>
