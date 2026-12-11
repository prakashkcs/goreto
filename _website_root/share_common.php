<?php
/**
 * Shared look for the public share pages (profile.php, post.php):
 * Goreto logo + "Nepali Dating App" header, neon card, and an
 * "Open in Goreto" button that lands on the exact profile/post.
 *
 * Android: an intent:// URL. Chrome opens the app at goreto://{path}, or the
 * Play Store if the app is missing. No timer that could pull the user away
 * from the app after it opened.
 * iOS: goreto://{path}; the App Store only if the page is still visible.
 */

const GORETO_PLAY_URL = 'https://play.google.com/store/apps/details?id=com.nex.ekloapp';
const GORETO_IOS_URL  = 'https://apps.apple.com/app/id6835568733';

function gs_e(?string $s): string
{
    return htmlspecialchars((string) $s, ENT_QUOTES, 'UTF-8');
}

/** $path is the part after goreto://, e.g. "profile/16" or "post/120". */
function gs_open_links(string $path): array
{
    $scheme = 'goreto://' . $path;
    $intent = 'intent://' . $path . '#Intent;scheme=goreto;package=com.nex.ekloapp;'
        . 'S.browser_fallback_url=' . rawurlencode(GORETO_PLAY_URL) . ';end';
    return [$scheme, $intent];
}

function gs_head(): void
{ ?>
<meta name="theme-color" content="#0b0714">
<link rel="icon" href="/favicon.ico?v=2">
<link rel="icon" type="image/png" sizes="32x32" href="/favicon-32x32.png?v=2">
<link rel="apple-touch-icon" href="/apple-touch-icon.png?v=2">
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    min-height: 100vh; font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
    background: #0b0714; color: #fff; display: flex; flex-direction: column; align-items: center;
    padding: 22px 16px 40px; overflow-x: hidden;
  }
  body::before, body::after {
    content: ""; position: fixed; width: 520px; height: 520px; border-radius: 50%;
    filter: blur(110px); z-index: -1; opacity: .55;
  }
  body::before { background: #f2028a; top: -260px; left: -200px; }
  body::after  { background: #6d28d9; bottom: -280px; right: -220px; }
  .brand { display: flex; align-items: center; gap: 11px; text-decoration: none; color: #fff; }
  .brand img { width: 44px; height: 44px; border-radius: 50%;
               box-shadow: 0 0 22px rgba(242,2,138,.55); }
  .brand b { display: block; font-size: 23px; font-weight: 900; letter-spacing: -.4px; line-height: 1.1; }
  .brand small { display: block; font-size: 12.5px; font-weight: 600; color: #ff4fa3; letter-spacing: .3px; }
  .card {
    width: 100%; max-width: 420px; margin-top: 22px; border-radius: 26px; overflow: hidden;
    background: linear-gradient(180deg, rgba(30,20,48,.92), rgba(17,12,28,.95));
    border: 1px solid rgba(255,79,163,.22);
    box-shadow: 0 0 0 1px rgba(255,255,255,.03), 0 24px 60px rgba(0,0,0,.55), 0 0 60px rgba(242,2,138,.12);
  }
  .cta {
    display: flex; align-items: center; justify-content: center; gap: 10px;
    width: 100%; max-width: 420px; margin-top: 20px; padding: 16px 20px; border-radius: 40px;
    color: #fff; font-weight: 800; font-size: 16.5px; text-decoration: none;
    background: linear-gradient(135deg, #ff2e93, #b04dff);
    box-shadow: 0 10px 28px rgba(242,2,138,.4);
  }
  .cta img { width: 24px; height: 24px; border-radius: 50%; background: #fff; }
  .cta:active { transform: scale(.98); }
  .stores { display: flex; gap: 10px; margin-top: 14px; width: 100%; max-width: 420px; }
  .stores a {
    flex: 1; text-align: center; padding: 11px 8px; border-radius: 14px; text-decoration: none;
    color: #fff; font-size: 13px; font-weight: 700; background: rgba(255,255,255,.06);
    border: 1px solid rgba(255,255,255,.1);
  }
  .stores a span { display: block; font-size: 10.5px; font-weight: 500; color: rgba(255,255,255,.5); }
  .pitch { margin-top: 22px; max-width: 420px; text-align: center; color: rgba(255,255,255,.55);
           font-size: 13px; line-height: 1.6; }
  .pitch b { color: #fff; }
  .empty { padding: 48px 24px; text-align: center; }
  .empty h2 { font-size: 19px; margin-bottom: 8px; }
  .empty p { color: rgba(255,255,255,.55); font-size: 14px; }
</style>
<?php }

function gs_brand(): void
{ ?>
  <a class="brand" href="/">
    <img src="/goreto-logo.png" alt="Goreto">
    <span><b>Goreto</b><small>Nepali Dating App</small></span>
  </a>
<?php }

/** Open button, store links and the closing pitch. */
function gs_footer(?string $path, string $label = 'Open in Goreto'): void
{
    if ($path !== null) {
        [$scheme, $intent] = gs_open_links($path); ?>
  <a class="cta" id="openApp" href="<?= gs_e($scheme) ?>"
     data-scheme="<?= gs_e($scheme) ?>" data-intent="<?= gs_e($intent) ?>">
    <img src="/goreto-logo.png" alt=""><?= gs_e($label) ?>
  </a>
<?php } ?>
  <div class="stores">
    <a href="<?= GORETO_PLAY_URL ?>" target="_blank" rel="noopener">Google Play<span>Android</span></a>
    <a href="<?= GORETO_IOS_URL ?>" target="_blank" rel="noopener">App Store<span>iPhone</span></a>
  </div>
  <p class="pitch"><b>Goreto</b> is the Nepali dating app: meet new people nearby,
    chat, video call and go live.</p>
<script>
(function () {
  var btn = document.getElementById('openApp');
  if (!btn) return;
  var ua = navigator.userAgent || '';
  var android = /Android/i.test(ua);
  var ios = /iPhone|iPad|iPod/i.test(ua);
  if (android) btn.href = btn.dataset.intent;
  btn.addEventListener('click', function (e) {
    if (!ios) return; // Android: the intent URL handles the fallback itself
    e.preventDefault();
    var left = false;
    var mark = function () { left = true; };
    document.addEventListener('visibilitychange', function () { if (document.hidden) mark(); });
    window.addEventListener('pagehide', mark);
    window.location.href = btn.dataset.scheme;
    setTimeout(function () {
      if (!left && !document.hidden) window.location.href = <?= json_encode(GORETO_IOS_URL) ?>;
    }, 1800);
  });
})();
</script>
<?php }
