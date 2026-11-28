import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'lut_filters.dart';

/// Shows [child] (camera preview, video player, image) with [fx] applied.
///
/// With Impeller the real shader runs (exact LUT + skin smoothing). Where
/// shader filters aren't supported it falls back to the closest color matrix
/// (no smoothing) so the screen never breaks; uploads are baked by the server
/// from the real LUT either way.
class FxView extends StatefulWidget {
  final FxSettings fx;
  final Widget child;

  const FxView({super.key, required this.fx, required this.child});

  @override
  State<FxView> createState() => _FxViewState();
}

class _FxViewState extends State<FxView> {
  ui.FragmentShader? _shader;
  ui.Image? _lut;
  String? _lutFor;

  bool get _shaderPath => ui.ImageFilter.isShaderFilterSupported;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant FxView old) {
    super.didUpdateWidget(old);
    if (old.fx.lutId != widget.fx.lutId) _prepare();
  }

  Future<void> _prepare() async {
    if (!_shaderPath) return;
    try {
      final program = await CameraFx.program();
      final want = widget.fx.lutId;
      final img = await (want != null && CameraFx.byId(want) != null
          ? CameraFx.lut(want)
          : CameraFx.anyLut());
      if (!mounted) return;
      setState(() {
        _shader ??= program.fragmentShader();
        _lut = img;
        _lutFor = want;
      });
    } catch (_) {
      // Shader unavailable: the fallback matrix keeps working.
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fx = widget.fx;
    if (fx.isIdentity) return widget.child;

    final shader = _shader;
    final lut = _lut;
    if (_shaderPath && shader != null && lut != null && _lutFor == fx.lutId) {
      CameraFx.setUniforms(shader, fx, lut, isFilter: true);
      return ImageFiltered(
        imageFilter: ui.ImageFilter.shader(shader),
        child: widget.child,
      );
    }

    final preset = CameraFx.byId(fx.lutId);
    if (preset == null) return widget.child;
    return ColorFiltered(
      colorFilter: ColorFilter.matrix(CameraFx.fallbackMatrix(preset, fx.intensity)),
      child: widget.child,
    );
  }
}
