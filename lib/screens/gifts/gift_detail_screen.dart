import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:love_vibe_pro/models/gift_item.dart';
import 'package:love_vibe_pro/screens/chat/chat_screen.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/widgets/gift_thanks.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/reaction_bar.dart';

/// Opens the chat with [g]'s sender and sends a thank-you with the gift.
void openGiftThanks(BuildContext context, GiftItem g) {
  if (g.senderId.isEmpty) return;
  FeedbackFx.play(Fx.send);
  Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ChatScreen(
        userId: g.senderId,
        userName: g.senderName,
        userAvatar: g.senderAvatar.isEmpty ? null : g.senderAvatar,
        initialMessage: GiftThanks.thanksText(g.emoji, g.giftName),
      ),
    ),
  );
}

/// Full preview of one received gift: the gift, its value, who sent it,
/// when and where, with Thanks / Share / Save and quick reactions. The card
/// carries the Goreto brand so a screenshot or a share shows where it's from.
class GiftDetailScreen extends StatefulWidget {
  final GiftItem gift;
  const GiftDetailScreen({super.key, required this.gift});

  @override
  State<GiftDetailScreen> createState() => _GiftDetailScreenState();
}

class _GiftDetailScreenState extends State<GiftDetailScreen> with TickerProviderStateMixin {
  final _cardKey = GlobalKey();
  late final AnimationController _intro = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..forward();
  late final AnimationController _loop = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat();
  bool _busy = false;
  String? _reacted;

  GiftItem get g => widget.gift;

  @override
  void initState() {
    super.initState();
    Future.delayed(const Duration(milliseconds: 250), () {
      if (mounted) FeedbackFx.play(Fx.success);
    });
  }

  @override
  void dispose() {
    _intro.dispose();
    _loop.dispose();
    super.dispose();
  }

  String _when(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final m = d.minute.toString().padLeft(2, '0');
    return '${d.day} ${months[d.month - 1]} ${d.year} · $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  Future<File?> _captureCard() async {
    try {
      final boundary = _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final img = await boundary.toImage(pixelRatio: 3);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final dir = await getTemporaryDirectory();
      final f = File('${dir.path}/goreto_gift_${g.id.isEmpty ? DateTime.now().millisecondsSinceEpoch : g.id}.png');
      await f.writeAsBytes(data.buffer.asUint8List());
      return f;
    } catch (_) {
      return null;
    }
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    FeedbackFx.play(Fx.tap);
    final f = await _captureCard();
    if (!mounted) return;
    setState(() => _busy = false);
    if (f == null) {
      NeonToast.error(context, 'Could not make the picture. Try again.');
      return;
    }
    await SharePlus.instance.share(ShareParams(
      files: [XFile(f.path, mimeType: 'image/png')],
      text: 'I got a ${g.giftName} ${g.emoji} from ${g.senderName} on Goreto 💖 https://goreto.org',
      subject: 'My gift on Goreto',
    ));
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() => _busy = true);
    FeedbackFx.play(Fx.tap);
    try {
      final ok = await Gal.requestAccess(toAlbum: true);
      final f = ok ? await _captureCard() : null;
      if (f != null) {
        await Gal.putImage(f.path, album: 'Goreto');
        if (mounted) NeonToast.success(context, 'Saved to your gallery');
      } else if (mounted) {
        NeonToast.error(context, ok ? 'Could not save. Try again.' : 'Allow photo access to save.');
      }
    } catch (_) {
      if (mounted) NeonToast.error(context, 'Could not save. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _react(String emoji) async {
    if (g.senderId.isEmpty) return;
    setState(() => _reacted = emoji);
    try {
      await ChatService.instance.sendMessage(
        receiverId: g.senderId,
        content: GiftThanks.reactionText(emoji, g.giftName, g.emoji),
        recipientName: g.senderName,
        recipientAvatar: g.senderAvatar,
      );
      if (mounted) NeonToast.success(context, 'Sent $emoji to ${g.senderName}');
    } catch (_) {
      if (mounted) {
        setState(() => _reacted = null);
        NeonToast.error(context, 'Could not send. Try Thanks to open the chat.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).padding;
    return Scaffold(
      backgroundColor: const Color(0xFF07050C),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Glow + twinkles.
          Positioned(
            top: -80,
            left: -80,
            right: -80,
            height: 480,
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(colors: [
                  const Color(0xFFFF007F).withValues(alpha: 0.22),
                  Colors.transparent,
                ]),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: _loop,
            builder: (_, __) => CustomPaint(painter: _TwinklePainter(_loop.value)),
          ),
          SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(18, pad.top + 56, 18, pad.bottom + 24),
            child: Column(
              children: [
                FadeTransition(
                  opacity: CurvedAnimation(parent: _intro, curve: const Interval(0, 0.5)),
                  child: SlideTransition(
                    position: Tween(begin: const Offset(0, 0.06), end: Offset.zero).animate(
                        CurvedAnimation(parent: _intro, curve: Curves.easeOutCubic)),
                    child: RepaintBoundary(key: _cardKey, child: _card()),
                  ),
                ),
                const SizedBox(height: 18),
                AnimatedReactionBar(
                  selected: _reacted,
                  onPick: _react,
                ),
                const SizedBox(height: 6),
                Text(
                  'React to send it to ${g.senderName}',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11.5),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      flex: 3,
                      child: _actionBtn(
                        icon: Icons.favorite_rounded,
                        label: 'Say thanks',
                        gradient: const [Color(0xFFFF007F), Color(0xFFD946EF)],
                        onTap: () => openGiftThanks(context, g),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: _actionBtn(
                        icon: Icons.ios_share_rounded,
                        label: 'Share',
                        onTap: _share,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: _actionBtn(
                        icon: Icons.download_rounded,
                        label: 'Save',
                        onTap: _save,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          // Top bar.
          Positioned(
            top: pad.top + 6,
            left: 12,
            right: 12,
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.07),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                    ),
                    child: const Icon(Icons.close_rounded, color: Colors.white, size: 20),
                  ),
                ),
                const Spacer(),
                if (_busy)
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFFF007F)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The branded card (also what Share / Save turn into a picture).
  Widget _card() {
    final art = g.hasImage
        ? CachedNetworkImage(
            imageUrl: g.imageUrl,
            width: 120,
            height: 120,
            fit: BoxFit.contain,
            errorWidget: (_, __, ___) => Text(g.emoji, style: const TextStyle(fontSize: 92)),
          )
        : Text(g.emoji, style: const TextStyle(fontSize: 92));

    return Container(
      padding: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFF007F), Color(0xFFFFC83D), Color(0xFF06B6D4)],
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26.5),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF221233), Color(0xFF0F0B18)],
          ),
        ),
        child: Column(
          children: [
            // Brand row.
            Row(
              children: [
                Image.asset('assets/images/goreto.png', width: 22, height: 22, cacheWidth: 72),
                const SizedBox(width: 6),
                const Text('Goreto',
                    style: TextStyle(
                        color: Color(0xFFF2078F), fontSize: 15, fontWeight: FontWeight.w800)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: const Color(0xFFFFC83D).withValues(alpha: 0.15),
                    border: Border.all(color: const Color(0xFFFFC83D).withValues(alpha: 0.45)),
                  ),
                  child: const Text('GIFT RECEIVED',
                      style: TextStyle(
                          color: Color(0xFFFFC83D),
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // Gift with rotating rays.
            SizedBox(
              height: 190,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AnimatedBuilder(
                    animation: _loop,
                    builder: (_, __) => Transform.rotate(
                      angle: _loop.value * 2 * math.pi,
                      child: CustomPaint(size: const Size(190, 190), painter: _RaysPainter()),
                    ),
                  ),
                  Container(
                    width: 130,
                    height: 130,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        const Color(0xFFFFC83D).withValues(alpha: 0.35),
                        Colors.transparent,
                      ]),
                    ),
                  ),
                  ScaleTransition(
                    scale: CurvedAnimation(parent: _intro, curve: const Interval(0.1, 1, curve: Curves.elasticOut)),
                    child: AnimatedBuilder(
                      animation: _loop,
                      builder: (_, child) => Transform.translate(
                        offset: Offset(0, 6 * math.sin(_loop.value * 2 * math.pi * 3)),
                        child: child,
                      ),
                      child: art,
                    ),
                  ),
                ],
              ),
            ),
            Text(
              g.giftName,
              style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: const Color(0xFFFFC83D).withValues(alpha: 0.12),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CoinIcon(size: 16, color: Color(0xFFFFC83D)),
                  const SizedBox(width: 5),
                  Text('${g.coins} ${g.coins == 1 ? 'coin' : 'coins'}',
                      style: const TextStyle(
                          color: Color(0xFFFFC83D), fontSize: 15, fontWeight: FontWeight.w800)),
                ],
              ),
            ),
            const SizedBox(height: 16),
            // From.
            GestureDetector(
              onTap: g.senderId.isEmpty
                  ? null
                  : () => Navigator.push(context,
                      MaterialPageRoute(builder: (_) => ProfileScreen(userId: g.senderId))),
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  color: Colors.white.withValues(alpha: 0.05),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                ),
                child: Row(
                  children: [
                    ProfileAvatar(url: g.senderAvatar, size: 40, gender: g.senderGender),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('From', style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11)),
                          Text(g.senderName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                          if (g.senderUsername.isNotEmpty)
                            Text('@${g.senderUsername}',
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11.5)),
                        ],
                      ),
                    ),
                    if (g.contextThumb.startsWith('http'))
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: CachedNetworkImage(
                          imageUrl: g.contextThumb,
                          width: 40,
                          height: 50,
                          fit: BoxFit.cover,
                          memCacheWidth: 120,
                          errorWidget: (_, __, ___) => const SizedBox(width: 40, height: 50),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (g.message.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: const Color(0xFFFF007F).withValues(alpha: 0.10),
                  border: Border.all(color: const Color(0xFFFF007F).withValues(alpha: 0.25)),
                ),
                child: Text('“${g.message}”',
                    style: const TextStyle(
                        color: Colors.white, fontSize: 13.5, fontStyle: FontStyle.italic, height: 1.35)),
              ),
            ],
            const SizedBox(height: 12),
            // When / where.
            Row(
              children: [
                Icon(Icons.schedule_rounded, color: Colors.white.withValues(alpha: 0.4), size: 14),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    [_when(g.createdAt), if (g.contextLabel.isNotEmpty) g.contextLabel].join('  ·  '),
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11.5),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(height: 1, color: Colors.white.withValues(alpha: 0.06)),
            const SizedBox(height: 10),
            Text(
              'Goreto - Nepali Dating App  ·  goreto.org',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.45),
                fontSize: 11,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    List<Color>? gradient,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: gradient == null ? null : LinearGradient(colors: gradient),
          color: gradient == null ? Colors.white.withValues(alpha: 0.07) : null,
          border: gradient == null ? Border.all(color: Colors.white.withValues(alpha: 0.12)) : null,
          boxShadow: gradient == null
              ? null
              : [BoxShadow(color: gradient.first.withValues(alpha: 0.4), blurRadius: 16, spreadRadius: -4)],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 6),
            Flexible(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  softWrap: false,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Soft golden light rays behind the gift.
class _RaysPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    final paint = Paint()
      ..shader = RadialGradient(colors: [
        const Color(0xFFFFC83D).withValues(alpha: 0.30),
        const Color(0xFFFFC83D).withValues(alpha: 0.0),
      ]).createShader(Rect.fromCircle(center: c, radius: r));
    const n = 12;
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      final p = Path()
        ..moveTo(c.dx, c.dy)
        ..lineTo(c.dx + r * math.cos(a - 0.09), c.dy + r * math.sin(a - 0.09))
        ..lineTo(c.dx + r * math.cos(a + 0.09), c.dy + r * math.sin(a + 0.09))
        ..close();
      canvas.drawPath(p, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Small twinkling stars in the background.
class _TwinklePainter extends CustomPainter {
  final double t;
  _TwinklePainter(this.t);

  static final _pts = List.generate(22, (i) {
    final r = math.Random(i * 7919);
    return [r.nextDouble(), r.nextDouble(), r.nextDouble(), 1.0 + r.nextDouble() * 1.8];
  });

  @override
  void paint(Canvas canvas, Size size) {
    for (final p in _pts) {
      final a = 0.15 + 0.55 * (0.5 + 0.5 * math.sin((t + p[2]) * 2 * math.pi * 2));
      canvas.drawCircle(
        Offset(p[0] * size.width, p[1] * size.height * 0.75),
        p[3],
        Paint()..color = Colors.white.withValues(alpha: a),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _TwinklePainter old) => old.t != t;
}
