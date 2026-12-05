<?php
require_once __DIR__ . '/_core.php';
admin_require_login();
$pageTitle = 'Recharge Requests';
$activeNav = 'withdrawals';

$msg = ''; $err = '';

if (isset($_POST['action'], $_POST['request_id'])) {
    $action = (string)$_POST['action'];
    $rid    = (int)$_POST['request_id'];
    $note   = trim((string)($_POST['admin_note'] ?? ''));

    try {
        $r = $pdo->prepare("SELECT * FROM wallet_requests WHERE id=? AND req_type='withdraw' LIMIT 1");
        $r->execute([$rid]);
        $r = $r->fetch();
        if (!$r) throw new Exception("Request not found");
        if ($r['status'] !== 'pending') throw new Exception("Already processed.");

        $uid   = (int)$r['user_id'];
        $coins = (int)$r['coins'];
        $pdo->beginTransaction();

        if ($action === 'approve') {
            // Coins are already locked — release from locked_coins
            $pdo->prepare("UPDATE user_wallets SET locked_coins = GREATEST(0, locked_coins - ?), updated_at=NOW() WHERE user_id=?")
                ->execute([$coins, $uid]);
            $pdo->prepare("UPDATE wallet_requests SET status='approved', admin_note=?, decided_at=NOW() WHERE id=?")
                ->execute([$note ?: null, $rid]);
            $pdo->prepare("INSERT INTO wallet_transactions (user_id,type,direction,coins,currency_amount,currency_code,status,reference,note) VALUES (?,?,?,?,?,?,'completed',?,?)")
                ->execute([$uid, 'withdraw', 'debit', $coins, $r['currency_amount'], $r['currency_code'], 'req:'.$rid, $note ?: 'Recharge approved']);
            $pdo->commit();
            $msg = "Approved #{$rid} — recharge " . htmlspecialchars($r['proof_url'] ?? '') . " with Rs " . number_format((float)($r['currency_amount'] ?? 0));
            send_notif($pdo, $uid, 'wallet', 'Recharge Approved ✓', "Your recharge of {$coins} coins has been approved. Your number will be recharged shortly.");
        } elseif ($action === 'reject') {
            // Return locked coins to balance
            $pdo->prepare("UPDATE user_wallets SET balance_coins = balance_coins + ?, locked_coins = GREATEST(0, locked_coins - ?), earned_coins = earned_coins + ?, updated_at=NOW() WHERE user_id=?")
                ->execute([$coins, $coins, $coins, $uid]);
            $pdo->prepare("UPDATE wallet_requests SET status='rejected', admin_note=?, decided_at=NOW() WHERE id=?")
                ->execute([$note ?: null, $rid]);
            $pdo->commit();
            $msg = "Rejected #{$rid} — {$coins} coins returned to user.";
            send_notif($pdo, $uid, 'wallet', 'Recharge Rejected', $note ?: 'Your recharge request was not approved. Coins have been returned.');
        } else { $pdo->rollBack(); }
    } catch (Throwable $e) {
        if ($pdo->inTransaction()) $pdo->rollBack();
        $err = $e->getMessage();
    }
}

$filter = in_array($_GET['filter'] ?? '', ['pending','approved','rejected','all']) ? $_GET['filter'] : 'pending';
$wStatus = $filter !== 'all' ? "AND r.status = " . $pdo->quote($filter) : '';

$rows = [];
try {
    $rows = $pdo->query("
        SELECT r.*, u.name AS u_name, u.username AS u_username
        FROM wallet_requests r
        LEFT JOIN users u ON u.id = r.user_id
        WHERE r.req_type = 'withdraw' $wStatus
        ORDER BY r.id DESC LIMIT 300
    ")->fetchAll();
} catch (Throwable $_) {}

require __DIR__ . '/_layout_header.php';
?>
<div class="section">
  <div class="head">
    <b>Recharge Requests</b>
    <div class="search">
      <?php foreach (['pending','approved','rejected','all'] as $f): ?>
        <a class="btn <?= $filter===$f?'ok':'' ?>" href="?filter=<?= $f ?>"><?= ucfirst($f) ?></a>
      <?php endforeach; ?>
      <small><?= count($rows) ?> rows</small>
    </div>
  </div>
  <div class="body">
    <?php if ($msg): ?><div class="badge ok" style="margin-bottom:10px"><?= $msg ?></div><?php endif; ?>
    <?php if ($err): ?><div class="badge danger" style="margin-bottom:10px"><?= htmlspecialchars($err) ?></div><?php endif; ?>
    <div class="table-wrap"><table>
      <thead><tr><th>ID</th><th>User</th><th>Coins</th><th>Amount</th><th>Method</th><th>Phone Number</th><th>Status</th><th>Date</th><th>Actions</th></tr></thead>
      <tbody>
      <?php foreach ($rows as $r): ?>
        <tr>
          <td>#<?= (int)$r['id'] ?></td>
          <td><b><?= htmlspecialchars($r['u_name'] ?? 'User '.$r['user_id']) ?></b><br><small>@<?= htmlspecialchars($r['u_username'] ?? $r['user_id']) ?></small></td>
          <td><b><?= number_format((int)$r['coins']) ?></b></td>
          <td>Rs <?= number_format((float)($r['currency_amount'] ?? 0)) ?></td>
          <td><span class="badge"><?= htmlspecialchars($r['method'] ?? '-') ?></span></td>
          <td style="font-size:15px;font-weight:600;letter-spacing:1px"><?= htmlspecialchars($r['proof_url'] ?? '-') ?></td>
          <td><span class="badge <?= $r['status']==='pending'?'warn':($r['status']==='approved'?'ok':'danger') ?>"><?= $r['status'] ?></span></td>
          <td><small><?= htmlspecialchars($r['created_at'] ?? '') ?></small></td>
          <td>
            <?php if ($r['status']==='pending'): ?>
              <form method="post" style="display:flex;gap:6px;flex-wrap:wrap">
                <input type="hidden" name="request_id" value="<?= (int)$r['id'] ?>">
                <input type="text" name="admin_note" placeholder="Note" style="padding:4px 8px;border-radius:4px;border:1px solid #334;background:#111;color:#fff;font-size:12px">
                <button class="btn ok" name="action" value="approve" onclick="return confirm('Approve recharge for <?= htmlspecialchars($r['proof_url'] ?? '') ?>?')">Approve</button>
                <button class="btn danger" name="action" value="reject" onclick="return confirm('Reject and return coins?')">Reject</button>
              </form>
            <?php else: ?>
              <span class="badge"><?= htmlspecialchars($r['admin_note'] ?? '') ?></span>
            <?php endif; ?>
          </td>
        </tr>
      <?php endforeach; ?>
      <?php if (empty($rows)): ?><tr><td colspan="9"><div style="padding:20px;text-align:center;opacity:.5">No <?= $filter ?> requests.</div></td></tr><?php endif; ?>
      </tbody>
    </table></div>
  </div>
</div>
<?php require __DIR__ . '/_layout_footer.php'; ?>
