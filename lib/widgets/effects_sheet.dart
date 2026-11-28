import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:love_vibe_pro/camera_fx/live_fx.dart';
import 'package:love_vibe_pro/camera_fx/stickers.dart';

/// Face effects for live streams and video calls (drawn into the outgoing
/// video, so everyone watching sees them).
class EffectsSheet extends StatefulWidget {
  const EffectsSheet({super.key});

  static Future<void> show(BuildContext context) {
    if (!LiveFx.supported) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Face effects in live and calls are coming to iPhone soon.')),
      );
      return Future.value();
    }
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black26,
      useSafeArea: true,
      builder: (_) => const EffectsSheet(),
    );
  }

  @override
  State<EffectsSheet> createState() => _EffectsSheetState();
}

class _EffectsSheetState extends State<EffectsSheet> {
  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);
  static const _cyan = Color(0xFF06B6D4);

  String? _selected = LiveFx.current;
  bool _busy = false;

  Future<void> _pick(String? id) async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() {
      _selected = id;
      _busy = true;
    });
    await LiveFx.setSticker(id);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final items = <FaceSticker?>[null, ...kFaceStickers];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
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
          Row(children: [
            ShaderMask(
              shaderCallback: (b) => const LinearGradient(colors: [_pink, _purple, _cyan]).createShader(b),
              child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 22),
            ),
            const SizedBox(width: 8),
            const Text('Effects', style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w900)),
            const Spacer(),
            if (_busy)
              const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: _pink)),
          ]),
          const Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(top: 2, bottom: 10),
              child: Text('Everyone watching sees the effect on your face.',
                  style: TextStyle(color: Colors.white54, fontSize: 12)),
            ),
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.42),
            child: GridView.builder(
              shrinkWrap: true,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 5,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 0.78,
              ),
              itemCount: items.length,
              itemBuilder: (_, i) {
                final st = items[i];
                final on = _selected == st?.id;
                return GestureDetector(
                  onTap: () => _pick(st?.id),
                  child: Column(children: [
                    AspectRatio(
                      aspectRatio: 1,
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: on ? _cyan : Colors.white24, width: on ? 2 : 1),
                          boxShadow: on ? [BoxShadow(color: _cyan.withValues(alpha: 0.5), blurRadius: 12)] : null,
                        ),
                        child: st == null
                            ? const Icon(Icons.block, color: Colors.white54)
                            : ClipRRect(
                                borderRadius: BorderRadius.circular(15),
                                child: CustomPaint(painter: StickerChipPainter(st.id)),
                              ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(st?.name ?? 'None',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: on ? Colors.white : Colors.white70,
                            fontSize: 11,
                            fontWeight: on ? FontWeight.w800 : FontWeight.w500)),
                  ]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
