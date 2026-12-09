import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/main.dart';
import 'package:love_vibe_pro/screens/chat/chat_screen.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/services/nickname_store.dart';
import 'package:love_vibe_pro/services/sound_service.dart';

/// Messenger-style "new message" popup that slides down from the top of the
/// screen while the app is open (on Reels, Home, anywhere), with a sound.
///
/// Both the socket (fast) and the FCM foreground message (has the sender's
/// name) report the same message; [incoming] shows it once.
class MessageBanner {
  MessageBanner._();

  /// The user whose chat is open right now, so their messages don't pop up.
  static String? openChatUserId;

  static OverlayEntry? _entry;
  static final Map<String, DateTime> _recent = {};

  static void incoming({
    required String senderId,
    String? name,
    String? avatar,
    required String text,
  }) {
    if (senderId.isEmpty) return;

    // One alert per sender every few seconds: socket + FCM report the same
    // message, and a burst of messages should not ring five times.
    final now = DateTime.now();
    _recent.removeWhere((_, t) => now.difference(t).inSeconds > 10);
    final last = _recent[senderId];
    if (last != null && now.difference(last).inMilliseconds < 2500) return;
    _recent[senderId] = now;

    SoundService().playMessageNotification();

    if (openChatUserId == senderId) return;

    // Fill in name/avatar from the inbox cache when the socket didn't carry it.
    String? n = name, a = avatar;
    if (n == null || n.isEmpty || a == null || a.isEmpty) {
      for (final c in ChatService.instance.cachedConversations) {
        if (c.otherUserId == senderId) {
          if (n == null || n.isEmpty) n = c.otherUserName;
          if (a == null || a.isEmpty) a = c.otherUserAvatar;
          break;
        }
      }
    }
    if (n == null || n.isEmpty) n = 'New message';
    _show(senderId, n, a, text);
  }

  static void _show(String senderId, String name, String? avatar, String text) {
    final overlay = navigatorKey.currentState?.overlay;
    if (overlay == null) return;
    dismiss();
    HapticFeedback.lightImpact();
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _BannerView(
        name: NicknameStore.display(senderId, name),
        avatar: avatar,
        text: text,
        onTap: () {
          _remove(entry);
          navigatorKey.currentState?.push(MaterialPageRoute(
            builder: (_) => ChatScreen(
              userId: senderId,
              userName: name,
              userAvatar: avatar,
            ),
          ));
        },
        onDone: () => _remove(entry),
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }

  static void dismiss() {
    final e = _entry;
    if (e != null) _remove(e);
  }

  static void _remove(OverlayEntry e) {
    try {
      e.remove();
    } catch (_) {}
    if (_entry == e) _entry = null;
  }
}

class _BannerView extends StatefulWidget {
  final String name;
  final String? avatar;
  final String text;
  final VoidCallback onTap;
  final VoidCallback onDone;

  const _BannerView({
    required this.name,
    required this.avatar,
    required this.text,
    required this.onTap,
    required this.onDone,
  });

  @override
  State<_BannerView> createState() => _BannerViewState();
}

class _BannerViewState extends State<_BannerView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
    reverseDuration: const Duration(milliseconds: 220),
  );
  Timer? _timer;
  double _drag = 0;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _c.forward();
    _timer = Timer(const Duration(seconds: 4), _close);
  }

  Future<void> _close() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    if (mounted) await _c.reverse();
    widget.onDone();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    final anim = CurvedAnimation(
        parent: _c, curve: Curves.easeOutBack, reverseCurve: Curves.easeIn);
    return Positioned(
      top: top + 8,
      left: 10,
      right: 10,
      child: AnimatedBuilder(
        animation: anim,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, (anim.value - 1) * 120 + _drag),
          child: Opacity(opacity: _c.value.clamp(0.0, 1.0), child: child),
        ),
        child: GestureDetector(
          onTap: widget.onTap,
          onVerticalDragUpdate: (d) {
            setState(() => _drag = (_drag + d.delta.dy).clamp(-120.0, 12.0));
          },
          onVerticalDragEnd: (d) {
            if (_drag < -24 || (d.primaryVelocity ?? 0) < -300) {
              _close();
            } else {
              setState(() => _drag = 0);
            }
          },
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                child: Container(
                  padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1626).withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: const Color(0xFF8B5CF6).withValues(alpha: 0.45)),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.25),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      _avatar(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    widget.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'now',
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.4),
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 13.5,
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: [
                            Color(0xFF8B5CF6),
                            Color(0xFF5B5BD6),
                          ]),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Text(
                          'Reply',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _avatar() {
    final url = widget.avatar ?? '';
    final initial =
        widget.name.isNotEmpty ? widget.name.characters.first.toUpperCase() : '?';
    final fallback = Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [Color(0xFF8B5CF6), Color(0xFFB04DFF)]),
      ),
      child: Text(initial,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
    );
    if (url.isEmpty || !url.startsWith('http')) return fallback;
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: url,
        width: 44,
        height: 44,
        fit: BoxFit.cover,
        placeholder: (_, __) => fallback,
        errorWidget: (_, __, ___) => fallback,
      ),
    );
  }
}
