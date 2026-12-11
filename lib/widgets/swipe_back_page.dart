import 'package:flutter/material.dart';

/// Closes the page on a quick swipe to the right anywhere on it, so a page
/// opened by swiping left (e.g. a profile from Reels) closes the same way.
/// Horizontal scrollers inside the page still win their own drags.
class SwipeBackPage extends StatelessWidget {
  final Widget child;
  const SwipeBackPage({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v > 450) Navigator.of(context).maybePop();
      },
      child: child,
    );
  }
}
