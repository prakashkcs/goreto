<?php
// Recomputes post scores, creator momentum, user interests and content stats.
// Cron: */5 * * * * www-data php /var/www/html/ekloadmin/api/v1/cron_rank.php
// Dry run (prints scores, writes nothing): php cron_rank.php --dry
if (PHP_SAPI !== 'cli') {
    http_response_code(403);
    exit;
}

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/rank_lib.php';

$lock = fopen(sys_get_temp_dir() . '/goreto_rank.lock', 'c');
if (!$lock || !flock($lock, LOCK_EX | LOCK_NB)) {
    exit(0);
}

$dry = in_array('--dry', $argv, true);
$t0 = microtime(true);
try {
    rank_ensure_schema($pdo);
    $res = rank_compute($pdo, $dry);
} catch (Throwable $e) {
    if ($pdo->inTransaction()) $pdo->rollBack();
    fwrite(STDERR, '[cron_rank] ' . $e->getMessage() . "\n");
    exit(1);
}

if ($dry) {
    echo "active_viewers={$res['active_viewers']} pools=" . json_encode($res['pools'] ?? []) . "\n";
    foreach (is_array($res['posts']) ? $res['posts'] : [] as $r) {
        printf("post %-5d %-6s stage=%d %-8s q=%.3f score=%.4f viewers=%d imps=%d watch=%.0f%% compl=%.2f skip=%.2f vel=%.2f\n",
            $r['post_id'], $r['ptype'], $r['stage'], $r['status'], $r['quality'], $r['score'],
            $r['viewers'], $r['impressions'], $r['avg_watch'], $r['completion'], $r['skip_rate'], $r['velocity']);
    }
} elseif (in_array('-v', $argv, true)) {
    printf("ok posts=%d affinity_events=%d in %.2fs\n", $res['posts'], $res['affinity_events'] ?? 0, microtime(true) - $t0);
}
