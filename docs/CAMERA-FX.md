# Camera FX: color looks, smoothing, face stickers, live/call beauty

This doc is for whoever maintains Goreto's camera features. It covers where each effect lives and how a look stays the same from the camera preview to the posted video.

## Color looks (reels camera)

All of these files come from **one function per look** in `tools/luts/make_luts.py`, so the app preview and the server output match:

- `assets/luts/<id>.png` is a 512×512 tiled LUT (8×8 tiles of 64×64: the tile is blue, x is red, y is green). It is sampled by `shaders/camera_fx.frag`.
- `backend/assets/luts/<id>.cube` (33³) is used by ffmpeg `lut3d` on the server. Production copies live in `/var/www/html/ekloadmin/assets/luts/`.
- `assets/luts/thumbs/<id>.jpg` holds the filter-strip thumbnails, rendered from a synthetic scene.
- `lib/camera_fx/lut_presets.g.dart` holds the ids, the names and an approximate 4×5 matrix.

After editing a look, run `python tools/luts/make_luts.py` and redeploy the `.cube` files.

**Matching check:** on 2026-11-28, ffmpeg's output for Film differed from the Python reference by 0.8 levels on average and 3.4 at the 99th percentile (0–255 scale), which is invisible.

## From preview to posted video

1. **Preview.** `FxView` (`lib/camera_fx/fx_view.dart`) runs the shader through `ImageFilter.shader` (Impeller). Where Impeller isn't available, it falls back to the approximate color matrix, without smoothing.
2. **Upload.** `PublishPostScreen` previews the same look and sends `filter_id`, `filter_strength` and `smooth` with the reel.
3. **Server bake.** `backend/api/v1/api_posts.php` bakes the look in with one synchronous ffmpeg pass:
   - `scale ≤720 → bilateral (smooth) → lut3d → yuv420p`
   - The strength is baked into a cached blended cube in `/tmp/goreto_luts/` by `goreto_fx_cube()`, so no blend step is needed.
   - **Speed:** about 1–2× real time on the VPS.
   - **On failure:** the original video is posted unfiltered.

## Photo mode and face stickers

- `FaceTracker` runs ML Kit face detection (landmarks) on the camera stream at about 15 fps, with smoothing.
- Stickers are drawn in code (`lib/camera_fx/stickers.dart`) in face units, where 1 unit = the distance between the eyes. The live overlay and the saved photo therefore use the same drawing.
- `PhotoComposer` takes the photo, runs face detection again on the still, mirrors it for the front camera, applies the shader on a Canvas (works on Skia and Impeller), draws the sticker and encodes a JPEG.
- Stickers are not baked into videos yet.

## Beauty in live and calls (Zego, free)

- **How the engine starts:** `beautyEffectButton` in the call buttons, and in the live `hostButtons`/`coHostButtons`, makes UIKit start Zego's basic beauty engine before the preview. The live bar is hidden; the button entry is only there to start the engine.
- **Defaults:** UIKit starts beauty at 50 for every setting. On room login, `BeautySettings.applySaved()` (`lib/services/beauty_settings.dart`) replaces that with the user's choice, which is **Off by default**.
- **Live:** the neon `BeautySheet` (`lib/widgets/beauty_sheet.dart`) is opened from the host controls, the guest chip and the go-live screen.
- **Calls:** calls use Zego's own sheet. The values are saved when the call ends.

## Android renderer

`AndroidManifest.xml` sets `EnableImpeller=true`, because the live look preview needs it. If a screen breaks on some phone, set it back to `false`: previews fall back to the color matrix, and posts are still baked exactly by the server.
