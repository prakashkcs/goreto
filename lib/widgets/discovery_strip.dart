import 'package:flutter/material.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';

/// Horizontal discovery strip — shows "People you may know" or "Nearby friends".
///
/// Used in the home feed between stories and posts.
class DiscoveryStrip extends StatefulWidget {
  /// 'users' | 'nearby' | 'creators'
  final String type;
  final String title;
  final IconData icon;
  final Color accentColor;

  const DiscoveryStrip({
    super.key,
    required this.type,
    required this.title,
    required this.icon,
    required this.accentColor,
  });

  /// Bump after a block / unblock so every strip reloads (a blocked person
  /// stayed in "People you may know" until the app restarted).
  static final ValueNotifier<int> reload = ValueNotifier<int>(0);

  @override
  State<DiscoveryStrip> createState() => _DiscoveryStripState();
}

class _DiscoveryStripState extends State<DiscoveryStrip> {
  final ApiService _api = ApiService();
  List<Map<String, dynamic>> _users = [];
  bool _loading = true;
  final Set<String> _followed = {};

  @override
  void initState() {
    super.initState();
    _load();
    DiscoveryStrip.reload.addListener(_load);
  }

  @override
  void dispose() {
    DiscoveryStrip.reload.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      List<dynamic> result;
      switch (widget.type) {
        case 'nearby':
          result = await _api.getRecommendedNearby();
        case 'creators':
          result = await _api.getRecommendedCreators(limit: 12);
        default:
          result = await _api.getRecommendedUsers(limit: 12);
      }
      if (mounted) {
        setState(() {
          _users = result
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _follow(String userId) async {
    if (_followed.contains(userId)) return;
    setState(() => _followed.add(userId));
    try {
      await _api.followUser(userId);
    } catch (_) {
      if (mounted) setState(() => _followed.remove(userId));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return _buildShimmer();
    }
    if (_users.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Section header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Container(
                  width: 26,
                  height: 26,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    gradient: LinearGradient(colors: [
                      widget.accentColor.withValues(alpha: 0.35),
                      widget.accentColor.withValues(alpha: 0.12),
                    ]),
                  ),
                  child: Icon(widget.icon, color: widget.accentColor, size: 15),
                ),
                const SizedBox(width: 9),
                Text(
                  widget.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: () => setState(() {
                    _users = [];
                    _loading = true;
                    _load();
                  }),
                  child: Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.05),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: Icon(Icons.refresh_rounded, color: widget.accentColor, size: 16),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Horizontal card list
          SizedBox(
            height: 176,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _users.length,
              itemBuilder: (_, i) => _buildCard(_users[i]),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _buildCard(Map<String, dynamic> user) {
    final uid = (user['id'] ?? '').toString();
    final name = (user['name'] ?? '').toString();
    final username = (user['username'] ?? '').toString();
    final avatar = (user['avatar'] ?? '').toString();
    final mutual = (user['mutual_count'] ?? 0) as num;
    final distKm = (user['distance_km'] ?? -1) as num;
    final place = (user['place'] ?? user['location'] ?? '').toString().trim();
    final age = (user['age'] ?? 0) as num;
    final rating = (user['rating'] ?? 0) as num;
    final isFollowed = _followed.contains(uid);
    // The backend only suggests people the viewer does not follow yet, so when
    // it says they already follow the viewer this is a follow-back, not a
    // cold follow. Once tapped, "Following" wins over both labels.
    final followsMe = user['follows_me'] == true || user['follows_me'] == 1;

    String subtitle = '';
    if (distKm >= 0) {
      // 1) Distance — only present when the user shares their distance.
      subtitle = distKm < 1 ? 'Less than 1 km' : '${distKm.toStringAsFixed(1)} km away';
    } else if (widget.type == 'users') {
      // People you may know: 2) place, otherwise 3) age + rating.
      if (place.isNotEmpty) {
        subtitle = place;
      } else {
        final parts = <String>[];
        if (age > 0) parts.add('$age yrs');
        if (rating > 0) parts.add('★ ${rating.toStringAsFixed(1)}');
        subtitle = parts.join('  ·  ');
      }
    } else if (mutual > 0) {
      subtitle = '$mutual mutual ${mutual == 1 ? 'friend' : 'friends'}';
    } else if (user.containsKey('followers_count')) {
      final fc = (user['followers_count'] as num).toInt();
      subtitle = fc > 0 ? '$fc follower${fc == 1 ? '' : 's'}' : '';
    }

    final IconData subIcon = distKm >= 0
        ? Icons.near_me_rounded
        : (widget.type == 'users' && place.isNotEmpty
            ? Icons.location_on_rounded
            : (mutual > 0 ? Icons.people_alt_rounded : Icons.auto_awesome_rounded));
    final accent = widget.accentColor;

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ProfileScreen(userId: uid)),
      ),
      child: Container(
        width: 122,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF15111F),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: Stack(
            children: [
              // Soft colour band behind the photo.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 52,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [accent.withValues(alpha: 0.35), const Color(0xFFD946EF).withValues(alpha: 0.12)],
                    ),
                  ),
                ),
              ),
              // Dismiss.
              Positioned(
                top: 4,
                right: 4,
                child: GestureDetector(
                  onTap: () {
                    FeedbackFx.play(Fx.close);
                    setState(() => _users.removeWhere((u) => (u['id'] ?? '').toString() == uid));
                  },
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black.withValues(alpha: 0.35),
                    ),
                    child: const Icon(Icons.close_rounded, color: Colors.white70, size: 13),
                  ),
                ),
              ),
              Column(
                children: [
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(2.2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [accent, const Color(0xFFD946EF)]),
                      boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.35), blurRadius: 10)],
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF15111F)),
                      child: ProfileAvatar(url: avatar, size: 56, gender: user['gender']),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      name.isNotEmpty ? name : '@$username',
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3, left: 6, right: 6),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(subIcon, color: accent.withValues(alpha: 0.9), size: 10),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              subtitle,
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 10, fontWeight: FontWeight.w600),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 11),
                    child: GestureDetector(
                      onTap: isFollowed
                          ? null
                          : () {
                              FeedbackFx.play(Fx.pop);
                              _follow(uid);
                            },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        height: 29,
                        decoration: BoxDecoration(
                          gradient: isFollowed
                              ? null
                              : const LinearGradient(colors: [Color(0xFFFF007F), Color(0xFFD946EF)]),
                          color: isFollowed ? Colors.white.withValues(alpha: 0.07) : null,
                          borderRadius: BorderRadius.circular(12),
                          border: isFollowed ? Border.all(color: Colors.white.withValues(alpha: 0.15)) : null,
                          boxShadow: isFollowed
                              ? null
                              : [BoxShadow(color: const Color(0xFFFF007F).withValues(alpha: 0.3), blurRadius: 10, spreadRadius: -3)],
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(isFollowed ? Icons.check_rounded : Icons.person_add_alt_1_rounded,
                                color: isFollowed ? Colors.white54 : Colors.white, size: 13),
                            const SizedBox(width: 4),
                            Text(
                              isFollowed ? 'Following' : (followsMe ? 'Follow back' : 'Follow'),
                              style: TextStyle(
                                color: isFollowed ? Colors.white54 : Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildShimmer() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: SizedBox(
        height: 176,
        child: ListView.builder(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: 5,
          itemBuilder: (_, __) => Container(
            width: 122,
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: const Color(0xFF15111F),
              borderRadius: BorderRadius.circular(18),
            ),
          ),
        ),
      ),
    );
  }
}
