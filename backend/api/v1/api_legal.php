<?php
header('Content-Type: application/json; charset=utf-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Headers: Content-Type, Authorization');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
  http_response_code(200);
  exit;
}

// db_connect.php lives in the same directory as this file (api/v1/)
require_once __DIR__ . '/db_connect.php';

function json_out($code, $arr)
{
  http_response_code($code);
  echo json_encode($arr, JSON_UNESCAPED_UNICODE);
  exit;
}

// Ensure table exists
try {
  $pdo->exec("CREATE TABLE IF NOT EXISTS legal_pages (
        id INT AUTO_INCREMENT PRIMARY KEY,
        page_key VARCHAR(50) NOT NULL UNIQUE,
        title VARCHAR(255) NOT NULL,
        content LONGTEXT NOT NULL,
        updated_at DATETIME DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
    ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_unicode_ci");

  // Seed defaults if empty
  $count = $pdo->query("SELECT COUNT(*) FROM legal_pages")->fetchColumn();
  if ((int) $count === 0) {
    $ins = $pdo->prepare("INSERT IGNORE INTO legal_pages (page_key, title, content) VALUES (?,?,?)");
    $ins->execute(['terms', 'Terms & Conditions', default_terms()]);
    $ins->execute(['privacy', 'Privacy Policy', default_privacy()]);
  }
  // Ensure newer policy pages exist even on already-seeded installs
  $ensureLegal = $pdo->prepare("INSERT IGNORE INTO legal_pages (page_key, title, content) VALUES (?,?,?)");
  $ensureLegal->execute(['content_policy', 'Community & Content Policy', default_content_policy()]);
  $ensureLegal->execute(['child_safety', 'Child Safety Standards', default_child_safety()]);
} catch (Throwable $e) {
  // table may already exist
}

$action = $_GET['action'] ?? $_POST['action'] ?? '';

// GET — public fetch (no auth required)
if ($_SERVER['REQUEST_METHOD'] === 'GET' && in_array($action, ['terms', 'privacy', 'content_policy', 'child_safety'])) {
  $stmt = $pdo->prepare("SELECT title, content, updated_at FROM legal_pages WHERE page_key = ?");
  $stmt->execute([$action]);
  $row = $stmt->fetch(PDO::FETCH_ASSOC);
  if (!$row) {
    // Return default content even if DB row missing
    $defs = [
      'terms' => ['Terms & Conditions', default_terms()],
      'privacy' => ['Privacy Policy', default_privacy()],
      'content_policy' => ['Community & Content Policy', default_content_policy()],
      'child_safety' => ['Child Safety Standards', default_child_safety()],
    ];
    $d = $defs[$action] ?? $defs['terms'];
    $row = ['title' => $d[0], 'content' => $d[1], 'updated_at' => date('Y-m-d H:i:s')];
  }
  json_out(200, ['status' => 'success', 'page' => $row]);
}

// POST — admin update (requires admin session via token header)
if ($_SERVER['REQUEST_METHOD'] === 'POST' && $action === 'update') {
  require_once __DIR__ . '/auth_middleware.php';
  try {
    $viewer = requireUser($pdo);
    if (($viewer['role'] ?? '') !== 'admin')
      json_out(403, ['status' => 'error', 'message' => 'Forbidden']);
  } catch (Throwable $e) {
    json_out(401, ['status' => 'error', 'message' => 'Unauthorized']);
  }

  $raw = json_decode(file_get_contents('php://input'), true) ?? $_POST;
  $key = $raw['page_key'] ?? '';
  $title = trim($raw['title'] ?? '');
  $content = trim($raw['content'] ?? '');

  if (!in_array($key, ['terms', 'privacy', 'content_policy', 'child_safety']) || !$title || !$content) {
    json_out(400, ['status' => 'error', 'message' => 'page_key, title and content required']);
  }

  $pdo->prepare("INSERT INTO legal_pages (page_key, title, content) VALUES (?,?,?)
        ON DUPLICATE KEY UPDATE title=VALUES(title), content=VALUES(content), updated_at=NOW()")
    ->execute([$key, $title, $content]);

  json_out(200, ['status' => 'success', 'message' => 'Saved']);
}

json_out(400, ['status' => 'error', 'message' => 'Invalid request']);

// ── DEFAULT CONTENT ──────────────────────────────────────────────────────────
// Seed text for fresh installs and fallback when a row is missing. The live
// text is edited from the admin panel (legal_pages table).

function default_terms(): string
{
  return <<<'HTML'
<h2>Terms of Service</h2>
<p>Effective date: 14 December 2026</p>
<p>These Terms of Service ("Terms") are an agreement between you and <strong>Goreto</strong> ("Goreto", "we", "us" or "our"), the operator of the Goreto - Nepali Dating App, the website goreto.org and related services (together, the "Service"). By creating an account, signing in, or using the Service in any way, including as a guest, you agree to these Terms, our Privacy Policy, our Community &amp; Content Policy and our Child Safety Standards. If you do not agree, do not use the Service.</p>

<h3>1. Who can use Goreto</h3>
<ul>
  <li>You must be at least <strong>18 years old</strong>. Goreto is an adults-only service. We ask for your date of birth when you register and we remove any account that belongs to someone under 18.</li>
  <li>You must be legally able to enter into this agreement and must not be barred from using the Service under the laws of Nepal or the country you live in.</li>
  <li>You must not use the Service if we have previously suspended or banned you, your account or your device.</li>
  <li>You must not be a registered sex offender or have been convicted of a violent or sexual crime.</li>
</ul>

<h3>2. Your account</h3>
<ul>
  <li>You can sign up with an email address and password, with Google, or with Sign in with Apple. Some content can be browsed as a guest without an account.</li>
  <li>The information you give us, including your name, date of birth, gender and photos, must be accurate and must be about you. Do not create an account for someone else or pretend to be someone else.</li>
  <li>One person may have one account. Duplicate, fake or automated accounts may be removed without notice.</li>
  <li>You are responsible for keeping your login details secure and for everything that happens under your account. We recommend turning on two-factor authentication in Settings. Tell us immediately at help@goreto.org if you think your account has been accessed without your permission.</li>
  <li>Your account is personal. You may not sell, rent, share or transfer it.</li>
</ul>

<h3>3. What the Service includes</h3>
<p>Goreto is a social and dating platform. Depending on your region, app version and account status, it may include: profiles and match profiles; discovery of people nearby; proposals and matches; posts, reels, stories, comments and sounds; one-to-one and group chat; voice and video calls; random video calls with other users; live streaming; virtual coins and gifts; creator subscriptions and paid calls; and creator earnings and withdrawals. We may add, change, limit or remove features at any time, for example to improve the Service, to comply with law or app store rules, or for safety reasons.</p>

<h3>4. Rules of conduct</h3>
<p>You must follow our Community &amp; Content Policy and Child Safety Standards, which form part of these Terms. In particular, you agree not to:</p>
<ul>
  <li>post, stream, send or share nudity, sexual content or pornography, or any content that sexualises minors</li>
  <li>harass, bully, threaten, stalk, blackmail, extort or intimidate anyone</li>
  <li>post hate speech or content that incites violence or hatred on the basis of caste, ethnicity, religion, gender, sexual orientation, disability or nationality</li>
  <li>impersonate any person or organisation, or misrepresent your age, identity or relationship status</li>
  <li>scam, defraud or deceive other users, ask other users for money, or promote financial schemes, gambling or betting</li>
  <li>advertise, solicit or offer commercial sex or any sexual service</li>
  <li>share another person's private information or intimate images without their consent</li>
  <li>record, screenshot or share a call, live stream or private conversation without the consent of the people in it</li>
  <li>infringe anyone's copyright, trademark or other rights</li>
  <li>use bots, scripts, scrapers or other automated means to access the Service, create accounts or collect data</li>
  <li>interfere with, probe, reverse-engineer or try to bypass the security, rate limits, captchas, bans or moderation of the Service</li>
  <li>use the Service for anything illegal under the laws of Nepal, including the Electronic Transactions Act 2063, the Individual Privacy Act 2075 and the National Penal Code 2074, or under the laws that apply to you</li>
</ul>

<h3>5. Meeting people safely</h3>
<p>Goreto helps people connect, but we do not run criminal background checks, and we do not verify the identity or statements of every user. You are solely responsible for your interactions with other users, online and offline. Never send money or share financial information with someone you met on Goreto. If you decide to meet someone in person, meet in a public place, tell a friend or family member where you are going, and arrange your own transport. Report anyone who makes you feel unsafe using the in-app Report button. If you are in immediate danger, contact the police (100 in Nepal).</p>

<h3>6. Calls, random video calls and recording</h3>
<ul>
  <li>Random video calls connect you with another adult user at random. Both people must accept before a call connects. You can end a call, skip, block or report the other person at any time. Do not show your face or anything else you are not comfortable with, and do not share personal details with strangers.</li>
  <li>Random video calls are protected by an automatic safety check. While a random video call is connected, the app sends a still frame of the other person's video to our servers every few seconds, where it is checked for nudity and deleted immediately. If nudity is detected, the call ends, the person on camera receives a strike, their access to random calls is suspended, and our moderators are notified.</li>
  <li>The app can record a random video call only when the other person accepts a recording request. Recordings carry a Goreto watermark and are saved to your own device, not to our servers.</li>
  <li>You are fully responsible for any recording you make. You must not publish, share or use a recording of another person without their permission, or use it to harass, shame or blackmail anyone. Doing so is a serious violation and may also be a crime.</li>
  <li>We do not record or store the audio or video of your calls; frames checked by the safety system are deleted right after the check. We keep limited call information (such as who called whom, when and for how long) to operate the Service and investigate reports.</li>
</ul>

<h3>7. Live streaming</h3>
<p>Live streams are public to the audience you choose and must follow our Community &amp; Content Policy. We may end a live stream, remove a replay, or restrict live features at any time if we believe a stream breaks these Terms. You must have the rights to any music, video or other material you broadcast.</p>

<h3>8. Your content</h3>
<ul>
  <li>You keep ownership of the photos, videos, audio, text and other content you post ("Your Content").</li>
  <li>By posting Your Content, you give Goreto a worldwide, non-exclusive, royalty-free, transferable and sublicensable licence to host, store, reproduce, adapt (for example, resize or compress), display, perform and distribute it, for the purposes of operating, developing and promoting the Service. This licence ends when you delete the content or your account, except where the content has been shared by others, where we must keep it by law, or where it is needed to investigate a violation.</li>
  <li>You confirm that you own Your Content or have permission to post it, and that it does not break these Terms or anyone's rights.</li>
  <li>Content you make public, such as posts, reels, stories, comments and your public profile, can be seen, shared and reported by other users.</li>
</ul>

<h3>9. Moderation and automated screening</h3>
<p>To keep Goreto safe, we review content with automated tools and human moderators. Photos, profile pictures, cover images, video thumbnails and frames sampled from videos are automatically checked for nudity and sexual content when they are uploaded. Content that our systems flag may be blocked from upload, removed, or held for human review, and may count as a strike against your account. We may remove or restrict any content or account that we reasonably believe breaks these Terms, the law, or puts others at risk. We are not obliged to monitor all content, and automated tools can make mistakes; if you think we got it wrong, you can appeal (see section 15).</p>

<h3>10. Coins, gifts and in-app purchases</h3>
<ul>
  <li>You can buy virtual coins ("Coins") in the app. In the Android and iOS apps, Coins are sold only through Google Play Billing or Apple In-App Purchase, and the purchase is also governed by the terms of that store.</li>
  <li>Coins are a limited, personal, non-transferable licence to use certain features, such as sending gifts, subscribing to creators and paying for calls. Coins are not money, have no cash value, are not property and cannot be sold, transferred or exchanged outside the Service.</li>
  <li>All purchases are final once the Coins are delivered to your account. Refund requests are handled by Google or Apple under their refund policies. If a refund is granted, we may remove the related Coins, or a negative balance, from your account.</li>
  <li>Gifts and other uses of Coins are final once sent.</li>
  <li>Coins obtained through fraud, chargebacks, bugs, or any method that breaks these Terms may be removed, and the account may be suspended.</li>
  <li>If your account is closed for breaking these Terms, unused Coins are forfeited. Except where required by law, we do not refund unused Coins.</li>
  <li>We may change Coin prices, packages and the features Coins can be used for at any time. Price changes do not affect purchases you have already completed.</li>
</ul>

<h3>11. Creator subscriptions, paid calls and earnings</h3>
<ul>
  <li>Some users can offer subscription plans or per-minute paid calls, priced in Coins. Subscribers pay the price shown before they confirm. Creators must deliver what their plan describes and must not offer sexual content or services.</li>
  <li>Where withdrawals are available, eligible creators can convert part of the value of gifts and paid features they receive into a cash payout, at the rate and after the platform fee shown in the app. Withdrawals require identity verification (KYC), a valid payout method in your own name, and the minimum amount shown in the app.</li>
  <li>We may delay, hold or cancel a withdrawal, and reverse earnings, while we investigate suspected fraud, abuse, chargebacks or violations of these Terms. Earnings gained through fraud or rule-breaking are forfeited.</li>
  <li>You are responsible for any taxes on your earnings. We may share payout information with tax and regulatory authorities when the law requires it.</li>
  <li>Withdrawals may not be available in every country or app version, and we may change or end the earnings programme with reasonable notice.</li>
</ul>

<h3>12. Identity verification (KYC)</h3>
<p>For withdrawals and some verified features, we may ask for a government-issued photo ID, a selfie and payout details. Submitting forged, borrowed or false documents is prohibited and may be reported to the authorities. We may refuse a verification at our discretion. Verification documents are handled as described in our Privacy Policy.</p>

<h3>13. Promotions and referral codes</h3>
<p>We may run promotions, rewards or referral codes. Each promotion may have its own rules, which apply in addition to these Terms. A referral code can be redeemed once per account and device. We may cancel rewards that were obtained through multiple accounts, automation, or other abuse.</p>

<h3>14. Privacy</h3>
<p>Our Privacy Policy explains what information we collect, how we use and share it, and the choices you have. You can read it in the app under Settings, or at goreto.org/privacy.html.</p>

<h3>15. Suspension, bans and appeals</h3>
<ul>
  <li>We may warn you, remove content, limit features, suspend your account, or permanently ban your account, if we reasonably believe you have broken these Terms, created risk or legal exposure for us or for others, or if the law requires it.</li>
  <li>For serious or repeated violations (for example child sexual exploitation, sexual content, threats, fraud or ban evasion), we may also ban the devices used, so that new accounts cannot be created on them.</li>
  <li>Creating a new account, or using another person's account or device, to get around a suspension or ban is prohibited.</li>
  <li>If you believe we made a mistake, email help@goreto.org from the address on your account, or use the appeal option in the app where available, and explain why. We review appeals in good faith, but our decision after review is final.</li>
</ul>

<h3>16. Deleting your account</h3>
<p>You can delete your account at any time in the app (Settings, then Delete Account) or by following the steps at goreto.org/delete-account.html. After you request deletion, you have 30 days to change your mind by signing in again. After that, your account is permanently deleted as described in our Privacy Policy. Unused Coins and pending earnings that have not been withdrawn are lost when your account is deleted.</p>

<h3>17. Intellectual property</h3>
<p>The Service, including the Goreto name and logo, the app, its design, software and content provided by us, belongs to Goreto or its licensors and is protected by the Copyright Act 2059 of Nepal and international law. We give you a personal, limited, revocable, non-exclusive, non-transferable licence to use the app for its intended purpose under these Terms. You may not copy, modify, distribute, sell or create derivative works from the Service except as these Terms allow.</p>
<p>If you believe content on Goreto infringes your copyright or other rights, email legal@goreto.org with: your contact details; a description of the work; the link or location of the content in the app; a statement that you believe in good faith the use is not authorised; and a statement that your notice is accurate and that you are the rights owner or are authorised to act for them. We may remove the content and may terminate the accounts of repeat infringers.</p>

<h3>18. Third-party services</h3>
<p>The Service relies on third-party services, such as Google and Apple for sign-in and payments, push-notification providers, and real-time audio and video providers. Your use of those services may be subject to their own terms. We are not responsible for third-party services or for websites linked from the Service.</p>

<h3>19. Disclaimers</h3>
<p>The Service is provided "as is" and "as available". To the fullest extent permitted by law, we make no warranties of any kind, express or implied, including warranties of merchantability, fitness for a particular purpose, non-infringement, or that the Service will be uninterrupted, secure or error-free. We do not guarantee that you will find a match or any particular result, and we are not responsible for the conduct of any user, online or offline.</p>

<h3>20. Limitation of liability</h3>
<p>To the fullest extent permitted by law, Goreto and its owners, employees and partners will not be liable for any indirect, incidental, special, consequential, exemplary or punitive damages, or for any loss of profits, data, goodwill or opportunity, arising from your use of, or inability to use, the Service, or from the conduct or content of any user or third party. Our total liability for any claim relating to the Service is limited to the greater of the amount you paid us in the 12 months before the claim, or NPR 5,000. Nothing in these Terms limits liability that cannot be limited by law, including liability for fraud or for death or personal injury caused by our negligence.</p>

<h3>21. Indemnity</h3>
<p>You agree to compensate and defend Goreto against any claims, losses, liabilities and costs (including reasonable legal fees) arising from Your Content, your use of the Service, your interactions with other users, or your breach of these Terms or of any law or third-party right.</p>

<h3>22. Governing law and disputes</h3>
<p>These Terms are governed by the laws of Nepal. Before starting any formal claim, please contact us at legal@goreto.org so we can try to resolve the issue informally within 30 days. If it cannot be resolved, the courts of Kathmandu, Nepal, will have jurisdiction. If you are a consumer living in another country, you also keep any mandatory protections that the law of your country gives you.</p>

<h3>23. Additional terms for the iOS app</h3>
<p>If you downloaded the app from the Apple App Store: these Terms are between you and Goreto only, not Apple, and Goreto, not Apple, is responsible for the app and its content. Apple has no obligation to provide maintenance or support for the app. If the app fails to conform to any applicable warranty, you may notify Apple, and Apple may refund the purchase price of the app (if any); to the maximum extent permitted by law, Apple has no other warranty obligation. Goreto, not Apple, is responsible for any product liability, legal compliance or intellectual property claims relating to the app. You confirm that you are not located in a country subject to a U.S. Government embargo, and are not on any U.S. Government list of prohibited or restricted parties. Apple and its subsidiaries are third-party beneficiaries of these Terms and may enforce them against you.</p>

<h3>24. General</h3>
<p>If any part of these Terms is found unenforceable, the rest remains in effect. If we do not enforce a right, that is not a waiver of it. You may not transfer your rights under these Terms; we may transfer ours as part of a merger, acquisition or sale of assets. These Terms, together with the policies they refer to, are the entire agreement between you and Goreto about the Service.</p>

<h3>25. Changes to these Terms</h3>
<p>We may update these Terms from time to time. When we make material changes, we will tell you in the app or by email before they take effect, and update the effective date above. If you keep using the Service after the changes take effect, you accept the updated Terms. If you do not agree, stop using the Service and delete your account.</p>

<h3>26. Contact us</h3>
<ul>
  <li>Support and appeals: help@goreto.org</li>
  <li>Legal notices and copyright: legal@goreto.org</li>
  <li>Child safety: help@goreto.org</li>
  <li>Address: Goreto, Kathmandu, Nepal</li>
</ul>
HTML;
}

function default_privacy(): string
{
  return <<<'HTML'
<h2>Privacy Policy</h2>
<p>Effective date: 14 December 2026</p>
<p>This Privacy Policy explains how <strong>Goreto</strong> ("Goreto", "we", "us" or "our") collects, uses, shares and protects personal information when you use the Goreto - Nepali Dating App, the website goreto.org and related services (the "Service"). Goreto is based in Kathmandu, Nepal, and handles personal information in line with the Individual Privacy Act 2075 of Nepal and the data-protection laws that apply to you. Goreto is for adults aged 18 and over only.</p>

<h3>1. Information you give us</h3>
<ul>
  <li><strong>Account information:</strong> name, username, email address, password (stored only as a secure hash), date of birth and gender. If you sign in with Google or Apple, we receive your name, email address and an account identifier from them. Apple lets you hide your email address.</li>
  <li><strong>Profile and match profile:</strong> profile and cover photos, bio, interests, and any details you choose to add to your match profile, such as education, profession, what you are looking for, and match photos. If you request income verification, the documents you upload for that review.</li>
  <li><strong>Content and messages:</strong> posts, reels, stories, comments, sounds, collections, chat messages, voice messages, photos and videos you send, group chats you create or join, and proposals.</li>
  <li><strong>Identity verification (KYC):</strong> if you apply for withdrawals or verification, a government-issued photo ID, a selfie, and payout details such as bank or mobile-wallet account information.</li>
  <li><strong>Support and reports:</strong> messages you send to us, and reports or appeals you submit, including the content you report.</li>
</ul>

<h3>2. Information we collect when you use the Service</h3>
<ul>
  <li><strong>Location:</strong> if you allow it, your device's precise location while you are using the app, to show people nearby, calculate distance and send nearby alerts. We do not collect location in the background when the app is closed.</li>
  <li><strong>Bluetooth proximity:</strong> if you allow Bluetooth, the app can exchange short-lived, anonymous identifiers with nearby Goreto users. These identifiers change every 15 minutes and do not contain your name or account details.</li>
  <li><strong>Calls and live streams:</strong> information about calls and streams, such as participants, start and end times, duration, gifts sent, and whether a random call was connected. We do not record or store the audio or video of your calls. During random video calls, still frames are briefly checked for nudity as described in section 4 and then deleted.</li>
  <li><strong>Purchases and wallet:</strong> Coin purchases (store order identifiers, product, amount and time), Coin balance, gifts, subscriptions, paid calls, earnings and withdrawals. Payment card details are handled by Google or Apple; we never receive them.</li>
  <li><strong>Device and security information:</strong> device model, operating system and version, app version, language, IP address, push-notification tokens, and a device identifier (on Android, the Android ID; on iOS, an identifier created by the app). We store the device identifier only in hashed form and use it for account security, abuse prevention and enforcing bans.</li>
  <li><strong>Usage and logs:</strong> the features you use, content you view, like, follow or share, sign-in history, failed sign-in attempts, error logs and server logs.</li>
  <li><strong>Camera, microphone and photos:</strong> used only when you use a feature that needs them, such as taking a photo, recording a reel, making a call or going live. Hands-free blink controls and camera effects use face detection that runs entirely on your device; we do not create or store face templates or biometric identifiers.</li>
</ul>

<h3>3. How we use your information</h3>
<ul>
  <li>To provide the Service: create and run your account, show your profile, deliver messages, connect calls and live streams, find people nearby, and suggest matches.</li>
  <li>To process purchases, Coins, gifts, subscriptions, paid calls, earnings and withdrawals.</li>
  <li>To keep the Service safe: detect and prevent spam, fraud, fake accounts, scams, brute-force attacks and ban evasion; review reports; enforce our Terms and policies.</li>
  <li>To send notifications you have asked for, such as messages, calls, matches, proposals, gifts and nearby alerts, and important notices about your account or our policies.</li>
  <li>To verify identity and income documents where you request it.</li>
  <li>To fix problems, understand which features are used, and improve the Service.</li>
  <li>To comply with the law, respond to lawful requests from authorities, and protect the rights, safety and property of our users, the public and Goreto.</li>
</ul>
<p>We process your information because it is needed to provide the Service you asked for, because you have given consent (for example for location, Bluetooth, camera, microphone and notifications), because we have a legitimate interest in keeping the Service safe and working, or because the law requires it. You can withdraw consent at any time in your device settings or in the app.</p>

<h3>4. Automated moderation</h3>
<p>To protect users, images uploaded to Goreto, including profile and cover photos, post images, video thumbnails, frames sampled from videos, group and collection photos, and match photos, are automatically checked for nudity and sexual content when they are uploaded. This check runs on our own servers; the images are not sent to an outside moderation company for this purpose. If an upload is flagged, it is blocked, the attempt is logged, and it may count as a strike against your account. Our moderators may review flagged content, reports and related account information, and may suspend accounts or ban devices. If you believe a decision is wrong, contact help@goreto.org.</p>
<p>Random video calls are also checked. While a random video call is connected, the app takes a still frame of the other person's video every few seconds and sends it to our servers, where it is checked for nudity by the same system and deleted immediately. These frames are never stored, shared or used for any other purpose. If nudity is detected, the call ends, the result (not the image) is logged, the person on camera receives a strike and is suspended from random calls, and our moderators are notified.</p>

<h3>5. What other users can see</h3>
<ul>
  <li>Your public profile, including your name, username, profile photo, bio, and the posts, reels, stories and comments you make public.</li>
  <li>Your match profile, if you make it visible.</li>
  <li>An approximate distance, and an approximate position on the map. Other users are never shown your exact location, and the server only shares location rounded to about 1 km. You can stop sharing your distance, or hide yourself from Nearby, in Settings, Privacy Controls.</li>
  <li>Messages, voice messages and media you send are visible to the people you send them to, who may keep copies.</li>
  <li>When you are in a random video call, the other person sees your camera and hears your microphone. They can record the call only if you accept their recording request; the recording is saved to their device. Your camera in a random call is also checked by our automatic safety system (see section 4).</li>
</ul>

<h3>6. How we share information</h3>
<p>We do not sell your personal information. We do not show third-party advertising and we do not track you across other companies' apps or websites. We share information only as follows:</p>
<ul>
  <li><strong>Service providers</strong> who process data for us under contract, only to run the Service: our server hosting provider; Google Firebase Cloud Messaging and OneSignal (push notifications); ZEGOCLOUD and Agora (real-time audio, video and live streaming); Google and Apple (sign-in, and processing of in-app purchases).</li>
  <li><strong>Payout partners</strong> such as banks or mobile-wallet providers, when you request a withdrawal.</li>
  <li><strong>Other users</strong>, as described in section 5.</li>
  <li><strong>Authorities and safety:</strong> with law enforcement, courts or regulators when required by law, or when we believe in good faith that disclosure is needed to prevent harm, investigate fraud or abuse, or protect someone's safety. Confirmed child sexual exploitation is reported to the Nepal Police Cyber Bureau and, where applicable, to the National Center for Missing &amp; Exploited Children (NCMEC).</li>
  <li><strong>Business changes:</strong> if Goreto is involved in a merger, acquisition or sale of assets, your information may be transferred as part of that deal, and this policy will continue to protect it.</li>
  <li><strong>With your consent</strong>, or at your direction.</li>
</ul>

<h3>7. International transfers</h3>
<p>Our servers and some of our service providers are located outside Nepal, so your information may be processed in other countries. When we transfer information, we take steps to make sure it continues to be protected as described in this policy.</p>

<h3>8. How long we keep information</h3>
<ul>
  <li><strong>Your account:</strong> while your account is active. When you delete your account, you have 30 days to restore it by signing in again. After that, your profile, photos, posts, and other content are permanently deleted. Messages you sent to others may remain in their conversations.</li>
  <li><strong>Purchase, wallet and payout records:</strong> up to 5 years after the transaction, for accounting, tax and fraud-prevention purposes.</li>
  <li><strong>Identity verification documents:</strong> for as long as needed for the verification and any legal requirement, and no longer than 5 years after your account is closed.</li>
  <li><strong>Security and enforcement records:</strong> sign-in and server logs for up to 12 months. Records of bans, banned devices and serious violations are kept for as long as needed to stop banned users from returning and to meet legal obligations.</li>
  <li>We may keep information longer if the law requires it, or if it is needed for an ongoing investigation or legal claim.</li>
</ul>

<h3>9. Security</h3>
<p>We protect your information with measures such as encryption in transit (HTTPS/TLS), hashed passwords, hashed device identifiers, optional two-factor authentication, rate limiting and captchas against automated attacks, and restricted, logged staff access. No system is completely secure, so please use a strong, unique password, keep your device secure, and tell us at help@goreto.org if you suspect a problem with your account.</p>

<h3>10. Your choices and rights</h3>
<ul>
  <li><strong>Access and correction:</strong> you can view and edit most of your information in the app. You can ask us for a copy of the personal information we hold about you.</li>
  <li><strong>Deletion:</strong> delete your account in the app (Settings, then Delete Account) or by following the steps at goreto.org/delete-account.html. You can also delete individual posts, stories and messages.</li>
  <li><strong>Privacy controls:</strong> hide from Nearby, stop sharing your distance, block users, and manage who can contact you, in Settings.</li>
  <li><strong>Permissions:</strong> turn off location, Bluetooth, camera, microphone, photos or notifications at any time in your device settings. Some features will stop working.</li>
  <li><strong>Objection, restriction and portability:</strong> depending on the law where you live, you may object to or ask us to limit certain processing, or ask for your data in a portable format.</li>
</ul>
<p>To make a request, email legal@goreto.org from the email address on your account. We will verify your identity and respond within 30 days. If you are not satisfied with our answer, you may complain to the data-protection authority where you live.</p>

<h3>11. Children</h3>
<p>Goreto is only for adults aged 18 and over. We do not knowingly collect information from anyone under 18. If we learn that a user is under 18, we close the account and delete their information, except what we must keep to protect children or comply with law. If you believe a minor is using Goreto, report it in the app or email help@goreto.org.</p>

<h3>12. Changes to this policy</h3>
<p>We may update this Privacy Policy from time to time. When we make material changes, we will tell you in the app or by email before they take effect, and update the effective date above.</p>

<h3>13. Contact us</h3>
<ul>
  <li>Privacy requests and grievance officer: legal@goreto.org</li>
  <li>Support: help@goreto.org</li>
  <li>Address: Goreto, Kathmandu, Nepal</li>
</ul>
HTML;
}

function default_content_policy(): string
{
  return <<<'HTML'
<h2>Community &amp; Content Policy</h2>
<p>Effective date: 14 December 2026</p>
<p>Goreto is a place for adults to meet, talk and share safely and respectfully. This Policy applies to everything on Goreto: profiles, match profiles, photos, posts, reels, stories, sounds, comments, chats, group chats, voice and video calls, random video calls and live streams. It is part of our Terms of Service. It reflects the laws of Nepal, including the Electronic Transactions Act 2063 and the Social Media Directives 2080, and the rules of Google Play and the Apple App Store.</p>

<h3>1. Zero tolerance for child sexual exploitation</h3>
<p>Any content or behaviour that sexualises, exploits or endangers a child is strictly prohibited. We remove it immediately, permanently ban the accounts and devices involved, and report it to the authorities. See our Child Safety Standards for details.</p>

<h3>2. Nudity and sexual content</h3>
<ul>
  <li>No nudity, pornography or sexually explicit content in photos, videos, streams, calls or messages.</li>
  <li>No offering, requesting or advertising sexual services, escorting or paid sexual content, including through subscriptions or paid calls.</li>
  <li>No sharing intimate images of anyone without their consent, and no threats to do so (sextortion).</li>
  <li>Uploads are automatically screened for nudity. Blocked uploads count as strikes, and repeated attempts lead to suspension or a ban.</li>
</ul>

<h3>3. Harassment, threats and hate</h3>
<ul>
  <li>No bullying, harassment, stalking, unwanted sexual messages, or repeated contact after someone has said no or blocked you.</li>
  <li>No threats of violence, and no encouraging others to harm someone.</li>
  <li>No hate speech or content that attacks people for their caste, ethnicity, religion, gender, sexual orientation, disability, region or nationality.</li>
  <li>No sharing someone's private information, such as phone number, address or ID documents (doxxing).</li>
</ul>

<h3>4. Honesty and authenticity</h3>
<ul>
  <li>Use your real age and your own photos. No impersonation, fake profiles, or misleading identity, age or relationship status.</li>
  <li>No deepfakes or manipulated media intended to deceive or harm.</li>
  <li>No spam, fake engagement, bots, or multiple accounts.</li>
</ul>

<h3>5. Scams and money</h3>
<ul>
  <li>Do not ask other users for money, gifts, loans, investments, crypto or account details. Romance and investment scams lead to a permanent ban.</li>
  <li>No gambling, betting, pyramid schemes or other financial schemes.</li>
  <li>No selling or trading accounts, Coins or earnings outside the app.</li>
</ul>

<h3>6. Violence, danger and illegal activity</h3>
<ul>
  <li>No graphic violence or gore, and no content that promotes terrorism or violent extremism.</li>
  <li>No content that promotes or encourages suicide, self-harm or eating disorders. If you see someone at risk, report it; if they are in immediate danger, contact local emergency services.</li>
  <li>No selling or promoting drugs, weapons, or other illegal goods or services.</li>
  <li>No dangerous challenges or stunts that could cause serious harm.</li>
</ul>

<h3>7. Calls, random video calls and live streams</h3>
<ul>
  <li>The same rules apply in live video. Keep your camera content appropriate from the moment a call or stream starts.</li>
  <li>Do not record, screenshot or share another person's call or stream without their consent. The in-app recorder asks the other person for consent first; use it.</li>
  <li>Hosts are responsible for their live stream, including what guests show and say on it.</li>
  <li>Random video calls are checked by an automatic safety system. Nudity ends the call at once and suspends random calls for the account; repeat violations lead to a permanent ban.</li>
</ul>

<h3>8. Intellectual property</h3>
<p>Only post content you own or have permission to use. Copyright owners can report infringement to legal@goreto.org, and we remove infringing content and may ban repeat infringers.</p>

<h3>9. Reporting and user controls</h3>
<ul>
  <li><strong>Report:</strong> tap Report on any profile, post, reel, story, comment, sound, chat, call or live stream, and choose a reason.</li>
  <li><strong>Block:</strong> blocking someone stops them from contacting you or seeing your content.</li>
  <li><strong>Hide from Nearby and stop sharing distance:</strong> in Settings, Privacy Controls.</li>
  <li><strong>End or skip:</strong> you can end any call or random call instantly. Report and Block buttons are shown on screen during every random video call.</li>
</ul>

<h3>10. How we act on reports</h3>
<p>Reports are reviewed by our moderation team, helped by automated tools. Valid reports of unlawful or harmful content are acted on within 24 hours, in line with Nepal's Social Media Directives 2080. Reports of child sexual exploitation and credible threats of violence are handled first and as quickly as possible.</p>

<h3>11. Enforcement</h3>
<p>Depending on how serious the violation is and whether it has happened before, we may remove content, issue a warning or strike, limit features (for example chat, calls, live or withdrawals), suspend the account, or permanently ban the account and the devices used. Serious violations can lead to an immediate permanent ban without a warning. We may preserve information and share it with law enforcement where the law requires it or where someone's safety is at risk. Evading a ban with a new account or device leads to a permanent ban of all accounts involved.</p>

<h3>12. Appeals and contact</h3>
<p>If you think we made a mistake, email help@goreto.org from the email address on your account, with your username and an explanation. We will review the decision and reply. For legal or copyright matters, contact legal@goreto.org.</p>
HTML;
}

function default_child_safety(): string
{
  return <<<'HTML'
<h2>Child Safety Standards</h2>
<p>Effective date: 14 December 2026</p>
<p><strong>Goreto - Nepali Dating App</strong> (the "App"; called "Goreto Nepali Dating App" on the App Store), published by <strong>Goreto</strong> on Google Play and the App Store, has a <strong>zero-tolerance policy toward child sexual abuse and exploitation (CSAE)</strong>. CSAE of any kind is strictly prohibited in the App. These Child Safety Standards explain what is prohibited, how we prevent and detect it, and how to report it.</p>

<h3>1. Adults only (18+)</h3>
<p>The App is only for adults aged 18 and over. Date of birth is collected at registration, and anyone under 18 is blocked from creating an account. Any account found to belong to a minor is removed immediately.</p>

<h3>2. What is prohibited</h3>
<p>The following are strictly prohibited and result in immediate, permanent removal:</p>
<ul>
  <li>Child sexual abuse material (CSAM) of any kind: images, videos, audio, drawings, AI-generated content, text, or links to such material.</li>
  <li>Sexualising minors in any way, including sexual comments about a child.</li>
  <li>Grooming: building trust with a minor, or with a minor's carer, for the purpose of sexual abuse or exploitation.</li>
  <li>Soliciting, offering, sharing or requesting sexual or intimate content involving anyone under 18.</li>
  <li>Sextortion, or threatening to share intimate content of a minor.</li>
  <li>Trafficking, or arranging or facilitating contact with a minor for sexual purposes, online or offline.</li>
  <li>Any other content or behaviour that sexually exploits, abuses or endangers children.</li>
</ul>

<h3>3. How we prevent and detect CSAE</h3>
<ul>
  <li>Age-gated registration (18+) with date-of-birth checks.</li>
  <li>Automatic nudity screening of uploaded photos, profile pictures, video thumbnails and frames sampled from videos, before they are published.</li>
  <li>Automatic nudity checks of the video in random video calls, which end the call and suspend the account on detection.</li>
  <li>Human moderation of reported photos, videos, live streams, calls, profiles and messages.</li>
  <li>A dedicated report reason, "Child sexual abuse / exploitation (CSAE)", on posts, profiles, sounds, live streams and users. These reports are prioritised over all others.</li>
  <li>Immediate removal of violating content, and permanent bans of the accounts and devices involved.</li>
</ul>

<h3>4. How to report</h3>
<p>Anyone can report suspected CSAE in the App: open the post, profile or chat, tap Report and choose "Child sexual abuse / exploitation (CSAE)". You can also email our Child Safety contact at help@goreto.org. If a child is in immediate danger, contact your local police first (100 in Nepal).</p>

<h3>5. Cooperation with authorities</h3>
<p>We report confirmed CSAE to the relevant authorities, including the Nepal Police Cyber Bureau, and to the National Center for Missing &amp; Exploited Children (NCMEC) where applicable. We preserve evidence and cooperate with lawful requests from law enforcement, in line with the laws of Nepal (including the National Penal Code 2074 and the Act Relating to Children 2075) and other applicable laws.</p>

<h3>6. Child Safety point of contact</h3>
<p>Goreto's designated Child Safety point of contact can be reached at help@goreto.org. Child-safety reports are handled as our highest priority, and we aim to respond within 24 hours.</p>
HTML;
}
