import 'dart:ui' as ui;

import 'package:flutter/services.dart';

part 'lut_presets.g.dart';

/// One color look. The LUT image, the server .cube and [matrix] all come from
/// the same function in tools/luts/make_luts.py.
class LutPreset {
  final String id;
  final String name;

  /// 4x5 color matrix closest to the look. Only used to preview where shader
  /// filters can't run (Skia renderer); the saved result always uses the LUT.
  final List<double> matrix;

  const LutPreset(this.id, this.name, this.matrix);

  String get asset => 'assets/luts/$id.png';
  String get thumb => 'assets/luts/thumbs/$id.jpg';
}

/// What the user picked in the camera: a look (null = Original), how strong
/// it is, and how much skin smoothing.
class FxSettings {
  final String? lutId;
  final double intensity; // 0..1
  final double smooth; // 0..1

  const FxSettings({this.lutId, this.intensity = 0.8, this.smooth = 0});

  static const none = FxSettings();

  bool get hasLut => lutId != null && CameraFx.byId(lutId) != null;
  bool get isIdentity => !hasLut && smooth <= 0.001;

  FxSettings copyWith({String? lutId, bool clearLut = false, double? intensity, double? smooth}) =>
      FxSettings(
        lutId: clearLut ? null : (lutId ?? this.lutId),
        intensity: intensity ?? this.intensity,
        smooth: smooth ?? this.smooth,
      );

  /// Fields sent with an upload; the server bakes the same look in.
  Map<String, String> toUploadFields() => {
        if (hasLut) 'filter_id': lutId!,
        if (hasLut) 'filter_strength': intensity.toStringAsFixed(2),
        if (smooth > 0.001) 'smooth': smooth.toStringAsFixed(2),
      };
}

/// Loads the shader program and LUT images once and keeps them.
class CameraFx {
  CameraFx._();

  static ui.FragmentProgram? _program;
  static Future<ui.FragmentProgram>? _programLoading;
  static final Map<String, ui.Image> _luts = {};
  static final Map<String, Future<ui.Image>> _loading = {};

  static List<LutPreset> get presets => kLutPresets;

  static LutPreset? byId(String? id) {
    if (id == null) return null;
    for (final p in kLutPresets) {
      if (p.id == id) return p;
    }
    return null;
  }

  static ui.FragmentProgram? get programIfLoaded => _program;
  static ui.Image? lutIfLoaded(String id) => _luts[id];

  static Future<ui.FragmentProgram> program() {
    if (_program != null) return Future.value(_program);
    return _programLoading ??= ui.FragmentProgram.fromAsset('shaders/camera_fx.frag')
        .then((p) => _program = p);
  }

  static Future<ui.Image> lut(String id) {
    final cached = _luts[id];
    if (cached != null) return Future.value(cached);
    return _loading[id] ??= () async {
      final data = await rootBundle.load('assets/luts/$id.png');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      _luts[id] = frame.image;
      return frame.image;
    }();
  }

  /// Any LUT (the shader needs a bound image even when no look is applied).
  static Future<ui.Image> anyLut() => lut(kLutPresets.first.id);

  /// Preview fallback matrix, blended with identity by [intensity].
  static List<double> fallbackMatrix(LutPreset p, double intensity) {
    const id = <double>[1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 1, 0];
    return List<double>.generate(20, (i) => id[i] + (p.matrix[i] - id[i]) * intensity);
  }

  /// Fills the shader's uniforms (except size + input when used as a filter).
  static void setUniforms(ui.FragmentShader s, FxSettings fx, ui.Image lutImage,
      {required bool isFilter, ui.Size? size}) {
    if (size != null) {
      s.setFloat(0, size.width);
      s.setFloat(1, size.height);
    }
    s.setFloat(2, fx.intensity.clamp(0.0, 1.0));
    s.setFloat(3, fx.smooth.clamp(0.0, 1.0));
    s.setFloat(4, fx.hasLut ? 1 : 0);
    s.setFloat(5, isFilter ? 1 : 0);
    s.setImageSampler(1, lutImage, filterQuality: ui.FilterQuality.low); // bilinear
  }
}
