<?php
// Goreto ranking: post scoring (cron_rank.php) and per-viewer ordering (posts.php).
//
// A post is tested on a small audience first (stage 0). If people watch it
// through, rewatch, share, save, follow and comment more than the platform
// average, it is promoted to a pool about 5x bigger, up to stage 5. Pool sizes
// scale with how many people used the app in the last 7 days.

const RANK_STAGE_MAX = 5;
// Minimum quality (0..1, 0.5 = platform average) needed to leave each stage.
const RANK_PROMOTE_Q = [0.45, 0.52, 0.58, 0.63, 0.68];
// Below promote threshold minus this, a post that filled its pool stops spreading.
const RANK_STOP_MARGIN = 0.08;
const RANK_STAGE_MULT = [1.0, 1.6, 2.4, 3.5, 5.0, 7.0];
// Hours for freshness to halve, per stage: weak posts fade in a day, viral ones last a week.
const RANK_HALF_LIFE_H = [24, 36, 48, 72, 120, 168];
// Prior rates every post starts from, so 1 viewer + 1 like is not "100%".
const RANK_PRIOR_N = 8;
const RANK_PRIORS = [
    'completion' => 0.30, 'rewatch' => 0.10, 'avg_watch' => 0.40, 'skip' => 0.35,
    'like' => 0.08, 'comment' => 0.02, 'share' => 0.01, 'save' => 0.01,
    'gift' => 0.005, 'follow' => 0.01, 'visit' => 0.03, 'dwell' => 0.40,
];
const RANK_WEIGHTS = [
    'completion' => 3.0, 'rewatch' => 2.0, 'avg_watch' => 2.0, 'skip' => 2.0,
    'share' => 3.0, 'save' => 2.5, 'follow' => 2.5, 'comment' => 2.0,
    'like' => 1.5, 'gift' => 1.5, 'visit' => 1.0, 'dwell' => 2.0,
];
const RANK_GIFT_CONTEXTS = ['post', 'video', 'reels', 'reel'];

function rank_ensure_schema(PDO $pdo): void
{
    $pdo->exec("CREATE TABLE IF NOT EXISTS post_rank (
        post_id BIGINT PRIMARY KEY,
        creator_id INT NOT NULL DEFAULT 0,
        ptype VARCHAR(10) NOT NULL DEFAULT 'video',
        created_at DATETIME NULL,
        duration_ms INT NOT NULL DEFAULT 0,
        impressions INT NOT NULL DEFAULT 0,
        viewers INT NOT NULL DEFAULT 0,
        avg_watch FLOAT NOT NULL DEFAULT 0,
        completion FLOAT NOT NULL DEFAULT 0,
        rewatch FLOAT NOT NULL DEFAULT 0,
        skip_rate FLOAT NOT NULL DEFAULT 0,
        likes INT NOT NULL DEFAULT 0,
        comments INT NOT NULL DEFAULT 0,
        shares INT NOT NULL DEFAULT 0,
        saves INT NOT NULL DEFAULT 0,
        gifts INT NOT NULL DEFAULT 0,
        follows INT NOT NULL DEFAULT 0,
        visits INT NOT NULL DEFAULT 0,
        negatives INT NOT NULL DEFAULT 0,
        quality FLOAT NOT NULL DEFAULT 0.5,
        velocity FLOAT NOT NULL DEFAULT 1,
        engaged_1h INT NOT NULL DEFAULT 0,
        engaged_24h INT NOT NULL DEFAULT 0,
        stage TINYINT NOT NULL DEFAULT 0,
        pool INT NOT NULL DEFAULT 0,
        status VARCHAR(12) NOT NULL DEFAULT 'testing',
        score FLOAT NOT NULL DEFAULT 0,
        peak_1h INT NOT NULL DEFAULT 0,
        peak_at DATETIME NULL,
        viral_since DATETIME NULL,
        viral_until DATETIME NULL,
        low_since DATETIME NULL,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        KEY idx_pr_score (score),
        KEY idx_pr_creator (creator_id)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS creator_rank (
        creator_id INT PRIMARY KEY,
        momentum FLOAT NOT NULL DEFAULT 0,
        best_stage TINYINT NOT NULL DEFAULT 0,
        followers_7d INT NOT NULL DEFAULT 0,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS user_affinity (
        user_id INT NOT NULL,
        kind VARCHAR(10) NOT NULL,
        akey VARCHAR(64) NOT NULL,
        score FLOAT NOT NULL DEFAULT 0,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        PRIMARY KEY (user_id, kind, akey)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS content_stats (
        kind VARCHAR(10) NOT NULL,
        akey VARCHAR(64) NOT NULL,
        posts INT NOT NULL DEFAULT 0,
        impressions INT NOT NULL DEFAULT 0,
        avg_quality FLOAT NOT NULL DEFAULT 0,
        avg_watch FLOAT NOT NULL DEFAULT 0,
        updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
        PRIMARY KEY (kind, akey)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS post_feedback (
        id BIGINT AUTO_INCREMENT PRIMARY KEY,
        user_id INT NOT NULL,
        post_id BIGINT NOT NULL,
        creator_id INT NOT NULL DEFAULT 0,
        kind VARCHAR(20) NOT NULL,
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        UNIQUE KEY uq_pf (user_id, post_id, kind),
        KEY idx_pf_post (post_id),
        KEY idx_pf_created (created_at)
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    $pdo->exec("CREATE TABLE IF NOT EXISTS rank_state (
        k VARCHAR(32) PRIMARY KEY,
        v VARCHAR(64) NOT NULL
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    rank_ensure_impression_cols($pdo);
}

/** Adds the watch-quality columns to post_impressions once. Cheap to call per request. */
function rank_ensure_impression_cols(PDO $pdo): void
{
    static $done = false;
    if ($done) return;
    $done = true;
    try {
        $cols = $pdo->query("SHOW COLUMNS FROM post_impressions")->fetchAll(PDO::FETCH_ASSOC);
    } catch (Throwable $e) {
        return;
    }
    $have = [];
    foreach ($cols as $c) $have[$c['Field']] = strtolower($c['Type']);
    $alter = [];
    if (!isset($have['duration_ms'])) $alter[] = "ADD COLUMN duration_ms INT NOT NULL DEFAULT 0";
    if (!isset($have['loops'])) $alter[] = "ADD COLUMN loops SMALLINT NOT NULL DEFAULT 0";
    if (!isset($have['skipped'])) $alter[] = "ADD COLUMN skipped TINYINT(1) NOT NULL DEFAULT 0";
    if (isset($have['source']) && str_starts_with($have['source'], 'enum')) {
        $alter[] = "MODIFY COLUMN source VARCHAR(20) NOT NULL DEFAULT 'feed'";
    }
    if (!$alter) return;
    try {
        $pdo->exec("ALTER TABLE post_impressions " . implode(', ', $alter));
        $pdo->exec("ALTER TABLE post_impressions ADD INDEX idx_pi_created (created_at)");
    } catch (Throwable $e) {
    }
}

function rank_hashtags(string $caption): array
{
    if (!preg_match_all('/#([\p{L}\p{N}_]{2,40})/u', $caption, $m)) return [];
    $tags = [];
    foreach ($m[1] as $t) {
        $t = mb_strtolower($t);
        $tags[$t] = true;
        if (count($tags) >= 5) break;
    }
    return array_keys($tags);
}

function rank_norm_type(string $t): string
{
    $t = strtolower($t);
    if (in_array($t, ['video', 'reel'], true)) return 'video';
    if (in_array($t, ['photo', 'image'], true)) return 'photo';
    return $t === '' ? 'text' : $t;
}

/** Hour of day in Nepal time (UTC+5:45); the server runs in UTC. */
function rank_npt_hour(int $ts): int
{
    return (int)gmdate('G', $ts + 20700);
}

function rank_length_bucket(int $ms): string
{
    if ($ms <= 0) return '';
    $s = $ms / 1000;
    if ($s < 15) return 'under_15s';
    if ($s < 30) return '15_30s';
    if ($s < 60) return '30_60s';
    return 'over_60s';
}

/** Unique viewers a post must reach at each stage. */
function rank_pools(int $activeViewers): array
{
    $a = max(1, $activeViewers);
    $base = max(3, min(300, (int)ceil($a * 0.02)));
    $pools = [];
    for ($s = 0; $s <= RANK_STAGE_MAX; $s++) {
        $pools[$s] = (int)min($base * (5 ** $s), max(3, $a));
    }
    return $pools;
}

function rank_ids_sql(array $ids): string
{
    $ids = array_values(array_unique(array_map('intval', $ids)));
    return $ids ? implode(',', $ids) : '0';
}

/** Lift of a smoothed rate over its prior, mapped to 0..1 (prior = 0.5). */
function rank_lift(float $count, float $n, float $prior): float
{
    $rate = ($count + $prior * RANK_PRIOR_N) / ($n + RANK_PRIOR_N);
    $lift = $rate / max($prior, 1e-6);
    return $lift / ($lift + 1.0);
}

function rank_state_get(PDO $pdo, string $k, ?string $default = null): ?string
{
    $st = $pdo->prepare("SELECT v FROM rank_state WHERE k = ?");
    $st->execute([$k]);
    $v = $st->fetchColumn();
    return $v === false ? $default : (string)$v;
}

function rank_state_set(PDO $pdo, string $k, string $v): void
{
    $pdo->prepare("INSERT INTO rank_state (k, v) VALUES (?, ?) ON DUPLICATE KEY UPDATE v = VALUES(v)")->execute([$k, $v]);
}

/** Counts per post from a query returning (post_id, n). */
function rank_count_map(PDO $pdo, string $sql): array
{
    $out = [];
    try {
        foreach ($pdo->query($sql)->fetchAll(PDO::FETCH_NUM) as $r) $out[(int)$r[0]] = (int)$r[1];
    } catch (Throwable $e) {
    }
    return $out;
}

// ─────────────────────────────────────────────────────────────────────────────
// Scoring (cron)
// ─────────────────────────────────────────────────────────────────────────────

function rank_compute(PDO $pdo, bool $dry = false): array
{
    $now = (int)$pdo->query("SELECT UNIX_TIMESTAMP()")->fetchColumn();
    $active = (int)$pdo->query("SELECT COUNT(DISTINCT user_id) FROM post_impressions
        WHERE user_id > 0 AND created_at > NOW() - INTERVAL 7 DAY")->fetchColumn();
    $pools = rank_pools($active);

    $posts = $pdo->query("SELECT p.id, p.user_id, p.type, p.caption, p.sound_id,
            UNIX_TIMESTAMP(p.created_at) AS cts, p.created_at
        FROM posts p
        WHERE p.created_at > NOW() - INTERVAL 30 DAY
           OR p.id IN (SELECT DISTINCT post_id FROM post_impressions WHERE created_at > NOW() - INTERVAL 7 DAY)
           OR p.id IN (SELECT post_id FROM post_rank WHERE status IN ('viral','growing','cooling'))")
        ->fetchAll(PDO::FETCH_ASSOC);
    if (!$posts) return ['active_viewers' => $active, 'posts' => 0];

    $ids = array_column($posts, 'id');
    $in = rank_ids_sql($ids);

    $imp = [];
    foreach ($pdo->query("SELECT post_id, COUNT(*) imps,
            COUNT(DISTINCT CASE WHEN user_id > 0 THEN user_id END) uv,
            SUM(user_id = 0) guest_imps,
            AVG(LEAST(watch_pct, 100)) avg_watch,
            SUM(watch_pct >= 90 OR loops > 0) completes,
            SUM(loops > 0 OR rewatched = 1) rewatches,
            SUM(skipped = 1 OR (time_spent_ms > 0 AND time_spent_ms < 2000)) skips,
            SUM(time_spent_ms >= 3000) dwell3,
            MAX(duration_ms) dur,
            SUM(created_at > NOW() - INTERVAL 1 HOUR
                AND (watch_pct >= 50 OR loops > 0 OR time_spent_ms >= 3000)) eng_1h,
            SUM(created_at > NOW() - INTERVAL 24 HOUR
                AND (watch_pct >= 50 OR loops > 0 OR time_spent_ms >= 3000)) eng_24h
        FROM post_impressions WHERE post_id IN ($in) GROUP BY post_id")->fetchAll(PDO::FETCH_ASSOC) as $r) {
        $imp[(int)$r['post_id']] = $r;
    }

    $likes = rank_count_map($pdo, "SELECT post_id, COUNT(DISTINCT user_id) FROM post_likes WHERE post_id IN ($in) GROUP BY post_id");
    $comments = rank_count_map($pdo, "SELECT post_id, COUNT(DISTINCT user_id) FROM post_comments WHERE post_id IN ($in) GROUP BY post_id");
    $shares = rank_count_map($pdo, "SELECT post_id, COUNT(DISTINCT user_id) FROM post_engagements WHERE action = 'share' AND post_id IN ($in) GROUP BY post_id");
    foreach (rank_count_map($pdo, "SELECT repost_of, COUNT(*) FROM posts WHERE repost_of IN ($in) GROUP BY repost_of") as $k => $v) {
        $shares[$k] = ($shares[$k] ?? 0) + $v;
    }
    $saves = rank_count_map($pdo, "SELECT post_id, COUNT(DISTINCT collection_id) FROM collection_posts WHERE post_id IN ($in) GROUP BY post_id");
    $ctx = "'" . implode("','", RANK_GIFT_CONTEXTS) . "'";
    $gifts = rank_count_map($pdo, "SELECT context_id, COUNT(DISTINCT sender_id) FROM gift_transactions WHERE context_type IN ($ctx) AND context_id IN ($in) GROUP BY context_id");
    $follows = rank_count_map($pdo, "SELECT post_id, COUNT(*) FROM post_feedback WHERE kind = 'follow' AND post_id IN ($in) GROUP BY post_id");
    $visits = rank_count_map($pdo, "SELECT post_id, COUNT(DISTINCT user_id) FROM post_profile_visits WHERE post_id IN ($in) GROUP BY post_id");
    $negatives = rank_count_map($pdo, "SELECT post_id, COUNT(*) FROM post_feedback WHERE kind = 'not_interested' AND post_id IN ($in) GROUP BY post_id");
    foreach (rank_count_map($pdo, "SELECT post_id, COUNT(*) * 3 FROM post_reports WHERE post_id IN ($in) GROUP BY post_id") as $k => $v) {
        $negatives[$k] = ($negatives[$k] ?? 0) + $v;
    }

    $prev = [];
    foreach ($pdo->query("SELECT * FROM post_rank WHERE post_id IN ($in)")->fetchAll(PDO::FETCH_ASSOC) as $r) {
        $prev[(int)$r['post_id']] = $r;
    }
    $momentum = [];
    foreach ($pdo->query("SELECT creator_id, momentum FROM creator_rank")->fetchAll(PDO::FETCH_NUM) as $r) {
        $momentum[(int)$r[0]] = (float)$r[1];
    }

    $rows = [];
    foreach ($posts as $p) {
        $id = (int)$p['id'];
        $type = rank_norm_type((string)$p['type']);
        $isVideo = $type === 'video';
        $i = $imp[$id] ?? [];
        $imps = (int)($i['imps'] ?? 0);
        $viewers = (int)($i['uv'] ?? 0) + (int)($i['guest_imps'] ?? 0);
        $n = (float)max($viewers, 0);
        $nImp = (float)max($imps, 0);
        $ageH = max(0, ($now - (int)$p['cts']) / 3600);

        $lifts = [
            'like' => rank_lift($likes[$id] ?? 0, $n, RANK_PRIORS['like']),
            'comment' => rank_lift($comments[$id] ?? 0, $n, RANK_PRIORS['comment']),
            'share' => rank_lift($shares[$id] ?? 0, $n, RANK_PRIORS['share']),
            'save' => rank_lift($saves[$id] ?? 0, $n, RANK_PRIORS['save']),
            'gift' => rank_lift($gifts[$id] ?? 0, $n, RANK_PRIORS['gift']),
            'follow' => rank_lift($follows[$id] ?? 0, $n, RANK_PRIORS['follow']),
            'visit' => rank_lift($visits[$id] ?? 0, $n, RANK_PRIORS['visit']),
            // Skips count against: lift of "did not skip".
            'skip' => rank_lift($nImp - (float)($i['skips'] ?? 0), $nImp, 1 - RANK_PRIORS['skip']),
        ];
        if ($isVideo) {
            $lifts['completion'] = rank_lift((float)($i['completes'] ?? 0), $nImp, RANK_PRIORS['completion']);
            $lifts['rewatch'] = rank_lift((float)($i['rewatches'] ?? 0), $nImp, RANK_PRIORS['rewatch']);
            $lifts['avg_watch'] = rank_lift((float)($i['avg_watch'] ?? 0) / 100 * $nImp, $nImp, RANK_PRIORS['avg_watch']);
        } else {
            $lifts['dwell'] = rank_lift((float)($i['dwell3'] ?? 0), $nImp, RANK_PRIORS['dwell']);
        }
        $wSum = 0.0;
        $q = 0.0;
        foreach ($lifts as $k => $v) {
            $q += RANK_WEIGHTS[$k] * $v;
            $wSum += RANK_WEIGHTS[$k];
        }
        $quality = $wSum > 0 ? $q / $wSum : 0.5;
        $neg = (int)($negatives[$id] ?? 0);
        if ($neg > 0) $quality *= max(0.3, 1 - 2.5 * $neg / max($n + RANK_PRIOR_N, 1));

        $eng1h = (int)($i['eng_1h'] ?? 0);
        $eng24h = (int)($i['eng_24h'] ?? 0);
        $velocity = ($eng1h + 1) / ($eng24h / 24 + 1);

        $pr = $prev[$id] ?? null;
        $creator = (int)$p['user_id'];
        if ($pr === null) {
            // Balanced boost: a hot creator's new post starts with a bigger first audience.
            $m = $momentum[$creator] ?? 0.0;
            $stage = $ageH < 24 ? ($m >= 0.6 ? 2 : ($m >= 0.3 ? 1 : 0)) : 0;
            $status = 'testing';
        } else {
            $stage = (int)$pr['stage'];
            $status = (string)$pr['status'];
        }

        // Promote / stop once the current pool is filled.
        $pool = $pools[min($stage, RANK_STAGE_MAX)];
        if ($viewers >= $pool && $stage < RANK_STAGE_MAX && $quality >= RANK_PROMOTE_Q[$stage]) {
            $stage++;
            $status = 'growing';
        } elseif ($viewers >= $pool && $stage < RANK_STAGE_MAX && $quality < RANK_PROMOTE_Q[$stage] - RANK_STOP_MARGIN) {
            $stage = max(0, $stage - ($pr === null || $status === 'stopped' ? 0 : 1));
            $status = 'stopped';
        } elseif ($stage === 0 && $viewers < $pool && $status !== 'stopped') {
            $status = 'testing';
        }

        // Viral lifecycle.
        $nowSql = date('Y-m-d H:i:s', $now);
        $viralSince = $pr['viral_since'] ?? null;
        $viralUntil = $pr['viral_until'] ?? null;
        $lowSince = $pr['low_since'] ?? null;
        $peak1h = (int)($pr['peak_1h'] ?? 0);
        $peakAt = $pr['peak_at'] ?? null;
        if ($eng1h > $peak1h) {
            $peak1h = $eng1h;
            $peakAt = $nowSql;
        }
        $low = ($velocity < 0.6 || $eng24h === 0) && $ageH > 6;
        if ($low) {
            $lowSince = $lowSince ?: $nowSql;
        } else {
            $lowSince = null;
        }
        $lowHours = $lowSince ? ($now - strtotime($lowSince)) / 3600 : 0;
        if ($stage >= 3 && $status !== 'stopped') {
            if ($lowHours >= 6) {
                // Lost momentum: step down one stage every 6 low hours.
                $stage--;
                $lowSince = $nowSql;
                $status = 'cooling';
            } else {
                $status = 'viral';
                $viralSince = $viralSince ?: $nowSql;
                $viralUntil = null;
            }
        } elseif ($status === 'viral') {
            $status = 'cooling';
        }
        if ($status !== 'viral' && $viralSince && !$viralUntil) $viralUntil = $nowSql;
        if ($status === 'cooling' && $stage < 2 && $lowHours >= 12) $status = 'stopped';

        $fresh = 0.5 ** ($ageH / RANK_HALF_LIFE_H[$stage]);
        $score = (0.35 + $quality) * RANK_STAGE_MULT[$stage] * max($fresh, $status === 'viral' ? 0.5 : 0)
            * (0.7 + 0.3 * min($velocity, 3.0));
        if ($status === 'stopped') $score *= 0.25;

        $rows[$id] = [
            'post_id' => $id, 'creator_id' => $creator, 'ptype' => $type,
            'created_at' => $p['created_at'], 'duration_ms' => (int)($i['dur'] ?? 0),
            'impressions' => $imps, 'viewers' => $viewers,
            'avg_watch' => round((float)($i['avg_watch'] ?? 0), 2),
            'completion' => $nImp > 0 ? round((float)($i['completes'] ?? 0) / $nImp, 4) : 0,
            'rewatch' => $nImp > 0 ? round((float)($i['rewatches'] ?? 0) / $nImp, 4) : 0,
            'skip_rate' => $nImp > 0 ? round((float)($i['skips'] ?? 0) / $nImp, 4) : 0,
            'likes' => $likes[$id] ?? 0, 'comments' => $comments[$id] ?? 0,
            'shares' => $shares[$id] ?? 0, 'saves' => $saves[$id] ?? 0,
            'gifts' => $gifts[$id] ?? 0, 'follows' => $follows[$id] ?? 0,
            'visits' => $visits[$id] ?? 0, 'negatives' => $neg,
            'quality' => round($quality, 4), 'velocity' => round($velocity, 3),
            'engaged_1h' => $eng1h, 'engaged_24h' => $eng24h,
            'stage' => $stage, 'pool' => $pools[min($stage, RANK_STAGE_MAX)], 'status' => $status,
            'score' => round($score, 5), 'peak_1h' => $peak1h, 'peak_at' => $peakAt,
            'viral_since' => $viralSince, 'viral_until' => $viralUntil, 'low_since' => $lowSince,
            // Not stored; used for content stats.
            '_tags' => rank_hashtags((string)$p['caption']),
            '_sound' => (int)($p['sound_id'] ?? 0),
            '_hour' => rank_npt_hour((int)$p['cts']),
        ];
    }

    if ($dry) {
        return ['active_viewers' => $active, 'pools' => $pools, 'posts' => array_values($rows)];
    }

    $cols = ['post_id', 'creator_id', 'ptype', 'created_at', 'duration_ms', 'impressions', 'viewers',
        'avg_watch', 'completion', 'rewatch', 'skip_rate', 'likes', 'comments', 'shares', 'saves',
        'gifts', 'follows', 'visits', 'negatives', 'quality', 'velocity', 'engaged_1h', 'engaged_24h',
        'stage', 'pool', 'status', 'score', 'peak_1h', 'peak_at', 'viral_since', 'viral_until', 'low_since'];
    $upd = implode(', ', array_map(fn($c) => "$c = VALUES($c)", array_slice($cols, 1)));
    $st = $pdo->prepare("INSERT INTO post_rank (" . implode(',', $cols) . ") VALUES ("
        . implode(',', array_fill(0, count($cols), '?')) . ") ON DUPLICATE KEY UPDATE $upd");
    $pdo->beginTransaction();
    foreach ($rows as $r) {
        $st->execute(array_map(fn($c) => $r[$c], $cols));
    }
    $pdo->commit();

    rank_compute_creators($pdo, $now);
    rank_compute_content_stats($pdo, $rows);
    $aff = rank_update_affinity($pdo, $now);

    return ['active_viewers' => $active, 'pools' => $pools, 'posts' => count($rows), 'affinity_events' => $aff];
}

function rank_compute_creators(PDO $pdo, int $now): void
{
    $best = [];
    foreach ($pdo->query("SELECT creator_id, stage, UNIX_TIMESTAMP(COALESCE(peak_at, created_at)) t
        FROM post_rank WHERE created_at > NOW() - INTERVAL 14 DAY")->fetchAll(PDO::FETCH_ASSOC) as $r) {
        $c = (int)$r['creator_id'];
        $days = max(0, ($now - (int)$r['t']) / 86400);
        $v = (int)$r['stage'] * exp(-$days / 7);
        if (!isset($best[$c]) || $v > $best[$c]['v']) $best[$c] = ['v' => $v, 'stage' => (int)$r['stage']];
    }
    $gained = rank_count_map($pdo, "SELECT following_id, COUNT(*) FROM follows WHERE created_at > NOW() - INTERVAL 7 DAY GROUP BY following_id");
    $total = rank_count_map($pdo, "SELECT following_id, COUNT(*) FROM follows GROUP BY following_id");
    $creators = array_unique(array_merge(array_keys($best), array_keys($gained)));
    $st = $pdo->prepare("INSERT INTO creator_rank (creator_id, momentum, best_stage, followers_7d) VALUES (?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE momentum = VALUES(momentum), best_stage = VALUES(best_stage), followers_7d = VALUES(followers_7d)");
    foreach ($creators as $c) {
        $g = $gained[$c] ?? 0;
        $m = ($best[$c]['v'] ?? 0) / RANK_STAGE_MAX + min(0.2, $g / max($total[$c] ?? 0, 10));
        $st->execute([$c, round(min(1.0, $m), 4), $best[$c]['stage'] ?? 0, $g]);
    }
    $pdo->exec("UPDATE creator_rank SET momentum = 0 WHERE updated_at < NOW() - INTERVAL 1 DAY");
}

function rank_compute_content_stats(PDO $pdo, array $rows): void
{
    $agg = [];
    $add = function (string $kind, string $key, array $r) use (&$agg) {
        if ($key === '') return;
        $k = "$kind\0$key";
        $agg[$k] ??= ['kind' => $kind, 'akey' => mb_substr($key, 0, 64), 'posts' => 0, 'imps' => 0, 'q' => 0.0, 'w' => 0.0];
        $agg[$k]['posts']++;
        $agg[$k]['imps'] += $r['impressions'];
        $agg[$k]['q'] += $r['quality'];
        $agg[$k]['w'] += $r['avg_watch'];
    };
    foreach ($rows as $r) {
        if ($r['viewers'] < 1) continue;
        foreach ($r['_tags'] as $t) $add('hashtag', $t, $r);
        if ($r['_sound'] > 0) $add('sound', (string)$r['_sound'], $r);
        $add('type', $r['ptype'], $r);
        if ($r['ptype'] === 'video') $add('length', rank_length_bucket($r['duration_ms']), $r);
        $add('hour', (string)$r['_hour'], $r);
    }
    $pdo->beginTransaction();
    $pdo->exec("DELETE FROM content_stats");
    $st = $pdo->prepare("INSERT INTO content_stats (kind, akey, posts, impressions, avg_quality, avg_watch) VALUES (?, ?, ?, ?, ?, ?)");
    foreach ($agg as $a) {
        $st->execute([$a['kind'], $a['akey'], $a['posts'], $a['imps'],
            round($a['q'] / $a['posts'], 4), round($a['w'] / $a['posts'], 2)]);
    }
    $pdo->commit();
}

/** Turns what each user did since the last run into creator/hashtag/sound/type interest scores. */
function rank_update_affinity(PDO $pdo, int $now): int
{
    $since = rank_state_get($pdo, 'aff_ts');
    $since = $since ?: date('Y-m-d H:i:s', $now - 7 * 86400);
    $until = date('Y-m-d H:i:s', $now);
    $win = "> " . $pdo->quote($since) . " AND %s <= " . $pdo->quote($until);

    $events = []; // [user_id, post_id, weight]
    foreach ($pdo->query("SELECT user_id, post_id, watch_pct, loops, skipped, time_spent_ms
        FROM post_impressions WHERE user_id > 0 AND created_at " . sprintf($win, 'created_at'))->fetchAll(PDO::FETCH_ASSOC) as $r) {
        $w = 0.0;
        if ((int)$r['skipped'] === 1 || ((int)$r['time_spent_ms'] > 0 && (int)$r['time_spent_ms'] < 2000)) $w = -0.5;
        elseif ((int)$r['watch_pct'] >= 70 || (int)$r['loops'] > 0) $w = 1.0;
        elseif ((int)$r['watch_pct'] >= 30) $w = 0.3;
        elseif ((int)$r['time_spent_ms'] >= 3000) $w = 0.5;
        if ($w != 0.0) $events[] = [(int)$r['user_id'], (int)$r['post_id'], $w];
    }
    $simple = [
        ["SELECT user_id, post_id FROM post_likes WHERE created_at " . sprintf($win, 'created_at'), 2.0],
        ["SELECT user_id, post_id FROM post_comments WHERE created_at " . sprintf($win, 'created_at'), 3.0],
        ["SELECT user_id, post_id FROM post_engagements WHERE action = 'share' AND created_at " . sprintf($win, 'created_at'), 3.0],
        ["SELECT c.user_id, cp.post_id FROM collection_posts cp JOIN collections c ON c.id = cp.collection_id
            WHERE cp.added_at " . sprintf($win, 'cp.added_at'), 3.0],
        ["SELECT user_id, post_id FROM post_feedback WHERE kind = 'follow' AND created_at " . sprintf($win, 'created_at'), 4.0],
        ["SELECT user_id, post_id FROM post_feedback WHERE kind = 'not_interested' AND created_at " . sprintf($win, 'created_at'), -6.0],
    ];
    foreach ($simple as [$sql, $w]) {
        try {
            foreach ($pdo->query($sql)->fetchAll(PDO::FETCH_NUM) as $r) $events[] = [(int)$r[0], (int)$r[1], $w];
        } catch (Throwable $e) {
        }
    }

    if ($events) {
        $postInfo = [];
        foreach ($pdo->query("SELECT id, user_id, type, caption, sound_id FROM posts WHERE id IN ("
            . rank_ids_sql(array_column($events, 1)) . ")")->fetchAll(PDO::FETCH_ASSOC) as $p) {
            $postInfo[(int)$p['id']] = $p;
        }
        $delta = [];
        foreach ($events as [$uid, $pid, $w]) {
            $p = $postInfo[$pid] ?? null;
            if (!$p || (int)$p['user_id'] === $uid) continue;
            $keys = [['creator', (string)$p['user_id'], 1.0], ['type', rank_norm_type((string)$p['type']), 0.3]];
            foreach (rank_hashtags((string)$p['caption']) as $t) $keys[] = ['hashtag', $t, 0.7];
            if ((int)$p['sound_id'] > 0) $keys[] = ['sound', (string)$p['sound_id'], 0.6];
            foreach ($keys as [$kind, $key, $f]) {
                $k = "$uid\0$kind\0" . mb_substr($key, 0, 64);
                $delta[$k] = ($delta[$k] ?? 0) + $w * $f;
            }
        }
        $st = $pdo->prepare("INSERT INTO user_affinity (user_id, kind, akey, score) VALUES (?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE score = GREATEST(-20, LEAST(50, score + VALUES(score)))");
        $pdo->beginTransaction();
        foreach ($delta as $k => $v) {
            [$uid, $kind, $key] = explode("\0", $k);
            $st->execute([(int)$uid, $kind, $key, round($v, 3)]);
        }
        $pdo->commit();
    }
    rank_state_set($pdo, 'aff_ts', $until);

    // Interests fade (half-life about 6 days), so tastes can change.
    $lastDecay = (int)rank_state_get($pdo, 'aff_decay', '0');
    if ($now - $lastDecay >= 3600) {
        $hours = $lastDecay > 0 ? min(72, ($now - $lastDecay) / 3600) : 1;
        $pdo->exec("UPDATE user_affinity SET score = score * " . (0.995 ** $hours));
        $pdo->exec("DELETE FROM user_affinity WHERE ABS(score) < 0.05");
        rank_state_set($pdo, 'aff_decay', (string)$now);
    }
    return count($events);
}

// ─────────────────────────────────────────────────────────────────────────────
// Serving (posts.php feed and reels)
// ─────────────────────────────────────────────────────────────────────────────

/**
 * Post ids worth ranking for this viewer. posts.php adds them as an IN filter.
 * $videosOnly (Reels): pick only videos, so photos don't use up the pool and
 * push viral reels out.
 */
function rank_candidate_ids(PDO $pdo, int $viewerId, array $excludeIds, bool $videosOnly = false): array
{
    $ids = [];
    $add = function (string $sql, array $params = []) use ($pdo, &$ids) {
        try {
            $st = $pdo->prepare($sql);
            $st->execute($params);
            foreach ($st->fetchAll(PDO::FETCH_COLUMN) as $id) $ids[(int)$id] = true;
        } catch (Throwable $e) {
        }
    };
    if ($videosOnly) {
        $v = "LOWER(p.type) IN ('reel','video')";
        $add("SELECT pr.post_id FROM post_rank pr JOIN posts p ON p.id = pr.post_id WHERE $v ORDER BY pr.score DESC LIMIT 400");
        $add("SELECT p.id FROM posts p WHERE $v AND p.created_at > NOW() - INTERVAL 14 DAY ORDER BY p.id DESC LIMIT 300");
        // Most liked / commented reels of the last 30 days (viral even before
        // the scoring cron has caught up with them).
        $add("SELECT p.id FROM posts p
            LEFT JOIN (SELECT post_id, COUNT(*) n FROM post_likes GROUP BY post_id) l ON l.post_id = p.id
            LEFT JOIN (SELECT post_id, COUNT(*) n FROM post_comments GROUP BY post_id) c ON c.post_id = p.id
            WHERE $v AND p.created_at > NOW() - INTERVAL 30 DAY
            ORDER BY COALESCE(l.n, 0) + 2 * COALESCE(c.n, 0) DESC LIMIT 150");
        if (count($ids) < 150) $add("SELECT p.id FROM posts p WHERE $v ORDER BY p.id DESC LIMIT 300");
        foreach ($excludeIds as $x) unset($ids[(int)$x]);
        return array_keys($ids);
    }
    $add("SELECT post_id FROM post_rank ORDER BY score DESC LIMIT 400");
    $add("SELECT id FROM posts WHERE created_at > NOW() - INTERVAL 14 DAY ORDER BY id DESC LIMIT 300");
    if ($viewerId > 0) {
        $add("SELECT p.id FROM posts p JOIN follows f ON f.following_id = p.user_id AND f.follower_id = ?
            WHERE p.created_at > NOW() - INTERVAL 7 DAY ORDER BY p.id DESC LIMIT 200", [$viewerId]);
        $add("SELECT id FROM posts WHERE user_id = ? AND created_at > NOW() - INTERVAL 1 HOUR", [$viewerId]);
    }
    if (count($ids) < 150) {
        // Small catalogue: rank everything so the feed never runs dry.
        $add("SELECT id FROM posts ORDER BY id DESC LIMIT 300");
    }
    foreach ($excludeIds as $x) unset($ids[(int)$x]);
    return array_keys($ids);
}

/**
 * Orders formatted feed rows (posts.php output) for one viewer and returns at
 * most $limit of them, each with a 'rank_status'.
 *
 * $opts (Reels "For You"):
 *   follow_boost  multiplier for people the viewer follows (feed: 1.3;
 *                 For You: 1.0, they have their own Following tab)
 *   viral         extra lift from likes / comments / views
 *   interests     lowercase words the viewer likes (profile interests and the
 *                 app's interest categories), matched against captions
 */
function rank_order(PDO $pdo, array $posts, int $viewerId, int $limit, array $opts = []): array
{
    $followBoost = (float)($opts['follow_boost'] ?? 1.3);
    $viral = !empty($opts['viral']);
    $interestWords = array_values(array_filter(array_map(
        fn($w) => mb_strtolower(trim((string)$w)), (array)($opts['interests'] ?? [])),
        fn($w) => mb_strlen($w) >= 3));
    if (!$posts) return [];
    $ids = array_map(fn($p) => (int)$p['id'], $posts);
    $in = rank_ids_sql($ids);
    $now = time();

    $pr = [];
    foreach ($pdo->query("SELECT post_id, quality, stage, status, score, viewers, pool FROM post_rank WHERE post_id IN ($in)")
        ->fetchAll(PDO::FETCH_ASSOC) as $r) {
        $pr[(int)$r['post_id']] = $r;
    }

    $aff = [];
    $seen = [];
    $hiddenPosts = [];
    $hiddenCreators = [];
    if ($viewerId > 0) {
        $st = $pdo->prepare("SELECT kind, akey, score FROM user_affinity WHERE user_id = ?");
        $st->execute([$viewerId]);
        foreach ($st->fetchAll(PDO::FETCH_ASSOC) as $r) $aff[$r['kind']][$r['akey']] = (float)$r['score'];

        $st = $pdo->prepare("SELECT DISTINCT post_id FROM post_impressions
            WHERE user_id = ? AND created_at > NOW() - INTERVAL 3 DAY AND post_id IN ($in)");
        $st->execute([$viewerId]);
        foreach ($st->fetchAll(PDO::FETCH_COLUMN) as $id) $seen[(int)$id] = true;

        $st = $pdo->prepare("SELECT post_id, creator_id FROM post_feedback
            WHERE user_id = ? AND kind = 'not_interested' AND created_at > NOW() - INTERVAL 60 DAY");
        $st->execute([$viewerId]);
        $perCreator = [];
        foreach ($st->fetchAll(PDO::FETCH_ASSOC) as $r) {
            $hiddenPosts[(int)$r['post_id']] = true;
            $c = (int)$r['creator_id'];
            $perCreator[$c] = ($perCreator[$c] ?? 0) + 1;
            if ($perCreator[$c] >= 2) $hiddenCreators[$c] = true;
        }
    }
    $trending = [];
    try {
        foreach ($pdo->query("SELECT kind, akey FROM content_stats
            WHERE kind IN ('hashtag','sound') AND posts >= 2 AND avg_quality > 0.56")->fetchAll(PDO::FETCH_NUM) as $r) {
            $trending[$r[0]][$r[1]] = true;
        }
    } catch (Throwable $e) {
    }

    $pinned = [];
    $main = [];
    $seenList = [];
    $testing = [];
    foreach ($posts as $p) {
        $id = (int)$p['id'];
        $creator = (int)$p['user_id'];
        if (isset($hiddenPosts[$id]) || isset($hiddenCreators[$creator])) continue;
        $r = $pr[$id] ?? null;
        $cts = strtotime((string)$p['created_at']) ?: $now;
        $ageH = max(0, ($now - $cts) / 3600);
        $status = $r['status'] ?? 'testing';
        $p['rank_status'] = $status;

        if ($viewerId > 0 && $creator === $viewerId) {
            if ($ageH < 1) $pinned[] = $p;
            else $seenList[] = [$p, 0.01 * (float)($r['score'] ?? 0)];
            continue;
        }

        $base = $r ? (float)$r['score'] : 0.85 * 0.5 ** ($ageH / RANK_HALF_LIFE_H[0]);

        $a = $aff['creator'][(string)$creator] ?? 0.0;
        $tagAff = 0.0;
        $trend = false;
        foreach (rank_hashtags((string)($p['caption'] ?? '')) as $t) {
            $tagAff = max($tagAff, $aff['hashtag'][$t] ?? 0.0);
            if (isset($trending['hashtag'][$t])) $trend = true;
        }
        $sound = (string)intval($p['sound_id'] ?? 0);
        if ($sound !== '0' && isset($trending['sound'][$sound])) $trend = true;
        $a += 0.6 * $tagAff + 0.5 * ($aff['sound'][$sound] ?? 0.0)
            + 0.2 * ($aff['type'][rank_norm_type((string)($p['type'] ?? ''))] ?? 0.0);
        $personal = max(0.35, min(2.5, exp(0.12 * max(-10, min(10, $a)))));

        $extra = 1.0;
        if ($viral) {
            $eng = (int)($p['likes_count'] ?? 0) + 2 * (int)($p['comments_count'] ?? 0)
                + 0.1 * (int)($p['views_total'] ?? 0);
            $extra *= 1.0 + min(0.6, log10(1 + $eng) / 5);
        }
        if ($interestWords) {
            $cap = mb_strtolower((string)($p['caption'] ?? '') . ' ' . (string)($p['sound_name'] ?? ''));
            $hits = 0;
            foreach ($interestWords as $w) {
                if ($cap !== '' && mb_strpos($cap, $w) !== false) $hits++;
            }
            if ($hits > 0) $extra *= min(1.45, 1.0 + 0.15 * $hits);
        }

        $s = $base * $personal * $extra
            * ((int)($p['is_following'] ?? 0) === 1 ? $followBoost : 1.0)
            * ($trend ? 1.1 : 1.0)
            * (0.85 + mt_rand() / mt_getrandmax() * 0.3);

        if (isset($seen[$id])) {
            $seenList[] = [$p, $s];
        } elseif ($status === 'testing' && (!$r || (int)$r['viewers'] < (int)$r['pool'])) {
            $testing[] = [$p, $personal * (0.7 + mt_rand() / mt_getrandmax() * 0.6)];
        } else {
            $main[] = [$p, $s];
        }
    }
    $byScore = fn($a, $b) => $b[1] <=> $a[1];
    usort($main, $byScore);
    usort($testing, $byScore);
    usort($seenList, $byScore);

    // Every 5th slot goes to a post still being tested, so new posts find an audience.
    // Variety: the next post should be from someone not seen in the last 3
    // posts and not a 3rd photo / video / text in a row; the best post that
    // fits is taken, and the rules relax only when nothing fits.
    $out = $pinned;
    $recent = [];
    $recentTypes = [];
    $kind = fn(array $p) => rank_norm_type((string)($p['type'] ?? ''));
    $take = function (array &$list) use (&$recent, &$recentTypes, $kind) {
        $sameTypeRun = count($recentTypes) >= 2 && $recentTypes[0] === $recentTypes[1]
            ? $recentTypes[1] : null;
        foreach ([true, false] as $strict) {
            foreach ($list as $i => [$p, $_]) {
                if (in_array((int)$p['user_id'], $recent, true)) continue;
                if ($strict && $sameTypeRun !== null && $kind($p) === $sameTypeRun) continue;
                array_splice($list, $i, 1);
                return $p;
            }
        }
        if (!$list) return null;
        return array_shift($list)[0];
    };
    $push = function (array $p) use (&$out, &$recent, &$recentTypes, $kind) {
        $out[] = $p;
        $recent[] = (int)$p['user_id'];
        if (count($recent) > 3) array_shift($recent);
        $recentTypes[] = $kind($p);
        if (count($recentTypes) > 2) array_shift($recentTypes);
    };
    while (count($out) < $limit && ($main || $testing)) {
        $useTest = $testing && (!$main || count($out) % 5 === 4);
        $p = $useTest ? $take($testing) : $take($main);
        if ($p === null) break;
        $push($p);
    }
    // Already seen in the last 3 days: still shown after the new ones (small
    // catalogue), but in a fresh mixed order each time, not the same list.
    shuffle($seenList);
    while (count($out) < $limit && $seenList) {
        $p = $take($seenList);
        if ($p === null) break;
        $push($p);
    }
    return $out;
}
