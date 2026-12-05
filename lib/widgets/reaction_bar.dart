import 'package:flutter/material.dart';

import 'package:love_vibe_pro/services/feedback_fx.dart';

const kReactionEmojis = ['❤️', '😍', '😂', '🔥', '👏', '🙏'];

/// A row of reaction emojis that pop in one after another. Tapping one
/// bounces it, plays a soft sound and calls [onPick]. [selected] is shown
/// raised on a glowing disc.
class AnimatedReactionBar extends StatefulWidget {
  final List<String> emojis;
  final String? selected;
  final ValueChanged<String> onPick;
  final double size;

  const AnimatedReactionBar({
    super.key,
    this.emojis = kReactionEmojis,
    this.selected,
    required this.onPick,
    this.size = 28,
  });

  @override
  State<AnimatedReactionBar> createState() => _AnimatedReactionBarState();
}

class _AnimatedReactionBarState extends State<AnimatedReactionBar>
    with TickerProviderStateMixin {
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 260 + 70 * widget.emojis.length),
  )..forward();
  String? _bouncing;
  late final AnimationController _bounce = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void dispose() {
    _intro.dispose();
    _bounce.dispose();
    super.dispose();
  }

  void _tap(String e) {
    FeedbackFx.play(Fx.like);
    setState(() => _bouncing = e);
    _bounce.forward(from: 0).whenComplete(() {
      if (mounted) widget.onPick(e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.emojis.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF1C1726),
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFD946EF).withValues(alpha: 0.18),
            blurRadius: 18,
            spreadRadius: -4,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < n; i++)
            AnimatedBuilder(
              animation: Listenable.merge([_intro, _bounce]),
              builder: (context, _) {
                final e = widget.emojis[i];
                // Staggered pop-in.
                final start = i / (n + 2);
                final t = ((_intro.value - start) / (1 - start)).clamp(0.0, 1.0);
                final intro = Curves.elasticOut.transform(t);
                // Tap bounce.
                double bounce = 1;
                double lift = 0;
                if (_bouncing == e) {
                  final b = _bounce.value;
                  bounce = 1 + 0.45 * (b < 0.4 ? b / 0.4 : (1 - b) / 0.6);
                  lift = -10 * (b < 0.4 ? b / 0.4 : (1 - b) / 0.6);
                }
                final isSel = widget.selected == e;
                return GestureDetector(
                  onTap: () => _tap(e),
                  child: Transform.translate(
                    offset: Offset(0, lift + (isSel ? -3 : 0)),
                    child: Transform.scale(
                      scale: intro * bounce,
                      child: Container(
                        width: widget.size + 16,
                        height: widget.size + 16,
                        alignment: Alignment.center,
                        decoration: isSel
                            ? BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: RadialGradient(colors: [
                                  const Color(0xFFFF007F).withValues(alpha: 0.35),
                                  Colors.transparent,
                                ]),
                              )
                            : null,
                        child: Text(e, style: TextStyle(fontSize: widget.size)),
                      ),
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// A small reaction bubble that pops in when it appears or changes.
class PopReactionBadge extends StatelessWidget {
  final String emoji;
  const PopReactionBadge({super.key, required this.emoji});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      key: ValueKey(emoji),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 450),
      curve: Curves.elasticOut,
      builder: (context, v, child) => Transform.scale(scale: v, child: child),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: const Color(0xFF221B30),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFFD946EF).withValues(alpha: 0.35)),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFFF007F).withValues(alpha: 0.25),
              blurRadius: 8,
            ),
          ],
        ),
        child: Text(emoji, style: const TextStyle(fontSize: 14)),
      ),
    );
  }
}
