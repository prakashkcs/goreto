import 'dart:async';
import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:love_vibe_pro/camera_fx/lut_filters.dart';
// zego_uikit, re-exported by the live-streaming package (a direct dependency).
import 'package:zego_uikit_prebuilt_live_streaming/zego_uikit_prebuilt_live_streaming.dart';
import 'package:zego_express_engine/zego_express_engine.dart';

/// How the beauty filter looks. All levels are 0..1.
///
/// Simple mode: one [strength] slider scales the natural preset
/// (0.5 = the original look). Advanced mode: each level is set on its own.
@immutable
class BeautyLook {
  final double strength;
  final bool advanced;
  final double smooth;
  final double brighten;
  final double rosy;
  final double sharpen;

  /// Brightens the picture and removes grain when the room is dark
  /// (live streams and video calls).
  final bool lowLight;

  const BeautyLook({
    this.strength = 0.5,
    this.advanced = false,
    this.smooth = presetSmooth,
    this.brighten = presetBrighten,
    this.rosy = presetRosy,
    this.sharpen = presetSharpen,
    this.lowLight = true,
  });

  // The natural preset (= strength 0.5).
  static const double presetSmooth = 0.55;
  static const double presetBrighten = 0.45;
  static const double presetRosy = 0.15;
  static const double presetSharpen = 0.35;

  static const BeautyLook defaults = BeautyLook();

  double _scaled(double preset) => (preset * strength * 2).clamp(0.0, 1.0);

  double get effSmooth => advanced ? smooth : _scaled(presetSmooth);
  double get effBrighten => advanced ? brighten : _scaled(presetBrighten);
  double get effRosy => advanced ? rosy : _scaled(presetRosy);
  double get effSharpen => advanced ? sharpen : _scaled(presetSharpen);

  BeautyLook copyWith({
    double? strength,
    bool? advanced,
    double? smooth,
    double? brighten,
    double? rosy,
    double? sharpen,
    bool? lowLight,
  }) =>
      BeautyLook(
        strength: strength ?? this.strength,
        advanced: advanced ?? this.advanced,
        smooth: smooth ?? this.smooth,
        brighten: brighten ?? this.brighten,
        rosy: rosy ?? this.rosy,
        sharpen: sharpen ?? this.sharpen,
        lowLight: lowLight ?? this.lowLight,
      );

  /// Switching to Advanced starts from what Simple was showing.
  BeautyLook toAdvanced() => BeautyLook(
        strength: strength,
        advanced: true,
        smooth: effSmooth,
        brighten: effBrighten,
        rosy: effRosy,
        sharpen: effSharpen,
        lowLight: lowLight,
      );

  Map<String, dynamic> toJson() => {
        'strength': strength,
        'advanced': advanced,
        'smooth': smooth,
        'brighten': brighten,
        'rosy': rosy,
        'sharpen': sharpen,
        'low_light': lowLight,
      };

  static double _d(dynamic v, double def) =>
      v is num ? v.toDouble().clamp(0.0, 1.0) : def;

  factory BeautyLook.fromJson(Map<String, dynamic> j) => BeautyLook(
        strength: _d(j['strength'], 0.5),
        advanced: j['advanced'] == true,
        smooth: _d(j['smooth'], presetSmooth),
        brighten: _d(j['brighten'], presetBrighten),
        rosy: _d(j['rosy'], presetRosy),
        sharpen: _d(j['sharpen'], presetSharpen),
        lowLight: j['low_light'] != false,
      );
}

/// The beauty filter for the camera (reels, photos), live streams and video
/// calls: an ON/OFF switch plus adjustable levels (Settings > Beauty filter,
/// with a live camera preview). On by default; remembered on this phone.
///
/// Applied by whichever video provider is active:
///  * Agora: [applyAgora] (setBeautyEffectOptions + low-light + denoise).
///  * Zego:  its built-in basic beauty on Zego's 0-100 scale ([applyZego]),
///           plus Zego's low-light enhancement.
///  * Camera: [cameraFx] (LUT look + skin smoothing, baked into posts).
class BeautyFilter {
  BeautyFilter._();

  static const _prefKey = 'beauty_filter_enabled';
  static const _lookKey = 'beauty_filter_look';

  /// ON/OFF. Listen to rebuild toggle buttons.
  static final ValueNotifier<bool> enabled = ValueNotifier<bool>(true)
    ..addListener(_onChanged);

  /// The levels. Listen to follow slider changes.
  static final ValueNotifier<BeautyLook> look =
      ValueNotifier<BeautyLook>(BeautyLook.defaults)..addListener(_onChanged);

  /// Fires on any change (switch or levels).
  static final Listenable changes = Listenable.merge([enabled, look]);

  static bool _loaded = false;

  /// Reads the saved choice (once). Safe to call repeatedly.
  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_lookKey);
      if (raw != null && raw.isNotEmpty) {
        final j = jsonDecode(raw);
        if (j is Map<String, dynamic>) look.value = BeautyLook.fromJson(j);
      }
      enabled.value = p.getBool(_prefKey) ?? true;
    } catch (_) {}
  }

  static void toggle() => enabled.value = !enabled.value;

  static void setLook(BeautyLook l) => look.value = l;

  /// The same look for the reels camera: the 'beauty' LUT (lightening and
  /// redness at the preset levels, assets/luts/beauty.png made by
  /// tools/luts/make_luts.py) mixed by strength, plus skin smoothing.
  /// Previewed by the shader and baked into posts by the server.
  static FxSettings get cameraFx {
    if (!enabled.value) return FxSettings.none;
    final l = look.value;
    final tone = ((l.effBrighten + l.effRosy) /
            (BeautyLook.presetBrighten + BeautyLook.presetRosy))
        .clamp(0.0, 1.0);
    final smooth = l.effSmooth;
    if (tone <= 0.001 && smooth <= 0.001) return FxSettings.none;
    return FxSettings(
      lutId: tone > 0.001 ? 'beauty' : null,
      intensity: tone,
      smooth: smooth,
    );
  }

  static Timer? _saveTimer;

  static void _onChanged() {
    // Sliders fire often: save once they settle.
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      SharedPreferences.getInstance().then((p) async {
        await p.setBool(_prefKey, enabled.value);
        await p.setString(_lookKey, jsonEncode(look.value.toJson()));
      }).catchError((_) {});
    });
    // Agora views listen themselves (they own their engine); Zego is global.
    applyZego();
  }

  /// Agora: call after engine.enableVideo() and on every change, only while
  /// the engine is alive (the view detaches its listener before release()).
  static Future<void> applyAgora(RtcEngine engine) async {
    final on = enabled.value;
    final l = look.value;
    try {
      await engine.setBeautyEffectOptions(
        enabled: on,
        options: BeautyOptions(
          // High contrast keeps the face from looking flat when it is lifted.
          lighteningContrastLevel: l.lowLight
              ? LighteningContrastLevel.lighteningContrastHigh
              : LighteningContrastLevel.lighteningContrastNormal,
          lighteningLevel: l.effBrighten,
          smoothnessLevel: l.effSmooth,
          rednessLevel: l.effRosy,
          sharpnessLevel: l.effSharpen,
        ),
      );
    } catch (_) {}
    // Low light: brighten dark rooms automatically and remove the grain that
    // dark rooms add (the grain is why smoothing looked weak in the dark).
    final dark = on && l.lowLight;
    try {
      await engine.setLowlightEnhanceOptions(
        enabled: dark,
        options: const LowlightEnhanceOptions(
          mode: LowLightEnhanceMode.lowLightEnhanceAuto,
          level: LowLightEnhanceLevel.lowLightEnhanceLevelHighQuality,
        ),
      );
    } catch (_) {}
    try {
      await engine.setVideoDenoiserOptions(
        enabled: dark,
        options: const VideoDenoiserOptions(
          mode: VideoDenoiserMode.videoDenoiserAuto,
          level: VideoDenoiserLevel.videoDenoiserLevelHighQuality,
        ),
      );
    } catch (_) {}
  }

  /// Zego: needs the effects environment started before the camera
  /// ([startZegoEnv]); harmless when no Zego session is running.
  static void applyZego() {
    final on = enabled.value;
    final l = look.value;
    try {
      final kit = ZegoUIKit();
      if (!on) {
        kit.enableBeauty(false);
      } else {
        int z(double v) => (v * 100).round().clamp(0, 100);
        kit.enableBeauty(true);
        kit.setBeautifyValue(z(l.effSmooth), BeautyEffectType.smooth);
        kit.setBeautifyValue(z(l.effBrighten), BeautyEffectType.whiten);
        kit.setBeautifyValue(z(l.effRosy), BeautyEffectType.rosy);
        kit.setBeautifyValue(z(l.effSharpen), BeautyEffectType.sharpen);
      }
    } catch (_) {}
    try {
      ZegoExpressEngine.instance
          .setLowlightEnhancement(on && l.lowLight
              ? ZegoLowlightEnhancementMode.Auto
              : ZegoLowlightEnhancementMode.Off)
          .catchError((_) {});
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
