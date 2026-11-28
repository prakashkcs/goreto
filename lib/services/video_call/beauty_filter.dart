import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:love_vibe_pro/camera_fx/lut_filters.dart';
// zego_uikit, re-exported by the live-streaming package (a direct dependency).
import 'package:zego_uikit_prebuilt_live_streaming/zego_uikit_prebuilt_live_streaming.dart';

/// One fixed, natural beauty look for the camera (reels, photos), live
/// streams and video calls, with a single ON/OFF switch in Settings (no
/// sliders, no presets). On by default; the choice is remembered on this
/// phone.
///
/// Applied by whichever video provider is active:
///  * Agora: [applyAgora] with [agoraOptions] (setBeautyEffectOptions).
///  * Zego:  its built-in basic beauty with the same look on Zego's 0-100
///           scale ([applyZego]).
class BeautyFilter {
  BeautyFilter._();

  /// The single preset (Agora).
  static const BeautyOptions agoraOptions = BeautyOptions(
    lighteningContrastLevel: LighteningContrastLevel.lighteningContrastNormal,
    lighteningLevel: 0.45,
    smoothnessLevel: 0.55,
    rednessLevel: 0.15,
    sharpnessLevel: 0.35,
  );

  // The same look for Zego (0-100).
  static const int _zegoSmooth = 55;
  static const int _zegoWhiten = 45;
  static const int _zegoRosy = 15;
  static const int _zegoSharpen = 35;

  static const _prefKey = 'beauty_filter_enabled';

  /// `_isFilterEnabled`: true by default. Listen to rebuild toggle buttons.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true)
    ..addListener(_onChanged);

  static bool _loaded = false;

  /// Reads the saved choice (once). Safe to call repeatedly.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      enabled.value = p.getBool(_prefKey) ?? true;
    } catch (_) {}
  }

  static void toggle() => enabled.value = !enabled.value;

  /// The same look for the reels camera: a LUT for lightening/redness
  /// (assets/luts/beauty.png, made by tools/luts/make_luts.py) plus skin
  /// smoothing, previewed by the shader and baked into posts.
  static FxSettings get cameraFx => enabled.value
      ? const FxSettings(lutId: 'beauty', intensity: 1.0, smooth: 0.55)
      : FxSettings.none;

  static void _onChanged() {
    SharedPreferences.getInstance()
        .then((p) => p.setBool(_prefKey, enabled.value))
        .catchError((_) => false);
    // Agora views listen themselves (they own their engine); Zego is global.
    applyZego();
  }

  /// Agora: call after engine.enableVideo() and on every toggle, only while
  /// the engine is alive (the view detaches its listener before release()).
  static Future<void> applyAgora(RtcEngine engine) async {
    try {
      await engine.setBeautyEffectOptions(enabled: enabled.value, options: agoraOptions);
    } catch (_) {}
  }

  /// Zego: needs the effects environment started before the camera
  /// ([startZegoEnv]); harmless when no Zego session is running.
  static void applyZego() {
    try {
      final kit = ZegoUIKit();
      if (!enabled.value) {
        kit.enableBeauty(false);
        return;
      }
      kit.enableBeauty(true);
      kit.setBeautifyValue(_zegoSmooth, BeautyEffectType.smooth);
      kit.setBeautifyValue(_zegoWhiten, BeautyEffectType.whiten);
      kit.setBeautifyValue(_zegoRosy, BeautyEffectType.rosy);
      kit.setBeautifyValue(_zegoSharpen, BeautyEffectType.sharpen);
    } catch (_) {}
  }

  /// Zego only accepts its effects environment before the camera starts:
  /// create the engine if needed and start it (then [applyZego] once the
  /// room is joined).
  static Future<void> startZegoEnv({required int appID, required String appSign}) async {
    if (appID == 0 || appSign.isEmpty) return;
    try {
      await load();
      await ZegoUIKit().init(appID: appID, appSign: appSign);
      await ZegoUIKit().startEffectsEnv();
    } catch (_) {}
  }
}
