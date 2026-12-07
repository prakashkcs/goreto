<?php
// Demo accounts (users.is_demo = 1) exist only to make App Store / Play
// screenshots look lived-in. The two worlds never mix: real people only see
// real people, and a demo viewer (the screenshot account) only sees demo
// accounts, so no real person's photo ends up in a screenshot and nothing a
// demo account does reaches a real person. Every list of people or posts
// adds demo_hide_sql().
//
// Add the column once at deploy time:
//   ALTER TABLE users ADD COLUMN is_demo TINYINT(1) NOT NULL DEFAULT 0

function demo_viewer(PDO $pdo, int $viewerId): bool
{
    static $cache = [];
    if ($viewerId <= 0) return false;
    if (array_key_exists($viewerId, $cache)) return $cache[$viewerId];
    try {
        $st = $pdo->prepare("SELECT COALESCE(is_demo, 0) FROM users WHERE id = ? LIMIT 1");
        $st->execute([$viewerId]);
        return $cache[$viewerId] = ((int) $st->fetchColumn() === 1);
    } catch (Throwable $e) {
        return $cache[$viewerId] = false;
    }
}

/**
 * " AND COALESCE(<alias>.is_demo,0) = 0" for real viewers, "= 1" for a demo
 * viewer. $alias is the users-table alias in the query (a fixed identifier,
 * never user input).
 */
function demo_hide_sql(PDO $pdo, int $viewerId, string $alias = 'u'): string
{
    if (!preg_match('/^[A-Za-z_][A-Za-z0-9_]*$/', $alias)) $alias = 'u';
    return " AND COALESCE($alias.is_demo, 0) = " . (demo_viewer($pdo, $viewerId) ? '1' : '0');
}

/** Same, for a subquery on a user id column (no users join in the query). */
function demo_hide_uid_sql(PDO $pdo, int $viewerId, string $uidExpr): string
{
    if (!preg_match('/^[A-Za-z_][A-Za-z0-9_.]*$/', $uidExpr)) return '';
    $op = demo_viewer($pdo, $viewerId) ? 'IN' : 'NOT IN';
    return " AND $uidExpr $op (SELECT id FROM users WHERE COALESCE(is_demo, 0) = 1)";
}
