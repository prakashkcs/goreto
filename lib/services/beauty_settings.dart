import 'package:shared_preferences/shared_preferences.dart';
// zego_uikit, re-exported by the live-streaming package (a direct dependency).
import 'package:zego_uikit_prebuilt_live_streaming/zego_uikit_prebuilt_live_streaming.dart';

/// Face beauty for live streams and video calls, using Zego's free built-in
/// beauty (applied to the stream, so viewers / the other caller see it).
/// Off by default; the last choice is remembered on this phone.
class BeautyValues {
  final int smooth, whiten, rosy, sharpen; // 0..100 each

  const BeautyValues(this.smooth, this.whiten, this.rosy, this.sharpen);

  static const off = BeautyValues(0, 0, 0, 0);
  static const light = BeautyValues(35, 20, 10, 10);
  static const medium = BeautyValues(55, 35, 20, 20);
  static const strong = BeautyValues(80, 50, 30, 25);

  bool get isOff => smooth == 0 && whiten == 0 && rosy == 0 && sharpen == 0;

  BeautyValues copyWith({int? smooth, int? whiten, int? rosy, int? sharpen}) => BeautyValues(
        smooth ?? this.smooth,
        whiten ?? this.whiten,
        rosy ?? this.rosy,
        sharpen ?? this.sharpen,
      );

  /// Preset name when the values match one, else 'Custom'.
  String get label {
    if (isOff) return 'Off';
    if (this == light) return 'Light';
    if (this == medium) return 'Medium';
    if (this == strong) return 'Strong';
    return 'Custom';
  }

  @override
  bool operator ==(Object other) =>
      other is BeautyValues && other.smooth == smooth && other.whiten == whiten && other.rosy == rosy && other.sharpen == sharpen;

  @override
  int get hashCode => Object.hash(smooth, whiten, rosy, sharpen);
}

class BeautySettings {
  BeautySettings._();

  static const _key = 'beauty_values_v1';
  static BeautyValues? _cache;

  static Future<BeautyValues> load() async {
    if (_cache != null) return _cache!;
    try {
      final p = await SharedPreferences.getInstance();
      final v = p.getStringList(_key);
      if (v != null && v.length == 4) {
        final n = v.map((e) => (int.tryParse(e) ?? 0).clamp(0, 100)).toList();
        return _cache = BeautyValues(n[0], n[1], n[2], n[3]);
      }
    } catch (_) {}
    return _cache = BeautyValues.off;
  }

  static Future<void> save(BeautyValues v) async {
    _cache = v;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_key, ['${v.smooth}', '${v.whiten}', '${v.rosy}', '${v.sharpen}']);
    } catch (_) {}
  }

  /// Sends [v] to the running Zego engine (the effects env must already be
  /// started, which UIKit does when beautyEffectButton is configured).
  static void applyToZego(BeautyValues v) {
    try {
      final kit = ZegoUIKit();
      if (v.isOff) {
        kit.enableBeauty(false);
        return;
      }
      kit.enableBeauty(true);
      kit.setBeautifyValue(v.smooth, BeautyEffectType.smooth);
      kit.setBeautifyValue(v.whiten, BeautyEffectType.whiten);
      kit.setBeautifyValue(v.rosy, BeautyEffectType.rosy);
      kit.setBeautifyValue(v.sharpen, BeautyEffectType.sharpen);
    } catch (_) {}
  }

  /// Apply the saved choice. UIKit switches beauty on at Zego's default (50)
  /// when it starts the effects env, so this runs right after room login.
  static Future<void> applySaved() async => applyToZego(await load());

  /// After a call: keep whatever the user set in Zego's own beauty sheet.
  static Future<void> saveFromZego() async {
    try {
      final p = ZegoUIKit().getBeautyValue();
      await save(BeautyValues(p.smoothIntensity, p.whitenIntensity, p.rosyIntensity, p.sharpenIntensity));
    } catch (_) {}
  }
}
