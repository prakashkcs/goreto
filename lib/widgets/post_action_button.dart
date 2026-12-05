import 'package:flutter/material.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';

import 'package:love_vibe_pro/widgets/feed_caption_views.dart' show formatFeedCount;

/// One look for the like / comment / share / gift buttons on photo posts,
/// video posts and reels: a small dark glass circle with the icon, the count
/// under it. Liked = pink→purple neon fill. Every tap gives a short pop.
class PostActionButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Icon colour while not active.
  final Color iconColor;

  /// Filled with [activeGradient] (liked).
  final bool active;
  final List<Color> activeGradient;

  /// Thin coloured ring instead of the white one (gift).
  final Color? ringColor;

  /// Sound + vibration on tap.
  final Fx tapFx;

  const PostActionButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.onLongPress,
    this.iconColor = Colors.white,
    this.active = false,
    this.activeGradient = kPostActionNeon,
    this.ringColor,
    this.tapFx = Fx.tap,
  });

  static const kPostActionNeon = [Color(0xFFFF007F), Color(0xFFD946EF)];
  static const kGiftGold = Color(0xFFFFC83D);

  factory PostActionButton.like({
    Key? key,
    required bool liked,
    required int count,
    VoidCallback? onTap,
  }) =>
      PostActionButton(
        key: key,
        icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        label: formatFeedCount(count),
        active: liked,
        // Liking gets the soft "pluck"; un-liking just a tap.
        tapFx: liked ? Fx.tap : Fx.like,
        onTap: onTap,
      );

  factory PostActionButton.comment({Key? key, required int count, VoidCallback? onTap}) =>
      PostActionButton(
        key: key,
        icon: Icons.chat_bubble_outline_rounded,
        label: formatFeedCount(count),
        onTap: onTap,
      );

  factory PostActionButton.share({Key? key, VoidCallback? onTap}) => PostActionButton(
        key: key,
        icon: Icons.send_rounded,
        label: 'Share',
        onTap: onTap,
      );

  factory PostActionButton.gift({Key? key, VoidCallback? onTap, VoidCallback? onLongPress}) =>
      PostActionButton(
        key: key,
        icon: Icons.card_giftcard_rounded,
        label: 'Gift',
        iconColor: kGiftGold,
        ringColor: kGiftGold,
        tapFx: Fx.pop,
        onTap: onTap,
        onLongPress: onLongPress,
      );

  /// Reads an int count from whatever the API sent.
  static int count(dynamic v) => v is int ? v : int.tryParse('${v ?? 0}') ?? 0;

  @override
  State<PostActionButton> createState() => _PostActionButtonState();
}

class _PostActionButtonState extends State<PostActionButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  late final Animation<double> _scale = TweenSequence<double>([
    TweenSequenceItem(tween: Tween(begin: 1.0, end: 0.82), weight: 30),
    TweenSequenceItem(
        tween: Tween(begin: 0.82, end: 1.0).chain(CurveTween(curve: Curves.elasticOut)),
        weight: 70),
  ]).animate(_pop);

  @override
  void didUpdateWidget(covariant PostActionButton old) {
    super.didUpdateWidget(old);
    if (!old.active && widget.active) _pop.forward(from: 0);
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  void _tap() {
    FeedbackFx.play(widget.tapFx);
    _pop.forward(from: 0);
    widget.onTap?.call();
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.active;
    final ring = widget.ringColor;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap == null ? null : _tap,
      onLongPress: widget.onLongPress,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ScaleTransition(
            scale: _scale,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: active
                    ? LinearGradient(
                        colors: widget.activeGradient,
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      )
                    : null,
                color: active ? null : Colors.black.withValues(alpha: 0.32),
                border: Border.all(
                  color: active
                      ? Colors.white.withValues(alpha: 0.35)
                      : (ring ?? Colors.white).withValues(alpha: ring != null ? 0.45 : 0.16),
                  width: 1,
                ),
                boxShadow: [
                  if (active)
                    BoxShadow(
                      color: widget.activeGradient.first.withValues(alpha: 0.55),
                      blurRadius: 14,
                      spreadRadius: -1,
                    )
                  else if (ring != null)
                    BoxShadow(
                      color: ring.withValues(alpha: 0.25),
                      blurRadius: 10,
                      spreadRadius: -2,
                    ),
                ],
              ),
              child: Icon(
                widget.icon,
                size: 22,
                color: active ? Colors.white : widget.iconColor,
              ),
            ),
          ),
          const SizedBox(height: 3),
          Text(
            widget.label,
            maxLines: 1,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Colors.black, blurRadius: 6)],
            ),
          ),
        ],
      ),
    );
  }
}

/// The right-side column of [PostActionButton]s with even spacing.
class PostActionRail extends StatelessWidget {
  final List<Widget> children;
  final double gap;
  const PostActionRail({super.key, required this.children, this.gap = 12});

  @override
  Widget build(BuildContext context) {
    final out = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) out.add(SizedBox(height: gap));
      out.add(children[i]);
    }
    return Column(mainAxisSize: MainAxisSize.min, children: out);
  }
}
