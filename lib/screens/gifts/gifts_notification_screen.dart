import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:love_vibe_pro/models/gift_item.dart';
import 'package:love_vibe_pro/screens/gifts/gift_detail_screen.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/widgets/feed_caption_views.dart' show formatFeedCount;

/// Gifts received: a summary (total coins, gifts, people), top gifters, and
/// one card per person with what they sent. Tap a card to see each gift,
/// tap a gift for its full preview. "Thanks" opens the chat with a thank-you.
/// Opening this page clears the gift badge (see [_markViewed]).
class GiftsNotificationScreen extends StatefulWidget {
  const GiftsNotificationScreen({super.key});

  @override
  State<GiftsNotificationScreen> createState() => _GiftsNotificationScreenState();
}

class _GiftsNotificationScreenState extends State<GiftsNotificationScreen>
    with SingleTickerProviderStateMixin {
  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);
  static const _gold = Color(0xFFFFC83D);

  final ApiService _api = ApiService();
  List<GiftItem> _all = [];
  bool _loading = true;
  bool _byTop = false;
  final Set<String> _open = {};
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  @override
  void initState() {
    super.initState();
    _fetch();
    _markViewed();
  }

  @override
  void dispose() {
    _float.dispose();
    super.dispose();
  }

  /// Persist that the user has viewed the gift page (home screen checks this
  /// before auto-opening it; gifts that arrive later still surface).
  Future<void> _markViewed() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('gift_notification_viewed', true);
      await prefs.setString(
        'gift_notification_last_viewed',
        DateTime.now().toUtc().toIso8601String(),
      );
    } catch (_) {}
  }

  Future<void> _fetch() async {
    setState(() => _loading = true);
    try {
      final raw = await _api.fetchGiftNotifications();
      final list = raw.map(GiftItem.fromJson).toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      if (!mounted) return;
      setState(() {
        _all = list;
        _loading = false;
      });
      if (list.isNotEmpty) FeedbackFx.play(Fx.pop, haptic: false);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<GiftGroup> get _groups {
    final map = <String, List<GiftItem>>{};
    for (final g in _all) {
      map.putIfAbsent(g.senderId.isEmpty ? g.senderName : g.senderId, () => []).add(g);
    }
    final groups = map.entries.map((e) => GiftGroup(e.key, e.value)).toList();
    if (_byTop) {
      groups.sort((a, b) => b.totalCoins.compareTo(a.totalCoins));
    } else {
      groups.sort((a, b) => b.latest.createdAt.compareTo(a.latest.createdAt));
    }
    return groups;
  }

  String _ago(DateTime dt) {
    final d = DateTime.now().difference(dt);
    if (d.inSeconds < 60) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes}m ago';
    if (d.inHours < 24) return '${d.inHours}h ago';
    if (d.inDays < 7) return '${d.inDays}d ago';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  void _openDetail(GiftItem g) {
    FeedbackFx.play(Fx.open);
    Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, __, ___) => GiftDetailScreen(gift: g),
        transitionsBuilder: (_, a, __, child) => FadeTransition(
          opacity: a,
          child: ScaleTransition(
            scale: Tween(begin: 0.96, end: 1.0)
                .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
            child: child,
          ),
        ),
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final groups = _groups;
    return Scaffold(
      backgroundColor: const Color(0xFF0B0911),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _topBar(),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: _purple))
                  : _all.isEmpty
                      ? _empty()
                      : RefreshIndicator(
                          color: _purple,
                          onRefresh: _fetch,
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(
                                parent: BouncingScrollPhysics()),
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                            children: [
                              _summary(groups),
                              if (groups.length > 1) ...[
                                const SizedBox(height: 18),
                                _label('Top gifters', Icons.emoji_events_rounded, _gold),
                                const SizedBox(height: 10),
                                _topGifters(groups),
                              ],
                              const SizedBox(height: 18),
                              _label(_byTop ? 'By value' : 'Latest', Icons.card_giftcard_rounded, _pink),
                              const SizedBox(height: 10),
                              for (var i = 0; i < groups.length; i++)
                                _appear(i, _groupCard(groups[i])),
                            ],
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    Widget seg(String label, bool on, VoidCallback tap) => GestureDetector(
          onTap: () {
            if (!on) FeedbackFx.play(Fx.tick);
            tap();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              gradient: on ? const LinearGradient(colors: [_pink, _purple]) : null,
            ),
            child: Text(label,
                style: TextStyle(
                    color: on ? Colors.white : Colors.white60,
                    fontSize: 12,
                    fontWeight: FontWeight.w800)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => Navigator.pop(context),
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 16),
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Text('Gifts',
                style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
          ),
          Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(17),
              color: Colors.white.withValues(alpha: 0.06),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(children: [
              seg('Recent', !_byTop, () => setState(() => _byTop = false)),
              seg('Top', _byTop, () => setState(() => _byTop = true)),
            ]),
          ),
        ],
      ),
    );
  }

  Widget _label(String t, IconData icon, Color c) => Row(
        children: [
          Icon(icon, color: c, size: 15),
          const SizedBox(width: 6),
          Text(t.toUpperCase(),
              style: TextStyle(
                  color: c.withValues(alpha: 0.9),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2)),
        ],
      );

  /// Slide + fade in, staggered by position.
  Widget _appear(int i, Widget child) {
    final delay = math.min(i, 8) * 60;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 380 + delay),
      curve: Interval(delay / (380 + delay), 1, curve: Curves.easeOutCubic),
      builder: (_, v, c) => Opacity(
        opacity: v,
        child: Transform.translate(offset: Offset(0, 18 * (1 - v)), child: c),
      ),
      child: child,
    );
  }

  Widget _art(GiftItem g, double size) => g.hasImage
      ? CachedNetworkImage(
          imageUrl: g.imageUrl,
          width: size,
          height: size,
          fit: BoxFit.contain,
          errorWidget: (_, __, ___) => Text(g.emoji, style: TextStyle(fontSize: size * 0.8)),
        )
      : Text(g.emoji, style: TextStyle(fontSize: size * 0.8));

  // ── Summary ────────────────────────────────────────────────────────────
  Widget _summary(List<GiftGroup> groups) {
    final total = _all.fold<int>(0, (s, g) => s + g.coins);
    // A few distinct gifts to float around.
    final seen = <String>{};
    final floaters = <GiftItem>[];
    for (final g in _all) {
      if (seen.add(g.giftId.isEmpty ? g.giftName : g.giftId)) floaters.add(g);
      if (floaters.length == 5) break;
    }
    return Container(
      height: 168,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFF007F), Color(0xFFB026D9), Color(0xFF5B21B6)],
        ),
        boxShadow: [
          BoxShadow(color: _pink.withValues(alpha: 0.35), blurRadius: 24, spreadRadius: -6),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            // Floating gifts on the right.
            for (var i = 0; i < floaters.length; i++)
              AnimatedBuilder(
                animation: _float,
                builder: (_, child) {
                  final ph = _float.value * 2 * math.pi + i * 1.3;
                  final pos = const [
                    Offset(0.80, 0.18),
                    Offset(0.62, 0.55),
                    Offset(0.88, 0.66),
                    Offset(0.70, 0.08),
                    Offset(0.52, 0.22),
                  ][i];
                  return Align(
                    alignment: Alignment(pos.dx * 2 - 1, pos.dy * 2 - 1 + 0.06 * math.sin(ph)),
                    child: Transform.rotate(angle: 0.12 * math.sin(ph * 0.8), child: child),
                  );
                },
                child: Opacity(
                  opacity: i == 0 ? 1 : 0.85,
                  child: _art(floaters[i], i == 0 ? 54 : 34),
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('GIFTS RECEIVED',
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.3)),
                  const Spacer(),
                  Row(
                    children: [
                      const CoinIcon(size: 26, color: _gold),
                      const SizedBox(width: 6),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: total.toDouble()),
                        duration: const Duration(milliseconds: 1100),
                        curve: Curves.easeOutCubic,
                        builder: (_, v, __) => Text(
                          '${v.round()}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 36,
                              fontWeight: FontWeight.w900,
                              height: 1.0),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text('coins in gifts',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontSize: 12.5)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      _pill('${_all.length} ${_all.length == 1 ? 'gift' : 'gifts'}'),
                      const SizedBox(width: 6),
                      _pill('${groups.length} ${groups.length == 1 ? 'person' : 'people'}'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pill(String t) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: Colors.white.withValues(alpha: 0.18),
        ),
        child: Text(t,
            style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
      );

  // ── Top gifters ────────────────────────────────────────────────────────
  Widget _topGifters(List<GiftGroup> groups) {
    final top = List<GiftGroup>.from(groups)..sort((a, b) => b.totalCoins.compareTo(a.totalCoins));
    final ranks = const [Color(0xFFFFC83D), Color(0xFFCBD5E1), Color(0xFFD97706)];
    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: math.min(top.length, 10),
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (_, i) {
          final grp = top[i];
          final g = grp.latest;
          final ring = i < 3 ? ranks[i] : Colors.white24;
          return GestureDetector(
            onTap: () => setState(() {
              _open.add(grp.senderId);
            }),
            child: SizedBox(
              width: 66,
              child: Column(
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(colors: [ring, ring.withValues(alpha: 0.5)]),
                          boxShadow: i < 3
                              ? [BoxShadow(color: ring.withValues(alpha: 0.45), blurRadius: 10)]
                              : null,
                        ),
                        child: ProfileAvatar(url: g.senderAvatar, size: 52, gender: g.senderGender),
                      ),
                      if (i == 0)
                        const Positioned(
                          top: -12,
                          child: Text('👑', style: TextStyle(fontSize: 16)),
                        ),
                      Positioned(
                        bottom: -6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0B0911),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: ring),
                          ),
                          child: Text('#${i + 1}',
                              style: TextStyle(color: ring, fontSize: 9.5, fontWeight: FontWeight.w900)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(g.senderName.split(' ').first,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const CoinIcon(size: 9, color: _gold),
                      const SizedBox(width: 2),
                      Text(formatFeedCount(grp.totalCoins),
                          style: const TextStyle(color: _gold, fontSize: 10.5, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // ── One person's gifts ─────────────────────────────────────────────────
  Widget _groupCard(GiftGroup grp) {
    final g = grp.latest;
    final open = _open.contains(grp.senderId);
    final kinds = grp.kinds;
    final count = grp.gifts.length;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF15111F),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: open ? _purple.withValues(alpha: 0.45) : Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () {
              if (count == 1) {
                _openDetail(g);
                return;
              }
              FeedbackFx.play(open ? Fx.close : Fx.open);
              setState(() => open ? _open.remove(grp.senderId) : _open.add(grp.senderId));
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Column(
                children: [
                  Row(
                    children: [
                      GestureDetector(
                        onTap: g.senderId.isEmpty
                            ? null
                            : () => Navigator.push(context,
                                MaterialPageRoute(builder: (_) => ProfileScreen(userId: g.senderId))),
                        child: ProfileAvatar(url: g.senderAvatar, size: 46, gender: g.senderGender),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(g.senderName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Text('sent $count ${count == 1 ? 'gift' : 'gifts'} · ',
                                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12)),
                                const CoinIcon(size: 11, color: _gold),
                                const SizedBox(width: 2),
                                Text('${grp.totalCoins}',
                                    style: const TextStyle(
                                        color: _gold, fontSize: 12, fontWeight: FontWeight.w800)),
                              ],
                            ),
                            const SizedBox(height: 1),
                            Text(_ago(g.createdAt),
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 10.5)),
                          ],
                        ),
                      ),
                      _thanksBtn(g),
                    ],
                  ),
                  const SizedBox(height: 10),
                  // What they sent: gift kinds with counts.
                  SizedBox(
                    height: 40,
                    child: Row(
                      children: [
                        Expanded(
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: kinds.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 6),
                            itemBuilder: (_, i) {
                              final k = kinds[i];
                              return GestureDetector(
                                onTap: () => _openDetail(k.key),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(6, 4, 9, 4),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(12),
                                    gradient: LinearGradient(colors: [
                                      _gold.withValues(alpha: 0.16),
                                      _pink.withValues(alpha: 0.10),
                                    ]),
                                    border: Border.all(color: _gold.withValues(alpha: 0.25)),
                                  ),
                                  child: Row(
                                    children: [
                                      _art(k.key, 26),
                                      const SizedBox(width: 4),
                                      Text(k.value > 1 ? '×${k.value}' : k.key.giftName,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800)),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        if (count > 1)
                          AnimatedRotation(
                            turns: open ? 0.5 : 0,
                            duration: const Duration(milliseconds: 220),
                            child: Icon(Icons.keyboard_arrow_down_rounded,
                                color: Colors.white.withValues(alpha: 0.5)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Each gift, when opened.
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            child: open
                ? Column(
                    children: [
                      Container(height: 1, color: Colors.white.withValues(alpha: 0.06)),
                      for (final it in grp.gifts) _giftRow(it),
                      const SizedBox(height: 4),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }

  Widget _giftRow(GiftItem it) {
    return InkWell(
      onTap: () => _openDetail(it),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 9, 12, 9),
        child: Row(
          children: [
            SizedBox(width: 34, height: 34, child: Center(child: _art(it, 30))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(it.giftName,
                      style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700)),
                  Text(
                    [_ago(it.createdAt), if (it.contextLabel.isNotEmpty) it.contextLabel].join(' · '),
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11),
                  ),
                ],
              ),
            ),
            const CoinIcon(size: 11, color: _gold),
            const SizedBox(width: 3),
            Text('${it.coins}',
                style: const TextStyle(color: _gold, fontSize: 12.5, fontWeight: FontWeight.w800)),
            const SizedBox(width: 6),
            Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.3), size: 18),
          ],
        ),
      ),
    );
  }

  Widget _thanksBtn(GiftItem g) {
    return GestureDetector(
      onTap: () => openGiftThanks(context, g),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(colors: [_pink, _purple]),
          boxShadow: [BoxShadow(color: _pink.withValues(alpha: 0.35), blurRadius: 12, spreadRadius: -3)],
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.favorite_rounded, color: Colors.white, size: 14),
            SizedBox(width: 5),
            Text('Thanks',
                style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w800)),
          ],
        ),
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _float,
            builder: (_, child) => Transform.translate(
              offset: Offset(0, 6 * math.sin(_float.value * 2 * math.pi)),
              child: child,
            ),
            child: const Text('🎁', style: TextStyle(fontSize: 64)),
          ),
          const SizedBox(height: 14),
          const Text('No gifts yet',
              style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Post, go live and chat. Gifts people send you show up here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 12.5)),
        ],
      ),
    );
  }
}
