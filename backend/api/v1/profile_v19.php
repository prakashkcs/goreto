<?php
// profile_v19.php - FIXED VERSION
error_reporting(0);
ini_set('display_errors', 0);

ob_start();

require_once 'db_connect.php';

function goreto_v19_viewer(PDO $pdo): int
{
    $headers = function_exists('getallheaders') ? getallheaders() : [];
    $auth = $headers['Authorization'] ?? $headers['authorization'] ?? $_SERVER['HTTP_AUTHORIZATION'] ?? '';
    $token = trim((string) $auth);
    if (stripos($token, 'Bearer ') === 0) $token = trim(substr($token, 7));
    if ($token === '') return 0;
    try {
        $st = $pdo->prepare("SELECT user_id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL LIMIT 1");
        $st->execute([$token]);
        $id = (int) $st->fetchColumn();
        if ($id) return $id;
    } catch (Throwable $e) {
    }
    $st = $pdo->prepare("SELECT id FROM users WHERE api_token = ? LIMIT 1");
    $st->execute([$token]);
    return (int) $st->fetchColumn();
}

function getProfile($userId)
{
    global $pdo;
    try {
        // Detect available columns to avoid "Unknown column" errors
        $colsStmt = $pdo->query("SHOW COLUMNS FROM users");
        $cols = array_column($colsStmt->fetchAll(PDO::FETCH_ASSOC), 'Field');
        $pick = fn(array $c) => array_values(array_filter($c, fn($f) => in_array($f, $cols, true)))[0] ?? null;

        $selectParts = ['id', 'name', 'username'];
        foreach (['bio', 'location', 'profile_pic', 'cover_pic', 'total_proposals', 'rating', 'kyc_status', 'subscription_status', 'subscriber_only_dm', 'pay_per_min_enabled', 'pay_per_min_rate', 'ppm_charge_friends', 'privacy_show_name_random_call', 'privacy_direct_random_call', 'privacy_share_distance', 'cross_gender_proposal', 'total_coins_sent', 'gender', 'age', 'dob'] as $col) {
            if (in_array($col, $cols, true))
                $selectParts[] = $col;
        }
        $selectSql = implode(', ', $selectParts);

        $stmt = $pdo->prepare("SELECT $selectSql FROM users WHERE id = ?");
        $stmt->execute([$userId]);
        $user = $stmt->fetch(PDO::FETCH_ASSOC);

        // Override kyc_status with the canonical value from user_kyc.
        // The legacy users.kyc_status column is no longer updated on submit
        // and can return stale values like 'rejected' after a new pending
        // submission, leaking into ProfileService.cacheProfile which then
        // stomps the correct value KycScreen wrote to SharedPreferences.
        if ($user) {
            try {
                $ukSt = $pdo->prepare("SELECT basic_status FROM user_kyc WHERE user_id = ? LIMIT 1");
                $ukSt->execute([$userId]);
                $ukRow = $ukSt->fetch(PDO::FETCH_ASSOC);
                if ($ukRow && !empty($ukRow['basic_status'])) {
                    $user['kyc_status'] = $ukRow['basic_status'] === 'approved'
                        ? 'verified'
                        : $ukRow['basic_status'];
                }
            } catch (Throwable $e) { /* fall back to legacy column */ }
        }

        if (!$user)
            return null;

        // 🔥 Check global block scope
        $headers = function_exists('getallheaders') ? getallheaders() : [];
        $auth = $headers['Authorization'] ?? $headers['authorization'] ?? '';
        $token = trim($auth);
        if (stripos($token, 'Bearer ') === 0) {
            $token = trim(substr($token, 7));
        }

        // Any signed-in device (users.api_token only holds the latest login,
        // so on other phones the block check below was skipped).
        $meId = goreto_v19_viewer($pdo);

        if ($meId > 0 && $meId !== (int) $userId) {
            $bSt = $pdo->prepare("SELECT 1 FROM user_blocks WHERE (blocker_id = ? AND blocked_id = ?) OR (blocker_id = ? AND blocked_id = ?) LIMIT 1");
            $bSt->execute([$meId, $userId, $userId, $meId]);
            if ($bSt->fetchColumn())
                return null; // Fully hide profile
        }

        // Map profile_pic/cover_pic to avatar/cover/url for frontend compatibility
        $user['avatar'] = $user['profile_pic'] ?? '';
        $user['profile_pic_url'] = $user['profile_pic'] ?? '';
        // Gender: users.gender, else the match profile's (it was never sent,
        // so the app treated everyone as male: no Propose button).
        $g = strtolower(trim((string) ($user['gender'] ?? '')));
        if (!in_array($g, ['male', 'female'], true)) {
            try {
                $gs = $pdo->prepare("SELECT gender FROM match_profiles WHERE user_id = ? LIMIT 1");
                $gs->execute([(int) $userId]);
                $g = strtolower(trim((string) $gs->fetchColumn()));
            } catch (Throwable $e) {
                $g = '';
            }
        }
        $user['gender'] = in_array($g, ['male', 'female'], true) ? $g : '';
        $user['cover'] = $user['cover_pic'] ?? '';

        // Age: from date of birth when set, else the stored age, else the
        // match profile's age. 0 = unknown (the app hides it).
        $ageVal = 0;
        if (!empty($user['dob']) && ($dobTs = strtotime((string) $user['dob']))) {
            $ageVal = (int) floor((time() - $dobTs) / 31557600);
        } elseif (!empty($user['age'])) {
            $ageVal = (int) $user['age'];
        } else {
            try {
                $ma = $pdo->prepare("SELECT age FROM match_profiles WHERE user_id = ? LIMIT 1");
                $ma->execute([(int) $userId]);
                $ageVal = (int) ($ma->fetchColumn() ?: 0);
            } catch (Throwable $e) {}
        }
        $user['age'] = ($ageVal >= 18 && $ageVal < 100) ? $ageVal : 0;
        // The full date of birth is private: only the owner gets it.
        $user['dob'] = (goreto_v19_viewer($pdo) === (int) $userId) ? (string) ($user['dob'] ?? '') : '';

        // Social links (Edit profile). X / Twitter is stored in the 'website'
        // column; the app reads it as 'x'.
        $user['social_links'] = (object) [];
        try {
            $sl = $pdo->prepare("SELECT facebook, instagram, tiktok, youtube, website FROM user_social_links WHERE user_id = ? LIMIT 1");
            $sl->execute([(int) $userId]);
            $slRow = $sl->fetch(PDO::FETCH_ASSOC) ?: [];
            $links = [];
            foreach ($slRow as $k => $v) {
                $v = trim((string) $v);
                if ($v === '') continue;
                $links[$k === 'website' ? 'x' : $k] = $v;
            }
            if ($links) $user['social_links'] = $links;
        } catch (Throwable $e) { /* table may not exist yet */ }
        $user['cover_pic_url'] = $user['cover_pic'] ?? '';

        // Does this creator have an active subscription plan? The app shows
        // the Subscribe button only then (it used to show it for everyone).
        try {
            $hp = $pdo->prepare("SELECT 1 FROM subscription_plans WHERE creator_id = ? AND is_active = 1 LIMIT 1");
            $hp->execute([(int) $userId]);
            $user['has_subscription_plan'] = $hp->fetchColumn() ? 1 : 0;
        } catch (Throwable $e) {
            $user['has_subscription_plan'] = 0;
        }

        // Dynamically append aggregate stats since they don't natively exist as columns on users
        $user['followers_count'] = (int) $pdo->query("SELECT COUNT(*) FROM follows WHERE following_id = " . intval($userId))->fetchColumn();
        $user['following_count'] = (int) $pdo->query("SELECT COUNT(*) FROM follows WHERE follower_id = " . intval($userId))->fetchColumn();

        try {
            $user['posts_count'] = (int) $pdo->query("SELECT COUNT(*) FROM posts WHERE user_id = " . intval($userId))->fetchColumn();
        } catch (Throwable $e) {
            $user['posts_count'] = 0;
        }

        // 🟢 Dynamically aggregate truly unique inbound proposals that are actively pending/accepted
        try {
            $propSql = "SELECT COUNT(DISTINCT sender_id) FROM proposals WHERE receiver_id = " . intval($userId) . " AND status IN ('pending', 'accepted')";
            $user['total_proposals'] = (int) $pdo->query($propSql)->fetchColumn();
        } catch (Throwable $e) {
            // Failsafe: column projection remains intact
        }

        // Ensure name is not null/empty for frontend
        if (empty(trim($user['name'] ?? ''))) {
            $user['name'] = '';
        }

        $user['public_partner'] = null;

        // Only show public_partner when BOTH sides have an accepted proposal (true mutual connection).
        // Also fetch the profile owner's gender so the Flutter UI can pick the correct pronoun.
        try {
            $propCols = array_column($pdo->query("SHOW COLUMNS FROM proposals")->fetchAll(PDO::FETCH_ASSOC), 'Field');
            $hasShowOnProfile = in_array('show_on_profile', $propCols, true);
            $showFilter = $hasShowOnProfile ? "AND p.show_on_profile = 1" : "";

            // Determine the partner id: the other side of the proposal
            // Require mutual acceptance: a reverse accepted proposal must also exist
            $stmt = $pdo->prepare("
                SELECT
                    p.sender_id,
                    p.receiver_id,
                    p.id AS proposal_id,
                    CASE WHEN p.sender_id = ? THEN p.receiver_id ELSE p.sender_id END AS partner_id,
                    COALESCE(u.full_name, u.name, 'Partner') AS partner_name,
                    u.profile_pic AS partner_avatar,
                    u.gender AS partner_gender,
                    owner.gender AS owner_gender
                FROM proposals p
                JOIN users u ON u.id = (CASE WHEN p.sender_id = ? THEN p.receiver_id ELSE p.sender_id END)
                JOIN users owner ON owner.id = ?
                WHERE (p.sender_id = ? OR p.receiver_id = ?)
                  AND p.status = 'accepted'
                  $showFilter
                LIMIT 1
            ");
            $stmt->execute([$userId, $userId, $userId, $userId, $userId]);
            $proposal = $stmt->fetch(PDO::FETCH_ASSOC);
        } catch (Throwable $e) {
            $proposal = null;
        }

        if ($proposal) {
            $partnerId = (int) $proposal['partner_id'];
            $user['public_partner'] = [
                'partner_id' => $partnerId,
                'id' => $partnerId,
                'partner_name' => $proposal['partner_name'] ?? 'Partner',
                'name' => $proposal['partner_name'] ?? 'Partner',
                'partner_avatar' => $proposal['partner_avatar'] ?? '',
                'avatar' => $proposal['partner_avatar'] ?? '',
                'partner_gender' => $proposal['partner_gender'] ?? '',
                'owner_gender' => $proposal['owner_gender'] ?? '',
                'proposal_id' => (int) $proposal['proposal_id'],
            ];
        }

        // --- ADD IS_FOLLOWING STATUS ---
        $headers = function_exists('getallheaders') ? getallheaders() : [];
        $auth = $headers['Authorization'] ?? $headers['authorization'] ?? '';
        $token = trim($auth);
        if (stripos($token, 'Bearer ') === 0) {
            $token = trim(substr($token, 7));
        }

        $user['is_following'] = false;
        // is_followed_by = does the viewed user follow the viewer? Drives the
        // 'Follow Back' label on the profile screen when they follow you but
        // you haven't followed them.
        $user['is_followed_by'] = false;
        if (!empty($token)) {
            // Every signed-in device has its own token in user_auth_tokens;
            // users.api_token only holds the latest login (other phones
            // used to count as logged out here).
            $meId = false;
            try {
                $stToken = $pdo->prepare("SELECT user_id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL LIMIT 1");
                $stToken->execute([$token]);
                $meId = $stToken->fetchColumn();
            } catch (Throwable $e) {
            }
            if (!$meId) {
                $stToken = $pdo->prepare("SELECT id FROM users WHERE api_token = ? LIMIT 1");
                $stToken->execute([$token]);
                $meId = $stToken->fetchColumn();
            }
            // Own profile: referral code + whether its one free edit is used
            // (the wallet read 0 here and kept offering "1 left").
            if ($meId && (int) $meId === (int) $userId) {
                try {
                    $rc = $pdo->prepare("SELECT referral_code, referral_code_edited FROM users WHERE id = ? LIMIT 1");
                    $rc->execute([(int) $userId]);
                    if ($r = $rc->fetch(PDO::FETCH_ASSOC)) {
                        $user['referral_code'] = (string) ($r['referral_code'] ?? '');
                        $user['referral_code_edited'] = (int) ($r['referral_code_edited'] ?? 0);
                    }
                } catch (Throwable $e) {
                }
            }
            if ($meId) {
                $stF = $pdo->prepare("SELECT 1 FROM follows WHERE follower_id = ? AND following_id = ? LIMIT 1");
                $stF->execute([$meId, $userId]);
                if ($stF->fetchColumn()) {
                    $user['is_following'] = true;
                }
                $stB = $pdo->prepare("SELECT 1 FROM follows WHERE follower_id = ? AND following_id = ? LIMIT 1");
                $stB->execute([$userId, $meId]);
                if ($stB->fetchColumn()) {
                    $user['is_followed_by'] = true;
                }
                // Mutual friends: people both viewer and profile owner follow
                $user['mutual_friends'] = [];
                $user['mutual_count']   = 0;
                if ((int)$meId !== (int)$userId) {
                    $mfSt = $pdo->prepare("
                        SELECT u.id, u.name, u.username, COALESCE(u.profile_pic,'') AS profile_pic
                        FROM follows fa
                        JOIN follows fb ON fb.following_id = fa.following_id
                        JOIN users u ON u.id = fa.following_id
                        WHERE fa.follower_id = ? AND fb.follower_id = ?
                          AND fa.following_id != ? AND fa.following_id != ?
                          AND u.is_banned = 0
                        ORDER BY u.id DESC
                        LIMIT 6
                    ");
                    $mfSt->execute([$meId, $userId, (int)$meId, (int)$userId]);
                    $mfRows = $mfSt->fetchAll(PDO::FETCH_ASSOC);
                    $base = 'https://goreto.org/ekloadmin/';
                    $mf = array_map(function($r) use ($base) {
                        $av = (string)($r['profile_pic'] ?? '');
                        if ($av !== '' && !preg_match('~^https?://~i', $av)) {
                            $av = $base . ltrim($av, '/');
                        }
                        return [
                            'id'       => (string)$r['id'],
                            'name'     => $r['name'] ?? '',
                            'username' => $r['username'] ?? '',
                            'avatar'   => $av,
                        ];
                    }, $mfRows);
                    if (count($mfRows) == 6) {
                        $cntSt = $pdo->prepare("SELECT COUNT(*) FROM follows fa JOIN follows fb ON fb.following_id=fa.following_id WHERE fa.follower_id=? AND fb.follower_id=? AND fa.following_id!=? AND fa.following_id!=?");
                        $cntSt->execute([$meId, $userId, (int)$meId, (int)$userId]);
                        $user['mutual_count'] = (int)$cntSt->fetchColumn();
                        $mf = array_slice($mf, 0, 5);
                    } else {
                        $user['mutual_count'] = count($mfRows);
                    }
                    $user['mutual_friends'] = $mf;
                }

            }
        }

        return $user;
    } catch (Exception $e) {
        return ['error' => $e->getMessage()];
    }
}

// ── POST handler ───────────────────────────────────────────────────────────
if ($_SERVER['REQUEST_METHOD'] === 'POST') {
    $noise = ob_get_clean();
    header('Content-Type: application/json');

    // Read JSON or form body
    $raw = file_get_contents('php://input');
    $body = json_decode($raw, true) ?? $_POST;
    $action = $body['action'] ?? $_POST['action'] ?? '';

    // Authenticate via Bearer token
    $headers = function_exists('getallheaders') ? getallheaders() : [];
    $auth = $headers['Authorization'] ?? $headers['authorization'] ?? '';
    $token = trim($auth);
    if (stripos($token, 'Bearer ') === 0) {
        $token = trim(substr($token, 7));
    }

    if (empty($token)) {
        echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
        exit;
    }

    $st = $pdo->prepare("SELECT id FROM users WHERE api_token = ? LIMIT 1");
    $st->execute([$token]);
    $userId = (int) $st->fetchColumn();

    if (!$userId) {
        // Fallback: check multi-device session tokens
        $st2 = $pdo->prepare("SELECT user_id FROM user_auth_tokens WHERE token = ? AND revoked_at IS NULL LIMIT 1");
        $st2->execute([$token]);
        $userId = (int) $st2->fetchColumn();
    }

    if (!$userId) {
        echo json_encode(['status' => 'error', 'message' => 'Unauthorized']);
        exit;
    }

    if ($action === 'update_profile') {
        // Detect actual cover column name in DB
        $dbCols = array_column($pdo->query("SHOW COLUMNS FROM users")->fetchAll(PDO::FETCH_ASSOC), 'Field');
        // ── Ensure age + consent columns exist (guarded ALTER) ──
        try { if (!in_array('dob', $dbCols, true)) { $pdo->exec("ALTER TABLE users ADD COLUMN dob DATE NULL DEFAULT NULL"); $dbCols[] = 'dob'; } } catch (Throwable $e) {}
        try { if (!in_array('age', $dbCols, true)) { $pdo->exec("ALTER TABLE users ADD COLUMN age INT NULL DEFAULT NULL"); $dbCols[] = 'age'; } } catch (Throwable $e) {}
        try { if (!in_array('cross_border_consent', $dbCols, true)) { $pdo->exec("ALTER TABLE users ADD COLUMN cross_border_consent TINYINT(1) NOT NULL DEFAULT 0"); $dbCols[] = 'cross_border_consent'; } } catch (Throwable $e) {}

        // ── 18+ age gate: derive dob/age and reject minors ──
        if (isset($body['date_of_birth']) && $body['date_of_birth'] !== '') {
            $body['dob'] = $body['date_of_birth'];
        }
        if (isset($body['dob']) && $body['dob'] !== '') {
            $ts = strtotime((string) $body['dob']);
            if ($ts === false) {
                echo json_encode(['status' => 'error', 'message' => 'Invalid date of birth']);
                exit;
            }
            $bd = (new DateTime())->setTimestamp($ts);
            $age = (int) $bd->diff(new DateTime('now'))->y;
            if ($age < 18) {
                echo json_encode(['status' => 'error', 'message' => 'You must be at least 18 years old to use this app.', 'code' => 'underage']);
                exit;
            }
            $body['age'] = $age;
        }
        $coverCol = null;
        foreach (['cover_pic', 'cover', 'cover_image', 'cover_url', 'cover_photo'] as $c) {
            if (in_array($c, $dbCols, true)) { $coverCol = $c; break; }
        }
        try { if (!in_array('is_match_visible', $dbCols, true)) { $pdo->exec("ALTER TABLE users ADD COLUMN is_match_visible TINYINT(1) NOT NULL DEFAULT 1"); $dbCols[] = 'is_match_visible'; } } catch (Throwable $e) {}
        // Only columns that exist: one missing column must not drop the whole
        // save (the new-account setup lost name, gender and DOB that way).
        $allowed = array_intersect(
            array_filter(['name', 'bio', 'location', 'gender', 'age', 'dob', 'is_match_visible', 'latitude', 'longitude', 'profile_pic', $coverCol]),
            $dbCols
        );
        $sets = [];
        $vals = [];
        // Username typed in the new-account setup. Same rules as
        // api_username.php; only while the user has never changed it, so it
        // does not use up the once-per-30-days change.
        $newUname = strtolower(trim((string) ($body['username'] ?? '')));
        if ($newUname !== '' && preg_match('/^[a-z0-9_]{3,30}$/', $newUname)) {
            try {
                $cur = $pdo->prepare('SELECT username' . (in_array('username_changed_at', $dbCols, true) ? ', username_changed_at' : ', NULL AS username_changed_at') . ' FROM users WHERE id = ?');
                $cur->execute([$userId]);
                $curRow = $cur->fetch(PDO::FETCH_ASSOC) ?: [];
                if ($newUname !== strtolower((string) ($curRow['username'] ?? '')) && empty($curRow['username_changed_at'])) {
                    $tk = $pdo->prepare('SELECT 1 FROM users WHERE LOWER(username) = ? AND id <> ? LIMIT 1');
                    $tk->execute([$newUname, $userId]);
                    if (!$tk->fetchColumn()) {
                        $sets[] = 'username = ?';
                        $vals[] = $newUname;
                    }
                }
            } catch (Throwable $e) {}
        }
        foreach ($allowed as $f) {
            if (array_key_exists($f, $body)) {
                $sets[] = "$f = ?";
                $vals[] = $body[$f];
            }
        }
        if (empty($sets)) {
            echo json_encode(['status' => 'error', 'message' => 'Nothing to update']);
            exit;
        }
        $vals[] = $userId;
        try {
            $pdo->prepare("UPDATE users SET " . implode(', ', $sets) . " WHERE id = ?")->execute($vals);
            echo json_encode(['status' => 'success', 'message' => 'Profile updated']);
        } catch (Exception $e) {
            echo json_encode(['status' => 'error', 'message' => 'Database error: ' . $e->getMessage()]);
        }
        exit;
    }

    echo json_encode(['status' => 'error', 'message' => 'Unknown action']);
    exit;
}

$noise = ob_get_clean();
header('Content-Type: application/json');

$userId = isset($_GET['user_id']) ? (int) $_GET['user_id'] : 0;
if ($userId > 0) {
    $profile = getProfile($userId);
    if ($profile && !isset($profile['error'])) {
        echo json_encode(['status' => 'success', 'user' => $profile]);
    } elseif (isset($profile['error'])) {
        echo json_encode(['status' => 'error', 'message' => 'Database error: ' . $profile['error']]);
    } else {
        echo json_encode(['status' => 'error', 'message' => 'User not found']);
    }
} else {
    echo json_encode(['status' => 'error', 'message' => 'Invalid user ID']);
}
?>