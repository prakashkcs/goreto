import 'package:flutter/widgets.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';

/// Makes a paged swipe (PageView, TabBarView) feel physical:
///
/// * while the finger drags, a feather-light vibration "detent" is felt when
///   the page starts to move and again when it passes the point where it will
///   flip;
/// * once the page has settled on a new page, a short "tot" sound plays.
///
/// Wrap the PageView / TabBarView directly. Only that pager's own scroll
/// events are used (nested lists inside the pages are ignored). Both the
/// sound and the vibration follow Settings > Sound effects / Vibration.
class SwipeFeel extends StatefulWidget {
  const SwipeFeel({
    super.key,
    required this.child,
    this.axis = Axis.horizontal,
    this.enabled = true,
  });

  final Widget child;
  final Axis axis;
  final bool enabled;

  @override
  State<SwipeFeel> createState() => _SwipeFeelState();
}

class _SwipeFeelState extends State<SwipeFeel> {
  // Fractions of a page at which a drag detent is felt.
  static const _detents = [0.10, 0.45];

  double? _startPx;
  int _startPage = 0;
  int _passed = 0;

  bool _onScroll(ScrollNotification n) {
    if (!widget.enabled || n.depth != 0 || n.metrics.axis != widget.axis) {
      return false;
    }
    final m = n.metrics;
    final vp = m.viewportDimension;
    if (vp <= 0) return false;

    if (n is ScrollStartNotification) {
      _startPx = m.pixels;
      _startPage = (m.pixels / vp).round();
      _passed = 0;
    } else if (n is ScrollUpdateNotification &&
        n.dragDetails != null &&
        _startPx != null) {
      final moved = (m.pixels - _startPx!).abs() / vp;
      while (_passed < _detents.length && moved >= _detents[_passed]) {
        _passed++;
        FeedbackFx.dragDetent();
      }
    } else if (n is ScrollEndNotification) {
      if (_startPx != null && (m.pixels / vp).round() != _startPage) {
        FeedbackFx.play(Fx.settle);
      }
      _startPx = null;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: widget.child,
    );
  }
}
