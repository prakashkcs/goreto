import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:love_vibe_pro/providers/auth_provider.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/photo_feed_item.dart';
import 'package:love_vibe_pro/widgets/video_feed_item.dart';

/// Swipe through a list of posts (e.g. a collection) one by one, up and
/// down, each shown as the full feed card with like / comment / share / gift.
/// Starts at [initialIndex]. List rows may be partial; each post's full data
/// is loaded as it comes near the screen.
class PostPagerScreen extends StatefulWidget {
  final List<Map<String, dynamic>> posts;
  final int initialIndex;
  final String title;

  const PostPagerScreen({
    super.key,
    required this.posts,
    this.initialIndex = 0,
    this.title = '',
  });

  @override
  State<PostPagerScreen> createState() => _PostPagerScreenState();
}

class _PostPagerScreenState extends State<PostPagerScreen> {
  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);

  final ApiService _api = ApiService();
  late final List<Map<String, dynamic>> _posts = List.of(widget.posts);
  late final PageController _page;
  late int _index;
  final Map<String, Map<String, dynamic>> _full = {};
  final Set<String> _loading = {};
  final Set<String> _failed = {};
  bool _showHint = true;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, _posts.isEmpty ? 0 : _posts.length - 1);
    _page = PageController(initialPage: _index);
    _prefetchAround(_index);
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) setState(() => _showHint = false);
    });
  }

  @override
  void dispose() {
    _page.dispose();
    super.dispose();
  }

  String _id(Map<String, dynamic> p) => (p['id'] ?? p['post_id'] ?? '').toString();

  void _prefetchAround(int i) {
    for (final j in [i, i + 1, i - 1, i + 2]) {
      if (j >= 0 && j < _posts.length) _fetch(_posts[j]);
    }
  }

  Future<void> _fetch(Map<String, dynamic> p) async {
    final id = _id(p);
    if (id.isEmpty || _full.containsKey(id) || _loading.contains(id) || _failed.contains(id)) {
      return;
    }
    _loading.add(id);
    try {
      final full = await _api.getPostById(id);
      if (!mounted) return;
      setState(() {
        if (full != null) {
          _full[id] = full;
        } else {
          _failed.add(id);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _failed.add(id));
    } finally {
      _loading.remove(id);
    }
  }

  bool _isVideo(Map<String, dynamic> post) {
    final type = (post['type'] ?? post['post_type'] ?? '').toString().toLowerCase();
    final url = (post['file_url'] ?? post['media_url'] ?? post['video_url'] ?? '')
        .toString()
        .toLowerCase();
    return type == 'video' ||
        type == 'reel' ||
        url.endsWith('.mp4') ||
        url.endsWith('.mov') ||
        url.endsWith('.webm');
  }

  String _thumb(Map<String, dynamic> p) {
    final t = (p['thumbnail_url'] ?? '').toString().trim();
    if (t.startsWith('http')) return t;
    if (!_isVideo(p)) {
      final f = (p['media_url'] ?? p['file_url'] ?? p['image_url'] ?? '').toString().trim();
      if (f.startsWith('http')) return f;
    }
    return '';
  }

  void _removeAt(int i) {
    if (i < 0 || i >= _posts.length) return;
    setState(() => _posts.removeAt(i));
    if (_posts.isEmpty) {
      Navigator.of(context).maybePop();
    } else if (_index >= _posts.length) {
      _index = _posts.length - 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = Provider.of<AuthProvider>(context);
    final isGuest = auth.isGuest || !auth.isAuthenticated;
    final topPad = MediaQuery.of(context).padding.top;
    final current = _posts.isEmpty ? null : _posts[_index];
    final bg = current == null ? '' : _thumb(_full[_id(current)] ?? current);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: const Color(0xFF07050C),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // Soft blurred backdrop from the current post.
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 450),
              child: bg.isEmpty
                  ? const SizedBox.expand(key: ValueKey('bg-none'))
                  : ImageFiltered(
                      key: ValueKey(bg),
                      imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
                      child: CachedNetworkImage(
                        imageUrl: bg,
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        memCacheWidth: 120,
                        errorWidget: (_, __, ___) => const SizedBox.expand(),
                      ),
                    ),
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xCC07050C), Color(0x9907050C), Color(0xE607050C)],
                ),
              ),
            ),

            // Posts, one per page.
            PageView.builder(
              controller: _page,
              scrollDirection: Axis.vertical,
              itemCount: _posts.length,
              onPageChanged: (i) {
                HapticFeedback.selectionClick();
                setState(() {
                  _index = i;
                  _showHint = false;
                });
                _prefetchAround(i);
              },
              itemBuilder: (context, i) => _pageFor(i, isGuest, topPad),
            ),

            // Top bar: back, title, position.
            Positioned(
              top: topPad + 6,
              left: 10,
              right: 10,
              child: Row(
                children: [
                  _glassCircle(
                    icon: Icons.arrow_back_ios_new_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title.isEmpty ? 'Posts' : widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        shadows: [Shadow(color: Colors.black54, blurRadius: 8)],
                      ),
                    ),
                  ),
                  if (_posts.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [
                          _pink.withValues(alpha: 0.85),
                          _purple.withValues(alpha: 0.85),
                        ]),
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: [
                          BoxShadow(color: _pink.withValues(alpha: 0.35), blurRadius: 10),
                        ],
                      ),
                      child: Text(
                        '${_index + 1} / ${_posts.length}',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800),
                      ),
                    ),
                ],
              ),
            ),

            // Thin progress line on the left edge.
            if (_posts.length > 1)
              Positioned(
                left: 4,
                top: topPad + 70,
                bottom: 90,
                child: LayoutBuilder(builder: (context, c) {
                  final h = c.maxHeight;
                  final seg = (h / _posts.length).clamp(14.0, h);
                  final top = _posts.length == 1
                      ? 0.0
                      : (h - seg) * _index / (_posts.length - 1);
                  return SizedBox(
                    width: 3,
                    child: Stack(children: [
                      Container(
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      AnimatedPositioned(
                        duration: const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        top: top,
                        left: 0,
                        right: 0,
                        height: seg,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [_pink, _purple],
                            ),
                            borderRadius: BorderRadius.circular(2),
                            boxShadow: [
                              BoxShadow(color: _pink.withValues(alpha: 0.6), blurRadius: 6),
                            ],
                          ),
                        ),
                      ),
                    ]),
                  );
                }),
              ),

            // "Swipe up" hint on first open.
            if (_posts.length > 1 && _index < _posts.length - 1)
              Positioned(
                bottom: MediaQuery.of(context).padding.bottom + 14,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 400),
                    opacity: _showHint ? 1 : 0,
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.keyboard_arrow_up_rounded, color: Colors.white70, size: 26),
                        Text('Swipe up for more',
                            style: TextStyle(
                                color: Colors.white70,
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pageFor(int i, bool isGuest, double topPad) {
    final row = _posts[i];
    final id = _id(row);
    final full = _full[id];
    final ready = full != null || _failed.contains(id) || id.isEmpty;
    final post = full ?? row;
    final width = MediaQuery.sizeOf(context).width;
    final mq = MediaQuery.of(context);
    final room = mq.size.height - topPad - 48 - mq.padding.bottom - 24;
    final cardH = ((width - 24) * 7 / 5 + 12).clamp(200.0, room < 200 ? 200.0 : room);

    Widget card;
    if (!ready) {
      final t = _thumb(row);
      card = ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(fit: StackFit.expand, children: [
          if (t.isNotEmpty)
            CachedNetworkImage(imageUrl: t, fit: BoxFit.cover)
          else
            Container(color: const Color(0xFF141022)),
          const Center(
              child: CircularProgressIndicator(color: _pink, strokeWidth: 2)),
        ]),
      );
    } else if (_isVideo(post)) {
      card = VideoFeedItem(
        key: ValueKey('pager_v_$id'),
        post: post,
        isGuest: isGuest,
        onDeleted: () => _removeAt(i),
      );
    } else {
      card = PhotoFeedItem(
        key: ValueKey('pager_p_$id'),
        post: post,
        isGuest: isGuest,
        isActive: i == _index,
        onDeleted: () => _removeAt(i),
      );
    }

    return Padding(
      padding: EdgeInsets.only(top: topPad + 48),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(height: cardH, child: card),
        ),
      ),
    );
  }

  Widget _glassCircle({required IconData icon, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.35),
          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
        ),
        child: Icon(icon, color: Colors.white, size: 17),
      ),
    );
  }
}
