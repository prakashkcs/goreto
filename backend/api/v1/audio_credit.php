<?php
/**
 * Audio credits without any paid service.
 *
 * 1. Source detection: videos saved from TikTok / Douyin keep TikTok's own
 *    metadata tags (vid_md5, aigc_info, a "vid:..." comment). We read them with
 *    ffprobe right after upload, before any re-encode can drop them.
 *
 * 2. Copied audio: every new video gets a Chromaprint fingerprint (ffmpeg's
 *    built-in chromaprint muxer). It is compared with the fingerprints of the
 *    videos already on Goreto. When the audio matches an earlier video by
 *    someone else, the new video is credited with that video's sound
 *    ("Original sound - @first-uploader") - the same Sound that "Use this
 *    sound" creates - so the credit, the sound page and the use count all
 *    work as usual.
 *
 * Fingerprints are compared by bit error rate at the best time offset, so a
 * clip taken from the middle of a longer video still matches.
 */

if (!function_exists('ac_ensure_schema')) {

define('AC_MAX_SECONDS', 120);      // fingerprint at most this much audio
define('AC_MIN_ITEMS', 24);         // ~5 s of audio overlap needed for a match
define('AC_MAX_BER', 0.30);         // same audio ~0.05-0.20, different ~0.45-0.5
define('AC_MIN_CANDIDATE_HITS', 8);

function ac_ensure_schema(PDO $pdo): void
{
    static $done = false;
    if ($done) return;
    $done = true;
    try {
        $pdo->exec("CREATE TABLE IF NOT EXISTS audio_fp (
            post_id INT NOT NULL PRIMARY KEY,
            user_id INT NOT NULL,
            fp MEDIUMBLOB NOT NULL,
            items INT NOT NULL,
            matched_post_id INT NULL,
            ber FLOAT NULL,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
            KEY idx_user (user_id)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
        $pdo->exec("CREATE TABLE IF NOT EXISTS audio_fp_idx (
            v INT UNSIGNED NOT NULL,
            post_id INT NOT NULL,
            KEY idx_v (v),
            KEY idx_post (post_id)
        ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
    } catch (Throwable $e) {}
    try { $pdo->exec("ALTER TABLE posts ADD COLUMN source_platform VARCHAR(20) NULL"); } catch (Throwable $e) {}
}

/**
 * 'tiktok' when the file carries TikTok / Douyin metadata, else null.
 * Call on the uploaded file BEFORE remuxing / re-encoding it.
 */
function ac_detect_source(string $path): ?string
{
    if (!is_file($path)) return null;
    $out = [];
    exec('ffprobe -v error -print_format json -show_entries format_tags:stream_tags '
        . escapeshellarg($path) . ' 2>/dev/null', $out, $rc);
    if ($rc !== 0) return null;
    $j = json_decode(implode("\n", $out), true);
    if (!is_array($j)) return null;
    $tags = [];
    foreach ((array) ($j['format']['tags'] ?? []) as $k => $v) $tags[strtolower((string) $k)] = (string) $v;
    foreach ((array) ($j['streams'] ?? []) as $s) {
        foreach ((array) ($s['tags'] ?? []) as $k => $v) $tags[strtolower((string) $k)] = (string) $v;
    }
    foreach (['vid_md5', 'aigc_info', 'vid'] as $k) {
        if (isset($tags[$k]) && $tags[$k] !== '') return 'tiktok';
    }
    foreach ($tags as $k => $v) {
        if (preg_match('/\b(tiktok|douyin|bytedance)\b/i', $v)) return 'tiktok';
        if ($k === 'comment' && preg_match('/^vid:/i', trim($v))) return 'tiktok';
    }
    return null;
}

/** Chromaprint fingerprint (list of uint32), or [] when there is no usable audio. */
function ac_fingerprint(string $path): array
{
    if (!is_file($path)) return [];
    $cmd = 'ffmpeg -v error -i ' . escapeshellarg($path) . ' -t ' . AC_MAX_SECONDS
        . ' -vn -ac 1 -f chromaprint -fp_format raw - 2>/dev/null';
    $raw = shell_exec($cmd);
    if (!is_string($raw) || strlen($raw) < 4 * AC_MIN_ITEMS) return [];
    $fp = array_values(unpack('V*', substr($raw, 0, strlen($raw) - strlen($raw) % 4)));
    // Silence / a single tone gives a near-constant fingerprint that would
    // "match" every other quiet video. Require some variety.
    if (count(array_unique($fp)) < max(AC_MIN_ITEMS, (int) (count($fp) * 0.25))) return [];
    return $fp;
}

function ac_popcount(int $x): int
{
    $x = $x - (($x >> 1) & 0x55555555);
    $x = ($x & 0x33333333) + (($x >> 2) & 0x33333333);
    $x = ($x + ($x >> 4)) & 0x0F0F0F0F;
    return (($x * 0x01010101) & 0xFFFFFFFF) >> 24;
}

/**
 * Best alignment of two fingerprints: ['ber' => 0..1, 'overlap' => items].
 * Candidate offsets come from exactly-equal items; the best one wins.
 */
function ac_compare(array $a, array $b): array
{
    $pos = [];
    foreach ($b as $j => $v) $pos[$v][] = $j;
    $hist = [];
    foreach ($a as $i => $v) {
        if (!isset($pos[$v])) continue;
        foreach ($pos[$v] as $j) {
            $o = $j - $i;
            $hist[$o] = ($hist[$o] ?? 0) + 1;
        }
    }
    if (!$hist) return ['ber' => 1.0, 'overlap' => 0];
    arsort($hist);
    $best = ['ber' => 1.0, 'overlap' => 0];
    $na = count($a);
    $nb = count($b);
    foreach (array_slice(array_keys($hist), 0, 4) as $off) {
        $from = max(0, -$off);
        $to = min($na, $nb - $off);
        $n = $to - $from;
        if ($n < AC_MIN_ITEMS) continue;
        $bits = 0;
        for ($i = $from; $i < $to; $i++) $bits += ac_popcount($a[$i] ^ $b[$i + $off]);
        $ber = $bits / (32 * $n);
        if ($ber < $best['ber']) $best = ['ber' => $ber, 'overlap' => $n];
    }
    return $best;
}

/** Stores the fingerprint so later uploads can be matched against it. */
function ac_index(PDO $pdo, int $postId, int $userId, array $fp, ?int $matched = null, ?float $ber = null): void
{
    $pdo->prepare("REPLACE INTO audio_fp (post_id, user_id, fp, items, matched_post_id, ber) VALUES (?,?,?,?,?,?)")
        ->execute([$postId, $userId, pack('V*', ...$fp), count($fp), $matched, $ber]);
    $pdo->prepare("DELETE FROM audio_fp_idx WHERE post_id = ?")->execute([$postId]);
    $vals = array_values(array_unique($fp));
    foreach (array_chunk($vals, 400) as $chunk) {
        $ph = implode(',', array_fill(0, count($chunk), "(?,$postId)"));
        $pdo->prepare("INSERT INTO audio_fp_idx (v, post_id) VALUES $ph")->execute($chunk);
    }
}

/** Earlier video with the same audio: ['post_id', 'user_id', 'ber'] or null. */
function ac_find_match(PDO $pdo, int $postId, array $fp): ?array
{
    $vals = array_values(array_unique($fp));
    if (!$vals) return null;
    $hits = [];
    foreach (array_chunk($vals, 500) as $chunk) {
        $ph = implode(',', array_fill(0, count($chunk), '?'));
        $st = $pdo->prepare("SELECT post_id, COUNT(*) c FROM audio_fp_idx
            WHERE v IN ($ph) AND post_id <> ? AND post_id < ? GROUP BY post_id");
        $st->execute(array_merge($chunk, [$postId, $postId]));
        foreach ($st->fetchAll(PDO::FETCH_ASSOC) as $r) {
            $hits[(int) $r['post_id']] = ($hits[(int) $r['post_id']] ?? 0) + (int) $r['c'];
        }
    }
    $hits = array_filter($hits, fn($c) => $c >= AC_MIN_CANDIDATE_HITS);
    if (!$hits) return null;
    arsort($hits);
    $best = null;
    $get = $pdo->prepare("SELECT user_id, fp FROM audio_fp WHERE post_id = ?");
    foreach (array_slice(array_keys($hits), 0, 8) as $cand) {
        $get->execute([$cand]);
        $row = $get->fetch(PDO::FETCH_ASSOC);
        if (!$row) continue;
        $other = array_values(unpack('V*', $row['fp']));
        $r = ac_compare($fp, $other);
        if ($r['overlap'] < AC_MIN_ITEMS || $r['ber'] > AC_MAX_BER) continue;
        // Prefer the clearest match; on a near tie, the older (original) video.
        if ($best === null || $r['ber'] < $best['ber'] - 0.02
            || (abs($r['ber'] - $best['ber']) <= 0.02 && $cand < $best['post_id'])) {
            $best = ['post_id' => $cand, 'user_id' => (int) $row['user_id'], 'ber' => $r['ber']];
        }
    }
    return $best;
}

/**
 * The Sound that credits [postId]'s creator: the one it already carries
 * (if it is itself credited to someone), otherwise a new "Original sound"
 * cut from its video. Returns [soundId, title] or null.
 */
function ac_sound_for_post(PDO $pdo, int $postId, string $baseUrl): ?array
{
    $st = $pdo->prepare("SELECT p.id, p.user_id, p.sound_id, p.file_url, u.username, u.name
        FROM posts p LEFT JOIN users u ON u.id = p.user_id WHERE p.id = ?");
    $st->execute([$postId]);
    $p = $st->fetch(PDO::FETCH_ASSOC);
    if (!$p) return null;

    if ((int) $p['sound_id'] > 0) {
        $s = $pdo->prepare("SELECT id, title FROM sounds WHERE id = ?");
        $s->execute([(int) $p['sound_id']]);
        if ($row = $s->fetch(PDO::FETCH_ASSOC)) return [(int) $row['id'], (string) $row['title']];
    }
    $s = $pdo->prepare("SELECT id, title FROM sounds WHERE post_id = ? AND category = 'original' ORDER BY id LIMIT 1");
    $s->execute([$postId]);
    if ($row = $s->fetch(PDO::FETCH_ASSOC)) return [(int) $row['id'], (string) $row['title']];

    $local = ac_local_path((string) $p['file_url']);
    if ($local === '') return null;
    $dir = __DIR__ . '/uploads/sounds';
    if (!is_dir($dir)) @mkdir($dir, 0775, true);
    $file = 'orig_' . $postId . '_' . bin2hex(random_bytes(4)) . '.m4a';
    exec('ffmpeg -y -v error -i ' . escapeshellarg($local) . ' -vn -acodec aac -b:a 128k -movflags +faststart '
        . escapeshellarg("$dir/$file") . ' 2>&1', $o, $rc);
    if ($rc !== 0 || !is_file("$dir/$file") || filesize("$dir/$file") < 100) return null;
    $d = [];
    exec('ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 '
        . escapeshellarg("$dir/$file") . ' 2>/dev/null', $d);
    $uname = trim((string) ($p['username'] ?: $p['name']));
    $title = $uname !== '' ? "Original sound - $uname" : 'Original sound';
    if (mb_strlen($title) > 80) $title = mb_substr($title, 0, 77) . '...';
    $pdo->prepare("INSERT INTO sounds (post_id, user_id, title, audio_url, duration, category) VALUES (?,?,?,?,?, 'original')")
        ->execute([$postId, (int) $p['user_id'], $title, $baseUrl . '/api/v1/uploads/sounds/' . $file, round((float) ($d[0] ?? 0), 2)]);
    $sid = (int) $pdo->lastInsertId();
    // The original video now carries its own sound too.
    $pdo->prepare("UPDATE posts SET sound_id = ? WHERE id = ? AND (sound_id IS NULL OR sound_id = 0)")->execute([$sid, $postId]);
    try {
        $pdo->prepare("UPDATE posts SET sound_name = ? WHERE id = ? AND (sound_name IS NULL OR sound_name = '')")->execute([$title, $postId]);
    } catch (Throwable $e) {}
    return [$sid, $title];
}

/** Server path of an uploaded post file, or '' when it is not on this server. */
function ac_local_path(string $url): string
{
    $path = (string) (parse_url($url, PHP_URL_PATH) ?: $url);
    $name = basename($path);
    if ($name === '' || $name === '.' || $name === '..') return '';
    foreach ([__DIR__ . '/uploads/' . $name, __DIR__ . '/uploads/posts/' . $name, __DIR__ . '/uploads/videos/' . $name] as $c) {
        if (is_file($c)) return $c;
    }
    return '';
}

/**
 * Fingerprints [postId]'s video, credits it to an earlier video with the
 * same audio by another user, and indexes it. Returns a short status.
 */
function ac_process_post(PDO $pdo, int $postId, string $baseUrl, bool $creditMatches = true): string
{
    ac_ensure_schema($pdo);
    $st = $pdo->prepare("SELECT id, user_id, file_url, sound_id, type FROM posts WHERE id = ?");
    $st->execute([$postId]);
    $p = $st->fetch(PDO::FETCH_ASSOC);
    if (!$p) return 'no post';
    // A sound picked in the app is already credited; its audio is not this
    // creator's, so it must not become a "source" for later matches either.
    if ((int) $p['sound_id'] > 0) return 'has sound';
    $local = ac_local_path((string) $p['file_url']);
    if ($local === '' || !preg_match('/\.(mp4|mov|m4v|webm)$/i', $local)) return 'not a local video';
    $fp = ac_fingerprint($local);
    if (!$fp) return 'no usable audio';

    $match = $creditMatches ? ac_find_match($pdo, $postId, $fp) : null;
    $result = 'indexed';
    if ($match && $match['user_id'] !== (int) $p['user_id']) {
        $snd = ac_sound_for_post($pdo, $match['post_id'], $baseUrl);
        if ($snd) {
            [$sid, $title] = $snd;
            $pdo->prepare("UPDATE posts SET sound_id = ? WHERE id = ? AND (sound_id IS NULL OR sound_id = 0)")->execute([$sid, $postId]);
            try {
                $pdo->prepare("UPDATE posts SET sound_name = ? WHERE id = ?")->execute([$title, $postId]);
            } catch (Throwable $e) {}
            $pdo->prepare("INSERT IGNORE INTO sound_uses (sound_id, post_id, user_id) VALUES (?,?,?)")
                ->execute([$sid, $postId, (int) $p['user_id']]);
            $pdo->prepare("UPDATE sounds SET use_count = use_count + 1 WHERE id = ?")->execute([$sid]);
            $result = sprintf('credited to post %d (sound %d, ber %.2f)', $match['post_id'], $sid, $match['ber']);
            // A credited copy is not a new source: later copies should keep
            // pointing to the original, so do not index this one.
            $pdo->prepare("REPLACE INTO audio_fp (post_id, user_id, fp, items, matched_post_id, ber) VALUES (?,?,?,?,?,?)")
                ->execute([$postId, (int) $p['user_id'], pack('V*', ...$fp), count($fp), $match['post_id'], $match['ber']]);
            return $result;
        }
    }
    ac_index($pdo, $postId, (int) $p['user_id'], $fp, $match['post_id'] ?? null, $match['ber'] ?? null);
    return $result;
}

/** Runs ac_process_post in the background so the upload answers at once. */
function ac_process_async(int $postId): void
{
    $worker = __DIR__ . '/audio_credit_worker.php';
    exec('nohup nice -n 10 php ' . escapeshellarg($worker) . ' ' . (int) $postId . ' >/dev/null 2>&1 &');
}

}
