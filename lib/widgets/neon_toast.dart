import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';

enum NeonToastType { success, error, info, warning }

/// Strips "Exception: " / "DioException: " prefixes from raw exception strings
/// so users never see debug noise.
String _cleanMessage(String raw) {
  String s = raw;
  for (final prefix in [
    'DioException [bad response]: ',
    'DioException: ',
    'Exception: ',
    'Error: ',
    'FormatException: ',
    'HttpException: ',
  ]) {
    if (s.startsWith(prefix)) {
      s = s.substring(prefix.length);
      break;
    }
  }
  if (s.length > 140) s = '${s.substring(0, 138)}…';
  return s.trim();
}

/// App-wide status popup: a compact dark-neon pill that rises from the
/// bottom, above the tab bar (or the keyboard when it is open), so it never
/// covers the app bar, back buttons or the status bar.
///
/// Tap or swipe it down to dismiss. Only one is shown at a time.
class NeonToast {
  static OverlayEntry? _currentEntry;

  static void show(
    BuildContext context,
    String message, {
    NeonToastType type = NeonToastType.info,
    String? title,
    String? imageUrl,
    Duration? duration,
    VoidCallback? onTap,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    _removeCurrent();

    final cleaned = _cleanMessage(message);
    // Long messages stay a little longer so they can be read.
    final shown = duration ??
        Duration(milliseconds: (2200 + cleaned.length * 35).clamp(2600, 5200));

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _NeonToastWidget(
        message: cleaned,
        title: title,
        type: type,
        imageUrl: imageUrl,
        duration: shown,
        onDismiss: () {
          if (_currentEntry == entry) _currentEntry = null;
          try {
            entry.remove();
          } catch (_) {}
        },
        onTap: onTap,
      ),
    );
    _currentEntry = entry;
    overlay.insert(entry);

    switch (type) {
      case NeonToastType.success:
        HapticFeedback.lightImpact();
        break;
      case NeonToastType.error:
        HapticFeedback.mediumImpact();
        break;
      default:
        HapticFeedback.selectionClick();
    }
  }

  static void _removeCurrent() {
    final e = _currentEntry;
    _currentEntry = null;
    if (e == null) return;
    try {
      e.remove();
    } catch (_) {}
  }

  static void success(BuildContext context, String message,
      {String? title, String? imageUrl, VoidCallback? onTap}) {
    FeedbackFx.play(Fx.pop);
    show(context, message,
        type: NeonToastType.success,
        title: title,
        imageUrl: imageUrl,
        onTap: onTap);
  }

  static void error(BuildContext context, String message,
      {String? title, String? imageUrl, VoidCallback? onTap}) {
    FeedbackFx.play(Fx.error);
    show(context, message,
        type: NeonToastType.error,
        title: title,
        imageUrl: imageUrl,
        onTap: onTap);
  }

  static void info(BuildContext context, String message,
          {String? title, String? imageUrl, VoidCallback? onTap}) =>
      show(context, message,
          type: NeonToastType.info,
          title: title,
          imageUrl: imageUrl,
          onTap: onTap);

  static void warning(BuildContext context, String message,
          {String? title, String? imageUrl, VoidCallback? onTap}) =>
      show(context, message,
          type: NeonToastType.warning,
          title: title,
          imageUrl: imageUrl,
          onTap: onTap);
}

class _NeonToastWidget extends StatefulWidget {
  final String message;
  final String? title;
  final NeonToastType type;
  final String? imageUrl;
  final Duration duration;
  final VoidCallback onDismiss;
  final VoidCallback? onTap;

  const _NeonToastWidget({
    required this.message,
    this.title,
    required this.type,
    this.imageUrl,
    required this.duration,
    required this.onDismiss,
    this.onTap,
  });

  @override
  State<_NeonToastWidget> createState() => _NeonToastWidgetState();
}

class _NeonToastWidgetState extends State<_NeonToastWidget>
    with TickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 380),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final AnimationController _life =
      AnimationController(vsync: this, duration: widget.duration);
  Timer? _timer;
  double _drag = 0;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _ctrl.forward();
    _life.forward();
    _timer = Timer(widget.duration, _close);
  }

  Future<void> _close() async {
    if (_closing || !mounted) return;
    _closing = true;
    _timer?.cancel();
    try {
      await _ctrl.reverse();
    } catch (_) {}
    if (mounted) widget.onDismiss();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _ctrl.dispose();
    _life.dispose();
    super.dispose();
  }

  _ToastStyle get _style {
    switch (widget.type) {
      case NeonToastType.success:
        return const _ToastStyle(
            Color(0xFF2EE59D), Color(0xFF00B37A), Icons.check_rounded);
      case NeonToastType.error:
        return const _ToastStyle(
            Color(0xFFFF4D6D), Color(0xFFE0115F), Icons.close_rounded);
      case NeonToastType.warning:
        return const _ToastStyle(
            Color(0xFFFFB547), Color(0xFFFF7A00), Icons.priority_high_rounded);
      case NeonToastType.info:
        return const _ToastStyle(
            Color(0xFF5AB4FF), Color(0xFF7B5CFF), Icons.info_outline_rounded);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    // Above the keyboard when typing, otherwise above the bottom tab bar.
    final bottom = keyboard > 0 ? keyboard + 12 : mq.padding.bottom + 86;

    final anim = CurvedAnimation(
        parent: _ctrl,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic);

    return Positioned(
      left: 16,
      right: 16,
      bottom: bottom,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: AnimatedBuilder(
            animation: anim,
            builder: (_, child) => Opacity(
              opacity: anim.value.clamp(0.0, 1.0),
              child: Transform.translate(
                offset: Offset(0, (1 - anim.value) * 28 + _drag),
                child: Transform.scale(
                    scale: 0.94 + 0.06 * anim.value, child: child),
              ),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  widget.onTap?.call();
                  _close();
                },
                onVerticalDragUpdate: (d) =>
                    setState(() => _drag = (_drag + d.delta.dy).clamp(0, 80)),
                onVerticalDragEnd: (d) {
                  if (_drag > 24 || (d.primaryVelocity ?? 0) > 300) {
                    _close();
                  } else {
                    setState(() => _drag = 0);
                  }
                },
                child: _pill(),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _pill() {
    final s = _style;
    final hasTitle = widget.title != null && widget.title!.trim().isNotEmpty;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: s.a.withValues(alpha: 0.28),
            blurRadius: 26,
            spreadRadius: -8,
            offset: const Offset(0, 10),
          ),
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(22),
              color: const Color(0xFF12121C).withValues(alpha: 0.92),
              border: Border.all(color: s.a.withValues(alpha: 0.38), width: 1),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _badge(s),
                const SizedBox(width: 12),
                Flexible(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (hasTitle)
                          Text(
                            widget.title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.1,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        if (hasTitle) const SizedBox(height: 1),
                        Text(
                          widget.message,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: hasTitle
                                ? Colors.white.withValues(alpha: 0.72)
                                : Colors.white,
                            fontSize: hasTitle ? 12.5 : 13.5,
                            fontWeight:
                                hasTitle ? FontWeight.w500 : FontWeight.w600,
                            height: 1.3,
                            decoration: TextDecoration.none,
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
      ),
    );
  }

  /// Round icon with a thin ring that drains while the popup is shown.
  Widget _badge(_ToastStyle s) {
    final url = widget.imageUrl;
    final Widget inner = (url != null && url.isNotEmpty)
        ? CircleAvatar(
            radius: 15,
            backgroundColor: const Color(0xFF22222E),
            backgroundImage: CachedNetworkImageProvider(url),
          )
        : Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [s.a, s.b],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                    color: s.a.withValues(alpha: 0.55),
                    blurRadius: 12,
                    spreadRadius: -3),
              ],
            ),
            child: Icon(s.icon, color: Colors.white, size: 18),
          );
    return SizedBox(
      width: 38,
      height: 38,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _life,
            builder: (_, __) => CircularProgressIndicator(
              value: 1 - _life.value,
              strokeWidth: 2,
              backgroundColor: Colors.white.withValues(alpha: 0.06),
              valueColor: AlwaysStoppedAnimation(s.a.withValues(alpha: 0.85)),
            ),
          ),
          inner,
        ],
      ),
    );
  }
}

class _ToastStyle {
  final Color a;
  final Color b;
  final IconData icon;
  const _ToastStyle(this.a, this.b, this.icon);
}
