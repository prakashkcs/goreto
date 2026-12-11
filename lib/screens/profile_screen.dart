import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:love_vibe_pro/widgets/full_screen_photo_viewer.dart';
import 'package:share_plus/share_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:love_vibe_pro/models/user_profile.dart';
import 'package:love_vibe_pro/models/user_post.dart';
import 'package:love_vibe_pro/screens/profile/widgets/profile_header.dart';
import 'package:love_vibe_pro/screens/profile/follow_list_screen.dart';
import 'package:love_vibe_pro/models/collection.dart';
import 'package:love_vibe_pro/screens/profile/widgets/collections_strip.dart';
import 'package:love_vibe_pro/screens/profile/collection_detail_screen.dart';
import 'package:love_vibe_pro/screens/profile/create_collection_screen.dart';
import 'package:love_vibe_pro/screens/profile/widgets/posts_tabs.dart';
import 'package:love_vibe_pro/providers/auth_provider.dart';
import 'package:love_vibe_pro/services/sound_service.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/services/thumbnail_cache.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/screens/chat/chat_screen.dart';
import 'package:love_vibe_pro/screens/start_screen.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/config/app_env.dart';
import 'package:love_vibe_pro/screens/profile/user_reels_feed_screen.dart';
import 'package:love_vibe_pro/screens/profile/edit_profile_screen.dart';
import 'package:love_vibe_pro/screens/profile/widgets/profile_plans_sheet.dart';
import 'package:love_vibe_pro/widgets/manage_user_sheet.dart';
import 'package:love_vibe_pro/screens/live/live_room_screen.dart';
import 'package:love_vibe_pro/utils/date_util.dart';
import 'package:love_vibe_pro/screens/profile/profile_viewers_screen.dart';
import 'package:love_vibe_pro/screens/insights/creator_insights_screen.dart';
import 'package:love_vibe_pro/services/socket_service.dart';
import 'package:love_vibe_pro/widgets/creator_ui.dart' show GlassCircleButton;
import 'package:love_vibe_pro/widgets/guest_gate.dart';

/// Production-ready Profile Screen with real data, local persistence, and no UI overflow
class ProfileScreen extends StatefulWidget {
  final String? userId;

  /// Own profile shown as a bottom tab (nothing to pop): the small back
  /// arrow at the top calls this (Home switches to the feed tab).
  final VoidCallback? onBack;

  const ProfileScreen({super.key, this.userId, this.onBack});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

String _friendlyProfileError(Object e) {
  if (e is DioException) {
    final serverMsg = e.response?.data is Map
        ? e.response!.data['message']?.toString()
        : null;
    if (serverMsg != null && serverMsg.isNotEmpty) return serverMsg;
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Connection timed out. Please check your internet.';
    }
    return 'No internet connection.';
  }
  if (e is SocketException) return 'No internet connection.';
  return 'Something went wrong. Please try again.';
}

class _ProfileScreenState extends State<ProfileScreen> {
  final ScrollController _scrollController = ScrollController();
  final ProfileService _profileService = ProfileService.instance;
  final ApiService _apiService = ApiService();
  late Future<UserProfile> _profileFuture;

  // Data
  UserProfile? _profile;
  bool _liveRatingLoaded = false; // true once server data (not cache) has arrived
  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _profileGifts = [];
  List<Collection> _collections = [];

  // State
  String? _errorMessage;
  bool _isFollowLoading = false;
  final bool _isSubscribeLoading = false;
  bool _isOwnProfileView = true;
  String _targetUserId = '';
  String _viewerGender = ''; // current user's gender, for cross-gender proposal
  bool _isTargetUserLive = false;
  Map<String, dynamic>? _liveData;
  bool _loggingOut = false;

  void _shareProfile() {
    final profile = _profile;
    if (profile == null) return;
    final username = profile.username?.trim() ?? '';
    final url = username.isNotEmpty
        ? 'https://goreto.org/$username'
        : 'https://goreto.org/profile.php?id=${profile.id}';
    final name = username.isNotEmpty ? '@$username' : profile.name;
    SharePlus.instance.share(
      ShareParams(
        text: 'Check out $name on Goreto! $url',
        subject: '$name on Goreto',
      ),
    );
  }

  Future<void> _handleLogout() async {
    _loggingOut = true;
    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      await _profileService.clearCachedProfile();
      await auth.logout();
    } catch (_) {}

    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const StartScreen()),
      (route) => false,
    );
  }

  /// Signed out / guest: show the sign-in page, load nothing.
  bool _guest = false;

  @override
  void initState() {
    super.initState();
    _guest = !isSignedIn(context);
    if (_guest) {
      _profileFuture = Completer<UserProfile>().future;
      return;
    }
    final rawUserId = widget.userId;
    final isViewingOwnProfile =
        rawUserId == null || rawUserId.isEmpty || rawUserId == '0';
    // Opened with someone's id: treat as another person's profile until the
    // load confirms it is actually ours (it used to start as "own").
    _isOwnProfileView = isViewingOwnProfile;
    if (isViewingOwnProfile) {
      _profileService.getCachedProfile().then((cached) {
        if (cached != null && mounted && _profile == null) {
          setState(() => _profile = cached);
        }
      });
    }
    _profileFuture = _loadProfileData();
    // Load the viewer's own gender for the cross-gender proposal button.
    // Prefer the cached pref (set at signup); fall back to the current user's
    // own server profile for accounts created before gender was captured —
    // otherwise the "Send Proposal" button never appears for them.
    SharedPreferences.getInstance().then((p) async {
      var g = (p.getString('user_gender') ?? '').toLowerCase();
      if (g.isNotEmpty && mounted) setState(() => _viewerGender = g);
      try {
        final me = await _profileService.getMyProfile();
        final sg = me.gender.toLowerCase();
        if ((sg == 'male' || sg == 'female') && sg != g) {
          await p.setString('user_gender', sg);
          if (mounted) setState(() => _viewerGender = sg);
        }
      } catch (_) {}
    });
    // Listen for cache clears (e.g. from ProposalsScreen) to trigger a refresh
    _profileService.currentProfileNotifier.addListener(_onProfileChanged);
  }

  void _onProfileChanged() {
    // Skip refresh if we're in the middle of logging out — the cache clear
    // during logout sets the notifier to null, which would otherwise trigger
    // a spurious reload that throws an "Unauthenticated" exception.
    if (_loggingOut) return;
    // Only the viewer's OWN profile depends on that cache. Visited profiles
    // used to reload too, so every proposal action refreshed every profile in
    // the back stack at once (lag + stacked error dialogs eating Back taps).
    if (!_isOwnProfileView) return;
    // If the notifier has been cleared (set to null), it means we need fresh data
    if (_profileService.currentProfileNotifier.value == null && mounted) {
      _refreshProfileData();
    }
  }

  // -- Presence of the person whose profile this is (live, via socket) --
  String? _presenceUid;
  StreamSubscription<dynamic>? _presenceSub;
  Timer? _presenceTick;
  bool _peerOnline = false;
  DateTime? _peerLastSeen;

  void _watchPresence(String uid) {
    if (uid.isEmpty || uid == _presenceUid) return;
    _stopPresence();
    _presenceUid = uid;
    final socket = SocketService.instance;
    _presenceSub = socket.onOnlineStatus.listen((data) {
      if (!mounted || data['user_id']?.toString() != uid) return;
      final online = data['is_online'] == true;
      final raw = data['last_seen']?.toString();
      setState(() {
        _peerOnline = online;
        // null when they hide last seen (privacy): then nothing is shown.
        _peerLastSeen = online || raw == null ? null : DateUtil.parseServerTime(raw);
      });
    });
    socket.subscribeStatus(uid);
    // Keep "Active 5m ago" current while the profile stays open.
    _presenceTick = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted && !_peerOnline && _peerLastSeen != null) setState(() {});
    });
  }

  void _stopPresence() {
    _presenceSub?.cancel();
    _presenceTick?.cancel();
    if (_presenceUid != null) SocketService.instance.unsubscribeStatus(_presenceUid!);
    _presenceUid = null;
  }

  /// "Online", "Active 5m ago", ... or null (unknown / hidden).
  String? get _presenceText {
    if (_isOwnProfileView || _presenceUid == null) return null;
    if (_peerOnline) return 'Online';
    final ls = _peerLastSeen;
    if (ls == null) return null;
    final d = DateTime.now().difference(ls);
    if (d.inMinutes < 1) return 'Active just now';
    if (d.inHours < 1) return 'Active ${d.inMinutes}m ago';
    if (d.inDays < 1) return 'Active ${d.inHours}h ago';
    if (d.inDays == 1) return 'Active yesterday';
    if (d.inDays < 7) return 'Active ${d.inDays}d ago';
    if (d.inDays < 30) return 'Active ${d.inDays ~/ 7}w ago';
    return 'Active a while ago';
  }

  @override
  void dispose() {
    _stopPresence();
    _profileService.currentProfileNotifier.removeListener(_onProfileChanged);
    _scrollController.dispose();
    super.dispose();
  }

  /// Load profile + related resources once per explicit trigger.
  Future<UserProfile> _loadProfileData({bool forceRefresh = false}) async {
    final currentUserId = await _getCurrentUserId();

    // Treat null, empty, and "0" userId as "own profile"
    final rawUserId = widget.userId;
    final isUserIdValid =
        rawUserId != null && rawUserId.isNotEmpty && rawUserId != '0';

    final targetUserId = isUserIdValid ? rawUserId : currentUserId;
    final isOwnProfile = !isUserIdValid || rawUserId == currentUserId;

    _targetUserId = targetUserId;
    _isOwnProfileView = isOwnProfile;
    if (!isOwnProfile) _watchPresence(targetUserId);

    try {
      UserProfile profile;
      if (isOwnProfile) {
        // For own profile: if targetUserId is empty, getMyProfile will resolve from prefs.
        // Always force-refresh so live counts (received proposals, rating) come straight
        // from profile_v19.php instead of a stale SharedPreferences cache that may predate
        // those fields (otherwise the proposals badge stays stuck at 0).
        profile = await _profileService.getMyProfile(
          forceRefresh: true,
          userId: targetUserId.isNotEmpty ? targetUserId : null,
        );
      } else {
        // Always fetch fresh data when viewing another user's profile to avoid stale cache
        profile = await _profileService.getUserProfile(targetUserId,
            forceRefresh: true);
        // Track profile visit for other users
        _apiService.trackProfileVisit(targetUserId);
        _apiService.recordProfileView(targetUserId);
      }

      profile = profile.copyWith(isOwnProfile: isOwnProfile);

      // Render the profile header immediately once the primary profile is in.
      // Otherwise the screen sits on a blank spinner until ALL the secondary
      // calls below finish — which makes a deep-linked profile look like it
      // "never opened" on slow networks. Stats/posts/gifts fill in afterward.
      if (mounted && _profile == null) {
        setState(() {
          _profile = profile;
          _targetUserId = targetUserId;
        });
      }

      // Fetch live stats, quality, posts, collections, base URL, live status in parallel
      final parallelResults = await Future.wait([
        _apiService
            .getProfileStats(targetUserId)
            .catchError((_) => null), // [0]
        _apiService
            .fetchUserQuality(targetUserId)
            .catchError((_) => <String, dynamic>{}), // [1]
        _profileService
            .getUserPosts(
              userId: targetUserId,
              viewerId: currentUserId.isNotEmpty ? currentUserId : null,
            )
            .catchError((_) => <Map<String, dynamic>>[]), // [2]
        _apiService
            .fetchReceivedGifts(targetUserId)
            .catchError((_) => <Map<String, dynamic>>[]), // [3]
        AppEnv.getBaseUrlAsync(), // [4]
        _profileService
            .getCollections(userId: targetUserId)
            .catchError((_) => <Collection>[]), // [5]
        _apiService
            .getMatchProfile(targetUserId)
            .catchError((_) => null), // [6]
        _apiService
            .getProfileSocialLinks(targetUserId)
            .catchError((_) => null), // [7] dedicated social links endpoint
        if (!isOwnProfile)
          _apiService
              .getLiveUsers()
              .catchError((_) => <dynamic>[]), // [8]
      ]);

      final liveProfileStats = parallelResults[0] as Map<String, dynamic>?;
      final liveQualityStats = parallelResults[1] as Map<String, dynamic>;
      final posts = parallelResults[2] as List<Map<String, dynamic>>;
      final gifts = parallelResults[3] as List<Map<String, dynamic>>;
      final baseUrl = parallelResults[4] as String;
      final collections = parallelResults[5] as List<Collection>;
      final matchProfileStats = parallelResults[6] as Map<String, dynamic>?;
      final dedicatedSocialLinks = parallelResults[7] as Map<String, String>?;

      // Combine the standard stats with the new quality engine stats + match profile stats
      final combinedStats = {
        ...?liveProfileStats,
        ...liveQualityStats,
        ...?matchProfileStats,
      };

      // profile_v19.php is authoritative for the received-proposals badge.
      // The quality engine spreads its own scoring 'total_proposals' (often 0)
      // which would otherwise clobber the real count, so restore it explicitly.
      final authoritativeProposals =
          liveProfileStats?['total_proposals'] ?? profile.proposalsCount;
      combinedStats['total_proposals'] = authoritativeProposals;

      profile = _mergeProfileStats(
        profile,
        combinedStats,
        mergeFollowState: true,
      );

      // Social links: prefer the dedicated social_links.php endpoint result;
      // fall back to whatever profile_v19.php returned in combinedStats.
      final resolvedSocialLinks =
          (dedicatedSocialLinks != null && dedicatedSocialLinks.isNotEmpty)
              ? dedicatedSocialLinks
              : _extractSocialLinks(combinedStats);
      profile = _mergeSocialLinks(profile, resolvedSocialLinks);

      if (profile.cover.isNotEmpty && !profile.cover.startsWith('http')) {
        final fullCover = profile.cover.startsWith('/')
            ? '${baseUrl.replaceAll('/api/v1', '')}${profile.cover}'
            : '${baseUrl.replaceAll('/api/v1', '')}/${profile.cover}';
        profile = profile.copyWith(cover: fullCover, coverPicUrl: fullCover);
      }

      // Check if target user is currently live (result from parallel fetch)
      if (!isOwnProfile && parallelResults.length > 8) {
        final lives = parallelResults[8] as List<dynamic>? ?? [];
        Map<String, dynamic>? liveEntry;
        for (final l in lives) {
          if ((l['user_id'] ?? l['id'] ?? '').toString() == targetUserId) {
            liveEntry = Map<String, dynamic>.from(l as Map);
            break;
          }
        }
        if (mounted) {
          setState(() {
            _isTargetUserLive = liveEntry != null;
            _liveData = liveEntry;
          });
        }
      }

      if (mounted) {
        // Filter out reshared/reposted posts from profile display
        final originalPosts = posts.where((p) {
          final repostOf =
              int.tryParse((p['repost_of'] ?? '0').toString()) ?? 0;
          final isRepost = p['is_repost'] == 1 ||
              p['is_repost'] == true ||
              p['type'] == 'repost';
          return repostOf == 0 && !isRepost;
        }).toList();

        // Override postsCount with filtered (non-reposted) count
        profile = profile.copyWith(postsCount: originalPosts.length);

        // Preload thumbnails for video posts that don't have a stored thumbnail URL
        final reelUrlsToPreload = originalPosts
            .where((p) {
              final type = (p['type'] ?? '').toString().toLowerCase();
              return type == 'video' || type == 'reel';
            })
            .map((p) {
              final thumb = (p['thumbnail_url'] ?? '').toString().trim();
              if (thumb.isNotEmpty && thumb.startsWith('http')) return null;
              return (p['file_url'] ?? p['video_url'] ?? p['media_url'] ?? '')
                  .toString()
                  .trim();
            })
            .where((u) => u != null && u.isNotEmpty && u.startsWith('http'))
            .cast<String>()
            .toList();
        ThumbnailCache.instance.preload(reelUrlsToPreload);

        setState(() {
          _profile = profile;
          _posts = originalPosts;
          _profileGifts = gifts;
          _collections = collections;
          _errorMessage = null;
          _liveRatingLoaded = true;
        });
      }

      return profile;
    } catch (e) {
      final msg = _friendlyProfileError(e);

      // Auth/suspension errors originate from OUR token, not the visited user's
      // account. When viewing another user's profile, swallow these silently so
      // the viewer isn't shown a "Your account has been suspended" dialog and
      // doesn't get logged out.
      final isAuthError = msg.toLowerCase().contains('suspend') ||
          msg.toLowerCase().contains('unauthenticated') ||
          msg.toLowerCase().contains('not logged in') ||
          msg.toLowerCase().contains('authentication token');
      if (!isOwnProfile && isAuthError) {
        if (mounted) setState(() => _errorMessage = 'Unable to load profile');
        return UserProfile(id: '', name: '');
      }

      if (mounted && !_loggingOut) {
        setState(() {
          _errorMessage = msg;
        });
        if (!msg.contains('User not found')) {
          _showErrorDialog(msg);
        }
      }
      // During logout the token is intentionally cleared; suppress the
      // expected "Not logged in" error so the user isn't shown a confusing
      // dialog while the app navigates away.
      if (_loggingOut &&
          (msg.contains('Not logged in') ||
              msg.contains('Authentication token not found'))) {
        return UserProfile(id: '', name: '');
      }
      rethrow;
    }
  }

  bool _errorDialogOpen = false;

  /// Show a non-crashing error dialog with the backend message. Never stacks:
  /// repeated reload failures used to pile up dialogs that swallowed Back.
  void _showErrorDialog(String message) {
    if (_errorDialogOpen) return;
    _errorDialogOpen = true;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E1E),
        title: const Text(
          'Profile Error',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          message,
          style: TextStyle(color: Colors.white.withValues(alpha: 0.8)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK', style: TextStyle(color: Color(0xFFFF007F))),
          ),
        ],
      ),
    ).whenComplete(() => _errorDialogOpen = false);
  }

  UserProfile _mergeProfileStats(
    UserProfile source,
    Map<String, dynamic>? stats, {
    required bool mergeFollowState,
  }) {
    if (stats == null || stats.isEmpty) return source;

    int? pickInt(List<String> keys) {
      for (final key in keys) {
        final value = stats[key];
        if (value == null) continue;
        if (value is int) return value;
        if (value is num) return value.toInt();
        final parsed = int.tryParse(value.toString());
        if (parsed != null) return parsed;
      }
      return null;
    }

    bool? pickBool(List<String> keys) {
      for (final key in keys) {
        final value = stats[key];
        if (value == null) continue;
        if (value is bool) return value;
        if (value is num) return value.toInt() == 1;
        final normalized = value.toString().trim().toLowerCase();
        if (normalized == '1' || normalized == 'true' || normalized == 'yes') {
          return true;
        }
        if (normalized == '0' || normalized == 'false' || normalized == 'no') {
          return false;
        }
      }
      return null;
    }

    double? pickDouble(List<String> keys) {
      for (final key in keys) {
        final value = stats[key];
        if (value == null) continue;
        if (value is double) return value;
        if (value is num) return value.toDouble();
        final parsed = double.tryParse(value.toString());
        if (parsed != null) return parsed;
      }
      return null;
    }

    final followers = pickInt(['followers_count', 'followers']);
    final following = pickInt(['following_count', 'following']);
    final posts = pickInt(['posts_count', 'total_posts']);
    final proposals = pickInt(['total_proposals', 'proposals_count']);
    final rating = pickDouble(['rating']);
    final isFollowing = pickBool(['is_following']);
    final isFollowedBy = pickBool(['is_followed_by', 'follows_me']);

    // Extract match profile traits if present in live stats
    final income = pickDouble(['income']);
    final incomeStatus = stats['income_status']?.toString();

    // Helper to safely parse string-arrays from JSON
    List<String>? extractList(String key) {
      if (stats.containsKey(key) && stats[key] is List) {
        return (stats[key] as List).map((e) => e.toString()).toList();
      }
      return null;
    }

    final interests = extractList('interests');
    final lookingFor = extractList('looking_for');
    final qualities = extractList('qualities');

    return source.copyWith(
      followersCount: followers ?? source.followersCount,
      followingCount: following ?? source.followingCount,
      postsCount: posts ?? source.postsCount,
      proposalsCount: proposals ?? source.proposalsCount,
      rating: rating ?? source.rating,
      income: income ?? source.income,
      incomeStatus: incomeStatus ?? source.incomeStatus,
      interests: interests ?? source.interests,
      lookingFor: lookingFor ?? source.lookingFor,
      qualities: qualities ?? source.qualities,
      isFollowing: mergeFollowState
          ? (isFollowing ?? source.isFollowing)
          : source.isFollowing,
      isFollowedBy: isFollowedBy ?? source.isFollowedBy,
    );
  }

  UserProfile _mergeSocialLinks(
    UserProfile source,
    Map<String, String>? socialLinks,
  ) {
    if (socialLinks == null) return source;
    return source.copyWith(socialLinks: socialLinks);
  }

  Map<String, String>? _extractSocialLinks(Map<String, dynamic>? stats) {
    if (stats == null) return null;
    final raw = stats['social_links'];
    if (raw is! Map) return null;

    final out = <String, String>{};
    for (final entry in raw.entries) {
      final key = entry.key.toString().trim().toLowerCase();
      final value = entry.value?.toString().trim() ?? '';
      if (key.isNotEmpty && value.isNotEmpty) {
        out[key] = value;
      }
    }
    return out;
  }

  Future<void> _refreshProfileStatsFromApi() async {
    if (_profile == null || _targetUserId.isEmpty) return;

    final liveStats = await _apiService.getProfileStats(_targetUserId);
    if (liveStats == null || liveStats.isEmpty) return;

    if (!mounted) return;
    setState(() {
      var next = _mergeProfileStats(
        _profile!,
        liveStats,
        mergeFollowState: true,
      );
      next = _mergeSocialLinks(next, _extractSocialLinks(liveStats));
      _profile = next;
    });
  }

  Future<void> _refreshProfileData() async {
    final future = _loadProfileData(forceRefresh: true);
    setState(() {
      _profileFuture = future;
    });
    await future;
  }

  Future<void> _reloadGifts() async {
    if (_targetUserId.isEmpty) return;
    try {
      final gifts = await _apiService.fetchReceivedGifts(_targetUserId);
      if (mounted) setState(() => _profileGifts = gifts);
    } catch (_) {}
  }

  Future<String> _getCurrentUserId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('user_id') ?? '';
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // PROFILE EDITING (FULL SCREEN)
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  void _openEditScreen() async {
    if (_profile == null) return;

    UserProfile? updatedProfile;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => EditProfileScreen(
          currentProfile: _profile!,
          onSave: (p) => updatedProfile = p,
        ),
      ),
    );
    if (updatedProfile != null) {
      setState(() => _profile = updatedProfile);
    }
    if (saved == true) {
      await _refreshProfileData();
    }
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // ACTION BUTTONS
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  /// True when the viewer and target are opposite, known binary genders —
  /// the condition for offering the "Send Proposal" action.
  bool _isCrossGender(String viewer, String target) {
    final v = viewer.toLowerCase();
    final t = target.toLowerCase();
    if (v.isEmpty || t.isEmpty) return false;
    return (v == 'male' && t == 'female') || (v == 'female' && t == 'male');
  }

  Future<void> _handleSendProposal(UserProfile profile) async {
    SoundService().playTap();
    try {
      await _apiService.sendProposal(targetUserId: profile.id);
      if (mounted) {
        NeonToast.success(context, 'Proposal sent to ${profile.name}! 💖');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, _friendlyProfileError(e));
    }
  }

  Future<void> _handleFollow() async {
    if (_profile == null || _isOwnProfileView) return;

    SoundService().playTap();
    setState(() => _isFollowLoading = true);

    final wasFollowing = _profile!.isFollowing;
    final response = wasFollowing
        ? await _apiService.unfollowUser(_profile!.id)
        : await _apiService.followUser(_profile!.id);

    if (!mounted) return;

    if (response != null) {
      // If the follow API returned is_following directly, use it immediately
      // (no second round-trip needed). Fall back to a stats refresh otherwise.
      final followRaw = response['is_following'] ?? response['following'];
      if (followRaw != null) {
        final nowFollowing =
            followRaw == true || followRaw == 1 || followRaw.toString() == '1';
        setState(() {
          _profile = _profile!.copyWith(isFollowing: nowFollowing);
          _isFollowLoading = false;
        });
      } else {
        await _refreshProfileStatsFromApi();
        if (mounted) setState(() => _isFollowLoading = false);
      }

      _showSnackBar(
        wasFollowing ? 'Unfollowed' : 'Following!',
        type: NeonToastType.success,
      );
    } else {
      // Rollback the optimistic update that was implicit in wasFollowing
      _showSnackBar(
        'Failed to update follow status',
        type: NeonToastType.error,
      );
      if (mounted) setState(() => _isFollowLoading = false);
    }
  }

  Future<void> _handleSubscribe() async {
    SoundService().playTap();
    if (_profile == null || _isOwnProfileView) return;

    final creatorId = int.tryParse(_profile!.id) ?? 0;
    if (creatorId <= 0) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF111118),
      // Required for the sheet to size to its scroll-view content and not the
      // default ~half-screen cap — without it tall plan lists overflow.
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => ProfilePlansSheet(
        creatorId: creatorId,
        creatorName: _profile!.name,
        creatorAvatar: _profile!.profilePicUrl.isNotEmpty
            ? _profile!.profilePicUrl
            : _profile!.avatar,
        onSubscribed: () {
          Navigator.pop(ctx);
          _refreshProfileData();
        },
      ),
    );
  }

  void _handleInbox() {
    SoundService().playTap();
    if (_profile == null) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          userId: _profile!.id,
          userName: _profile!.name,
          userAvatar: _profile!.profilePicUrl,
        ),
      ),
    );
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // PROFILE EDITING (QUICK ACTIONS)
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  /// "Change" / "Remove" sheet for the profile or cover photo. Returns null
  /// when dismissed. Remove is only offered when a photo is set.
  Future<String?> _photoOptions({required bool cover}) {
    final p = _profile!;
    final hasPhoto = cover
        ? (p.cover.isNotEmpty || p.coverPicUrl.isNotEmpty)
        : (p.avatar.isNotEmpty || p.profilePicUrl.isNotEmpty);
    if (!hasPhoto) return Future.value('change');
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF15101F),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.visibility_rounded, color: Colors.white70),
              title: Text(cover ? 'View cover photo' : 'View profile photo',
                  style: const TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(ctx, 'view'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded, color: Color(0xFF00E5FF)),
              title: Text(cover ? 'Change cover photo' : 'Change profile photo',
                  style: const TextStyle(color: Colors.white)),
              onTap: () => Navigator.pop(ctx, 'change'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded, color: Color(0xFFFF4D6D)),
              title: Text(cover ? 'Remove cover photo' : 'Remove profile photo',
                  style: const TextStyle(color: Color(0xFFFF4D6D))),
              onTap: () => Navigator.pop(ctx, 'remove'),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _removePhoto({required bool cover}) async {
    final ok = await ProfileService.instance.removePhoto(cover: cover);
    if (!mounted) return;
    if (ok) {
      setState(() {
        _profile = cover
            ? _profile!.copyWith(cover: '', coverPicUrl: '')
            : _profile!.copyWith(avatar: '', profilePicUrl: '');
      });
      NeonToast.success(context, cover ? 'Cover photo removed' : 'Profile photo removed');
    } else {
      NeonToast.error(context, 'Could not remove the photo. Please try again.');
    }
  }

  Future<void> _handleUpdateAvatar() async {
    if (_profile == null || !_isOwnProfileView) return;

    final choice = await _photoOptions(cover: false);
    if (choice == null || !mounted) return;
    if (choice == 'remove') return _removePhoto(cover: false);
    if (choice == 'view') {
      final url = _profile!.profilePicUrl.isNotEmpty ? _profile!.profilePicUrl : _profile!.avatar;
      if (url.startsWith('http')) FullScreenPhotoViewer.open(context, url);
      return;
    }

    final pickedFile = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 80,
    );

    if (pickedFile == null || !mounted) return;

    // Crop square (1:1) to match the round avatar so nothing is cut off
    // top/bottom when it's displayed in the circular frame.
    final croppedFile = await ImageCropper().cropImage(
      sourcePath: pickedFile.path,
      aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1),
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Crop Profile Photo',
          lockAspectRatio: true,
          toolbarColor: const Color(0xFF111118),
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: const Color(0xFFFF007F),
          hideBottomControls: true,
        ),
        IOSUiSettings(
          title: 'Crop Profile Photo',
          aspectRatioLockEnabled: true,
        ),
      ],
    );
    if (croppedFile == null || !mounted) return;

    final file = File(croppedFile.path);

    // Show loading toast
    NeonToast.show(
      context,
      'Uploading profile picture...',
      type: NeonToastType.info,
    );

    try {
      final url = await ProfileService.instance.uploadAvatar(file);

      if (url != null && url.isNotEmpty) {
        // Optimistic UI update
        setState(() {
          _profile = _profile!.copyWith(avatar: url, profilePicUrl: url);
        });

        // Cache the updated profile
        final cached = await ProfileService.instance.getCachedProfile();
        if (cached != null) {
          await ProfileService.instance.cacheProfile(
            cached.copyWith(avatar: url, profilePicUrl: url),
          );
        }

        // The server adds the photo to the Photos tab (upload_avatar/cover.php).

        if (mounted) NeonToast.success(context, 'Profile picture updated!');
      } else {
        throw Exception('Upload failed');
      }
    } catch (e) {
      if (mounted) {
        NeonToast.error(context, _friendlyProfileError(e));
      }
    }
  }

  Future<void> _handleUpdateCover() async {
    if (_profile == null || !_isOwnProfileView) return;

    final choice = await _photoOptions(cover: true);
    if (choice == null || !mounted) return;
    if (choice == 'remove') return _removePhoto(cover: true);
    if (choice == 'view') {
      final url = _profile!.cover.isNotEmpty ? _profile!.cover : _profile!.coverPicUrl;
      if (url.startsWith('http')) FullScreenPhotoViewer.open(context, url);
      return;
    }

    final pickedFile = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 90,
    );
    if (pickedFile == null || !mounted) return;

    final croppedFile = await ImageCropper().cropImage(
      sourcePath: pickedFile.path,
      aspectRatio: const CropAspectRatio(ratioX: 16, ratioY: 9),
      compressQuality: 85,
      uiSettings: [
        AndroidUiSettings(
          toolbarTitle: 'Crop Cover Photo',
          lockAspectRatio: true,
          toolbarColor: const Color(0xFF111118),
          toolbarWidgetColor: Colors.white,
          activeControlsWidgetColor: const Color(0xFFFF007F),
          // Hide uCrop's bottom bar — it overlaps the Android nav bar.
          hideBottomControls: true,
        ),
        IOSUiSettings(
          title: 'Crop Cover Photo',
          aspectRatioLockEnabled: true,
        ),
      ],
    );
    if (croppedFile == null || !mounted) return;

    NeonToast.show(context, 'Uploading cover...', type: NeonToastType.info);

    try {
      final url = await ProfileService.instance.uploadCover(File(croppedFile.path));
      if (url != null && url.isNotEmpty) {
        setState(() {
          _profile = _profile!.copyWith(cover: url, coverPicUrl: url);
        });
        // Same as the profile picture: share it as a post so it appears in
        // the Photos tab for anyone visiting the profile.
        // The server adds the photo to the Photos tab (upload_avatar/cover.php).
        if (mounted) NeonToast.success(context, 'Cover updated!');
      } else {
        throw Exception('Upload failed');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, _friendlyProfileError(e));
    }
  }

  //â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // POST TRACKING
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  Future<void> _openCreateCollection() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const CreateCollectionScreen()),
    );
    if (created == true) await _refreshProfileData();
  }

  Future<void> _refreshCollections() async {
    final updated = await _profileService
        .getCollections(userId: _targetUserId.isNotEmpty ? _targetUserId : null)
        .catchError((_) => _collections);
    if (mounted) setState(() => _collections = updated);
  }

  Future<void> _confirmDeleteCollection(Collection collection) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1525),
        title: const Text('Delete Collection',
            style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700)),
        content: Text(
          'Delete "${collection.title}"? This cannot be undone.',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel', style: TextStyle(color: Colors.white.withValues(alpha: 0.5))),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Color(0xFFFF007F), fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await _profileService.deleteCollection(collection.id);
    if (!mounted) return;
    if (ok) {
      setState(() => _collections.removeWhere((c) => c.id == collection.id));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Failed to delete collection')),
      );
    }
  }

  Future<void> _trackPostView(Map<String, dynamic> post) async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('user_id') ?? 'anonymous';
    final viewedKey = 'viewed_post_ids_$userId';
    final viewedSet = prefs.getStringList(viewedKey)?.toSet() ?? {};

    final postId = (post['id'] ?? post['post_id'])?.toString() ?? '';
    if (!viewedSet.contains(postId)) {
      viewedSet.add(postId);
      await prefs.setStringList(viewedKey, viewedSet.toList());
    }
  }

  void _openPost(Map<String, dynamic> post) {
    final postId = (post['id'] ?? post['post_id'])?.toString() ?? '';
    if (postId.isEmpty) {
      _showSnackBar('Post unavailable');
      return;
    }

    _trackPostView(post);
    final tapIndex = _posts.indexWhere(
      (p) =>
          p == post ||
          (p['id']?.toString() == postId) ||
          (p['post_id']?.toString() == postId),
    );

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => UserReelsFeedScreen(
          posts: _posts,
          initialIndex: tapIndex >= 0 ? tapIndex : 0,
          userName: _profile?.username ?? _profile?.name ?? 'User',
        ),
      ),
    );
  }

  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // UTILS
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  void _showSnackBar(
    String message, {
    NeonToastType type = NeonToastType.info,
  }) {
    NeonToast.show(context, message, type: type);
  }


  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
  // BUILD
  // â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

  @override
  Widget build(BuildContext context) {
    if (_guest) return const GuestGate(feature: 'view profiles', icon: Icons.person_rounded);
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: Colors.black, // Darken background to match the blobs
      extendBody: true,
      extendBodyBehindAppBar: true,
      appBar: canPop
          ? AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              leadingWidth: 60,
              leading: Padding(
                padding: const EdgeInsets.only(left: 12),
                child: Center(
                  child: GlassCircleButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ),
              ),
              actions: [
                // Own profile gets Share inside _ownProfileActions.
                if (_profile != null && !_isOwnProfileView)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GlassCircleButton(icon: Icons.ios_share_rounded, onTap: _shareProfile),
                  ),
                if (_profile != null && _isOwnProfileView) ..._ownProfileActions(),
                if (_profile != null && !_isOwnProfileView)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: GlassCircleButton(
                    icon: Icons.more_horiz_rounded,
                    onTap: () => ManageUserSheet.show(
                      context,
                      userId: _profile!.id,
                      userName: _profile!.name,
                      userAvatar: _profile!.profilePicUrl,
                      // Cross-gender: whichever action ISN'T the primary
                      // on-profile button lives here in the 3-dot menu. The
                      // owner's privacy setting (crossGenderProposal) decides
                      // which is primary.
                      showFollow:
                          _isCrossGender(_viewerGender, _profile!.gender) &&
                              _profile!.crossGenderProposal,
                      showProposal:
                          _isCrossGender(_viewerGender, _profile!.gender) &&
                              !_profile!.crossGenderProposal,
                      isFollowing: _profile!.isFollowing,
                      onFollow: _handleFollow,
                      onSendProposal: () => _handleSendProposal(_profile!),
                      onActionTaken: () {
                        _refreshProfileData();
                      },
                      // Blocked: their profile is hidden now, so leave it.
                      onBlocked: () {
                        if (mounted) Navigator.of(context).maybePop();
                      },
                    ),
                  ),
                  ),
              ],
            )
          : null,
      body: Padding(
        padding: EdgeInsets.zero,
        child: Stack(
          children: [
            // Background Blob matching the match tab
            Positioned(
              top: -100,
              right: -100,
              child: Container(
                width: 300,
                height: 300,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFFFF007F).withValues(alpha: 0.15),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF007F).withValues(alpha: 0.4),
                      blurRadius: 100,
                      spreadRadius: 20,
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              bottom: -50,
              left: -100,
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF00E5FF).withValues(alpha: 0.1),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00E5FF).withValues(alpha: 0.3),
                      blurRadius: 100,
                      spreadRadius: 20,
                    ),
                  ],
                ),
              ),
            ),
            // Main Content
            Positioned.fill(child: _buildBody()),
            // Own profile on the Profile tab (no app bar): small icons on top.
            if (!canPop && widget.onBack != null && _isOwnProfileView)
              Positioned(
                top: _topIconsY(context),
                left: 12,
                child: Tooltip(
                  message: 'Back',
                  child: GestureDetector(
                    onTap: widget.onBack,
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black.withValues(alpha: 0.45),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                      ),
                      child: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 17),
                    ),
                  ),
                ),
              ),
            if (!canPop && _profile != null && _isOwnProfileView)
              Positioned(
                top: _topIconsY(context),
                right: 12,
                child: Row(mainAxisSize: MainAxisSize.min, children: _ownProfileActions()),
              ),
          ],
        ),
      ),
    );
  }

  /// Y of the small top icons (back, insights, eye, edit, logout).
  /// On the Profile tab the home screen has already moved this page below the
  /// status bar (and removes the top inset), so [top] is 0 there and the icons
  /// sit at the very top of the cover. Elsewhere they sit right under the
  /// status bar; iPhones with a notch / Dynamic Island report a tall inset
  /// with room beside the cut-out, so the icons can rise into it.
  double _topIconsY(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    if (top <= 0) return 8;
    if (Platform.isIOS) {
      if (top > 50) return top - 16;
      if (top > 40) return top - 10;
    }
    return top + 4;
  }

  /// Viewers (eye), Edit and Logout as small glass icons.
  List<Widget> _ownProfileActions() {
    Widget btn(IconData icon, String tip, VoidCallback onTap, {Color color = Colors.white}) => Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Tooltip(
            message: tip,
            child: GestureDetector(
              onTap: onTap,
              child: Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black.withValues(alpha: 0.45),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                ),
                child: Icon(icon, color: color, size: 19),
              ),
            ),
          ),
        );
    return [
      btn(Icons.insights_rounded, 'Creator Insights', () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const CreatorInsightsScreen()));
      }, color: const Color(0xFFFF2E93)),
      btn(Icons.visibility_rounded, 'Who viewed your profile', () {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const ProfileViewersScreen()));
      }, color: const Color(0xFF00E5FF)),
      btn(Icons.edit_rounded, 'Edit profile', _openEditScreen),
      btn(Icons.ios_share_rounded, 'Share profile', _shareProfile),
      btn(Icons.logout_rounded, 'Logout', _handleLogout, color: const Color(0xFFFF5A5F)),
    ];
  }

  void _joinLive() {
    if (_liveData == null) return;
    final name = _profile?.name ?? 'User';
    final avatar = _profile?.profilePicUrl ?? _profile?.avatar ?? '';
    final viewers = int.tryParse((_liveData!['viewers'] ?? 0).toString()) ?? 0;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LiveRoomScreen(
          userId: _targetUserId,
          userName: name,
          userAvatar: avatar.isNotEmpty ? avatar : null,
          viewerCount: viewers,
        ),
      ),
    );
  }

  Widget _buildLiveBanner() {
    final name = _profile?.name ?? 'This user';
    final viewers = int.tryParse((_liveData?['viewers'] ?? 0).toString()) ?? 0;
    return GestureDetector(
      onTap: _joinLive,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFFF007F), Color(0xFFD946EF)],
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFFFF007F).withValues(alpha: 0.45),
              blurRadius: 20,
              spreadRadius: 2,
            ),
          ],
        ),
        child: Row(
          children: [
            const Icon(Icons.wifi_tethering_rounded,
                color: Colors.white, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    '\u25cf LIVE NOW',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 11,
                      letterSpacing: 1.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$name is streaming live',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  if (viewers > 0)
                    Text(
                      '$viewers watching',
                      style: const TextStyle(
                        color: Color(0xCCFFFFFF),
                        fontSize: 12,
                      ),
                    ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Text(
                'Join',
                style: TextStyle(
                  color: Color(0xFFFF007F),
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    return FutureBuilder<UserProfile>(
      future: _profileFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            _profile == null) {
          return const Center(
            child: CircularProgressIndicator(color: Color(0xFFFF007F)),
          );
        }

        final profile = _profile ?? snapshot.data;

        if (profile == null) {
          final isNotFound = _errorMessage?.contains('User not found') ?? false;

          return Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isNotFound ? Icons.person_off_rounded : Icons.error_outline,
                  color: isNotFound
                      ? Colors.grey
                      : Colors.red.withValues(alpha: 0.7),
                  size: 64,
                ),
                const SizedBox(height: 16),
                Text(
                  isNotFound
                      ? 'This account is unavailable.'
                      : (_errorMessage ?? 'Failed to load profile'),
                  style: TextStyle(
                    color: Colors.white.withValues(
                      alpha: isNotFound ? 0.5 : 0.7,
                    ),
                  ),
                  textAlign: TextAlign.center,
                ),
                if (!isNotFound) ...[
                  const SizedBox(height: 20),
                  ElevatedButton(
                    onPressed: _refreshProfileData,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFF007F),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Retry'),
                  ),
                ],
              ],
            ),
          );
        }

        return RefreshIndicator(
          color: const Color(0xFFFF007F),
          onRefresh: _refreshProfileData,
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: CustomScrollView(
              controller: _scrollController,
              physics: const BouncingScrollPhysics(),
              slivers: [
                // Live banner — shown at top when this user is currently live
                if (_isTargetUserLive && !_isOwnProfileView)
                  SliverToBoxAdapter(child: _buildLiveBanner()),

                SliverToBoxAdapter(
                  child: ProfileHeader(
                    // Own-vs-other comes from how this screen was opened, never
                    // from the payload: UserProfile.fromJson defaults
                    // is_own_profile to true, so any refresh that rebuilt the
                    // profile showed Logout / Edit on someone else's page.
                    profile: profile.isOwnProfile == _isOwnProfileView
                        ? profile
                        : profile.copyWith(isOwnProfile: _isOwnProfileView),
                    ratingReady: _liveRatingLoaded,
                    presenceText: _presenceText,
                    presenceOnline: _peerOnline,
                    onEditCover: _handleUpdateCover,
                    onEditAvatar: _handleUpdateAvatar,
                    onEditBio: _openEditScreen,
                    onFollow: _handleFollow,
                    onSubscribe: _handleSubscribe,
                    onInbox: _handleInbox,
                    onLogout: _handleLogout,
                    // Send Proposal is the primary button only when the owner
                    // set it as primary; otherwise Follow is primary and the
                    // proposal action lives in the 3-dot menu.
                    showSendProposal: !_isOwnProfileView &&
                        _isCrossGender(_viewerGender, profile.gender) &&
                        profile.crossGenderProposal,
                    onSendProposal: () => _handleSendProposal(profile),
                    isLive: _isTargetUserLive && !_isOwnProfileView,
                    onLiveTap: _joinLive,
                    isFollowLoading: _isFollowLoading,
                    isSubscribeLoading: _isSubscribeLoading,
                    onFollowersTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FollowListScreen(
                          userId: profile.id,
                          type: 'followers',
                          displayName: profile.name,
                        ),
                      ),
                    ),
                    onFollowingTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => FollowListScreen(
                          userId: profile.id,
                          type: 'following',
                          displayName: profile.name,
                        ),
                      ),
                    ),
                  ),
                ),

                // Collections strip — hidden when empty on other users' profiles
                if (_collections.isNotEmpty || profile.isOwnProfile) ...[
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                      child: Divider(color: Colors.white12, height: 1),
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: CollectionsStrip(
                      collections: _collections,
                      canAddCollection: profile.isOwnProfile,
                      onAddCollection: _openCreateCollection,
                      onCollectionTap: (col) => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => CollectionDetailScreen(
                            collection: col,
                            canAddPosts: profile.isOwnProfile,
                          ),
                        ),
                      ).then((_) => _refreshCollections()),
                      onCollectionLongPress: profile.isOwnProfile
                          ? (col) => _confirmDeleteCollection(col)
                          : null,
                    ),
                  ),
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                      child: Divider(color: Colors.white12, height: 1),
                    ),
                  ),
                ],

                SliverToBoxAdapter(child: _buildPostsSection()),
                const SliverToBoxAdapter(child: SizedBox(height: 120)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPostsSection() {
    if (_posts.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          children: [
            const Icon(
              Icons.photo_library_outlined,
              color: Colors.white24,
              size: 64,
            ),
            const SizedBox(height: 16),
            Text(
              'No posts yet',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.5),
                fontSize: 16,
              ),
            ),
          ],
        ),
      );
    }

    final rawPostsById = <String, Map<String, dynamic>>{};
    final userPosts = _posts.map((p) {
      final raw = Map<String, dynamic>.from(p);
      final id = (raw['id'] ?? raw['post_id'])?.toString() ?? '';
      if (id.isNotEmpty) rawPostsById[id] = raw;

      return UserPost(
        id: id,
        type: _mapPostType(
          raw['type']?.toString(),
          duration: raw['duration'] as int?,
        ),
        caption: raw['caption']?.toString() ?? '',
        mediaUrl: raw['media_url']?.toString() ??
            raw['file_url']?.toString() ??
            raw['video_url']?.toString() ??
            '',
        thumbnailUrl: () {
          final t = (raw['thumbnail_url'] ?? raw['image_url'] ?? '')
              .toString()
              .trim();
          return t.isNotEmpty ? t : null;
        }(),
        createdAt: DateUtil.parseServerTime(raw['created_at']?.toString()),
        viewsUnique: raw['views_unique'] ?? raw['views'] ?? 0,
        viewsTotal:
            raw['views_total'] ?? raw['view_count'] ?? raw['views'] ?? 0,
        likesCount: raw['likes_count'] ?? raw['likes'] ?? 0,
        commentsCount: raw['comments_count'] ?? raw['comments'] ?? 0,
        isLiked: raw['is_liked'] == true || raw['is_liked'] == 1,
        duration: raw['duration'] as int?,
        isRepost:
            (int.tryParse((raw['repost_of'] ?? '0').toString()) ?? 0) > 0 ||
                raw['is_repost'] == 1 ||
                raw['is_repost'] == true,
        isLocked: raw['is_locked'] == 1 ||
            raw['is_locked'] == true ||
            raw['is_locked']?.toString() == '1',
      );
    }).toList();

    return PostsTabs(
      posts: userPosts,
      gifts: _profileGifts,
      isOwnProfile: _isOwnProfileView,
      onGiftSold: _isOwnProfileView ? _reloadGifts : null,
      onPostTap: (post) {
        final rawPost = rawPostsById[post.id] ??
            {
              'id': post.id,
              'post_id': post.id,
              'caption': post.caption,
              'type': post.type.value,
              'file_url': post.mediaUrl,
              'media_url': post.mediaUrl,
              'image_url': post.thumbnailUrl ?? post.mediaUrl,
              'thumbnail_url': post.thumbnailUrl ?? post.mediaUrl,
              'created_at': post.createdAt.toIso8601String(),
              'likes_count': post.likesCount,
              'comments_count': post.commentsCount,
              'views_count': post.viewsUnique,
              'is_liked': post.isLiked,
            };
        _openPost(Map<String, dynamic>.from(rawPost));
      },
    );
  }

  PostType _mapPostType(String? type, {int? duration}) {
    // Added duration parameter
    switch (type) {
      case 'image':
      case 'photo':
        return PostType.photo;
      case 'video':
        if (duration != null && duration <= 60) {
          return PostType.reel;
        }
        return PostType.video;
      case 'reel': // Keep existing reel type if API already sends it
        return PostType.reel;
      default:
        return PostType.content;
    }
  }
}
