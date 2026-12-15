<?php
/**
 * Background audio-credit job (see audio_credit.php). Command line only.
 *
 *   php audio_credit_worker.php <post_id>    credit + index one new video
 *   php audio_credit_worker.php --index-all  index every existing video
 *                                            without changing its credits
 */
if (PHP_SAPI !== 'cli') {
    http_response_code(404);
    exit;
}

require_once __DIR__ . '/db_connect.php';
require_once __DIR__ . '/audio_credit.php';
$config = require __DIR__ . '/../../config/config.php';
$baseUrl = rtrim(($config['base_url'] ?? 'https://goreto.org/ekloadmin'), '/');

ac_ensure_schema($pdo);
$arg = $argv[1] ?? '';

if ($arg === '--index-all') {
    $ids = $pdo->query("SELECT p.id FROM posts p LEFT JOIN audio_fp a ON a.post_id = p.id
        WHERE a.post_id IS NULL AND LOWER(p.type) IN ('video','reel') ORDER BY p.id")->fetchAll(PDO::FETCH_COLUMN);
    foreach ($ids as $id) {
        echo $id . ': ' . ac_process_post($pdo, (int) $id, $baseUrl, false) . "\n";
    }
    exit;
}

$postId = (int) $arg;
if ($postId <= 0) {
    fwrite(STDERR, "usage: php audio_credit_worker.php <post_id> | --index-all\n");
    exit(1);
}
// Give the upload request a moment to finish writing the post row.
sleep(2);
echo ac_process_post($pdo, $postId, $baseUrl) . "\n";
