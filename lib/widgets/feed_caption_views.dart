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

/// Caption (up to 2 lines) with the views pill directly under it, both on
/// the same left edge. Used at the bottom-left of feed photo/video cards so
/// the two never drift apart or overlap.
class FeedCaptionViews extends StatelessWidget {
  final String caption;
  final int views;
  const FeedCaptionViews(
      {super.key, required this.caption, required this.views});

  @override
  Widget build(BuildContext context) {
    final text = caption.trim();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (text.isNotEmpty) ...[
          Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              height: 1.35,
              shadows: [
                Shadow(color: Colors.black87, offset: Offset(0, 1), blurRadius: 6),
              ],
            ),
          ),
          const SizedBox(height: 7),
        ],
        FeedViewsPill(views: views),
      ],
    );
  }
}
