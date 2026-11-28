<?php
// usage_analytics.php — "Deep Analytics": who used the app, for how long,
// where they spent the time and what they did.
//
// Sources
//   * App usage (time, sessions, screens, hours): app_sessions,
//     app_screen_daily, app_active_hourly, filled by api/v1/usage.php from
//     app builds that include UsageTracker. Older builds send nothing.
//   * Actions (posts, likes, messages, calls, gifts, ...): counted straight
//     from their own tables, so they are exact and go back in time.
//   * "Active" = opened the app (heartbeat) OR did anything recorded in the
//     tables above OR used the API (auth token last used) that day.
// Days are Nepal time. Charts are inline SVG (the admin CSP blocks scripts);
// hover a point or bar for its value.
require_once __DIR__ . '/_core.php';
admin_require_login();
$pageTitle = 'Deep Analytics';
$activeNav = 'usage_analytics';

if (!function_exists('h')) {
    function h($s): string { return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8'); }
}

try { $pdo->exec("SET time_zone = '+00:00'"); } catch (Throwable $_) {}

$TZ   = new DateTimeZone('Asia/Kathmandu');
$UTC  = new DateTimeZone('UTC');
$OFF  = '+05:45';
$range = (int) ($_GET['r'] ?? 30);
if (!in_array($range, [7, 14, 30, 90], true)) $range = 30;
$focus = max(0, (int) ($_GET['user'] ?? 0));

$now   = new DateTime('now', $TZ);
$today = $now->format('Y-m-d');
$days  = [];
for ($i = $range - 1; $i >= 0; $i--) $days[] = (clone $now)->modify("-$i day")->format('Y-m-d');
$fromDay = $days[0];

function ua_utc(string $nptDay, DateTimeZone $tz, DateTimeZone $utc): string
{
    return (new DateTime("$nptDay 00:00:00", $tz))->setTimezone($utc)->format('Y-m-d H:i:s');
}
$fromUtc = ua_utc($fromDay, $TZ, $UTC);
$actWindowDays = max($range, 30) + 31; // room for 30-day retention
$actFromDay = (clone $now)->modify('-' . ($actWindowDays - 1) . ' day')->format('Y-m-d');
$actFromUtc = ua_utc($actFromDay, $TZ, $UTC);

function ua_rows(PDO $pdo, string $sql, array $p = []): array
{
    try { $st = $pdo->prepare($sql); $st->execute($p); return $st->fetchAll(PDO::FETCH_ASSOC); }
    catch (Throwable $e) { error_log('usage_analytics: ' . $e->getMessage()); return []; }
}
function ua_one(PDO $pdo, string $sql, array $p = [])
{
    $r = ua_rows($pdo, $sql, $p);
    return $r ? reset($r[0]) : null;
}
function ua_dur(int $s): string
{
    if ($s <= 0) return '0m';
    $h = intdiv($s, 3600); $m = intdiv($s % 3600, 60);
    if ($h > 0) return $h . 'h ' . $m . 'm';
    if ($m > 0) return $m . 'm ' . ($s % 60) . 's';
    return $s . 's';
}
function ua_npt(?string $utc, string $fmt = 'M j, H:i'): string
{
    if (!$utc) return '—';
    try {
        return (new DateTime($utc, new DateTimeZone('UTC')))->setTimezone(new DateTimeZone('Asia/Kathmandu'))->format($fmt);
    } catch (Throwable $_) { return '—'; }
}
function ua_ago(?string $utc): string
{
    if (!$utc) return 'never';
    $t = strtotime($utc . ' UTC'); if (!$t) return '—';
    $d = time() - $t;
    if ($d < 90) return 'just now';
    if ($d < 3600) return floor($d / 60) . 'm ago';
    if ($d < 86400) return floor($d / 3600) . 'h ago';
    return floor($d / 86400) . 'd ago';
}
function ua_screen(string $raw): string
{
    static $map = [
        'Home: Home feed' => 'Home feed', 'Home: Reels' => 'Reels', 'Home: Matches' => 'Matches',
        'Home: Chats' => 'Chat list', 'Home: Profile' => 'My profile', 'ReelsScreen' => 'Reels',
        'ChatScreen' => 'Chat (1-to-1)', 'ChatListScreen' => 'Chat list', 'GroupChatScreen' => 'Group chat',
        'LiveRoomScreen' => 'Live room', 'ProfileScreen' => 'Profile', 'SettingsScreen' => 'Settings',
        'KycScreen' => 'KYC', 'WalletScreen' => 'Wallet', 'NotificationsScreen' => 'Notifications',
        'SearchScreen' => 'Search', 'PublishPostScreen' => 'Create post', 'StartScreen' => 'Splash',
        'LoginScreen' => 'Login', 'Launch' => 'App launch', 'NearbyAlertScreen' => 'Nearby alert',
        'ProposalsScreen' => 'Proposals', 'FollowListScreen' => 'Followers / following',
        'PrivacyControlsScreen' => 'Privacy settings', 'ManagePlansScreen' => 'Subscription plans',
    ];
    if (isset($map[$raw])) return $map[$raw];
    $s = preg_replace('/(Screen|Page|View)$/', '', $raw);
    return trim(preg_replace('/(?<=[a-z])(?=[A-Z])/', ' ', $s)) ?: $raw;
}

// ── which tables/columns exist (older installs may lack some) ────────────
$cols = [];
foreach (ua_rows($pdo, "SELECT TABLE_NAME t, COLUMN_NAME c FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = DATABASE()") as $r) {
    $cols[$r['t']][$r['c']] = true;
}
$has = fn(string $t, string ...$c) => isset($cols[$t]) && !array_diff($c, array_keys($cols[$t]));
$usageReady = $has('app_sessions', 'session_id') && $has('app_screen_daily', 'screen') && $has('app_active_hourly', 'hour');

// Things a user does, counted from their own tables: key => [label, [[table, user col, time col, value expr], ...]]
$ACTIONS = [
    'posts'     => ['Posts',          [['posts', 'user_id', 'created_at', 'COUNT(*)']]],
    'stories'   => ['Stories',        [['stories', 'user_id', 'created_at', 'COUNT(*)']]],
    'likes'     => ['Likes',          [['post_likes', 'user_id', 'created_at', 'COUNT(*)'], ['likes', 'user_id', 'created_at', 'COUNT(*)']]],
    'comments'  => ['Comments',       [['comments', 'user_id', 'created_at', 'COUNT(*)'], ['post_comments', 'user_id', 'created_at', 'COUNT(*)']]],
    'messages'  => ['Messages',       [['messages', 'sender_id', 'created_at', 'COUNT(*)']]],
    'group_msg' => ['Group messages', [['chat_group_messages', 'sender_id', 'created_at', 'COUNT(*)']]],
    'calls'     => ['Calls',          [['calls', 'caller_id', 'created_at', 'COUNT(*)']]],
    'gifts'     => ['Gifts sent',     [['gift_transactions', 'sender_id', 'created_at', 'COUNT(*)']]],
    'coins'     => ['Gift coins',     [['gift_transactions', 'sender_id', 'created_at', 'COALESCE(SUM(coins),0)']]],
    'follows'   => ['Follows',        [['follows', 'follower_id', 'created_at', 'COUNT(*)']]],
    'proposals' => ['Proposals',      [['proposals', 'sender_id', 'created_at', 'COUNT(*)']]],
    'pviews'    => ['Profile views',  [['profile_views', 'viewer_id', 'viewed_at', 'COUNT(*)']]],
    'postviews' => ['Post views',     [['post_views', 'user_id', 'created_at', 'COUNT(*)']]],
    'storyv'    => ['Story views',    [['story_views', 'viewer_id', 'created_at', 'COUNT(*)']]],
];

/** Per-day totals of one action, optionally for one user. */
function ua_action_daily(PDO $pdo, array $sources, callable $has, string $fromUtc, string $off, int $uid = 0): array
{
    $out = [];
    foreach ($sources as [$t, $u, $c, $agg]) {
        if (!$has($t, $u, $c)) continue;
        $where = "$c >= ?" . ($uid ? " AND $u = ?" : '');
        $p = $uid ? [$fromUtc, $uid] : [$fromUtc];
        foreach (ua_rows($pdo, "SELECT DATE(CONVERT_TZ($c, '+00:00', '$off')) d, $agg n FROM $t WHERE $where GROUP BY d", $p) as $r) {
            $out[$r['d']] = ($out[$r['d']] ?? 0) + (int) $r['n'];
        }
    }
    return $out;
}

// ── activity map: uid => [day => true] over the activity window ─────────
$parts = [];
if ($usageReady) $parts[] = "SELECT user_id uid, day d FROM app_active_hourly WHERE day >= '$actFromDay'";
foreach ($ACTIONS as $k => [$label, $srcs]) {
    if ($k === 'coins') continue;
    foreach ($srcs as [$t, $u, $c]) {
        if ($has($t, $u, $c)) $parts[] = "SELECT $u uid, DATE(CONVERT_TZ($c, '+00:00', '$OFF')) d FROM $t WHERE $c >= '$actFromUtc'";
    }
}
if ($has('user_auth_tokens', 'user_id', 'last_used_at')) {
    $parts[] = "SELECT user_id uid, DATE(CONVERT_TZ(last_used_at, '+00:00', '$OFF')) d FROM user_auth_tokens WHERE last_used_at >= '$actFromUtc'";
}
$parts[] = "SELECT id uid, DATE(CONVERT_TZ(created_at, '+00:00', '$OFF')) d FROM users WHERE created_at >= '$actFromUtc'";
$activity = [];
foreach (ua_rows($pdo, "SELECT DISTINCT uid, d FROM (" . implode(' UNION ALL ', $parts) . ") x WHERE uid > 0") as $r) {
    $activity[(int) $r['uid']][$r['d']] = true;
}
$activeOn = function (string $d) use ($activity): int {
    $n = 0; foreach ($activity as $ds) if (isset($ds[$d])) $n++; return $n;
};
$activeBetween = function (string $a, string $b) use ($activity): int {
    $n = 0;
    foreach ($activity as $ds) foreach ($ds as $d => $_) if ($d >= $a && $d <= $b) { $n++; break; }
    return $n;
};
$dau = []; foreach ($days as $d) $dau[$d] = $activeOn($d);
$wau = $activeBetween((clone $now)->modify('-6 day')->format('Y-m-d'), $today);
$mau = $activeBetween((clone $now)->modify('-29 day')->format('Y-m-d'), $today);
$activeRange = $activeBetween($fromDay, $today);
$returning = 0;
foreach ($activity as $ds) {
    $c = 0; foreach ($ds as $d => $_) if ($d >= $fromDay) $c++;
    if ($c >= 2) $returning++;
}
$avgDau = $days ? array_sum($dau) / count($days) : 0;
$stickiness = $mau ? round(100 * $avgDau / $mau) : 0;

// ── signups ──────────────────────────────────────────────────────────────
$signups = array_fill_keys($days, 0);
foreach (ua_rows($pdo, "SELECT DATE(CONVERT_TZ(created_at, '+00:00', '$OFF')) d, COUNT(*) n FROM users WHERE created_at >= ? GROUP BY d", [$fromUtc]) as $r) {
    if (isset($signups[$r['d']])) $signups[$r['d']] = (int) $r['n'];
}
$totalUsers = (int) ua_one($pdo, "SELECT COUNT(*) FROM users");

// ── app usage (tracked builds) ───────────────────────────────────────────
$timeByDay = array_fill_keys($days, 0);
$trackedUsersByDay = array_fill_keys($days, 0);
$screens = [];
$onlineNow = [];
$sessions = ['n' => 0, 'avg' => 0, 'users' => 0];
$platforms = [];
$versions = [];
$heat = []; // [weekday 0..6][hour] => user-hours
$hourUsers = array_fill(0, 24, 0);
if ($usageReady) {
    foreach (ua_rows($pdo, "SELECT day d, SUM(seconds) s, COUNT(DISTINCT user_id) u FROM app_screen_daily WHERE day >= ? GROUP BY day", [$fromDay]) as $r) {
        if (isset($timeByDay[$r['d']])) { $timeByDay[$r['d']] = (int) $r['s']; $trackedUsersByDay[$r['d']] = (int) $r['u']; }
    }
    $screens = ua_rows($pdo, "SELECT screen, SUM(seconds) s, SUM(views) v, COUNT(DISTINCT user_id) u FROM app_screen_daily WHERE day >= ? GROUP BY screen ORDER BY s DESC LIMIT 25", [$fromDay]);
    $onlineNow = ua_rows($pdo, "SELECT u.id, u.name, u.username, u.profile_pic, s.platform, s.last_seen_at
        FROM app_sessions s JOIN users u ON u.id = s.user_id
        WHERE s.last_seen_at >= UTC_TIMESTAMP() - INTERVAL 150 SECOND AND s.ended_at IS NULL
        GROUP BY u.id ORDER BY s.last_seen_at DESC LIMIT 60");
    $sr = ua_rows($pdo, "SELECT COUNT(*) n, COALESCE(AVG(active_sec),0) a, COUNT(DISTINCT user_id) u FROM app_sessions WHERE started_at >= ? AND active_sec > 0", [$fromUtc]);
    if ($sr) $sessions = ['n' => (int) $sr[0]['n'], 'avg' => (int) $sr[0]['a'], 'users' => (int) $sr[0]['u']];
    $platforms = ua_rows($pdo, "SELECT IF(platform='', 'unknown', platform) p, COUNT(DISTINCT user_id) u, COUNT(*) n, SUM(active_sec) s FROM app_sessions WHERE started_at >= ? GROUP BY p ORDER BY u DESC", [$fromUtc]);
    $versions = ua_rows($pdo, "SELECT IF(app_version='', 'unknown', app_version) v, COUNT(DISTINCT user_id) u FROM app_sessions WHERE started_at >= ? GROUP BY v ORDER BY u DESC LIMIT 8", [$fromUtc]);
    foreach (ua_rows($pdo, "SELECT day, hour, COUNT(*) u FROM app_active_hourly WHERE day >= ? GROUP BY day, hour", [$fromDay]) as $r) {
        $w = (int) date('w', strtotime($r['day']));
        $heat[$w][(int) $r['hour']] = ($heat[$w][(int) $r['hour']] ?? 0) + (int) $r['u'];
        $hourUsers[(int) $r['hour']] += (int) $r['u'];
    }
}
$totalTime = array_sum($timeByDay);
$avgPerUserDay = [];
foreach ($days as $d) $avgPerUserDay[$d] = $trackedUsersByDay[$d] ? (int) round($timeByDay[$d] / $trackedUsersByDay[$d]) : 0;
$userDays = array_sum($trackedUsersByDay);
$avgTimePerUser = $userDays ? (int) round($totalTime / $userDays) : 0;

// ── actions per day ──────────────────────────────────────────────────────
$actionDaily = [];
foreach ($ACTIONS as $k => [$label, $srcs]) $actionDaily[$k] = ua_action_daily($pdo, $srcs, $has, $fromUtc, $OFF);

// ── retention: did new users come back? ──────────────────────────────────
$ret = ['d1' => [0, 0], 'd7' => [0, 0], 'd30' => [0, 0]];
foreach (ua_rows($pdo, "SELECT id, DATE(CONVERT_TZ(created_at, '+00:00', '$OFF')) d FROM users WHERE created_at >= ?", [$actFromUtc]) as $r) {
    $sd = $r['d']; $ds = $activity[(int) $r['id']] ?? [];
    foreach (['d1' => 1, 'd7' => 7, 'd30' => 30] as $k => $n) {
        $last = date('Y-m-d', strtotime("$sd +$n day"));
        if ($last > $today) continue; // too new to judge
        $ret[$k][1]++;
        foreach ($ds as $d => $_) if ($d > $sd && $d <= $last) { $ret[$k][0]++; break; }
    }
}

// ── top users ────────────────────────────────────────────────────────────
$userTime = [];
if ($usageReady) {
    foreach (ua_rows($pdo, "SELECT user_id, SUM(seconds) s FROM app_screen_daily WHERE day >= ? GROUP BY user_id", [$fromDay]) as $r) $userTime[(int) $r['user_id']] = (int) $r['s'];
}
$candidates = $userTime;
foreach ($activity as $uid => $ds) foreach ($ds as $d => $_) if ($d >= $fromDay) { $candidates[$uid] = $candidates[$uid] ?? 0; break; }
arsort($candidates);
$topIds = array_slice(array_keys($candidates), 0, 50);
$topUsers = [];
if ($topIds) {
    $in = implode(',', array_map('intval', $topIds));
    $info = [];
    foreach (ua_rows($pdo, "SELECT id, name, username, profile_pic, created_at FROM users WHERE id IN ($in)") as $r) $info[(int) $r['id']] = $r;
    $sess = [];
    if ($usageReady) {
        foreach (ua_rows($pdo, "SELECT user_id, COUNT(*) n, MAX(last_seen_at) l,
                 SUBSTRING_INDEX(GROUP_CONCAT(platform ORDER BY last_seen_at DESC), ',', 1) p,
                 SUBSTRING_INDEX(GROUP_CONCAT(app_version ORDER BY last_seen_at DESC), ',', 1) v
                 FROM app_sessions WHERE user_id IN ($in) AND started_at >= ? GROUP BY user_id", [$fromUtc]) as $r) $sess[(int) $r['user_id']] = $r;
    }
    $topScreen = [];
    if ($usageReady) {
        foreach (ua_rows($pdo, "SELECT user_id, screen, SUM(seconds) s FROM app_screen_daily WHERE user_id IN ($in) AND day >= ? GROUP BY user_id, screen ORDER BY s DESC", [$fromDay]) as $r) {
            $topScreen[(int) $r['user_id']] = $topScreen[(int) $r['user_id']] ?? $r['screen'];
        }
    }
    $lastTok = [];
    if ($has('user_auth_tokens', 'last_used_at')) {
        foreach (ua_rows($pdo, "SELECT user_id, MAX(last_used_at) l FROM user_auth_tokens WHERE user_id IN ($in) GROUP BY user_id") as $r) $lastTok[(int) $r['user_id']] = $r['l'];
    }
    foreach ($topIds as $uid) {
        if (!isset($info[$uid])) continue;
        $ad = 0; foreach ($activity[$uid] ?? [] as $d => $_) if ($d >= $fromDay) $ad++;
        $last = max((string) ($sess[$uid]['l'] ?? ''), (string) ($lastTok[$uid] ?? ''));
        $topUsers[] = $info[$uid] + [
            'time' => $userTime[$uid] ?? 0, 'sessions' => (int) ($sess[$uid]['n'] ?? 0), 'days' => $ad,
            'platform' => $sess[$uid]['p'] ?? '', 'version' => $sess[$uid]['v'] ?? '',
            'top' => $topScreen[$uid] ?? '', 'last' => $last ?: null,
        ];
    }
}

// ── single user drill-down ───────────────────────────────────────────────
$U = null;
if ($focus) {
    $r = ua_rows($pdo, "SELECT * FROM users WHERE id = ?", [$focus]);
    if ($r) {
        $U = $r[0];
        $U['daily'] = array_fill_keys($days, 0);
        $U['screens'] = []; $U['hours'] = array_fill(0, 24, 0); $U['sessions'] = [];
        if ($usageReady) {
            foreach (ua_rows($pdo, "SELECT day, SUM(seconds) s FROM app_screen_daily WHERE user_id = ? AND day >= ? GROUP BY day", [$focus, $fromDay]) as $x) {
                if (isset($U['daily'][$x['day']])) $U['daily'][$x['day']] = (int) $x['s'];
            }
            $U['screens'] = ua_rows($pdo, "SELECT screen, SUM(seconds) s, SUM(views) v FROM app_screen_daily WHERE user_id = ? AND day >= ? GROUP BY screen ORDER BY s DESC", [$focus, $fromDay]);
            foreach (ua_rows($pdo, "SELECT hour, SUM(seconds) s FROM app_active_hourly WHERE user_id = ? AND day >= ? GROUP BY hour", [$focus, $fromDay]) as $x) $U['hours'][(int) $x['hour']] = (int) $x['s'];
            $U['sessions'] = ua_rows($pdo, "SELECT * FROM app_sessions WHERE user_id = ? ORDER BY started_at DESC LIMIT 30", [$focus]);
        }
        $U['total'] = array_sum($U['daily']);
        $U['days'] = 0; foreach ($activity[$focus] ?? [] as $d => $_) if ($d >= $fromDay) $U['days']++;
        $U['nsess'] = (int) ua_one($pdo, "SELECT COUNT(*) FROM app_sessions WHERE user_id = ? AND started_at >= ? AND active_sec > 0", [$focus, $fromUtc]);
        $U['last'] = max((string) ua_one($pdo, "SELECT MAX(last_seen_at) FROM app_sessions WHERE user_id = ?", [$focus]),
                         (string) ua_one($pdo, "SELECT MAX(last_used_at) FROM user_auth_tokens WHERE user_id = ?", [$focus])) ?: null;
        $U['online'] = (int) ua_one($pdo, "SELECT COUNT(*) FROM app_sessions WHERE user_id = ? AND last_seen_at >= UTC_TIMESTAMP() - INTERVAL 150 SECOND AND ended_at IS NULL", [$focus]) > 0;

        // Counts in range: done by them, and done to them.
        $cnt = function (string $t, string $u, string $c, string $agg = 'COUNT(*)') use ($pdo, $has, $focus, $fromUtc) {
            return $has($t, $u, $c) ? (int) ua_one($pdo, "SELECT $agg FROM $t WHERE $u = ? AND $c >= ?", [$focus, $fromUtc]) : 0;
        };
        $U['done'] = [
            'Posts' => $cnt('posts', 'user_id', 'created_at'),
            'Stories' => $cnt('stories', 'user_id', 'created_at'),
            'Likes given' => $cnt('post_likes', 'user_id', 'created_at') + $cnt('likes', 'user_id', 'created_at'),
            'Comments' => $cnt('comments', 'user_id', 'created_at') + $cnt('post_comments', 'user_id', 'created_at'),
            'Messages sent' => $cnt('messages', 'sender_id', 'created_at'),
            'Messages received' => $cnt('messages', 'receiver_id', 'created_at'),
            'Group messages' => $cnt('chat_group_messages', 'sender_id', 'created_at'),
            'Calls made' => $cnt('calls', 'caller_id', 'created_at'),
            'Calls received' => $cnt('calls', 'receiver_id', 'created_at'),
            'Gifts sent (coins)' => $cnt('gift_transactions', 'sender_id', 'created_at', 'COALESCE(SUM(coins),0)'),
            'Gifts received (coins)' => $cnt('gift_transactions', 'receiver_id', 'created_at', 'COALESCE(SUM(coins),0)'),
            'Followed' => $cnt('follows', 'follower_id', 'created_at'),
            'New followers' => $cnt('follows', 'following_id', 'created_at'),
            'Proposals sent' => $cnt('proposals', 'sender_id', 'created_at'),
            'Proposals received' => $cnt('proposals', 'receiver_id', 'created_at'),
            'Profiles viewed' => $cnt('profile_views', 'viewer_id', 'viewed_at'),
            'Profile views received' => $cnt('profile_views', 'profile_id', 'viewed_at'),
            'Posts viewed' => $cnt('post_views', 'user_id', 'created_at'),
        ];

        // Timeline of recent actions (never message text).
        $tl = [];
        $nm = "COALESCE(NULLIF(o.username,''), o.name, CONCAT('#', o.id))";
        $q = function (string $sql) use (&$tl, $pdo, $focus) {
            foreach (ua_rows($pdo, $sql . ' ORDER BY at DESC LIMIT 60', [$focus]) as $r) $tl[] = $r;
        };
        if ($has('posts', 'user_id')) $q("SELECT created_at at, 'post' k, CONCAT('Posted a ', COALESCE(NULLIF(type,''),'post'), ' (#', id, ')') txt FROM posts WHERE user_id = ?");
        if ($has('stories', 'user_id')) $q("SELECT created_at at, 'story' k, 'Posted a story' txt FROM stories WHERE user_id = ?");
        if ($has('post_likes', 'user_id')) $q("SELECT created_at at, 'like' k, CONCAT('Liked post #', post_id) txt FROM post_likes WHERE user_id = ?");
        if ($has('comments', 'user_id')) $q("SELECT created_at at, 'comment' k, CONCAT('Commented on post #', post_id) txt FROM comments WHERE user_id = ?");
        if ($has('post_comments', 'user_id')) $q("SELECT created_at at, 'comment' k, CONCAT('Commented on post #', post_id) txt FROM post_comments WHERE user_id = ?");
        if ($has('messages', 'sender_id')) $q("SELECT m.created_at at, 'message' k, CONCAT('Sent a ', IF(m.type IN ('','text') OR m.type IS NULL, 'message', m.type), ' to @', $nm) txt FROM messages m LEFT JOIN users o ON o.id = m.receiver_id WHERE m.sender_id = ?");
        if ($has('chat_group_messages', 'sender_id')) $q("SELECT created_at at, 'group' k, CONCAT('Wrote in group #', group_id) txt FROM chat_group_messages WHERE sender_id = ?");
        if ($has('calls', 'caller_id')) $q("SELECT c.created_at at, 'call' k, CONCAT('Called @', $nm, ' (', COALESCE(c.type,''), ', ', COALESCE(c.status,''), ')') txt FROM calls c LEFT JOIN users o ON o.id = c.receiver_id WHERE c.caller_id = ?");
        if ($has('calls', 'receiver_id')) $q("SELECT c.created_at at, 'call' k, CONCAT('Call from @', $nm, ' (', COALESCE(c.type,''), ', ', COALESCE(c.status,''), ')') txt FROM calls c LEFT JOIN users o ON o.id = c.caller_id WHERE c.receiver_id = ?");
        if ($has('gift_transactions', 'sender_id')) $q("SELECT g.created_at at, 'gift' k, CONCAT('Sent a gift (', g.coins, ' coins) to @', $nm) txt FROM gift_transactions g LEFT JOIN users o ON o.id = g.receiver_id WHERE g.sender_id = ?");
        if ($has('gift_transactions', 'receiver_id')) $q("SELECT g.created_at at, 'gift' k, CONCAT('Got a gift (', g.coins, ' coins) from @', $nm) txt FROM gift_transactions g LEFT JOIN users o ON o.id = g.sender_id WHERE g.receiver_id = ?");
        if ($has('follows', 'follower_id')) $q("SELECT f.created_at at, 'follow' k, CONCAT('Followed @', $nm) txt FROM follows f LEFT JOIN users o ON o.id = f.following_id WHERE f.follower_id = ?");
        if ($has('proposals', 'sender_id')) $q("SELECT p.created_at at, 'proposal' k, CONCAT('Sent a proposal to @', $nm) txt FROM proposals p LEFT JOIN users o ON o.id = p.receiver_id WHERE p.sender_id = ?");
        if ($has('profile_views', 'viewer_id')) $q("SELECT v.viewed_at at, 'view' k, CONCAT('Viewed @', $nm, '''s profile') txt FROM profile_views v LEFT JOIN users o ON o.id = v.profile_id WHERE v.viewer_id = ?");
        if ($usageReady) $q("SELECT started_at at, 'session' k, CONCAT('Opened the app (', IF(platform='','?',platform), ' ', app_version, ') — ', FLOOR(active_sec/60), 'm ', MOD(active_sec,60), 's') txt FROM app_sessions WHERE user_id = ?");
        usort($tl, fn($a, $b) => strcmp((string) $b['at'], (string) $a['at']));
        $U['timeline'] = array_slice($tl, 0, 80);
    }
}

// ── SVG chart helpers (no JavaScript needed) ─────────────────────────────
function ua_short(string $d): string { return date('M j', strtotime($d)); }

/** Line chart. $series = [[name, color, [values...]], ...]; tooltips via <title>. */
function ua_line(array $labels, array $series, callable $fmt, int $h = 220): string
{
    $W = 800; $padL = 46; $padR = 12; $padT = 14; $padB = 26;
    $max = 0; foreach ($series as $s) $max = max($max, ...array_values($s[2] ?: [0]));
    $max = $max > 0 ? $max * 1.12 : 1;
    $n = count($labels); $cw = $W - $padL - $padR; $ch = $h - $padT - $padB;
    $x = fn($i) => $padL + ($n > 1 ? $cw * $i / ($n - 1) : $cw / 2);
    $y = fn($v) => $padT + $ch - $ch * $v / $max;
    $o = "<svg viewBox=\"0 0 $W $h\" class=\"ua-svg\" role=\"img\">";
    for ($g = 0; $g <= 4; $g++) {
        $gy = $padT + $ch * $g / 4; $gv = $max * (4 - $g) / 4;
        $o .= "<line x1=\"$padL\" x2=\"" . ($W - $padR) . "\" y1=\"$gy\" y2=\"$gy\" class=\"ua-grid\"/>";
        $o .= "<text x=\"" . ($padL - 6) . "\" y=\"" . ($gy + 4) . "\" class=\"ua-axis\" text-anchor=\"end\">" . h($fmt($gv, true)) . "</text>";
    }
    $step = max(1, (int) ceil($n / 10));
    foreach ($labels as $i => $l) {
        if ($i % $step && $i !== $n - 1) continue;
        $o .= "<text x=\"" . $x($i) . "\" y=\"" . ($h - 6) . "\" class=\"ua-axis\" text-anchor=\"middle\">" . h(ua_short($l)) . "</text>";
    }
    foreach ($series as $si => [$name, $color, $vals]) {
        $vals = array_values($vals); $pts = [];
        foreach ($vals as $i => $v) $pts[] = round($x($i), 1) . ',' . round($y($v), 1);
        if ($si === 0 && $pts) {
            $o .= "<defs><linearGradient id=\"uag$si\" x1=\"0\" y1=\"0\" x2=\"0\" y2=\"1\"><stop offset=\"0\" stop-color=\"$color\" stop-opacity=\".35\"/><stop offset=\"1\" stop-color=\"$color\" stop-opacity=\"0\"/></linearGradient></defs>";
            $o .= "<polygon fill=\"url(#uag$si)\" points=\"" . round($x(0), 1) . ',' . ($padT + $ch) . ' ' . implode(' ', $pts) . ' ' . round($x(count($vals) - 1), 1) . ',' . ($padT + $ch) . "\"/>";
        }
        $o .= "<polyline fill=\"none\" stroke=\"$color\" stroke-width=\"2.5\" stroke-linejoin=\"round\" stroke-linecap=\"round\" points=\"" . implode(' ', $pts) . "\"/>";
        foreach ($vals as $i => $v) {
            $o .= "<circle cx=\"" . round($x($i), 1) . "\" cy=\"" . round($y($v), 1) . "\" r=\"" . ($n > 40 ? 2 : 3.5) . "\" fill=\"$color\"><title>" . h(ua_short($labels[$i]) . " — $name: " . $fmt($v, false)) . "</title></circle>";
        }
    }
    return $o . '</svg>';
}

/** Bar chart. $labels are shown under every Nth bar. */
function ua_bars(array $labels, array $vals, string $color, callable $fmt, callable $lbl, int $h = 200): string
{
    $W = 800; $padL = 46; $padR = 12; $padT = 14; $padB = 26;
    $vals = array_values($vals); $n = max(1, count($vals));
    $max = max(1, ...($vals ?: [0])) * 1.12;
    $cw = $W - $padL - $padR; $ch = $h - $padT - $padB; $bw = $cw / $n;
    $o = "<svg viewBox=\"0 0 $W $h\" class=\"ua-svg\" role=\"img\">";
    for ($g = 0; $g <= 4; $g++) {
        $gy = $padT + $ch * $g / 4;
        $o .= "<line x1=\"$padL\" x2=\"" . ($W - $padR) . "\" y1=\"$gy\" y2=\"$gy\" class=\"ua-grid\"/>";
        $o .= "<text x=\"" . ($padL - 6) . "\" y=\"" . ($gy + 4) . "\" class=\"ua-axis\" text-anchor=\"end\">" . h($fmt($max * (4 - $g) / 4, true)) . "</text>";
    }
    $step = max(1, (int) ceil($n / 12));
    foreach ($vals as $i => $v) {
        $bh = $ch * $v / $max; $bx = $padL + $bw * $i + $bw * 0.15;
        $o .= "<rect x=\"" . round($bx, 1) . "\" y=\"" . round($padT + $ch - $bh, 1) . "\" width=\"" . round($bw * 0.7, 1) . "\" height=\"" . round(max($bh, $v > 0 ? 1.5 : 0), 1) . "\" rx=\"3\" fill=\"$color\"><title>" . h($lbl($labels[$i]) . ': ' . $fmt($v, false)) . "</title></rect>";
        if ($i % $step === 0 || $i === $n - 1) {
            $o .= "<text x=\"" . round($padL + $bw * ($i + 0.5), 1) . "\" y=\"" . ($h - 6) . "\" class=\"ua-axis\" text-anchor=\"middle\">" . h($lbl($labels[$i])) . "</text>";
        }
    }
    return $o . '</svg>';
}
$fmtN = fn($v, $axis) => $axis ? (string) round($v) : number_format((float) $v);
$fmtT = fn($v, $axis) => $axis ? ($v >= 3600 ? round($v / 3600, 1) . 'h' : round($v / 60) . 'm') : ua_dur((int) $v);
$lblDay = fn($d) => ua_short($d);
$lblHour = fn($hr) => sprintf('%02d', $hr);

require __DIR__ . '/_layout_header.php';
?>
<style>
  .ua-svg { width: 100%; height: auto; display: block }
  .ua-grid { stroke: rgba(255,255,255,.07); stroke-width: 1 }
  .ua-axis { fill: rgba(226,232,240,.5); font-size: 11px; font-family: Inter, sans-serif }
  .ua-svg circle:hover, .ua-svg rect:hover { opacity: .75 }
  .ua-kpis { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 12px; margin-bottom: 18px }
  .ua-kpi { background: rgba(255,255,255,.03); border: 1px solid var(--border); border-radius: 12px; padding: 14px }
  .ua-kpi .l { color: var(--muted); font-size: 12px; font-weight: 600 }
  .ua-kpi .v { font-size: 24px; font-weight: 900; margin-top: 4px }
  .ua-kpi .s { color: var(--muted); font-size: 11px; margin-top: 2px }
  .ua-kpi.live .v { color: #10b981 }
  .ua-kpi.live .l::before { content: ''; display: inline-block; width: 8px; height: 8px; border-radius: 50%; background: #10b981; margin-right: 6px; box-shadow: 0 0 0 4px rgba(16,185,129,.18) }
  .ua-row { display: grid; grid-template-columns: 1fr 1fr; gap: 14px; margin-bottom: 14px }
  @media (max-width: 1000px) { .ua-row { grid-template-columns: 1fr } }
  .ua-card { background: rgba(255,255,255,.03); border: 1px solid var(--border); border-radius: 12px; padding: 16px; margin-bottom: 14px; min-width: 0 }
  .ua-card h3 { margin: 0 0 4px; font-size: 15px }
  .ua-card .sub { color: var(--muted); font-size: 12px; margin-bottom: 12px }
  .ua-legend { display: flex; gap: 14px; font-size: 12px; color: var(--muted); margin-bottom: 6px }
  .ua-legend i { display: inline-block; width: 10px; height: 10px; border-radius: 3px; margin-right: 5px; vertical-align: -1px }
  .ua-hbar { display: grid; grid-template-columns: 170px 1fr 92px; gap: 10px; align-items: center; margin: 7px 0; font-size: 13px }
  .ua-hbar .track { height: 10px; background: rgba(255,255,255,.06); border-radius: 6px; overflow: hidden }
  .ua-hbar .fill { height: 100%; border-radius: 6px; background: linear-gradient(90deg, #7c3aed, #ec4899) }
  .ua-hbar .val { text-align: right; color: var(--muted); font-variant-numeric: tabular-nums }
  .ua-heat { border-collapse: separate; border-spacing: 3px; width: 100%; font-size: 11px }
  .ua-heat td { height: 22px; border-radius: 4px; text-align: center; color: rgba(255,255,255,.8) }
  .ua-heat th { color: var(--muted); font-weight: 600; font-size: 10px }
  .ua-range { display: flex; gap: 6px; flex-wrap: wrap; align-items: center; margin-bottom: 16px }
  .ua-range a { padding: 7px 14px; border-radius: 999px; border: 1px solid var(--border2); color: var(--text); text-decoration: none; font-size: 13px; font-weight: 600 }
  .ua-range a.on { background: var(--grad); border-color: transparent }
  .ua-note { background: rgba(124,58,237,.1); border: 1px solid rgba(124,58,237,.3); border-radius: 10px; padding: 10px 14px; font-size: 12.5px; color: #e9ddff; margin-bottom: 16px }
  .ua-online { display: flex; flex-wrap: wrap; gap: 8px }
  .ua-chip { display: flex; align-items: center; gap: 8px; padding: 5px 10px 5px 5px; border-radius: 999px; background: rgba(16,185,129,.1); border: 1px solid rgba(16,185,129,.3); font-size: 12px; color: var(--text); text-decoration: none }
  .ua-av { width: 26px; height: 26px; border-radius: 50%; object-fit: cover; background: #222; flex: none }
  .ua-tbl td, .ua-tbl th { padding: 8px 10px; text-align: left; white-space: nowrap }
  .ua-tbl tbody tr:hover { background: rgba(255,255,255,.03) }
  .ua-tbl a { color: #c4b5fd; text-decoration: none; font-weight: 700 }
  .ua-num { text-align: right !important; font-variant-numeric: tabular-nums }
  .ua-tl { list-style: none; margin: 0; padding: 0; max-height: 520px; overflow: auto }
  .ua-tl li { display: grid; grid-template-columns: 120px 1fr; gap: 10px; padding: 7px 0; border-bottom: 1px solid var(--border); font-size: 13px }
  .ua-tl .t { color: var(--muted); font-variant-numeric: tabular-nums }
  .ua-tag { display: inline-block; font-size: 10px; font-weight: 800; padding: 2px 7px; border-radius: 6px; margin-right: 6px; background: rgba(255,255,255,.08); text-transform: uppercase }
  .ua-done { display: grid; grid-template-columns: repeat(auto-fill, minmax(160px, 1fr)); gap: 10px }
  .ua-done div { background: rgba(255,255,255,.03); border: 1px solid var(--border); border-radius: 10px; padding: 10px }
  .ua-done b { display: block; font-size: 20px }
  .ua-done span { color: var(--muted); font-size: 12px }
</style>

<div class="ua-range">
  <b style="margin-right:6px">Range:</b>
  <?php foreach ([7, 14, 30, 90] as $r): ?>
    <a class="<?= $r === $range ? 'on' : '' ?>" href="?r=<?= $r ?><?= $focus ? '&user=' . $focus : '' ?>">Last <?= $r ?> days</a>
  <?php endforeach; ?>
  <span style="color:var(--muted);font-size:12px;margin-left:auto">Nepal time · updated <?= h($now->format('M j, H:i')) ?></span>
</div>

<?php if (!$usageReady): ?>
  <div class="ua-note">App usage tables are not created yet. Create them with the SQL in <code>docs/USAGE-ANALYTICS.md</code>.</div>
<?php elseif ($totalTime === 0): ?>
  <div class="ua-note">No time-in-app data yet. Time, sessions, screens and hours are recorded by app builds that include usage tracking (from 1.0.5+10 onwards), so these charts fill in as people update. Active users and all action counts below are already exact for past dates.</div>
<?php endif; ?>

<?php if ($focus && !$U): ?>
  <div class="ua-note">User #<?= (int) $focus ?> not found. <a href="?r=<?= $range ?>">Back to overview</a></div>
<?php endif; ?>

<?php if ($U): ?>
  <!-- ═══════════════════ single user ═══════════════════ -->
  <div class="ua-card" style="display:flex;gap:14px;align-items:center;flex-wrap:wrap">
    <?php if (!empty($U['profile_pic'])): ?><img class="ua-av" style="width:58px;height:58px" src="<?= h($U['profile_pic']) ?>" alt=""><?php endif; ?>
    <div style="flex:1;min-width:220px">
      <div style="font-size:20px;font-weight:900"><?= h($U['name'] ?? '') ?>
        <?php if ($U['online']): ?><span class="badge ok" style="margin-left:6px">ONLINE NOW</span><?php endif; ?></div>
      <div style="color:var(--muted)">@<?= h($U['username'] ?? '') ?> · #<?= (int) $U['id'] ?> · joined <?= h(ua_npt($U['created_at'] ?? null, 'M j, Y')) ?>
        · KYC <?= h($U['kyc_status'] ?: 'none') ?> · monetization <?= h($U['subscription_status'] ?: 'inactive') ?></div>
    </div>
    <a class="btn" href="?r=<?= $range ?>">← All users</a>
    <a class="btn ok" href="users.php?edit=<?= (int) $U['id'] ?>">Edit user</a>
  </div>

  <div class="ua-kpis">
    <div class="ua-kpi"><div class="l">Time in app</div><div class="v"><?= h(ua_dur($U['total'])) ?></div><div class="s">last <?= $range ?> days</div></div>
    <div class="ua-kpi"><div class="l">Days active</div><div class="v"><?= (int) $U['days'] ?></div><div class="s">of <?= $range ?></div></div>
    <div class="ua-kpi"><div class="l">Avg per active day</div><div class="v"><?= h(ua_dur($U['days'] ? intdiv($U['total'], max(1, count(array_filter($U['daily'])))) : 0)) ?></div></div>
    <div class="ua-kpi"><div class="l">Sessions</div><div class="v"><?= (int) $U['nsess'] ?></div><div class="s">avg <?= h(ua_dur($U['nsess'] ? intdiv($U['total'], $U['nsess']) : 0)) ?></div></div>
    <div class="ua-kpi"><div class="l">Last seen</div><div class="v" style="font-size:18px"><?= h(ua_ago($U['last'])) ?></div><div class="s"><?= h(ua_npt($U['last'])) ?></div></div>
  </div>

  <div class="ua-row">
    <div class="ua-card">
      <h3>Time in app per day</h3><div class="sub">Hover a bar for the exact time</div>
      <?= ua_bars($days, $U['daily'], '#ec4899', $fmtT, $lblDay) ?>
    </div>
    <div class="ua-card">
      <h3>When they use the app</h3><div class="sub">Time per hour of day, whole range</div>
      <?= ua_bars(range(0, 23), $U['hours'], '#06b6d4', $fmtT, $lblHour) ?>
    </div>
  </div>

  <div class="ua-row">
    <div class="ua-card">
      <h3>Where the time went</h3><div class="sub">Screens and tabs, last <?= $range ?> days</div>
      <?php $mx = max(1, ...array_map(fn($s) => (int) $s['s'], $U['screens'] ?: [['s' => 0]])); ?>
      <?php foreach ($U['screens'] as $s): ?>
        <div class="ua-hbar" title="<?= h($s['screen']) ?> · opened <?= (int) $s['v'] ?>×">
          <span><?= h(ua_screen($s['screen'])) ?></span>
          <div class="track"><div class="fill" style="width:<?= round(100 * $s['s'] / $mx, 1) ?>%"></div></div>
          <span class="val"><?= h(ua_dur((int) $s['s'])) ?></span>
        </div>
      <?php endforeach; ?>
      <?php if (!$U['screens']): ?><div class="sub">No tracked time yet (needs the new app build).</div><?php endif; ?>
    </div>
    <div class="ua-card">
      <h3>What they did</h3><div class="sub">Counted from the real records, last <?= $range ?> days</div>
      <div class="ua-done">
        <?php foreach ($U['done'] as $k => $v): ?><div><b><?= number_format($v) ?></b><span><?= h($k) ?></span></div><?php endforeach; ?>
      </div>
    </div>
  </div>

  <div class="ua-row">
    <div class="ua-card">
      <h3>Activity timeline</h3><div class="sub">Latest 80 actions (message text is never shown)</div>
      <ul class="ua-tl">
        <?php foreach ($U['timeline'] as $e): ?>
          <li><span class="t"><?= h(ua_npt($e['at'])) ?></span><span><span class="ua-tag"><?= h($e['k']) ?></span><?= h($e['txt']) ?></span></li>
        <?php endforeach; ?>
        <?php if (!$U['timeline']): ?><li><span></span><span class="sub">Nothing recorded.</span></li><?php endif; ?>
      </ul>
    </div>
    <div class="ua-card">
      <h3>Sessions</h3><div class="sub">Latest 30 app sessions</div>
      <div class="table-wrap"><table class="ua-tbl">
        <thead><tr><th>Started</th><th class="ua-num">Time</th><th class="ua-num">Screens</th><th>Device</th><th>Status</th></tr></thead>
        <tbody>
        <?php foreach ($U['sessions'] as $s):
          $live = !$s['ended_at'] && strtotime($s['last_seen_at'] . ' UTC') > time() - 150; ?>
          <tr><td><?= h(ua_npt($s['started_at'])) ?></td><td class="ua-num"><?= h(ua_dur((int) $s['active_sec'])) ?></td>
            <td class="ua-num"><?= (int) $s['screen_views'] ?></td><td><?= h(($s['platform'] ?: '?') . ' ' . $s['app_version']) ?></td>
            <td><?= $live ? '<span class="badge ok">live</span>' : '<span class="badge">ended ' . h(ua_npt($s['ended_at'] ?: $s['last_seen_at'], 'H:i')) . '</span>' ?></td></tr>
        <?php endforeach; ?>
        <?php if (!$U['sessions']): ?><tr><td colspan="5" class="sub">No sessions recorded yet.</td></tr><?php endif; ?>
        </tbody></table></div>
    </div>
  </div>

<?php else: ?>
  <!-- ═══════════════════ overview ═══════════════════ -->
  <div class="ua-kpis">
    <div class="ua-kpi live"><div class="l">Online now</div><div class="v"><?= count($onlineNow) ?></div><div class="s">app open in the last 2½ min</div></div>
    <div class="ua-kpi"><div class="l">Active today</div><div class="v"><?= number_format($dau[$today] ?? 0) ?></div><div class="s">of <?= number_format($totalUsers) ?> users</div></div>
    <div class="ua-kpi"><div class="l">Active 7 days</div><div class="v"><?= number_format($wau) ?></div></div>
    <div class="ua-kpi"><div class="l">Active 30 days</div><div class="v"><?= number_format($mau) ?></div><div class="s">stickiness <?= $stickiness ?>% (avg daily ÷ 30-day)</div></div>
    <div class="ua-kpi"><div class="l">Time in app</div><div class="v"><?= h(ua_dur($totalTime)) ?></div><div class="s">all users, last <?= $range ?> days</div></div>
    <div class="ua-kpi"><div class="l">Avg time per user / day</div><div class="v"><?= h(ua_dur($avgTimePerUser)) ?></div></div>
    <div class="ua-kpi"><div class="l">Sessions</div><div class="v"><?= number_format($sessions['n']) ?></div><div class="s">avg length <?= h(ua_dur($sessions['avg'])) ?></div></div>
    <div class="ua-kpi"><div class="l">New signups</div><div class="v"><?= number_format(array_sum($signups)) ?></div><div class="s">returning users <?= number_format($returning) ?> of <?= number_format($activeRange) ?> active</div></div>
  </div>

  <?php if ($onlineNow): ?>
    <div class="ua-card"><h3>Online now</h3><div class="sub">Tap someone to see everything they did</div>
      <div class="ua-online">
        <?php foreach ($onlineNow as $o): ?>
          <a class="ua-chip" href="?r=<?= $range ?>&user=<?= (int) $o['id'] ?>">
            <?php if ($o['profile_pic']): ?><img class="ua-av" src="<?= h($o['profile_pic']) ?>" alt=""><?php else: ?><span class="ua-av"></span><?php endif; ?>
            <?= h($o['name'] ?: $o['username']) ?> <small style="color:var(--muted)"><?= h($o['platform']) ?></small></a>
        <?php endforeach; ?>
      </div></div>
  <?php endif; ?>

  <div class="ua-card">
    <h3>Active users per day</h3>
    <div class="ua-legend"><span><i style="background:#ec4899"></i>Active users</span><span><i style="background:#06b6d4"></i>New signups</span></div>
    <?= ua_line($days, [['Active users', '#ec4899', array_values($dau)], ['New signups', '#06b6d4', array_values($signups)]], $fmtN, 240) ?>
  </div>

  <div class="ua-row">
    <div class="ua-card">
      <h3>Total time in app per day</h3><div class="sub">All users together</div>
      <?= ua_bars($days, $timeByDay, '#7c3aed', $fmtT, $lblDay) ?>
    </div>
    <div class="ua-card">
      <h3>Average time per active user</h3><div class="sub">Per day, among people who opened the app</div>
      <?= ua_line($days, [['Avg per user', '#10b981', array_values($avgPerUserDay)]], $fmtT) ?>
    </div>
  </div>

  <div class="ua-row">
    <div class="ua-card">
      <h3>Where people spend time</h3><div class="sub">Screens and tabs · hover for opens and people</div>
      <?php $mx = max(1, ...array_map(fn($s) => (int) $s['s'], $screens ?: [['s' => 0]])); $tot = max(1, array_sum(array_column($screens, 's'))); ?>
      <?php foreach ($screens as $s): ?>
        <div class="ua-hbar" title="<?= h($s['screen']) ?> · opened <?= (int) $s['v'] ?>× by <?= (int) $s['u'] ?> people">
          <span><?= h(ua_screen($s['screen'])) ?></span>
          <div class="track"><div class="fill" style="width:<?= round(100 * $s['s'] / $mx, 1) ?>%"></div></div>
          <span class="val"><?= h(ua_dur((int) $s['s'])) ?> · <?= round(100 * $s['s'] / $tot) ?>%</span>
        </div>
      <?php endforeach; ?>
      <?php if (!$screens): ?><div class="sub">No tracked time yet.</div><?php endif; ?>
    </div>
    <div class="ua-card">
      <h3>Busiest hours</h3><div class="sub">People active per hour × weekday (Nepal time)</div>
      <?php $hmax = 1; foreach ($heat as $hr) $hmax = max($hmax, ...array_values($hr)); ?>
      <table class="ua-heat">
        <tr><th></th><?php for ($hh = 0; $hh < 24; $hh += 1): ?><th><?= $hh % 3 === 0 ? sprintf('%02d', $hh) : '' ?></th><?php endfor; ?></tr>
        <?php foreach ([1 => 'Mon', 2 => 'Tue', 3 => 'Wed', 4 => 'Thu', 5 => 'Fri', 6 => 'Sat', 0 => 'Sun'] as $w => $wn): ?>
          <tr><th style="text-align:right;padding-right:4px"><?= $wn ?></th>
            <?php for ($hh = 0; $hh < 24; $hh++): $v = $heat[$w][$hh] ?? 0; $a = $v ? 0.15 + 0.85 * $v / $hmax : 0.04; ?>
              <td style="background:rgba(236,72,153,<?= round($a, 2) ?>)" title="<?= $wn ?> <?= sprintf('%02d:00', $hh) ?> — <?= $v ?> user-hours"></td>
            <?php endfor; ?></tr>
        <?php endforeach; ?>
      </table>
      <div style="margin-top:12px"><?= ua_bars(range(0, 23), $hourUsers, '#06b6d4', $fmtN, $lblHour, 150) ?></div>
    </div>
  </div>

  <div class="ua-card">
    <h3>What people did</h3><div class="sub">Exact counts from the records · hover a bar for the day</div>
    <div class="table-wrap"><table class="ua-tbl">
      <thead><tr><th>Action</th><th class="ua-num">Total</th><th class="ua-num">Today</th><th class="ua-num">Per day</th><th style="width:45%">Trend</th></tr></thead>
      <tbody>
      <?php foreach ($ACTIONS as $k => [$label, $_]):
        $series = []; foreach ($days as $d) $series[$d] = $actionDaily[$k][$d] ?? 0;
        $tot = array_sum($series); ?>
        <tr><td><b><?= h($label) ?></b></td><td class="ua-num"><?= number_format($tot) ?></td>
          <td class="ua-num"><?= number_format($series[$today] ?? 0) ?></td><td class="ua-num"><?= number_format($tot / max(1, count($days)), 1) ?></td>
          <td><?= ua_bars($days, $series, '#7c3aed', $fmtN, $lblDay, 54) ?></td></tr>
      <?php endforeach; ?>
      </tbody></table></div>
  </div>

  <div class="ua-row">
    <div class="ua-card">
      <h3>Do new users come back?</h3><div class="sub">Of people who signed up in the last <?= $actWindowDays ?> days</div>
      <?php foreach (['d1' => 'Came back the next day', 'd7' => 'Came back within 7 days', 'd30' => 'Came back within 30 days'] as $k => $lbl):
        [$num, $den] = $ret[$k]; $pct = $den ? round(100 * $num / $den) : 0; ?>
        <div class="ua-hbar" title="<?= $num ?> of <?= $den ?> people">
          <span><?= h($lbl) ?></span><div class="track"><div class="fill" style="width:<?= $pct ?>%"></div></div>
          <span class="val"><?= $den ? "$pct% · $num/$den" : 'too early' ?></span></div>
      <?php endforeach; ?>
    </div>
    <div class="ua-card">
      <h3>Devices and versions</h3><div class="sub">People per platform and app version (tracked builds)</div>
      <?php $pm = max(1, ...array_map(fn($p) => (int) $p['u'], $platforms ?: [['u' => 0]])); ?>
      <?php foreach ($platforms as $p): ?>
        <div class="ua-hbar"><span><?= h(ucfirst($p['p'])) ?></span><div class="track"><div class="fill" style="width:<?= round(100 * $p['u'] / $pm) ?>%"></div></div>
          <span class="val"><?= (int) $p['u'] ?> people · <?= h(ua_dur((int) $p['s'])) ?></span></div>
      <?php endforeach; ?>
      <?php foreach ($versions as $v): ?>
        <div class="ua-hbar"><span style="color:var(--muted)">v<?= h($v['v']) ?></span><div class="track"><div class="fill" style="width:<?= round(100 * $v['u'] / $pm) ?>%;background:#06b6d4"></div></div>
          <span class="val"><?= (int) $v['u'] ?> people</span></div>
      <?php endforeach; ?>
      <?php if (!$platforms): ?><div class="sub">No tracked sessions yet.</div><?php endif; ?>
    </div>
  </div>

  <div class="ua-card">
    <h3>Most active users</h3><div class="sub">Last <?= $range ?> days · click a name for their full activity</div>
    <div class="table-wrap"><table class="ua-tbl">
      <thead><tr><th>User</th><th class="ua-num">Time in app</th><th class="ua-num">Sessions</th><th class="ua-num">Days active</th><th class="ua-num">Avg / day</th><th>Most used</th><th>Device</th><th>Last seen</th></tr></thead>
      <tbody>
      <?php foreach ($topUsers as $t): ?>
        <tr>
          <td style="display:flex;align-items:center;gap:8px">
            <?php if ($t['profile_pic']): ?><img class="ua-av" src="<?= h($t['profile_pic']) ?>" alt=""><?php else: ?><span class="ua-av"></span><?php endif; ?>
            <a href="?r=<?= $range ?>&user=<?= (int) $t['id'] ?>"><?= h($t['name'] ?: $t['username']) ?></a>
            <small style="color:var(--muted)">@<?= h($t['username']) ?></small></td>
          <td class="ua-num"><?= h(ua_dur($t['time'])) ?></td><td class="ua-num"><?= $t['sessions'] ?></td>
          <td class="ua-num"><?= $t['days'] ?></td><td class="ua-num"><?= h(ua_dur($t['days'] ? intdiv($t['time'], $t['days']) : 0)) ?></td>
          <td><?= h($t['top'] ? ua_screen($t['top']) : '—') ?></td>
          <td><?= h(trim(($t['platform'] ?: '') . ' ' . ($t['version'] ?: '')) ?: '—') ?></td>
          <td title="<?= h(ua_npt($t['last'])) ?>"><?= h(ua_ago($t['last'])) ?></td>
        </tr>
      <?php endforeach; ?>
      <?php if (!$topUsers): ?><tr><td colspan="8" class="sub">No activity in this range.</td></tr><?php endif; ?>
      </tbody></table></div>
  </div>
<?php endif; ?>

<?php require __DIR__ . '/_layout_footer.php'; ?>
