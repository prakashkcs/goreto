import 'dart:io';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:love_vibe_pro/models/user_profile.dart';
import 'package:love_vibe_pro/screens/profile/widgets/social_links_row.dart';
import 'package:love_vibe_pro/screens/match/proposals_screen.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/full_screen_photo_viewer.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/widgets/gifter_badge.dart';

/// Profile header with cover photo, avatar, bio, and action buttons
/// Fixed: No overflow, uses Wrap for buttons, handles nulls properly
class ProfileHeader extends StatelessWidget {
  final UserProfile profile;
  final VoidCallback? onEditCover;
  final VoidCallback? onEditAvatar;
  final VoidCallback? onEditBio;
  final VoidCallback? onFollow;
  final VoidCallback? onSubscribe;
  final VoidCallback? onInbox;
  final VoidCallback? onLogout;
  final VoidCallback? onFollowersTap;
  final VoidCallback? onFollowingTap;
  final bool isFollowLoading;
  final bool isSubscribeLoading;
  final bool ratingReady;

  /// Under the name on someone else's profile: "Online" / "Active 5m ago".
  /// Null hides it (own profile, unknown, or hidden by their privacy).
  final String? presenceText;
  final bool presenceOnline;
  // Cross-gender proposal: show a "Send Proposal" button when viewing an
  // opposite-gender profile.
  final bool showSendProposal;
  final VoidCallback? onSendProposal;
  // When true, the profile avatar shows a red LIVE ring + "LIVE" label and
  // tapping it joins the user's live stream.
  final bool isLive;
  final VoidCallback? onLiveTap;

  const ProfileHeader({
    super.key,
    required this.profile,
    this.presenceText,
    this.presenceOnline = false,
    this.onEditCover,
    this.onEditAvatar,
    this.onEditBio,
    this.onFollow,
    this.onSubscribe,
    this.onInbox,
    this.onLogout,
    this.onFollowersTap,
    this.onFollowingTap,
    this.isFollowLoading = false,
    this.isSubscribeLoading = false,
    this.ratingReady = true,
    this.showSendProposal = false,
    this.onSendProposal,
    this.isLive = false,
    this.onLiveTap,
  });

  @override
  Widget build(BuildContext context) {
    final String avatarUrl =
        profile.avatar.isNotEmpty ? profile.avatar : profile.profilePicUrl;
    final String coverUrl =
        profile.cover.isNotEmpty ? profile.cover : profile.coverPicUrl;

    return Column(
      children: [
        // Cover Photo + Avatar — LayoutBuilder lets us extend the Stack's
        // hit-test bounds to include the full avatar so the pencil button is
        // always tappable (Positioned(bottom:-52) put the pencil outside the
        // old Stack's bounds, silently swallowing taps).
        LayoutBuilder(
          builder: (context, constraints) {
            final coverHeight = constraints.maxWidth * 9.0 / 16.0;
            // Avatar total radius: CircleAvatar(52) + inner padding(2) + outer padding(4) = 58
            const double avatarOuterRadius = 58.0;

            return SizedBox(
              height: coverHeight + avatarOuterRadius,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // ── Cover image ──────────────────────────────────────
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: coverHeight,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(30),
                      ),
                      // Tap the cover to see it full screen (own or others').
                      child: GestureDetector(
                        onTap: coverUrl.startsWith('http')
                            ? () => FullScreenPhotoViewer.open(context, coverUrl)
                            : null,
                        child: Container(
                        width: double.infinity,
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            colors: [Color(0xFF1A1A2E), Color(0xFF16213E)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                        ),
                        child: coverUrl.isNotEmpty
                            ? (coverUrl.startsWith('http')
                                ? CachedNetworkImage(
                                    imageUrl: coverUrl,
                                    fit: BoxFit.cover,
                                    memCacheWidth: 900,
                                    errorWidget: (_, __, ___) =>
                                        _buildCoverPlaceholder(),
                                  )
                                : Image.file(File(coverUrl), fit: BoxFit.cover))
                            : _buildCoverPlaceholder(),
                      ),
                      ),
                    ),
                  ),

                  // ── Dark overlay (cover only) ─────────────────────────
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: coverHeight,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: const BorderRadius.vertical(
                            bottom: Radius.circular(30),
                          ),
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.45, 1.0],
                            colors: [
                              Colors.black.withValues(alpha: 0.30),
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.85),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // ── Cover edit button ────────────────────────────────
                  // Bottom-right of the cover: the top corners hold the
                  // back / viewers / edit / logout icons.
                  if (profile.isOwnProfile && !Platform.isIOS)
                    Positioned(
                      top: coverHeight - 46,
                      right: 12,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: onEditCover,
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.60),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: const Color(0xFFFF007F)
                                  .withValues(alpha: 0.85),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFFFF007F)
                                    .withValues(alpha: 0.4),
                                blurRadius: 10,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: const Icon(
                            Icons.camera_alt_rounded,
                            color: Colors.white,
                            size: 17,
                          ),
                        ),
                      ),
                    ),

                  // ── Avatar — Positioned(bottom:0) keeps it fully within
                  //    Stack bounds so every tap is hit-testable.
                  //    bottom:0 → avatar bottom = Stack bottom = coverHeight+58
                  //    avatar top = coverHeight+58-116 = coverHeight-58
                  //    → avatar is centred on the cover's bottom edge ✓
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: Center(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: profile.isOwnProfile
                            ? onEditAvatar
                            : (isLive
                                ? onLiveTap
                                : (avatarUrl.isNotEmpty && avatarUrl.startsWith('http')
                                    ? () => FullScreenPhotoViewer.open(context, avatarUrl)
                                    : null)),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            // Rotating neon ring (red when the user is live).
                            _AvatarRing(
                              live: isLive,
                              child: Container(
                                padding: const EdgeInsets.all(3),
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black,
                                ),
                                child: _buildAvatar(avatarUrl),
                              ),
                            ),
                            if (profile.isOwnProfile)
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  width: 32,
                                  height: 32,
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [Color(0xFFFF007F), Color(0xFFD946EF)],
                                    ),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                        color: Colors.black, width: 3),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFFFF007F)
                                            .withValues(alpha: 0.5),
                                        blurRadius: 8,
                                      ),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.photo_camera_rounded,
                                    color: Colors.white,
                                    size: 15,
                                  ),
                                ),
                              ),
                            // LIVE label pill at the bottom-center of the avatar
                            if (isLive)
                              Positioned(
                                bottom: -7,
                                left: 0,
                                right: 0,
                                child: Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 9, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFF1744),
                                      borderRadius: BorderRadius.circular(9),
                                      border: Border.all(
                                          color: Colors.black, width: 1.5),
                                      boxShadow: [
                                        BoxShadow(
                                          color: const Color(0xFFFF1744)
                                              .withValues(alpha: 0.6),
                                          blurRadius: 8,
                                        ),
                                      ],
                                    ),
                                    child: const Text(
                                      'LIVE',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.6,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),

        // Name & Username
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            profile.name.isNotEmpty ? profile.name : 'User',
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 25,
              fontWeight: FontWeight.w900,
              letterSpacing: -0.3,
              shadows: [Shadow(color: Color(0x88FF007F), blurRadius: 18)],
            ),
          ),
        ),
        if (profile.username != null && profile.username!.isNotEmpty) ...[
          const SizedBox(height: 3),
          ShaderMask(
            shaderCallback: (r) => const LinearGradient(
              colors: [Color(0xFFFF4FA3), Color(0xFF7DD3FC)],
            ).createShader(r),
            child: Text(
              profile.username!.startsWith('@') ? profile.username! : '@${profile.username!}',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
        if (presenceText != null) ...[
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              color: (presenceOnline ? const Color(0xFF22C55E) : Colors.white).withValues(alpha: 0.08),
              border: Border.all(
                  color: (presenceOnline ? const Color(0xFF22C55E) : Colors.white).withValues(alpha: 0.25)),
            ),
            child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: presenceOnline ? const Color(0xFF22C55E) : Colors.white38,
                  boxShadow: presenceOnline
                      ? [BoxShadow(color: const Color(0xFF22C55E).withValues(alpha: 0.7), blurRadius: 6)]
                      : null,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                presenceText!,
                style: TextStyle(
                  color: presenceOnline ? const Color(0xFF22C55E) : Colors.white.withValues(alpha: 0.55),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          ),
        ],

        const SizedBox(height: 12),

        // Compact Info Bar (Location, Rating, Proposals, Income)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              // Gender on other people's profiles.
              if (!profile.isOwnProfile && profile.gender.toLowerCase() == 'female')
                _buildCompactBadge(Icons.female_rounded, 'Female', const Color(0xFFFF4FA3))
              else if (!profile.isOwnProfile && profile.gender.toLowerCase() == 'male')
                _buildCompactBadge(Icons.male_rounded, 'Male', const Color(0xFF3B9BFF)),
              if (profile.age > 0)
                _buildCompactBadge(
                  Icons.cake_rounded,
                  '${profile.age}',
                  const Color(0xFFFFB020),
                ),
              if (profile.location.isNotEmpty)
                _buildCompactBadge(
                  Icons.location_on,
                  profile.location,
                  const Color(0xFF00E5FF),
                ),
              _buildCompactBadge(
                Icons.star_rounded,
                ratingReady ? profile.rating.toStringAsFixed(1) : '--',
                const Color(0xFFFFD700),
              ),
              // Daily streak — visible to all viewers when active.
              if (profile.streak > 0)
                _buildCompactBadge(
                  Icons.local_fire_department_rounded,
                  '${profile.streak}',
                  const Color(0xFFFF6B35),
                ),
              // Chat streak — shows once it has started (admin threshold).
              if (profile.chatStreak > 0)
                _buildCompactBadge(
                  Icons.forum_rounded,
                  '${profile.chatStreak}',
                  const Color(0xFF22D3EE),
                ),
              if (profile.isOwnProfile)
                _ProposalBadge(
                  proposalsCount: profile.proposalsCount,
                  buildCompactBadge: _buildCompactBadge,
                )
              // Visited profile: show how many proposals this user has received.
              else if (profile.proposalsCount > 0)
                _buildCompactBadge(
                  Icons.favorite_rounded,
                  '${profile.proposalsCount}',
                  const Color(0xFFFF007F),
                ),
              if (profile.income > 0 &&
                  (profile.incomeStatus == 'verified' ||
                      profile.incomeStatus == 'approved'))
                _buildIncomeBadge(profile.income, true),
              if (profile.gifterLevel > 0)
                GifterBadge(
                  level: profile.gifterLevel,
                  size: GifterBadgeSize.pill,
                  animated: true,
                ),
            ],
          ),
        ),

        // Remaining time before the daily streak breaks (own profile only).
        if (profile.isOwnProfile &&
            profile.streak > 0 &&
            profile.streakSecondsLeft > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                color: const Color(0xFFFF6B35).withValues(alpha: 0.10),
                border: Border.all(color: const Color(0xFFFF6B35).withValues(alpha: 0.25)),
              ),
              child: Text(
                '🔥 Streak resets in ${_fmtStreakLeft(profile.streakSecondsLeft)}',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 11.5),
              ),
            ),
          ),

        const SizedBox(height: 16),

        // Public Relationship Badge
        _buildRelationshipBadge(context),

        // Bio
        if (profile.bio.isNotEmpty || profile.isOwnProfile)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: GestureDetector(
              onTap: profile.isOwnProfile ? onEditBio : null,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  color: Colors.white.withValues(alpha: 0.04),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
                ),
                child: profile.bio.isNotEmpty
                    ? Text(
                        profile.bio,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 13.5,
                          height: 1.45,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.edit_note_rounded, color: Color(0xFFFF4FA3), size: 18),
                          const SizedBox(width: 6),
                          Text('Add a bio so people know you',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 13)),
                        ],
                      ),
              ),
            ),
          ),

        const SizedBox(height: 16),

        // Stats — three glass cards
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(
            children: [
              Expanded(
                child: _statCard(
                  _formatCount(profile.followersCount),
                  'Followers',
                  const [Color(0xFFFF007F), Color(0xFFFF6FB5)],
                  onFollowersTap,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statCard(
                  _formatCount(profile.followingCount),
                  'Following',
                  const [Color(0xFF8B5CF6), Color(0xFFD946EF)],
                  onFollowingTap,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _statCard(
                  _formatCount(profile.postsCount),
                  'Posts',
                  const [Color(0xFF06B6D4), Color(0xFF7DD3FC)],
                  null,
                ),
              ),
            ],
          ),
        ),

        // Social Links Row
        const SizedBox(height: 10),
        SocialLinksRow(links: profile.socialLinks),

        // Mutual friends row (only on others' profiles)
        if (!profile.isOwnProfile && profile.mutualCount > 0)
          _buildMutualFriendsRow(context, profile),

        // Own profile has no action buttons here: no gap for them.
        SizedBox(height: profile.isOwnProfile ? 0 : 8),

        // Action Buttons - Using Wrap to prevent overflow
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          // Own profile: Edit / Logout / profile viewers are small icons at the
          // top of the screen (profile_screen.dart), not big buttons here.
          child: profile.isOwnProfile
              ? const SizedBox.shrink()
              : Builder(builder: (context) {
                  final followLabel = (profile.isFollowing && profile.isFollowedBy)
                      ? 'Friends'
                      : (profile.isFollowing
                          ? 'Following'
                          : (profile.isFollowedBy ? 'Follow back' : 'Follow'));
                  final followIcon = profile.isFollowing
                      ? (profile.isFollowedBy ? Icons.people_rounded : Icons.check_rounded)
                      : Icons.person_add_alt_1_rounded;
                  return Row(
                    children: [
                      // Primary: Send Proposal (cross-gender) or Follow.
                      Expanded(
                        flex: 5,
                        child: showSendProposal
                            ? _pillBtn(
                                label: 'Send proposal',
                                icon: Icons.favorite_rounded,
                                colors: const [Color(0xFFFF2D55), Color(0xFFFF007F)],
                                onTap: onSendProposal,
                              )
                            : _pillBtn(
                                label: followLabel,
                                icon: followIcon,
                                colors: profile.isFollowing
                                    ? null
                                    : const [Color(0xFFFF007F), Color(0xFFD946EF)],
                                onTap: onFollow,
                                loading: isFollowLoading,
                              ),
                      ),
                      // Proposal is primary and there is no Subscribe: Follow
                      // takes the middle spot.
                      if (showSendProposal && !profile.hasSubscriptionPlan) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 4,
                          child: _pillBtn(
                            label: followLabel,
                            icon: followIcon,
                            colors: profile.isFollowing ? null : const [Color(0xFF3B82F6), Color(0xFF06B6D4)],
                            onTap: onFollow,
                            loading: isFollowLoading,
                          ),
                        ),
                      ],
                      // Subscribe only for creators who have a plan.
                      if (profile.hasSubscriptionPlan) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 5,
                          child: _pillBtn(
                            label: profile.isSubscribed ? 'Subscribed' : 'Subscribe',
                            icon: profile.isSubscribed ? Icons.verified_rounded : Icons.workspace_premium_rounded,
                            colors: profile.isSubscribed
                                ? null
                                : const [Color(0xFFFFC83D), Color(0xFFFF8A00)],
                            darkText: !profile.isSubscribed,
                            onTap: onSubscribe,
                            loading: isSubscribeLoading,
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      // Inbox
                      GestureDetector(
                        onTap: onInbox,
                        child: Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            color: Colors.white.withValues(alpha: 0.06),
                            border: Border.all(color: const Color(0xFFD946EF).withValues(alpha: 0.45)),
                          ),
                          child: const Icon(Icons.chat_bubble_rounded, color: Color(0xFFD946EF), size: 20),
                        ),
                      ),
                    ],
                  );
                }),
        ),

        SizedBox(height: profile.isOwnProfile ? 0 : 16),

        // Match Profile Details underneath actions
        _buildMatchInfo(),

        const SizedBox(height: 4),
      ],
    );
  }

  Widget _buildMatchInfo() {
    if (profile.interests.isEmpty &&
        profile.lookingFor.isEmpty &&
        profile.qualities.isEmpty) {
      return const SizedBox.shrink();
    }
    return MatchInfoSection(profile: profile);
  }

  Widget _buildCoverPlaceholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF1A1A2E), Color(0xFF16213E)],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.image,
          color: Colors.white.withValues(alpha: 0.1),
          size: 60,
        ),
      ),
    );
  }

  Widget _buildAvatar(String avatarUrl) {
    if (avatarUrl.trim().isEmpty) {
      return DefaultAvatar.of(size: 104, gender: profile.gender);
    }
    return CircleAvatar(
      radius: 52,
      backgroundColor: const Color(0xFF1A1A1A),
      backgroundImage: avatarUrl.isNotEmpty
          ? (avatarUrl.startsWith('http')
              ? CachedNetworkImageProvider(avatarUrl)
              : null)
          : null,
      child: avatarUrl.isEmpty
          ? const Icon(Icons.person, color: Colors.white54, size: 40)
          : (!avatarUrl.startsWith('http')
              ? ClipOval(
                  child: Image.file(
                    File(avatarUrl),
                    width: 104,
                    height: 104,
                    fit: BoxFit.cover,
                  ),
                )
              : null),
    );
  }

  String _formatCount(int count) {
    if (count >= 1000000) {
      return '${(count / 1000000).toStringAsFixed(1)}M';
    } else if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}K';
    }
    return count.toString();
  }

  Widget _buildMutualFriendsRow(BuildContext context, UserProfile profile) {
    final friends = profile.mutualFriends;
    final count = profile.mutualCount;
    final extra = count - friends.length; // extra count beyond shown avatars
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Row(
        children: [
          // Stacked avatars (max 4)
          SizedBox(
            height: 28,
            width: (friends.take(4).length * 20 + 8).toDouble().clamp(28, 92),
            child: Stack(
              children: [
                for (int i = 0; i < friends.take(4).length; i++)
                  Positioned(
                    left: i * 20.0,
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFF0D0D1A), width: 1.5),
                      ),
                      child: ClipOval(
                        child: () {
                          final av = (friends[i]['avatar'] ?? '').toString();
                          return av.isNotEmpty && av.startsWith('http')
                              ? CachedNetworkImage(imageUrl: av, fit: BoxFit.cover)
                              : DefaultAvatar.of(size: 28, gender: friends[i]['gender']);
                        }(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: () {
                // Could navigate to a mutual friends list screen
              },
              child: RichText(
                text: TextSpan(
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                  children: [
                    if (friends.isNotEmpty)
                      TextSpan(
                        text: (friends[0]['name'] ?? '').toString().split(' ').first,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontWeight: FontWeight.w600),
                      ),
                    if (friends.length >= 2) ...[
                      const TextSpan(text: ', '),
                      TextSpan(
                        text: (friends[1]['name'] ?? '').toString().split(' ').first,
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontWeight: FontWeight.w600),
                      ),
                    ],
                    TextSpan(
                      text: extra > 0
                          ? ' and $extra other${extra == 1 ? '' : 's'} follow them too'
                          : count == 1
                              ? ' follows them too'
                              : ' follow them too',
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Rounded action button: gradient when [colors] is set, glass otherwise.
  Widget _pillBtn({
    required String label,
    required IconData icon,
    List<Color>? colors,
    VoidCallback? onTap,
    bool loading = false,
    bool darkText = false,
  }) {
    final fg = colors == null ? Colors.white : (darkText ? const Color(0xFF2A1700) : Colors.white);
    return GestureDetector(
      onTap: loading ? null : onTap,
      child: Container(
        height: 46,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: colors == null ? null : LinearGradient(colors: colors),
          color: colors == null ? Colors.white.withValues(alpha: 0.07) : null,
          border: colors == null ? Border.all(color: Colors.white.withValues(alpha: 0.18)) : null,
          boxShadow: colors == null
              ? null
              : [BoxShadow(color: colors.first.withValues(alpha: 0.4), blurRadius: 16, spreadRadius: -5)],
        ),
        child: loading
            ? Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                ),
              )
            : Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: fg, size: 17),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: TextStyle(color: fg, fontSize: 13.5, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _statCard(String value, String label, List<Color> colors, VoidCallback? onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [colors.first.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0.03)],
          ),
          border: Border.all(color: colors.first.withValues(alpha: 0.28)),
        ),
        child: Column(
          children: [
            ShaderMask(
              shaderCallback: (r) => LinearGradient(colors: colors).createShader(r),
              child: Text(
                value,
                style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w900, height: 1.1),
              ),
            ),
            const SizedBox(height: 3),
            Text(label,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6), fontSize: 11, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildCompactBadge(
    IconData icon,
    String label,
    Color color, {
    bool isVerified = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0.06)],
        ),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (isVerified) ...[
            const SizedBox(width: 4),
            const Icon(Icons.verified, color: Color(0xFF00E5FF), size: 14),
          ],
        ],
      ),
    );
  }

  Widget _buildIncomeBadge(double income, bool isVerified) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E2A),
        borderRadius: BorderRadius.circular(25),
        border: Border.all(
          color: isVerified
              ? const Color(0xFF00E5FF).withValues(alpha: 0.5)
              : const Color(0xFF00E5FF).withValues(alpha: 0.3),
        ),
        boxShadow: isVerified
            ? [
                BoxShadow(
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                  blurRadius: 10,
                  spreadRadius: 1,
                ),
              ]
            : [],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.account_balance_wallet,
            color: Color(0xFF00E5FF),
            size: 16,
          ),
          const SizedBox(width: 4),
          Text(
            'Npr. ${income.toStringAsFixed(0)}/mo',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.95),
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (isVerified) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0xFF00E5FF).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.3),
                ),
              ),
              child: const Row(
                children: [
                  Icon(Icons.verified, color: Color(0xFF00E5FF), size: 12),
                  SizedBox(width: 3),
                  Text(
                    'Verified',
                    style: TextStyle(
                      color: Color(0xFF00E5FF),
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRelationshipBadge(BuildContext context) {
    if (profile.publicPartner == null) return const SizedBox.shrink();

    final p = profile.publicPartner!;

    // Only show if BOTH sides have connected (mutual connection).
    // The backend should set both_connected=1 only when both users accepted.
    final bothConnected = p['both_connected'];
    bool isMutual = false;
    if (bothConnected == null) {
      isMutual = true; // legacy: trust backend
    } else if (bothConnected is bool) {
      isMutual = bothConnected;
    } else {
      final s = bothConnected.toString().toLowerCase().trim();
      isMutual = s == '1' || s == 'true';
    }
    if (!isMutual) return const SizedBox.shrink();

    // Resolve partner name — try every possible key the API might return
    final rawName = p['partner_name'] ??
        p['name'] ??
        p['username'] ??
        p['display_name'] ??
        p['full_name'] ??
        '';
    final partnerName =
        rawName.toString().trim().isNotEmpty ? rawName.toString().trim() : null;

    // Resolve partner avatar
    final partnerAvatar = p['partner_avatar'] ??
        p['avatar'] ??
        p['avatar_url'] ??
        p['profile_pic'];

    // Resolve partner id
    final partnerId = p['partner_id'] ?? p['user_id'] ?? p['id'];

    // Resolve partner gender from API
    final partnerGender = (p['partner_gender'] ?? p['gender'] ?? '')
        .toString()
        .toLowerCase()
        .trim();

    // Determine title based on PARTNER's gender (not owner's).
    // If partner is male → "He Is My King"
    // If partner is female → "She Is My Queen"
    // Default to "They" for non-binary/unknown
    final isPartnerMale = partnerGender == 'male' || partnerGender == 'm';
    final isPartnerFemale = partnerGender == 'female' || partnerGender == 'f';
    final String title;
    if (isPartnerMale) {
      title = "♛ He Is My King";
    } else if (isPartnerFemale) {
      title = "♚ She Is My Queen";
    } else {
      title = "💕 Connected With";
    }

    // Choose colors based on partner gender for consistent visual pairing
    final primaryColor = isPartnerMale
        ? const Color(0xFF00E5FF)
        : (isPartnerFemale ? const Color(0xFFFF007F) : const Color(0xFFD946EF));
    final shadowColor = primaryColor.withValues(alpha: 0.5);

    return InkWell(
      onTap: () {
        if (partnerId != null) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (p2_0) => ProfileScreen(userId: partnerId.toString()),
            ),
          );
        }
      },
      borderRadius: BorderRadius.circular(30),
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(30),
          border: Border.all(
              color: primaryColor.withValues(alpha: 0.3), width: 1.5),
          boxShadow: [
            BoxShadow(
              color: shadowColor,
              blurRadius: 15,
              spreadRadius: -5,
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: Colors.black26,
              backgroundImage: partnerAvatar != null &&
                      partnerAvatar.toString().startsWith('http')
                  ? CachedNetworkImageProvider(partnerAvatar)
                  : null,
              child: (partnerAvatar == null ||
                      !partnerAvatar.toString().startsWith('http'))
                  ? const Icon(Icons.favorite, size: 16, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: primaryColor,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.5,
                  ),
                ),
                Text(
                  "${partnerName ?? 'Partner'} ❤️",
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 6),
            Icon(Icons.favorite, color: primaryColor, size: 14),
          ],
        ),
      ),
    );
  }
}

class MatchInfoSection extends StatefulWidget {
  final UserProfile profile;

  const MatchInfoSection({super.key, required this.profile});

  @override
  State<MatchInfoSection> createState() => _MatchInfoSectionState();
}

class _MatchInfoSectionState extends State<MatchInfoSection> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    final List<Map<String, dynamic>> sections = [];
    if (widget.profile.lookingFor.isNotEmpty) {
      sections.add({
        'title': 'Looking For',
        'icon': Icons.search_rounded,
        'color': const Color(0xFF00E5FF),
        'items': widget.profile.lookingFor,
      });
    }
    if (widget.profile.interests.isNotEmpty) {
      sections.add({
        'title': 'Interests',
        'icon': Icons.local_fire_department,
        'color': const Color(0xFFFF007F),
        'items': widget.profile.interests,
      });
    }
    if (widget.profile.qualities.isNotEmpty) {
      sections.add({
        'title': 'Qualities',
        'icon': Icons.auto_awesome,
        'color': const Color(0xFFD946EF),
        'items': widget.profile.qualities,
      });
    }

    if (sections.isEmpty) return const SizedBox.shrink();

    if (_selectedIndex >= sections.length) _selectedIndex = 0;
    final currentSection = sections[_selectedIndex];
    final color = currentSection['color'] as Color;
    final items = currentSection['items'] as List<String>;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24.0),
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Left Column: Category Selectors
            SizedBox(
              width: 120,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: List.generate(sections.length, (index) {
                  final section = sections[index];
                  final isSelected = _selectedIndex == index;
                  final sectionColor = section['color'] as Color;

                  return GestureDetector(
                    onTap: () => setState(() => _selectedIndex = index),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? sectionColor.withValues(alpha: 0.1)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSelected
                              ? sectionColor.withValues(alpha: 0.5)
                              : Colors.white10,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            section['icon'] as IconData,
                            size: 14,
                            color: isSelected ? sectionColor : Colors.white38,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              section['title'] as String,
                              style: TextStyle(
                                color:
                                    isSelected ? Colors.white : Colors.white38,
                                fontSize: 11,
                                fontWeight: isSelected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }),
              ),
            ),
            const SizedBox(width: 16),
            // Divider
            Container(width: 1, color: Colors.white10),
            const SizedBox(width: 16),
            // Right Column: Elements List
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                child: Column(
                  key: ValueKey<int>(_selectedIndex),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: items.map((item) {
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 6.0),
                      child: Row(
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: color,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: color.withValues(alpha: 0.5),
                                  blurRadius: 4,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.8),
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Stateful widget for the proposals badge that fetches unread count
class _ProposalBadge extends StatefulWidget {
  final int proposalsCount;
  final Widget Function(IconData, String, Color, {bool isVerified})
      buildCompactBadge;

  const _ProposalBadge({
    required this.proposalsCount,
    required this.buildCompactBadge,
  });

  @override
  State<_ProposalBadge> createState() => _ProposalBadgeState();
}

class _ProposalBadgeState extends State<_ProposalBadge> {
  int _unreadCount = 0;

  @override
  void initState() {
    super.initState();
    _fetchBadgeCount();
  }

  Future<void> _fetchBadgeCount() async {
    try {
      final count = await ApiService().getProposalBadgeCount();
      if (mounted) setState(() => _unreadCount = count);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (p3_0) => const ProposalsScreen()),
        );
        _fetchBadgeCount();
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.buildCompactBadge(
            Icons.favorite_rounded,
            widget.proposalsCount.toString(),
            const Color(0xFFFF007F),
          ),
          if (_unreadCount > 0)
            Positioned(
              right: -4,
              top: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(
                  color: Colors.red,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.black, width: 1.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.red.withValues(alpha: 0.6),
                      blurRadius: 6,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: Text(
                  _unreadCount > 99 ? '99+' : '$_unreadCount',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Human-friendly remaining time for a streak countdown (e.g. "1d 3h", "5h 12m").
String _fmtStreakLeft(int seconds) {
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  if (h >= 24) {
    final d = h ~/ 24;
    final rh = h % 24;
    return rh > 0 ? '${d}d ${rh}h' : '${d}d';
  }
  if (h > 0) return m > 0 ? '${h}h ${m}m' : '${h}h';
  return '${m}m';
}

/// Slowly rotating neon ring around the profile photo (red / orange when
/// the user is live).
class _AvatarRing extends StatefulWidget {
  final bool live;
  final Widget child;
  const _AvatarRing({required this.live, required this.child});

  @override
  State<_AvatarRing> createState() => _AvatarRingState();
}

class _AvatarRingState extends State<_AvatarRing> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  )..repeat();

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.live
        ? const [Color(0xFFFF1744), Color(0xFFFF6D00), Color(0xFFFF1744)]
        : const [Color(0xFFFF007F), Color(0xFFD946EF), Color(0xFF00E5FF), Color(0xFFFF007F)];
    final glow = widget.live ? const Color(0xFFFF1744) : const Color(0xFFFF007F);
    return AnimatedBuilder(
      animation: _spin,
      builder: (_, child) => Container(
        padding: const EdgeInsets.all(3.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: SweepGradient(
            colors: colors,
            transform: GradientRotation(_spin.value * 6.283185307),
          ),
          boxShadow: [
            BoxShadow(color: glow.withValues(alpha: 0.45), blurRadius: 22, spreadRadius: 1),
            BoxShadow(color: const Color(0xFF00E5FF).withValues(alpha: 0.25), blurRadius: 28, spreadRadius: -6),
          ],
        ),
        child: child,
      ),
      child: widget.child,
    );
  }
}
