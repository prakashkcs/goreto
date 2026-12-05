<?php
// Earned coins: coins that came from other people (gifts, sold gifts, paid
// chat, chat packages, subscriptions). Only these can be redeemed; coins
// bought with Apple / Google in-app purchase or given as bonuses cannot.
// Kept in user_wallets.earned_coins, never above balance_coins.
//
// The column is added once at deploy time (ALTER TABLE ... earned_coins).
// No ALTER here: these run inside money transactions, and an ALTER would
// commit them early.

function earned_add(PDO $pdo, int $userId, int $coins): void
{
    if ($userId <= 0 || $coins <= 0) return;
    try {
        $pdo->prepare("UPDATE user_wallets SET earned_coins = earned_coins + ? WHERE user_id = ?")
            ->execute([$coins, $userId]);
    } catch (Throwable $e) {}
}

function earned_sub(PDO $pdo, int $userId, int $coins): void
{
    if ($userId <= 0 || $coins <= 0) return;
    try {
        $pdo->prepare("UPDATE user_wallets SET earned_coins = GREATEST(0, earned_coins - ?) WHERE user_id = ?")
            ->execute([$coins, $userId]);
    } catch (Throwable $e) {}
}

/** Coins this user may redeem now (earned, but never more than the balance). */
function earned_redeemable(PDO $pdo, int $userId): int
{
    try {
        $st = $pdo->prepare("SELECT LEAST(COALESCE(earned_coins, 0), COALESCE(balance_coins, 0)) FROM user_wallets WHERE user_id = ?");
        $st->execute([$userId]);
        return max(0, (int) $st->fetchColumn());
    } catch (Throwable $e) {
        return 0;
    }
}
