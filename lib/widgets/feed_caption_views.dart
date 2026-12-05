import 'package:flutter/material.dart';

/// Compact count: 999, 1.2K, 10K, 100K, 1M, 2.5M, 1B. Rounds down, so it
/// never shows more than the real number.
String formatFeedCount(int n) {
  String unit(int div, String suffix) {
    final v = n / div;
    if (v >= 10) return '${v.floor()}$suffix';
    final one = (v * 10).floor() / 10;
    final txt = one == one.floorToDouble() ? one.toInt().toString() : one.toString();
    return '$txt$suffix';
  }

  if (n >= 1000000000) return unit(1000000000, 'B');
  if (n >= 1000000) return unit(1000000, 'M');
  if (n >= 1000) return unit(1000, 'K');
  return n < 0 ? '0' : '$n';
}

/// Small eye icon + compact count ("👁 2K"), no "views" word.
class ViewsCount extends StatelessWidget {
  final int views;
  final double size;
  final Color color;
  final Color iconColor;
  const ViewsCount({
    super.key,
    required this.views,
    this.size = 11,
    this.color = Colors.white,
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.visibility_outlined, color: iconColor, size: size + 1),
        SizedBox(width: size * 0.3),
        Text(
          formatFeedCount(views),
          style: TextStyle(
              color: color, fontSize: size, fontWeight: FontWeight.w700, height: 1.1),
        ),
      ],
    );
  }
}

/// Reads the view count from whichever key the API used.
int feedViewCount(Map post) {
  final raw = post['views_unique'] ??
      post['views_total'] ??
      post['view_count'] ??
      post['views_count'] ??
      post['views'] ??
      0;
  return int.tryParse('$raw') ?? 0;
}

/// Small glass pill: eye icon + "1.2K".
class FeedViewsPill extends StatelessWidget {
  final int views;
  const FeedViewsPill({super.key, required this.views});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: ViewsCount(views: views, size: 11, iconColor: const Color(0xFF06B6D4)),
    );
  }
}

/// Caption with the views pill directly under it, both on the same left
/// edge, at the bottom-left of feed photo / video cards.
///
/// The caption sits on a soft glass card with a neon edge; #hashtags and
/// @mentions are coloured, and a long caption opens with "more".
class FeedCaptionViews extends StatefulWidget {
  final String caption;
  final int views;
  const FeedCaptionViews({super.key, required this.caption, required this.views});

  @override
  State<FeedCaptionViews> createState() => _FeedCaptionViewsState();
}

class _FeedCaptionViewsState extends State<FeedCaptionViews> {
  bool _open = false;

  static final _token = RegExp(r'([#@][\wऀ-ॿ_]+)');

  List<TextSpan> _spans(String text) {
    final out = <TextSpan>[];
    var last = 0;
    for (final m in _token.allMatches(text)) {
      if (m.start > last) out.add(TextSpan(text: text.substring(last, m.start)));
      final t = m.group(0)!;
      out.add(TextSpan(
        text: t,
        style: TextStyle(
          color: t.startsWith('#') ? const Color(0xFFFF6FB5) : const Color(0xFF7DD3FC),
          fontWeight: FontWeight.w800,
        ),
      ));
      last = m.end;
    }
    if (last < text.length) out.add(TextSpan(text: text.substring(last)));
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.caption.trim();
    const style = TextStyle(
      color: Colors.white,
      fontSize: 13.5,
      fontWeight: FontWeight.w600,
      height: 1.38,
      shadows: [Shadow(color: Colors.black87, offset: Offset(0, 1), blurRadius: 6)],
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (text.isNotEmpty) ...[
          LayoutBuilder(builder: (context, c) {
            // Does it need "more"?
            final tp = TextPainter(
              text: TextSpan(text: text, style: style),
              maxLines: 2,
              textDirection: TextDirection.ltr,
            )..layout(maxWidth: c.maxWidth - 22);
            final long = tp.didExceedMaxLines;
            return GestureDetector(
              onTap: long ? () => setState(() => _open = !_open) : null,
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: LinearGradient(
                    colors: [
                      Colors.black.withValues(alpha: 0.42),
                      Colors.black.withValues(alpha: 0.18),
                    ],
                  ),
                  border: Border(
                    left: BorderSide(color: const Color(0xFFFF007F).withValues(alpha: 0.9), width: 2.5),
                  ),
                ),
                child: AnimatedSize(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  alignment: Alignment.topLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text.rich(
                        TextSpan(style: style, children: _spans(text)),
                        maxLines: _open ? 8 : 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (long)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            _open ? 'less' : 'more',
                            style: const TextStyle(
                              color: Color(0xFFD946EF),
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          }),
          const SizedBox(height: 7),
        ],
        FeedViewsPill(views: widget.views),
      ],
    );
  }
}
