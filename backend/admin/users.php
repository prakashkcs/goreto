<?php
require_once __DIR__ . '/_core.php';
require_once __DIR__ . '/_cascade.php';
require_once __DIR__ . '/_moderation.php';
require_once __DIR__ . '/../api/v1/abuse_guard.php';
try { guard_tables($pdo); } catch (Throwable $_) {}
admin_require_login();

$pageTitle = 'Users';
$activeNav = 'users';

function h($s)
{
  return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
}

function ensure_wallet_u(PDO $pdo, int $userId): void
{
  try {
    $pdo->prepare("INSERT IGNORE INTO user_wallets (user_id, balance_coins, locked_coins) VALUES (?,0,0)")->execute([$userId]);
  } catch (Throwable $_) {
  }
}

function get_wallet_u(PDO $pdo, int $userId): array
{
  ensure_wallet_u($pdo, $userId);
  try {
    $st = $pdo->prepare("SELECT balance_coins, locked_coins, updated_at FROM user_wallets WHERE user_id=? LIMIT 1");
    $st->execute([$userId]);
    $w = $st->fetch();
    return ['balance_coins' => (int) ($w['balance_coins'] ?? 0), 'locked_coins' => (int) ($w['locked_coins'] ?? 0), 'updated_at' => $w['updated_at'] ?? null];
  } catch (Throwable $_) {
    return ['balance_coins' => 0, 'locked_coins' => 0, 'updated_at' => null];
  }
}

function log_wallet_u(PDO $pdo, int $uid, string $type, string $dir, int $coins, string $note): void
{
  try {
    $pdo->prepare("INSERT INTO wallet_transactions (user_id,type,direction,coins,status,reference,note) VALUES (?,?,?,?,'completed',?,?)")
      ->execute([$uid, $type, $dir, $coins, 'admin_' . time(), $note]);
  } catch (Throwable $_) {
  }
}

if ($_SERVER['REQUEST_METHOD'] === 'POST') {
  $action = $_POST['action'] ?? '';
  $id = (int) ($_POST['user_id'] ?? 0);

  if ($id > 0 && $action === 'ban') {
    // Signs them out, ends any live stream and notifies them with the reason.
    $reason = mod_reason_from_post($_POST, 'Violation of the community guidelines');
    $sent = mod_ban_user($pdo, $id, $reason);
    $msg = 'Account banned (' . $reason . ')' . ($sent ? ' · user notified' : ' · notification could not be sent');
    header('Location: ' . (($_POST['back'] ?? '') === 'list' ? 'users.php?ok=' : "users.php?edit=$id&ok=") . urlencode($msg));
    exit;
  }
  // Monetization switch (subscription plans, subscribers, chat packages).
  // KYC approval turns it on automatically; 'disabled' is an admin override
  // that KYC approval never changes.
  if ($id > 0 && $action === 'monetization') {
    $to = ($_POST['to'] ?? '') === 'on' ? 'active' : 'disabled';
    $pdo->prepare("UPDATE users SET subscription_status=? WHERE id=?")->execute([$to, $id]);
    header('Location: ' . (($_POST['back'] ?? '') === 'list' ? 'users.php' : "users.php?edit=$id"));
    exit;
  }
  if ($id > 0 && $action === 'unban') {
    $sent = mod_unban_user($pdo, $id);
    $msg = 'Account unbanned' . ($sent ? ' · user notified' : ' · notification could not be sent');
    header('Location: ' . (($_POST['back'] ?? '') === 'list' ? 'users.php?ok=' : "users.php?edit=$id&ok=") . urlencode($msg));
    exit;
  }
  if ($id > 0 && $action === 'device_ban') {
    // Bans every phone this account has used. Those phones can't sign up,
    // log in, or keep using any account (enforced in auth.php and the API).
    $reason = mod_reason_from_post($_POST, 'Device banned by admin');
    try {
      $pdo->prepare("UPDATE users SET device_ban=1, device_ban_reason=?, device_banned_at=NOW() WHERE id=?")->execute([$reason, $id]);
    } catch (Throwable $_) {
    }
    $sent = mod_notify($pdo, $id, 'Device banned',
      "This phone has been banned from Goreto. Reason: $reason. If you think this is a mistake, contact Goreto support.",
      'device_banned');
    $n = 0;
    try {
      $st = $pdo->prepare("SELECT device_hash FROM user_devices WHERE user_id=?");
      $st->execute([$id]);
      $ins = $pdo->prepare("INSERT INTO device_bans (device_hash, user_id, reason) VALUES (?, ?, ?)
                            ON DUPLICATE KEY UPDATE reason=VALUES(reason)");
      foreach ($st->fetchAll(PDO::FETCH_COLUMN) as $hsh) { $ins->execute([$hsh, $id, $reason]); $n++; }
    } catch (Throwable $_) {
    }
    // Sessions are NOT revoked: the next request from any phone still signed
    // in to this account records that phone, bans it and shows the ban screen
    // (auth_middleware.php and auth.php?action=validate). Revoking here
    // logged the phone out before it could ever be identified.
    $msg = $n > 0
      ? "Device ban: $n phone" . ($n === 1 ? '' : 's') . " banned ($reason)"
      : "Account device-flagged ($reason). No phone recorded yet: the phone is banned the next time it opens the app (1.1.18 or newer) or signs in to this account.";
    header("Location: users.php?edit=$id&ok=" . urlencode($msg . ($sent ? ' · user notified' : '')));
    exit;
  }
  if ($id > 0 && $action === 'device_unban') {
    try {
      $pdo->prepare("UPDATE users SET device_ban=0, device_ban_reason=NULL, device_banned_at=NULL WHERE id=?")->execute([$id]);
      $pdo->prepare("DELETE FROM device_bans WHERE user_id=?")->execute([$id]);
    } catch (Throwable $_) {
    }
    $sent = mod_notify($pdo, $id, 'Device ban removed', 'Your phone can use Goreto again.', 'device_unbanned');
    header("Location: users.php?edit=$id&ok=" . urlencode('Device ban removed' . ($sent ? ' · user notified' : '')));
    exit;
  }
  if ($id > 0 && $action === 'update_user') {
    // Username: optional. Admin changes skip the app's 60-day limit but use
    // the same shape the app and website links expect.
    $newUname = strtolower(trim(ltrim(trim((string) ($_POST['username'] ?? '')), '@')));
    if ($newUname !== '') {
      $cur = $pdo->prepare("SELECT username FROM users WHERE id=?");
      $cur->execute([$id]);
      if ($newUname !== (string) $cur->fetchColumn()) {
        $reserved = ['admin', 'administrator', 'ekloadmin', 'goreto', 'support', 'help', 'api', 'g', 'u', 'p',
          'post', 'posts', 'profile', 'group', 'groups', 'privacy', 'terms', 'child-safety', 'community-guidelines',
          'login', 'register', 'signup', 'settings', 'static', 'assets', 'well-known', 'delete-account', 'moderator'];
        $err = '';
        if (!preg_match('/^[a-z0-9._]{3,30}$/', $newUname) || preg_match('/^[._]|[._]$|\.\./', $newUname)) {
          $err = 'Username must be 3-30 characters: a-z, 0-9, dot or underscore, not starting/ending with . or _';
        } elseif (in_array($newUname, $reserved, true)) {
          $err = 'That username is reserved';
        } else {
          $dup = $pdo->prepare("SELECT id FROM users WHERE username=? AND id<>? LIMIT 1");
          $dup->execute([$newUname, $id]);
          $owner = (int) $dup->fetchColumn();
          if ($owner > 0) $err = 'That username is already taken by user #' . $owner;
        }
        if ($err !== '') {
          header("Location: users.php?edit=$id&err=" . urlencode($err));
          exit;
        }
        $pdo->prepare("UPDATE users SET username=? WHERE id=?")->execute([$newUname, $id]);
      }
    }
    $name = trim($_POST['name'] ?? '') ?: 'User ' . $id;
    $email = trim($_POST['email'] ?? '') ?: 'user' . $id . '@example.com';
    $bio = trim($_POST['bio'] ?? '');
    $pic = trim($_POST['profile_pic'] ?? '');
    $token = trim($_POST['api_token'] ?? '');
    $sub = in_array($_POST['subscription_status'] ?? '', ['active', 'inactive', 'disabled']) ? $_POST['subscription_status'] : 'inactive';
    $pdo->prepare("UPDATE users SET name=?,email=?,bio=?,profile_pic=?,api_token=?,subscription_status=? WHERE id=?")
      ->execute([$name, $email, $bio ?: null, $pic ?: null, $token ?: null, $sub, $id]);
    header("Location: users.php?edit=$id&ok=" . urlencode('Profile saved'));
    exit;
  }
  if ($id > 0 && $action === 'wallet_adjust') {
    $mode = $_POST['mode'] ?? 'add';
    $coins = (int) ($_POST['coins'] ?? 0);
    $note = trim($_POST['note'] ?? '');
    if ($coins > 0) {
      ensure_wallet_u($pdo, $id);
      $w = get_wallet_u($pdo, $id);
      if ($mode === 'subtract') {
        $newBal = max(0, $w['balance_coins'] - $coins);
        $pdo->prepare("UPDATE user_wallets SET balance_coins=?,updated_at=NOW() WHERE user_id=?")->execute([$newBal, $id]);
        log_wallet_u($pdo, $id, 'admin_adjust', 'debit', $coins, $note ?: 'Admin decreased coins');
        try { send_notif($pdo, $id, 'wallet_reject', 'Balance Adjusted', "Admin removed {$coins} coins from your wallet." . ($note ? " Note: {$note}" : '')); } catch(Throwable $_){}
      } else {
        $newBal = $w['balance_coins'] + $coins;
        $pdo->prepare("UPDATE user_wallets SET balance_coins=?,updated_at=NOW() WHERE user_id=?")->execute([$newBal, $id]);
        log_wallet_u($pdo, $id, 'admin_adjust', 'credit', $coins, $note ?: 'Admin added coins');
        try { send_notif($pdo, $id, 'wallet_accept', 'Balance Added', "Admin added {$coins} coins to your wallet." . ($note ? " Note: {$note}" : '')); } catch(Throwable $_){}
      }
    }
    header("Location: users.php?edit=$id");
    exit;
  }
  header("Location: users.php");
  exit;
}

if (isset($_GET['delete'])) {
  $id = (int) $_GET['delete'];
  $msg = '';
  if ($id > 0) {
    // Was: eight hard-coded tables, each DELETE wrapped in an empty catch,
    // the DELETE FROM users included. 67 tables reference users, so the rest
    // were left pointing at an id that no longer existed, and a failure was
    // indistinguishable from success.
    try {
      $removed = cascade_delete_user($pdo, $id, 'admin:' . ($_SESSION['admin_user'] ?? 'unknown'));
      $msg = 'deleted=' . array_sum($removed);
    } catch (Throwable $e) {
      // Nothing was written: cascade_delete_user rolls back before rethrowing.
      error_log('[users.php] delete user ' . $id . ' failed: ' . $e->getMessage());
      $msg = 'error';
    }
  }
  header("Location: users.php?del_result=" . urlencode($msg));
  exit;
}

$editId = (int) ($_GET['edit'] ?? 0);
$editUser = null;
$editWallet = null;
$editTx = [];

if ($editId > 0) {
  try {
    $st = $pdo->prepare("SELECT * FROM users WHERE id=? LIMIT 1");
    $st->execute([$editId]);
    $editUser = $st->fetch() ?: null;
  } catch (Throwable $_) {
  }
  if ($editUser) {
    $editWallet = get_wallet_u($pdo, $editId);
    try {
      $st = $pdo->prepare("SELECT id,type,direction,coins,status,note,created_at FROM wallet_transactions WHERE user_id=? ORDER BY created_at DESC LIMIT 30");
      $st->execute([$editId]);
      $editTx = $st->fetchAll();
    } catch (Throwable $_) {
    }
  }
}

// Build dynamic select
$cols = [];
try {
  foreach ($pdo->query("SHOW COLUMNS FROM users")->fetchAll() as $r)
    $cols[] = $r['Field'];
} catch (Throwable $_) {
}
$pick = fn(array $c) => array_values(array_filter($c, fn($f) => in_array($f, $cols, true)))[0] ?? null;
$colId = $pick(['id', 'user_id', 'uid']);
$colName = $pick(['name', 'full_name']);
$colUsername = $pick(['username', 'user_name', 'handle']);
$colEmail = $pick(['email', 'mail']);
$colAvatar = $pick(['avatar', 'profile_pic', 'profile_image']);
$colCreated = $pick(['created_at', 'created', 'joined_at']);
$colLastSeen = $pick(['last_seen', 'last_active', 'last_login']);
$colBanned = $pick(['is_banned']);
$colReason = $pick(['ban_reason']);
$sel = implode(',', array_filter([
  $colId ? "$colId AS id" : 'NULL AS id',
  $colName ? "$colName AS name" : "'' AS name",
  $colUsername ? "$colUsername AS username" : "'' AS username",
  $colEmail ? "$colEmail AS email" : "'' AS email",
  $colAvatar ? "$colAvatar AS avatar" : "NULL AS avatar",
  $colCreated ? "$colCreated AS created_at" : "NULL AS created_at",
  $colBanned ? "$colBanned AS is_banned" : "0 AS is_banned",
  $colReason ? "$colReason AS ban_reason" : "'' AS ban_reason",
  "subscription_status",
  ($colLastSeen ? "$colLastSeen AS last_seen" : "NULL AS last_seen"),
]));

$users = [];
$inactiveFilter = in_array($_GET['inactive'] ?? '', ['7d','30d','1y'], true) ? ($_GET['inactive']) : '';

// Handle bulk delete of inactive users
if (isset($_GET['bulk_delete_inactive']) && !empty($inactiveFilter) && $colId && $colCreated) {
  $dayMap2 = ['7d'=>7,'30d'=>30,'1y'=>365];
  $days2 = $dayMap2[$inactiveFilter];
  try {
    // This table has no activity column at all -- no last_seen, last_active
    // or last_login -- so the old query referenced a column that does not
    // exist, threw, and was swallowed by the catch at the end of this block.
    // The button has therefore never deleted anything. Say so, rather than
    // carry on failing quietly.
    //
    // Falling back to created_at would be far worse than doing nothing: it
    // would read "registered more than 7 days ago" as "inactive" and delete
    // the most established accounts first.
    if (!$colLastSeen) {
      header("Location: users.php?inactive={$inactiveFilter}&bulk_error=" . urlencode(
        'No last-activity column exists on users, so inactive accounts cannot be identified. Nothing was deleted.'
      ));
      exit;
    }

    // Two conditions, not one. A user who signed up an hour ago and has not
    // opened the app again still has a NULL activity timestamp, and was swept
    // up by "inactive for 7 days"; requiring the account itself to predate
    // the window keeps brand-new registrations out of the batch.
    $idsRes = $pdo->prepare(
      "SELECT id FROM users
        WHERE `$colCreated` < NOW() - INTERVAL ? DAY
          AND (`$colLastSeen` IS NULL OR `$colLastSeen` < NOW() - INTERVAL ? DAY)
          AND is_banned = 0
        ORDER BY id ASC LIMIT 5000"
    );
    $idsRes->execute([$days2, $days2]);
    $ids = array_column($idsRes->fetchAll(), 'id');

    $done = 0;
    $failed = 0;
    foreach ($ids as $delId) {
      // One transaction per user, so a single bad row cannot leave the whole
      // batch half-finished.
      try {
        cascade_delete_user($pdo, (int) $delId, 'admin:bulk_inactive');
        $done++;
      } catch (Throwable $ex) {
        error_log('[users.php] bulk delete user ' . $delId . ' failed: ' . $ex->getMessage());
        $failed++;
      }
    }
    header("Location: users.php?inactive={$inactiveFilter}&bulk_done={$done}&bulk_failed={$failed}");
    exit;
  } catch (Throwable $e) {}
}

if ($colId) {
  try {
    $dayMap = ['7d'=>7,'30d'=>30,'1y'=>365];
    if ($inactiveFilter && isset($dayMap[$inactiveFilter])) {
      $days = $dayMap[$inactiveFilter];
      $users = $pdo->query("SELECT $sel FROM users WHERE (last_seen IS NULL OR last_seen < NOW() - INTERVAL {$days} DAY) ORDER BY last_seen ASC LIMIT 2000")->fetchAll();
    } else {
      $users = $pdo->query("SELECT $sel FROM users ORDER BY id DESC LIMIT 1000")->fetchAll();
    }
  } catch (Throwable $_) {}
}

require __DIR__ . '/_layout_header.php';
?>

<?php if (!$editUser && (!empty($_GET['ok']) || !empty($_GET['err']))): ?>
  <div style="background:<?= !empty($_GET['err']) ? '#3a0000;color:#ffb3b3' : '#0f3a22;color:#9ff0c0' ?>;padding:10px 14px;border-radius:8px;margin-bottom:12px;font-size:13px">
    <?= h($_GET['err'] ?? $_GET['ok']) ?>
  </div>
<?php endif; ?>

<?php if ($editUser): ?>
  <div class="section" style="border:1px solid #2a3f6e">
    <div class="head">
      <b>Edit User #<?= (int) $editUser['id'] ?></b>
      <div style="display:flex;gap:10px;align-items:center">
        <?php if ((int) ($editUser['is_banned'] ?? 0)): ?><span class="badge danger">BANNED</span><?php else: ?><span
            class="badge ok">ACTIVE</span><?php endif; ?>
        <a class="btn" href="users.php">Back</a>
      </div>
    </div>
    <div class="body" style="display:grid;grid-template-columns:1fr 1fr;gap:14px">
      <div style="background:rgba(15,27,51,.35);padding:14px;border:1px solid #223a66;border-radius:14px">
        <b style="display:block;margin-bottom:10px">Profile</b>
        <?php if (!empty($editUser['profile_pic'])): ?>
          <img src="<?= h($editUser['profile_pic']) ?>"
            style="width:54px;height:54px;border-radius:999px;object-fit:cover;border:1px solid #1b2a4a;margin-bottom:10px">
        <?php endif; ?>
        <form method="post">
          <input type="hidden" name="action" value="update_user">
          <input type="hidden" name="user_id" value="<?= (int) $editUser['id'] ?>">
          <?php if (!empty($_GET['err'])): ?>
            <div style="background:#3a0000;color:#ffb3b3;padding:9px 12px;border-radius:8px;margin-bottom:8px;font-size:13px"><?= h($_GET['err']) ?></div>
          <?php elseif (!empty($_GET['ok'])): ?>
            <div style="background:#0f3a22;color:#9ff0c0;padding:9px 12px;border-radius:8px;margin-bottom:8px;font-size:13px"><?= h($_GET['ok']) ?></div>
          <?php endif; ?>
          <label style="display:block;margin:8px 0 5px">Username</label>
          <div style="display:flex;align-items:center;gap:6px">
            <span style="color:#8a8aa0">@</span>
            <input name="username" value="<?= h($editUser['username'] ?? '') ?>" maxlength="30" autocomplete="off"
              style="width:100%;padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff">
          </div>
          <div style="color:#8a8aa0;font-size:11.5px;margin-top:4px">a-z, 0-9, dot, underscore · 3-30 characters · profile link becomes goreto.org/username</div>
          <?php foreach (['name' => 'Name', 'email' => 'Email', 'bio' => 'Bio', 'profile_pic' => 'Profile Pic URL', 'api_token' => 'API Token'] as $f => $lbl): ?>
            <label style="display:block;margin:8px 0 5px"><?= $lbl ?></label>
            <?php if ($f === 'bio'): ?>
              <textarea name="bio" rows="2"
                style="width:100%;padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff"><?= h($editUser['bio'] ?? '') ?></textarea>
            <?php else: ?>
              <input name="<?= $f ?>" value="<?= h($editUser[$f] ?? '') ?>"
                style="width:100%;padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff">
            <?php endif; ?>
          <?php endforeach; ?>
          <label style="display:block;margin:8px 0 5px">Monetization (subscription plans, subscribers, chat packages)</label>
          <select name="subscription_status"
            style="width:100%;padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff">
            <?php foreach (['inactive' => 'Inactive — waiting for KYC approval', 'active' => 'On', 'disabled' => 'Off — turned off by admin (KYC approval will not turn it back on)'] as $s => $lbl): ?>
              <option value="<?= $s ?>" <?= ($editUser['subscription_status'] ?? 'inactive') === $s ? 'selected' : '' ?>>
                <?= h($lbl) ?>
              </option>
            <?php endforeach; ?>
          </select>
          <button class="btn ok" type="submit" style="margin-top:12px">Save Profile</button>
        </form>
      </div>
      <div style="background:rgba(15,27,51,.35);padding:14px;border:1px solid #223a66;border-radius:14px">
        <b style="display:block;margin-bottom:10px">Wallet & Moderation</b>
        <div style="display:flex;gap:8px;flex-wrap:wrap;margin-bottom:12px">
          <span class="badge ok">Balance: <?= number_format((int) ($editWallet['balance_coins'] ?? 0)) ?> coins</span>
          <span class="badge">Locked: <?= number_format((int) ($editWallet['locked_coins'] ?? 0)) ?> coins</span>
        </div>
        <form method="post" style="margin-bottom:14px">
          <input type="hidden" name="action" value="wallet_adjust">
          <input type="hidden" name="user_id" value="<?= (int) $editUser['id'] ?>">
          <div style="display:flex;gap:8px;flex-wrap:wrap">
            <select name="mode"
              style="padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff">
              <option value="add">Add</option>
              <option value="subtract">Subtract</option>
            </select>
            <input name="coins" type="number" min="1" placeholder="Coins"
              style="flex:1;min-width:100px;padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff">
            <input name="note" placeholder="Note"
              style="flex:2;min-width:160px;padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff">
          </div>
          <button class="btn ok" type="submit" style="margin-top:10px" onclick="return confirm('Apply?')">Apply</button>
        </form>
        <div style="border-top:1px solid #223a66;padding-top:12px">
          <b id="ban" style="display:block;margin-bottom:8px">Account Ban</b>
          <?php if ((int) ($editUser['is_banned'] ?? 0)): ?>
            <form method="post" style="display:flex;gap:8px;align-items:center;flex-wrap:wrap">
              <input type="hidden" name="action" value="unban">
              <input type="hidden" name="user_id" value="<?= (int) $editUser['id'] ?>">
              <button class="btn" type="submit">Unban Account</button>
              <small style="color:#f87171">Banned: <?= h($editUser['ban_reason'] ?? '') ?></small>
            </form>
          <?php else: ?>
            <form method="post" style="display:flex;gap:8px;align-items:center;flex-wrap:wrap">
              <input type="hidden" name="action" value="ban">
              <input type="hidden" name="user_id" value="<?= (int) $editUser['id'] ?>">
              <?= mod_reason_picker() ?>
              <button class="btn danger" type="submit" onclick="return confirm('Ban this account? They will be signed out and told the reason.')">Ban Account</button>
            </form>
          <?php endif; ?>
        </div>
        <div style="border-top:1px solid #223a66;padding-top:12px;margin-top:12px">
          <b style="display:block;margin-bottom:8px">Device Ban</b>
          <?php
          $deviceBanned = (int) ($editUser['device_ban'] ?? 0);
          $deviceBanReason = $editUser['device_ban_reason'] ?? '';
          $deviceBannedAt = $editUser['device_banned_at'] ?? '';
          $devs = [];
          $sameDevice = [];
          try {
            $st = $pdo->prepare("SELECT d.device_hash, d.device_name, d.platform, d.first_seen,
                                        (b.device_hash IS NOT NULL) AS banned
                                 FROM user_devices d LEFT JOIN device_bans b ON b.device_hash = d.device_hash
                                 WHERE d.user_id=? ORDER BY d.first_seen DESC LIMIT 20");
            $st->execute([(int) $editUser['id']]);
            $devs = $st->fetchAll();
            $st = $pdo->prepare("SELECT DISTINCT u.id, u.name, u.username, u.is_banned
                                 FROM user_devices a JOIN user_devices o ON o.device_hash = a.device_hash AND o.user_id <> a.user_id
                                 JOIN users u ON u.id = o.user_id WHERE a.user_id=? LIMIT 30");
            $st->execute([(int) $editUser['id']]);
            $sameDevice = $st->fetchAll();
          } catch (Throwable $_) {
          }
          ?>
          <?php if ($devs): ?>
            <small style="display:block;margin-bottom:6px;opacity:.7">Phones this account used:</small>
            <?php foreach ($devs as $d): ?>
              <small style="display:block;margin-bottom:3px">
                📱 <?= h($d['device_name'] ?: 'Unknown phone') ?> · <?= h($d['platform'] ?: '') ?> · since <?= h(substr((string) $d['first_seen'], 0, 10)) ?>
                <?= $d['banned'] ? '<b style="color:#f87171">BANNED</b>' : '' ?>
              </small>
            <?php endforeach; ?>
          <?php else: ?>
            <small style="display:block;margin-bottom:8px;opacity:.5">No phone recorded yet (recorded from app 1.1.18).</small>
          <?php endif; ?>
          <?php if ($sameDevice): ?>
            <small style="display:block;margin:8px 0 4px;color:#fbbf24">⚠ Other accounts on the same phone:</small>
            <?php foreach ($sameDevice as $o): ?>
              <small style="display:block;margin-bottom:3px">
                <a href="users.php?edit=<?= (int) $o['id'] ?>" style="color:#93c5fd"><?= h($o['name'] ?: 'User') ?></a>
                @<?= h($o['username'] ?? '') ?> #<?= (int) $o['id'] ?> <?= $o['is_banned'] ? '<b style="color:#f87171">BANNED</b>' : '' ?>
              </small>
            <?php endforeach; ?>
          <?php endif; ?>
          <div style="height:6px"></div>
          <?php if ($deviceBanned): ?>
            <form method="post" style="display:flex;gap:8px;align-items:center;flex-wrap:wrap">
              <input type="hidden" name="action" value="device_unban">
              <input type="hidden" name="user_id" value="<?= (int) $editUser['id'] ?>">
              <button class="btn" type="submit">Remove Device Ban</button>
              <small style="color:#f87171">Reason: <?= h($deviceBanReason) ?></small>
            </form>
          <?php else: ?>
            <form method="post" style="display:flex;gap:8px;align-items:center;flex-wrap:wrap">
              <input type="hidden" name="action" value="device_ban">
              <input type="hidden" name="user_id" value="<?= (int) $editUser['id'] ?>">
              <?= mod_reason_picker() ?>
              <button class="btn danger" type="submit"
                onclick="return confirm('Ban every phone this account used? Those phones will not be able to sign up or log in with any account.')">Ban Device</button>
            </form>
          <?php endif; ?>
        </div>
      </div>
      <div
        style="grid-column:1/-1;background:rgba(15,27,51,.35);padding:14px;border:1px solid #223a66;border-radius:14px">
        <b style="display:block;margin-bottom:10px">Wallet Transactions (Last 30)</b>
        <div class="table-wrap">
          <table>
            <thead>
              <tr>
                <th>ID</th>
                <th>Type</th>
                <th>Dir</th>
                <th>Coins</th>
                <th>Status</th>
                <th>Note</th>
                <th>Date</th>
              </tr>
            </thead>
            <tbody>
              <?php foreach ($editTx as $tx): ?>
                <tr>
                  <td><?= h($tx['id']) ?></td>
                  <td><?= h($tx['type']) ?></td>
                  <td><?= h($tx['direction']) ?></td>
                  <td><?= h($tx['coins']) ?></td>
                  <td><?= h($tx['status']) ?></td>
                  <td><?= h($tx['note']) ?></td>
                  <td><?= h($tx['created_at']) ?></td>
                </tr>
              <?php endforeach; ?>
              <?php if (empty($editTx)): ?>
                <tr>
                  <td colspan="7"><span class="badge">No transactions.</span></td>
                </tr><?php endif; ?>
            </tbody>
          </table>
        </div>
      </div>
    </div>
  </div>
<?php endif; ?>

<div class="section">
  <div class="head" style="flex-wrap:wrap;gap:10px">
    <b>All Users</b>
    <div style="display:flex;gap:8px;align-items:center;flex-wrap:wrap">
      <span style="color:#9fb4d1;font-size:13px">Inactive filter:</span>
      <a class="btn <?= $inactiveFilter==='' ? 'ok' : '' ?>" href="users.php">All</a>
      <a class="btn <?= $inactiveFilter==='7d' ? 'ok' : '' ?>" href="?inactive=7d">No activity 7 days</a>
      <a class="btn <?= $inactiveFilter==='30d' ? 'ok' : '' ?>" href="?inactive=30d">30 days</a>
      <a class="btn <?= $inactiveFilter==='1y' ? 'ok' : '' ?>" href="?inactive=1y">1 year</a>
      <?php if ($inactiveFilter): ?>
        <a class="btn danger"
           href="?inactive=<?= $inactiveFilter ?>&bulk_delete_inactive=1"
           onclick="return confirm('Permanently delete ALL ' + <?= count($users) ?> + ' inactive users shown? This cannot be undone.')">
           Delete All (<?= count($users) ?>)
        </a>
      <?php endif; ?>
    </div>
    <div class="search">
      <input id="searchUsers" placeholder="Search name / email / ID...">
      <small><?= count($users) ?> users</small>
    </div>
  </div>
  <?php if (!empty($_GET['bulk_done'])): ?>
    <div style="padding:10px 16px"><span class="badge ok">Deleted <?= (int)$_GET['bulk_done'] ?> inactive users successfully.</span></div>
  <?php endif; ?>
  <div class="body">
    <div class="table-wrap">
      <table id="tableUsers">
        <thead>
          <tr>
            <th>ID</th>
            <th>Avatar</th>
            <th>Name</th>
            <th>Username</th>
            <th>Email</th>
            <th>Sub</th>
            <th>Status</th>
            <th>Created</th>
            <th>Last Active</th>
            <th>Actions</th>
          </tr>
        </thead>
        <tbody>
          <?php foreach ($users as $u):
            $banned = (int) ($u['is_banned'] ?? 0); ?>
            <tr>
              <td><?= h($u['id'] ?? '') ?></td>
              <td><?php if (!empty($u['avatar'])): ?><img src="<?= h($u['avatar']) ?>"
                    style="width:34px;height:34px;border-radius:999px;object-fit:cover"><?php else: ?><span
                    class="badge">—</span><?php endif; ?></td>
              <td><?= h($u['name'] ?? '') ?></td>
              <td><?= h($u['username'] ?? '') ?></td>
              <td><?= h($u['email'] ?? '') ?></td>
              <td><span
                  class="badge <?= ($u['subscription_status'] ?? '') === 'active' ? 'ok' : '' ?>"><?= h($u['subscription_status'] ?? 'inactive') ?></span>
              </td>
              <td><?= $banned ? '<span class="badge danger">BANNED</span>' : '<span class="badge ok">ACTIVE</span>' ?>
              </td>
              <td><small><?= h(substr($u['created_at'] ?? '', 0, 10)) ?></small></td>
              <td><small style="color:#a0b4cc"><?= !empty($u['last_seen']) ? h(substr($u['last_seen'], 0, 16)) : '<span style="color:#f87171">never</span>' ?></small></td>
              <td style="display:flex;gap:6px;flex-wrap:wrap">
                <a class="btn ok" href="?edit=<?= (int) $u['id'] ?>">Edit</a>
                <?php $monOn = ($u['subscription_status'] ?? '') === 'active'; ?>
                <form method="post" style="display:inline"><input type="hidden" name="action" value="monetization"><input
                    type="hidden" name="user_id" value="<?= (int) $u['id'] ?>"><input type="hidden" name="back" value="list"><input
                    type="hidden" name="to" value="<?= $monOn ? 'off' : 'on' ?>"><button class="btn <?= $monOn ? 'danger' : '' ?>"
                    type="submit" title="Monetization (subscription plans, chat packages)"
                    <?= $monOn ? 'onclick="return confirm(&quot;Turn off monetization for this user?&quot;)"' : '' ?>><?= $monOn ? 'Monetization off' : 'Monetization on' ?></button></form>
                <?php if ($banned): ?>
                  <form method="post" style="display:inline"><input type="hidden" name="back" value="list"><input type="hidden" name="action" value="unban"><input
                      type="hidden" name="user_id" value="<?= (int) $u['id'] ?>"><button class="btn"
                      type="submit">Unban</button></form>
                <?php else: ?>
                  <a class="btn danger" href="users.php?edit=<?= (int) $u['id'] ?>#ban">Ban…</a>
                <?php endif; ?>
                <a class="btn danger" href="?delete=<?= (int) $u['id'] ?>"
                  onclick="return confirm('Delete user and all their data?')">Delete</a>
              </td>
            </tr>
          <?php endforeach; ?>
          <?php if (empty($users)): ?>
            <tr>
              <td colspan="9">
                <div style="padding:20px;text-align:center;opacity:.5">No users found.</div>
              </td>
            </tr><?php endif; ?>
        </tbody>
      </table>
    </div>
  </div>
</div>

<script>
  document.addEventListener('DOMContentLoaded', () => { if (typeof bindTableSearch === 'function') bindTableSearch('searchUsers', 'tableUsers'); });
</script>
<?php require __DIR__ . '/_layout_footer.php'; ?>