import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/camera_fx/fx_view.dart';
import 'package:love_vibe_pro/camera_fx/lut_filters.dart';
import 'package:love_vibe_pro/services/video_call/beauty_filter.dart';

/// Settings > Beauty filter: live front-camera preview, a simple Strength
/// slider, and an Advanced section for each level (smooth, brighten, rosy,
/// sharpen) plus the low-light boost.
class BeautyFilterScreen extends StatefulWidget {
  const BeautyFilterScreen({super.key});

  @override
  State<BeautyFilterScreen> createState() => _BeautyFilterScreenState();
}

class _BeautyFilterScreenState extends State<BeautyFilterScreen>
    with WidgetsBindingObserver {
  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);
  static const _bg = Color(0xFF0D0A14);

  CameraController? _ctrl;
  bool _cameraFailed = false;
  bool _comparing = false; // hold to see without the filter

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    BeautyFilter.load().then((_) {
      if (mounted) setState(() {});
    });
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final c = _ctrl;
    _ctrl = null;
    c?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      final c = _ctrl;
      _ctrl = null;
      if (mounted) setState(() {});
      c?.dispose();
    } else if (state == AppLifecycleState.resumed && _ctrl == null) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw Exception('no camera');
      final front = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cams.first,
      );
      final ctrl = CameraController(
        front,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup:
            Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
      );
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _ctrl = ctrl;
        _cameraFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _cameraFailed = true);
    }
  }

  void _set(BeautyLook l) => BeautyFilter.setLook(l);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        elevation: 0,
        foregroundColor: Colors.white,
        title: const Text('Beauty filter',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
        actions: [
          TextButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              _set(BeautyLook.defaults);
            },
            child: const Text('Reset', style: TextStyle(color: _purple)),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: BeautyFilter.changes,
        builder: (context, _) {
          final on = BeautyFilter.enabled.value;
          final l = BeautyFilter.look.value;
          return Column(
            children: [
              Expanded(flex: 5, child: _preview(on)),
              Flexible(
                flex: 6,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                  child: _controls(on, l),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ── Preview ────────────────────────────────────────────────────────────
  Widget _preview(bool on) {
    final ctrl = _ctrl;
    Widget inner;
    if (ctrl != null && ctrl.value.isInitialized) {
      final fx = (_comparing || !on) ? FxSettings.none : BeautyFilter.cameraFx;
      final size = ctrl.value.previewSize; // landscape: width > height
      final preview = FxView(fx: fx, child: CameraPreview(ctrl));
      inner = size == null
          ? preview
          : FittedBox(
              fit: BoxFit.cover,
              clipBehavior: Clip.hardEdge,
              child: SizedBox(width: size.height, height: size.width, child: preview),
            );
    } else if (_cameraFailed) {
      inner = const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Camera is not available.\nAllow camera access to see the preview.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white54, fontSize: 13)),
        ),
      );
    } else {
      inner = const Center(
          child: CircularProgressIndicator(color: _pink, strokeWidth: 2));
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.black,
            border: Border.all(color: _purple.withValues(alpha: 0.25)),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              inner,
              if (ctrl != null && on)
                Positioned(
                  right: 10,
                  bottom: 10,
                  child: GestureDetector(
                    onTapDown: (_) => setState(() => _comparing = true),
                    onTapUp: (_) => setState(() => _comparing = false),
                    onTapCancel: () => setState(() => _comparing = false),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white24),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.compare_rounded, color: Colors.white, size: 14),
                          const SizedBox(width: 4),
                          Text(_comparing ? 'Original' : 'Hold to compare',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Controls ───────────────────────────────────────────────────────────
  Widget _controls(bool on, BeautyLook l) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _card(
          child: SwitchListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 12),
            value: on,
            onChanged: (_) {
              HapticFeedback.selectionClick();
              BeautyFilter.toggle();
            },
            activeThumbColor: Colors.white,
            activeTrackColor: _purple,
            title: const Text('Beauty filter',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
            subtitle: const Text('Camera, reels, live and video calls',
                style: TextStyle(color: Colors.white54, fontSize: 12)),
          ),
        ),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 200),
          opacity: on ? 1 : 0.35,
          child: IgnorePointer(
            ignoring: !on,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 10),
                if (!l.advanced)
                  _card(
                    child: _slider(
                      icon: Icons.auto_awesome_rounded,
                      label: 'Strength',
                      value: l.strength,
                      onChanged: (v) => _set(l.copyWith(strength: v)),
                    ),
                  ),
                if (!l.advanced) const SizedBox(height: 10),
                _card(
                  child: SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                    value: l.lowLight,
                    onChanged: (v) => _set(l.copyWith(lowLight: v)),
                    activeThumbColor: Colors.white,
                    activeTrackColor: _purple,
                    secondary: const Icon(Icons.nightlight_round, color: _purple, size: 20),
                    title: const Text('Low-light boost',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Brightens dark rooms and removes grain in live and video calls',
                        style: TextStyle(color: Colors.white54, fontSize: 12)),
                  ),
                ),
                const SizedBox(height: 10),
                _card(
                  child: Theme(
                    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      key: ValueKey(l.advanced),
                      initiallyExpanded: l.advanced,
                      onExpansionChanged: (open) {
                        if (open && !l.advanced) _set(l.toAdvanced());
                      },
                      iconColor: _purple,
                      collapsedIconColor: Colors.white54,
                      leading: const Icon(Icons.tune_rounded, color: _purple, size: 20),
                      title: const Text('Advanced',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                      subtitle: Text(
                          l.advanced ? 'Each level set on its own' : 'Adjust each level',
                          style: const TextStyle(color: Colors.white54, fontSize: 12)),
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      children: [
                        _slider(
                          icon: Icons.face_retouching_natural,
                          label: 'Smooth skin',
                          value: l.smooth,
                          onChanged: (v) => _set(l.copyWith(smooth: v)),
                        ),
                        _slider(
                          icon: Icons.wb_sunny_outlined,
                          label: 'Brighten',
                          value: l.brighten,
                          onChanged: (v) => _set(l.copyWith(brighten: v)),
                        ),
                        _slider(
                          icon: Icons.favorite_border_rounded,
                          label: 'Rosy',
                          value: l.rosy,
                          onChanged: (v) => _set(l.copyWith(rosy: v)),
                        ),
                        _slider(
                          icon: Icons.details_rounded,
                          label: 'Sharpen',
                          hint: 'Live and video calls',
                          value: l.sharpen,
                          onChanged: (v) => _set(l.copyWith(sharpen: v)),
                        ),
                        if (l.advanced)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton.icon(
                              onPressed: () => _set(BeautyLook(
                                  strength: l.strength, lowLight: l.lowLight)),
                              icon: const Icon(Icons.undo_rounded, size: 16, color: Colors.white70),
                              label: const Text('Back to simple',
                                  style: TextStyle(color: Colors.white70, fontSize: 12)),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _card({required Widget child}) => Container(
        decoration: BoxDecoration(
          color: _purple.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _purple.withValues(alpha: 0.15)),
        ),
        child: child,
      );

  Widget _slider({
    required IconData icon,
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
    String? hint,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 8, 0),
      child: Row(
        children: [
          Icon(icon, color: _purple, size: 18),
          const SizedBox(width: 8),
          SizedBox(
            width: 92,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
                if (hint != null)
                  Text(hint, style: const TextStyle(color: Colors.white38, fontSize: 10)),
              ],
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: _pink,
                inactiveTrackColor: Colors.white12,
                thumbColor: Colors.white,
                overlayColor: _pink.withValues(alpha: 0.15),
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: Slider(value: value.clamp(0.0, 1.0), onChanged: onChanged),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text('${(value * 100).round()}',
                textAlign: TextAlign.right,
                style: const TextStyle(color: Colors.white70, fontSize: 12)),
          ),
        ],
      ),
    );
  }
}
