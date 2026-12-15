<?php
/**
 * Shared ban / unban helpers for the admin panel (Users, Moderation Queue,
 * NSFW Review), so every place bans the same way and the user is always told.
 *
 * Ban:   marks the account banned, signs it out everywhere, ends a running
 *        live stream and sends an "Account suspended" notification with the
 *        reason.
 * Unban: restores the account and sends an "Account restored" notification.
 */

require_once __DIR__ . '/_core.php';

/** Ready-made ban reasons. The label is what the user sees. */
function mod_ban_reasons(): array
{
    return [
        'nudity'      => 'Nudity or sexual content',
        'harassment'  => 'Harassment or bullying',
        'hate'        => 'Hate speech',
        'violence'    => 'Violence or threats',
        'spam'        => 'Spam or misleading activity',
        'scam'        => 'Scam or fraud',
        'fake'        => 'Fake account or impersonation',
        'underage'    => 'Underage user (under 18)',
        'misuse'      => 'Misuse of the app (calls, coins, gifts or live)',
        'suspicious'  => 'Suspicious account activity',
        'illegal'     => 'Selling or promoting illegal goods or services',
        'repeat'      => 'Repeated violations of the community guidelines',
        'other'       => 'Other',
    ];
}

/**
 * Builds the reason from the picker: preset label, plus the admin's note if
 * one was typed. "Other" uses the note alone.
 */
function mod_reason_from_post(array $post, string $fallback = 'Violation of the community guidelines'): string
{
    $presets = mod_ban_reasons();
    $key = (string) ($post['ban_preset'] ?? '');
    $note = trim((string) ($post['ban_reason'] ?? ''));
    $label = ($key !== '' && $key !== 'other' && isset($presets[$key])) ? $presets[$key] : '';
    if ($label !== '' && $note !== '') $reason = "$label: $note";
    elseif ($label !== '') $reason = $label;
    elseif ($note !== '') $reason = $note;
    else $reason = $fallback;
    return mb_substr($reason, 0, 250);
}

/** Reason picker: preset dropdown + optional note. */
function mod_reason_picker(string $selected = ''): string
{
    $o = '<option value="">Choose a reason…</option>';
    foreach (mod_ban_reasons() as $k => $label) {
        $o .= '<option value="' . htmlspecialchars($k) . '"' . ($k === $selected ? ' selected' : '') . '>'
            . htmlspecialchars($label) . '</option>';
    }
    $style = 'padding:9px;border-radius:8px;border:1px solid #233a66;background:#0a0a14;color:#fff';
    return '<select name="ban_preset" required style="flex:1;min-width:200px;' . $style . '">' . $o . '</select>'
        . '<input name="ban_reason" placeholder="Extra note for the user (optional)" maxlength="200"'
        . ' style="flex:1;min-width:200px;' . $style . '">';
}

function mod_notify(PDO $pdo, int $uid, string $title, string $body, string $type): bool
{
    try {
        admin_send_notification($pdo, [
            'target'    => 'user',
            'user_id'   => $uid,
            'title'     => $title,
            'body'      => $body,
            'type'      => $type,
            'important' => true,
        ]);
        return true;
    } catch (Throwable $e) {
        error_log("[moderation] notify $type to #$uid failed: " . $e->getMessage());
        return false;
    }
}

/** Returns true when the notification was sent. */
function mod_ban_user(PDO $pdo, int $uid, string $reason): bool
{
    $pdo->prepare("UPDATE users SET is_banned=1, ban_reason=?, banned_at=NOW() WHERE id=?")->execute([$reason, $uid]);

    // Tell them first, while their device is still registered.
    $sent = mod_notify($pdo, $uid, 'Account suspended',
        "Your Goreto account has been suspended. Reason: $reason. If you think this is a mistake, contact Goreto support.",
        'account_banned');

    try {
        $pdo->prepare("UPDATE user_auth_tokens SET revoked_at=NOW() WHERE user_id=? AND revoked_at IS NULL")->execute([$uid]);
    } catch (Throwable $e) {}
    try {
        $pdo->prepare("DELETE FROM live_streams WHERE user_id=?")->execute([$uid]);
    } catch (Throwable $e) {}
    return $sent;
}

function mod_unban_user(PDO $pdo, int $uid): bool
{
    $pdo->prepare("UPDATE users SET is_banned=0, ban_reason=NULL, banned_at=NULL WHERE id=?")->execute([$uid]);
    return mod_notify($pdo, $uid, 'Account restored',
        'Good news! Your Goreto account is active again. Please follow the community guidelines to keep it that way.',
        'account_unbanned');
}
