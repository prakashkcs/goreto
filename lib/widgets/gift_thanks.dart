import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'package:love_vibe_pro/services/gift_catalog.dart';

/// Thank-you / reaction messages for a received gift, sent as plain chat
/// text so every app version can read them. This app recognises the text
/// and shows it as a gift card ([GiftChatCard]).
///
///   thanks:   "🌹 Thank you for the Rose! 💖"
///   reaction: "😍 Loved your Rose gift 🌹"
class GiftThanks {
  GiftThanks._();

  static String thanksText(String emoji, String giftName) =>
      '$emoji Thank you for the $giftName! 💖';

  static String reactionText(String reaction, String giftName, String emoji) =>
      '$reaction Loved your $giftName gift $emoji';

  static final _thanksRe = RegExp(r'^(\S+) Thank you for the (.+?)! 💖$');
  static final _reactRe = RegExp(r'^(\S+) Loved your (.+?) gift (\S+)$');

  /// Parsed gift message, or null for any other text.
  static GiftChatInfo? parse(String? text) {
    final t = (text ?? '').trim();
    if (t.isEmpty || t.length > 120 || t.contains('\n')) return null;
    final m = _thanksRe.firstMatch(t);
    if (m != null) {
      return GiftChatInfo(emoji: m.group(1)!, giftName: m.group(2)!, reaction: null);
    }
    final r = _reactRe.firstMatch(t);
    if (r != null) {
      return GiftChatInfo(emoji: r.group(3)!, giftName: r.group(2)!, reaction: r.group(1)!);
    }
    return null;
  }
}

class GiftChatInfo {
  final String emoji;
  final String giftName;

  /// Set for a reaction message; null for a thank-you.
  final String? reaction;
  const GiftChatInfo({required this.emoji, required this.giftName, this.reaction});
}

/// The gift card shown in chat for a thank-you / reaction message.
class GiftChatCard extends StatefulWidget {
  final GiftChatInfo info;
  final bool isMe;
  const GiftChatCard({super.key, required this.info, required this.isMe});

  @override
  State<GiftChatCard> createState() => _GiftChatCardState();
}

class _GiftChatCardState extends State<GiftChatCard> with SingleTickerProviderStateMixin {
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat(reverse: true);
  String _img = '';

  @override
  void initState() {
    super.initState();
    _img = GiftCatalog.imageOf(GiftCatalog.byNameSync(widget.info.giftName));
    if (_img.isEmpty) {
      GiftCatalog.load().then((_) {
        final u = GiftCatalog.imageOf(GiftCatalog.byNameSync(widget.info.giftName));
        if (mounted && u.isNotEmpty) setState(() => _img = u);
      });
    }
  }

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final isReaction = info.reaction != null;
    final title = isReaction
        ? 'Loved your ${info.giftName}'
        : 'Thank you for the ${info.giftName}!';
    final label = isReaction ? 'Gift reaction' : 'Gift thank-you';

    Widget giftArt = _img.isNotEmpty
        ? CachedNetworkImage(
            imageUrl: _img,
            width: 64,
            height: 64,
            fit: BoxFit.contain,
            errorWidget: (_, __, ___) => Text(info.emoji, style: const TextStyle(fontSize: 46)),
          )
        : Text(info.emoji, style: const TextStyle(fontSize: 46));

    return Container(
      width: 210,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFFFF007F).withValues(alpha: 0.28),
            const Color(0xFF7C3AED).withValues(alpha: 0.22),
          ],
        ),
        border: Border.all(color: const Color(0xFFFFC83D).withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.card_giftcard_rounded, color: Color(0xFFFFC83D), size: 13),
              const SizedBox(width: 5),
              Text(label.toUpperCase(),
                  style: const TextStyle(
                      color: Color(0xFFFFC83D),
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.1)),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 78,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 74,
                  height: 74,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [
                      const Color(0xFFFFC83D).withValues(alpha: 0.35),
                      Colors.transparent,
                    ]),
                  ),
                ),
                AnimatedBuilder(
                  animation: _float,
                  builder: (_, child) => Transform.translate(
                    offset: Offset(0, -4 * Curves.easeInOut.transform(_float.value)),
                    child: child,
                  ),
                  child: giftArt,
                ),
                if (isReaction)
                  Positioned(
                    right: 38,
                    bottom: 0,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: const Duration(milliseconds: 600),
                      curve: Curves.elasticOut,
                      builder: (_, v, c) => Transform.scale(scale: v, child: c),
                      child: Text(info.reaction!, style: const TextStyle(fontSize: 26)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w800,
              height: 1.25,
            ),
          ),
          if (!isReaction) ...[
            const SizedBox(height: 3),
            const Text('💖', style: TextStyle(fontSize: 14)),
          ],
        ],
      ),
    );
  }
}
