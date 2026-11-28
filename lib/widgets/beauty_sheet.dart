import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:love_vibe_pro/services/beauty_settings.dart';

/// Neon beauty controls for live streams: presets + four sliders.
/// With [live] true every change goes to the stream at once (you see it on
/// your own video); otherwise it is only saved (go-live screen).
class BeautySheet extends StatefulWidget {
  final bool live;
  const BeautySheet({super.key, this.live = true});

  static Future<void> show(BuildContext context, {bool live = true}) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26,
      useSafeArea: true,
      builder: (_) => BeautySheet(live: live),
    );
  }

  @override
  State<BeautySheet> createState() => _BeautySheetState();
}

class _BeautySheetState extends State<BeautySheet> {
  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);
  static const _cyan = Color(0xFF06B6D4);

  BeautyValues _v = BeautyValues.off;

  @override
  void initState() {
    super.initState();
    BeautySettings.load().then((v) {
      if (mounted) setState(() => _v = v);
    });
  }

  void _set(BeautyValues v) {
    setState(() => _v = v);
    if (widget.live) BeautySettings.applyToZego(v);
    BeautySettings.save(v);
  }

  @override
  Widget build(BuildContext context) {
    final presets = [
      ('Off', BeautyValues.off, Icons.block),
      ('Light', BeautyValues.light, Icons.wb_twilight_rounded),
      ('Medium', BeautyValues.medium, Icons.auto_awesome_rounded),
      ('Strong', BeautyValues.strong, Icons.diamond_rounded),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
      decoration: BoxDecoration(
        color: const Color(0xF2120C1C),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border.all(color: _purple.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              ShaderMask(
                shaderCallback: (b) => const LinearGradient(colors: [_pink, _purple, _cyan]).createShader(b),
                child: const Icon(Icons.face_retouching_natural, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 8),
              const Text('Beauty',
                  style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(_v.label,
                    style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w700)),
              ),
              const Spacer(),
              if (!_v.isOff)
                TextButton(
                  onPressed: () => _set(BeautyValues.off),
                  child: const Text('Reset', style: TextStyle(color: Colors.white54)),
                ),
            ],
          ),
          if (!widget.live)
            const Align(
              alignment: Alignment.centerLeft,
              child: Padding(
                padding: EdgeInsets.only(top: 2, bottom: 4),
                child: Text('Applied when you go live. Viewers see it too.',
                    style: TextStyle(color: Colors.white54, fontSize: 12)),
              ),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              for (final p in presets)
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _set(p.$2);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: _v == p.$2 ? const LinearGradient(colors: [_pink, _purple]) : null,
                        color: _v == p.$2 ? null : Colors.white.withValues(alpha: 0.06),
                        border: Border.all(
                            color: _v == p.$2 ? Colors.transparent : Colors.white.withValues(alpha: 0.12)),
                        boxShadow: _v == p.$2
                            ? [BoxShadow(color: _pink.withValues(alpha: 0.4), blurRadius: 12)]
                            : null,
                      ),
                      child: Column(children: [
                        Icon(p.$3, color: Colors.white, size: 18),
                        const SizedBox(height: 4),
                        Text(p.$1,
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: _v == p.$2 ? FontWeight.w800 : FontWeight.w500)),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _slider('Smooth skin', Icons.face_retouching_natural, _v.smooth, (x) => _set(_v.copyWith(smooth: x))),
          _slider('Brighten', Icons.light_mode_rounded, _v.whiten, (x) => _set(_v.copyWith(whiten: x))),
          _slider('Blush', Icons.favorite_rounded, _v.rosy, (x) => _set(_v.copyWith(rosy: x))),
          _slider('Sharpen', Icons.details_rounded, _v.sharpen, (x) => _set(_v.copyWith(sharpen: x))),
        ],
      ),
    );
  }

  Widget _slider(String label, IconData icon, int value, ValueChanged<int> onChanged) {
    return Row(
      children: [
        Icon(icon, color: Colors.white70, size: 18),
        const SizedBox(width: 8),
        SizedBox(
          width: 88,
          child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              activeTrackColor: _pink,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              overlayColor: _pink.withValues(alpha: 0.2),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            ),
            child: Slider(
              value: value.toDouble(),
              max: 100,
              onChanged: (d) => onChanged(d.round()),
            ),
          ),
        ),
        SizedBox(
          width: 30,
          child: Text('$value',
              textAlign: TextAlign.right, style: const TextStyle(color: Colors.white60, fontSize: 12)),
        ),
      ],
    );
  }
}
