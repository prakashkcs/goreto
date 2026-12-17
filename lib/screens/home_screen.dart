import 'dart:async';
import 'package:love_vibe_pro/services/app_flags.dart';
import 'package:love_vibe_pro/widgets/goreto_brand.dart';
import 'package:permission_handler/permission_handler.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:love_vibe_pro/services/full_screen_alert_permission.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport, RenderBox;
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:gradient_borders/gradient_borders.dart';
import 'package:love_vibe_pro/core/theme.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/fcm_service.dart';
import 'package:love_vibe_pro/widgets/video_feed_item.dart';
import 'package:love_vibe_pro/widgets/photo_feed_item.dart';
import 'package:love_vibe_pro/screens/live/live_preview_screen.dart';
import 'package:love_vibe_pro/screens/live/live_room_screen.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/screens/reels_screen.dart';
import 'package:love_vibe_pro/screens/story_view_screen.dart';
import 'package:love_vibe_pro/services/sound_service.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:love_vibe_pro/screens/publish_post_screen.dart';
import 'package:love_vibe_pro/services/upload_manager.dart';
import 'package:love_vibe_pro/screens/match_tab.dart';
import 'package:love_vibe_pro/screens/story/story_editor_screen.dart';
import 'package:provider/provider.dart';
import 'package:love_vibe_pro/providers/auth_provider.dart';
import 'package:love_vibe_pro/screens/settings/settings_screen.dart';
import 'package:love_vibe_pro/screens/chat/chat_list_screen.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/widgets/login_required_sheet.dart';
import 'package:love_vibe_pro/widgets/consent_dialogs.dart';
import 'package:love_vibe_pro/widgets/gift_preview_overlay.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/services/user_prefs_cache.dart';
import 'package:love_vibe_pro/models/user_profile.dart';
import 'package:love_vibe_pro/config/app_env.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/post_call_bottom_sheet.dart';
import 'package:love_vibe_pro/services/media_url_builder.dart';
import 'package:love_vibe_pro/controllers/feed_controller.dart';

import 'package:love_vibe_pro/services/signaling_service.dart';
import 'package:love_vibe_pro/models/call_session.dart';
import 'package:love_vibe_pro/screens/chat/call/webrtc_call_screen.dart';
import 'package:love_vibe_pro/screens/notifications/notifications_screen.dart';
import 'package:love_vibe_pro/services/notification_service.dart';
import 'package:love_vibe_pro/services/permission_service.dart';
import 'package:love_vibe_pro/screens/search_screen.dart';
import 'package:love_vibe_pro/screens/video_recorder_screen.dart';
import 'package:love_vibe_pro/widgets/discovery_strip.dart';
import 'package:love_vibe_pro/services/eye_blink_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/widgets/streak_chip.dart';
import 'package:love_vibe_pro/services/usage_tracker.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  /// Feed widgets call this to jump to the Profile tab instead of pushing a
  /// new route for the current user's own profile.
  static void Function()? switchToProfileTab;

  /// The chat list calls this when the user swipes back past its first
  /// (Direct) tab, so the swipe carries on to the Matches tab.
  static void Function()? switchToMatchTab;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const String _storyPlaceholderAsset =
      'assets/placeholders/story_placeholder.svg';

  // Static card decorations — created once, reused for every feed item
  static final BoxDecoration _videoCardDecoration = BoxDecoration(
    borderRadius: const BorderRadius.all(Radius.circular(20)),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        const Color(0xFF3B82F6).withValues(alpha: 0.18),
        const Color(0xFFD946EF).withValues(alpha: 0.10),
      ],
    ),
    border: Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.25)),
    boxShadow: [
      BoxShadow(
        color: const Color(0xFF3B82F6).withValues(alpha: 0.08),
        blurRadius: 16,
        offset: const Offset(0, 4),
      ),
    ],
  );

  static final BoxDecoration _photoCardDecoration = BoxDecoration(
    borderRadius: const BorderRadius.all(Radius.circular(20)),
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        const Color(0xFFD946EF).withValues(alpha: 0.12),
        const Color(0xFF06B6D4).withValues(alpha: 0.08),
      ],
    ),
    border: Border.all(color: const Color(0xFFD946EF).withValues(alpha: 0.20)),
    boxShadow: [
      BoxShadow(
        color: const Color(0xFFD946EF).withValues(alpha: 0.08),
        blurRadius: 16,
        offset: const Offset(0, 4),
      ),
    ],
  );

  final AudioPlayer _preloadPlayer = AudioPlayer();
  final ScrollController _feedScrollController = ScrollController();
  double _feedHeaderHeight = 0; // set once by the header-end marker
  int _activeFeedIndex = 0; // centered feed card — drives audio autoplay
  int _currentIndex = 0;
  int _dailyStreak = 0; // current daily streak (for header chip)
  int _streakSecondsLeft = 0; // seconds until the streak breaks
  List<dynamic> _stories = [];
  List<dynamic> _homeLiveUsers = [];
  final ApiService _apiService = ApiService();
  final FeedController _feedController = FeedController.instance;
  final ProfileService _profileService = ProfileService.instance;
  final ImagePicker _picker = ImagePicker();
  late Future<UserProfile?> _currentUserProfileFuture;

  Timer? _pollingTimer;
  Timer? _locationTimer;

  List<Map<String, dynamic>> get _feed => _feedController.items;
  bool get _isLoading => _feedController.isLoading;
  bool _permissionsGranted = false;
  bool _locationUpdatesStarted = false;
  bool _blinkEnabled = false;
  bool _showNearbyStrip = true; // false when user has "appear in nearby" OFF

  // Persistent tab screens — never recreated on tab switch
  late final Widget _profileScreen;
  late final Widget _chatListScreen;

  Future<void> _openReelsTab() async {
    SoundService().playReact();
    _stopBlink();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (p1_0) => ReelsScreen(
          onBack: () {
            if (mounted) {
              setState(() => _currentIndex = 0);
              UsageTracker.instance.setHomeTab('Home feed');
            }
          },
        ),
      ),
    );
    if (mounted) _initBlinkService();
  }

  // Removed _openLiveReelsTab from home_screen

  @override
  void initState() {
    super.initState();
    // Back arrow on your own profile tab returns to the Home feed.
    _profileScreen = ProfileScreen(onBack: () {
      if (mounted) _onTabTapped(0);
    });
    _chatListScreen = const ChatListScreen();
    HomeScreen.switchToProfileTab = () {
      if (mounted) _onTabTapped(4);
    };
    HomeScreen.switchToMatchTab = () {
      if (mounted) _onTabTapped(2, fromSwipe: true);
    };
    _checkPermissions();
    _currentUserProfileFuture = _profileService.getCachedOrFetchCurrentUser();

    // Priority: render feed ASAP
    _fetchData(force: false);

    // Defer non-critical services to avoid blocking the first frame
    Future.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      _preloadPlayer.setSource(AssetSource('notify.mp3'));
      _startLivePolling();
      _startIncomingCallPolling();
      _processOfflineGiftNotifications();
      _doStreakCheckin();
    });

    // Android 14+: ask once for full-screen alerts (calls + nearby page).
    Future.delayed(const Duration(seconds: 6), () {
      if (mounted) FullScreenAlertPermission.maybeAsk(context);
    });

    // â”€â”€ Global location update (nearby notifications on ALL tabs) â”€â”€
    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted) return;
      _startGlobalLocationUpdates();
    });

    _initBlinkService();
    _loadNearbyVisibility();
    UploadManager.instance.addListener(_onUploadChanged);
  }

  Future<void> _loadNearbyVisibility() async {
    final prefs = await SharedPreferences.getInstance();
    final visible = prefs.getBool('privacy_nearby_visible') ?? true;
    if (mounted) setState(() => _showNearbyStrip = visible);
  }

  /// Records today's daily streak; celebrates any coins awarded.
  Future<void> _doStreakCheckin() async {
    try {
      final res = await ApiService().streakCheckin();
      if (res == null || !mounted) return;
      final coins = int.tryParse('${res['reward_coins'] ?? 0}') ?? 0;
      final streakMap = res['streak'] is Map ? res['streak'] as Map : const {};
      final streak = int.tryParse('${streakMap['current_streak'] ?? 0}') ?? 0;
      final secs = int.tryParse('${streakMap['seconds_left'] ?? 0}') ?? 0;
      setState(() {
        _dailyStreak = streak;
        _streakSecondsLeft = secs;
      });
      if (coins > 0) {
        NeonToast.success(
            context, '🔥 $streak-day streak! +$coins coins added to wallet');
      }
    } catch (_) {}
  }

  String _fmtStreakLeft(int s) {
    final h = s ~/ 3600, m = (s % 3600) ~/ 60;
    if (h >= 24) {
      final d = h ~/ 24, rh = h % 24;
      return rh > 0 ? '${d}d ${rh}h' : '${d}d';
    }
    if (h > 0) return m > 0 ? '${h}h ${m}m' : '${h}h';
    return '${m}m';
  }

  /// Compact daily-streak chip for the feed header. Tap → shows remaining time.
  Widget _buildStreakChip() => StreakChip(
        days: _dailyStreak,
        secondsLeft: _streakSecondsLeft,
        formatLeft: _fmtStreakLeft,
      );

  Future<void> _initBlinkService() async {
    final prefs = await BlinkPrefs.load();
    if (!prefs.enabled || !prefs.home || !mounted || _currentIndex != 0) {
      return;
    }
    final started = await EyeBlinkService.instance.start(
      onNext: _scrollFeedNext,
      onPrev: _scrollFeedPrev,
      prefs: prefs,
      owner: this,
    );
    if (mounted) setState(() => _blinkEnabled = started);
  }

  /// Blink stays on only while the Home feed is on screen.
  void _stopBlink() {
    EyeBlinkService.instance.stop(owner: this);
    if (_blinkEnabled && mounted) setState(() => _blinkEnabled = false);
  }

  Future<void> _checkPermissions() async {
    try {
      // Google Play policy: show a prominent in-app disclosure of sensitive
      // data use (location/camera/mic/photos) BEFORE the OS permission prompt.
      if (mounted) {
        await ConsentDialogs.ensureDataDisclosure(context);
      }
      // Always request permissions on first open
      final status =
          await PermissionService.instance.requestEssentialPermissions();
      final hasPermissions =
          status.isNotEmpty && status.values.every((s) => s.isGranted);

      final hasNearby = await PermissionService.instance.hasNearbyPermissions();

      if (mounted) {
        setState(() {
          _permissionsGranted = hasPermissions;
        });

        if (hasNearby && !_locationUpdatesStarted) {
          _locationUpdatesStarted = true;
          _startGlobalLocationUpdates();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _permissionsGranted = true;
        });
      }
    }
  }

  void _startGlobalLocationUpdates() {
    _doLocationUpdate();
    _locationTimer = Timer.periodic(const Duration(minutes: 2), (_) {
      if (!mounted) {
        _locationTimer?.cancel();
        return;
      }
      _doLocationUpdate();
    });
  }

  Future<void> _doLocationUpdate() async {
    if (!mounted) return;
    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      if (!auth.isAuthenticated || auth.isGuest) {
        return;
      }

      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return;
      }

      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.medium,
      );

      await _apiService.updateUserLocation(pos.latitude, pos.longitude);
    } catch (e) {}
  }

  Future<void> _fetchHomeLiveUsers() async {
    try {
      final lives = await _apiService.getLiveUsers();
      if (!mounted) return;
      setState(() => _homeLiveUsers = lives);
    } catch (_) {}
  }

  void _startLivePolling() {
    // Let FCMService trigger an immediate badge refresh when a foreground
    // notification arrives, so the badge updates without waiting for the poll.
    FCMService.onNotificationReceived = _fetchLiveAppNotifications;

    _processOfflineGiftNotifications();
    _fetchLiveAppNotifications();
    _fetchHomeLiveUsers();

    _pollingTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted) {
        _pollingTimer?.cancel();
        return;
      }
      _processOfflineGiftNotifications();
      _fetchLiveAppNotifications();
      _fetchHomeLiveUsers();
    });
  }

  int? _handledCallId; // Guard against duplicate incoming call dialogs
  Route<dynamic>? _activeCallDialogRoute;

  void _startIncomingCallPolling() {
    final signaling = SignalingService.instance;

    signaling.dismissActiveCallDialog = () {
      if (_activeCallDialogRoute != null && _activeCallDialogRoute!.isActive) {
        Navigator.of(context).removeRoute(_activeCallDialogRoute!);
        _activeCallDialogRoute = null;
        _handledCallId = null; // Reset it so future calls can ring again
      }
    };

    signaling.onIncomingCall = (call) {
      if (!mounted) return;
      final callId = int.tryParse(call['call_id'].toString()) ?? 0;
      final callUuid = call['call_uuid']?.toString() ?? '';

      // Prevent showing the same call dialog multiple times
      if (_handledCallId == callId) return;
      _handledCallId = callId;

      final callerName = call['caller_full_name']?.toString() ??
          call['caller_name']?.toString() ??
          'Unknown';
      final callerAvatar = call['caller_avatar']?.toString();
      final callType =
          call['type'] == 'video' ? CallType.video : CallType.audio;
      final isRandom = call['is_random'] == true ||
          call['is_random']?.toString() == 'true' ||
          call['is_random']?.toString() == '1';
      // Random calls switched off on this phone (iPhone during App Store
      // review): never ring. The server already filters them; this is a
      // second guard.
      if (isRandom && !AppFlags.randomCallAvailable) return;

      final session = CallSession(
        id: callUuid, // Use the call_uuid so receiver joins the same Zego room
        callerId: call['caller_id'].toString(),
        callerName: callerName,
        callerAvatar: callerAvatar,
        receiverId: '',
        receiverName: 'You',
        type: callType,
        state: CallState.incoming,
        isRandomCall: isRandom,
      );

      final autoAccept = call['auto_accept'] == true;

      // Haptic feedback for incoming call

      if (autoAccept) {
        // User tapped notification directly, auto-accept
        _navigateToCallScreen(session, callId);
        return;
      }

      // Show incoming call notification overlay
      bool isDialogVisible = true;
      Timer? statusTimer;

      // Capture the route so we can dismiss it from startIncomingCallPolling
      _activeCallDialogRoute = RawDialogRoute(
        barrierDismissible: false,
        barrierColor: Colors.black54,
        transitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (ctx, _, __) {
          // Poll call status to auto-dismiss if caller hangs up
          statusTimer = Timer.periodic(const Duration(seconds: 3), (
            timer,
          ) async {
            if (!isDialogVisible) {
              timer.cancel();
              return;
            }
            final status = await signaling.checkCallStatus(callId);
            if (status == 'ended' ||
                status == 'missed' ||
                status == 'declined') {
              isDialogVisible = false;
              timer.cancel();
              if (ctx.mounted) {
                Navigator.of(ctx).pop();
                if (mounted) {
                  NeonToast.error(context, 'Missed call from $callerName');
                }
              }
            }
          });

          // Auto-dismiss after 30 seconds
          Future.delayed(const Duration(seconds: 30), () {
            if (isDialogVisible && ctx.mounted) {
              isDialogVisible = false;
              statusTimer?.cancel();
              signaling.declineCall(callId);
              Navigator.of(ctx).pop();
              if (mounted) {
                NeonToast.error(context, 'Missed call from $callerName');
              }
            }
          });

          return Dialog(
            backgroundColor: Colors.transparent,
            insetPadding: const EdgeInsets.symmetric(
              horizontal: 20,
              vertical: 60,
            ),
            alignment: Alignment.topCenter,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: isRandom
                      ? const [
                          Color(0xFF2E1E3E),
                          Color(0xFF1C122C),
                        ] // Purple tint for random
                      : const [Color(0xFF1E1E2E), Color(0xFF12121C)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: isRandom
                      ? const Color(0xFFFF007F).withValues(alpha: 0.85)
                      : const Color(0xFFD946EF).withValues(alpha: 0.3),
                  width: isRandom ? 1.6 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (isRandom
                            ? const Color(0xFFFF007F)
                            : const Color(0xFFD946EF))
                        .withValues(alpha: isRandom ? 0.35 : 0.15),
                    blurRadius: isRandom ? 28 : 20,
                    spreadRadius: 2,
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.5),
                    blurRadius: 30,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Random calls: a badge nobody can mistake for a friend calling.
                  if (isRandom) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [
                          Color(0xFFFF007F),
                          Color(0xFFD946EF),
                          Color(0xFF06B6D4),
                        ]),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        callType == CallType.video
                            ? '🎲  RANDOM VIDEO CALL'
                            : '🎲  RANDOM AUDIO CALL',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'Someone new wants to video chat',
                      style: TextStyle(color: Colors.white70, fontSize: 12.5),
                    ),
                  ] else
                    // Label
                    Row(
                      children: [
                        Icon(
                          isRandom
                              ? Icons.shuffle
                              : (callType == CallType.video
                                  ? Icons.videocam
                                  : Icons.call),
                          color: isRandom
                              ? const Color(0xFF8B5CF6)
                              : const Color(0xFF22C55E),
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          isRandom
                              ? 'Incoming Random Call'
                              : (callType == CallType.video
                                  ? 'Incoming Video Call'
                                  : 'Incoming Audio Call'),
                          style: TextStyle(
                            color: isRandom
                                ? const Color(0xFF8B5CF6)
                                : const Color(0xFF22C55E),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  const SizedBox(height: 12),
                  // Caller info row
                  Row(
                    children: [
                      // Avatar
                      Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: const Color(0xFFD946EF),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(
                                0xFFD946EF,
                              ).withValues(alpha: 0.3),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: ClipOval(
                          child: callerAvatar != null && callerAvatar.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: callerAvatar,
                                  fit: BoxFit.cover,
                                  placeholder: (_, __) => const DefaultAvatar(),
                                  errorWidget: (_, __, ___) =>
                                      const DefaultAvatar(),
                                )
                              : const DefaultAvatar(),
                        ),
                      ),
                      const SizedBox(width: 12),
                      // Name
                      Expanded(
                        child: Text(
                          callerName,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Buttons
                  Row(
                    children: [
                      // Decline
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            isDialogVisible = false;
                            statusTimer?.cancel();
                            signaling.declineCall(callId);
                            Navigator.of(ctx).pop();
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              color: Colors.red.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.red.withValues(alpha: 0.4),
                              ),
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.call_end,
                                  color: Colors.red,
                                  size: 20,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  'Decline',
                                  style: TextStyle(
                                    color: Colors.red,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      // Accept
                      Expanded(
                        child: GestureDetector(
                          onTap: () {
                            isDialogVisible = false;
                            statusTimer?.cancel();
                            if (ctx.mounted) Navigator.of(ctx).pop();
                            _navigateToCallScreen(session, callId);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFF22C55E), Color(0xFF16A34A)],
                              ),
                              borderRadius: BorderRadius.circular(14),
                              boxShadow: [
                                BoxShadow(
                                  color: const Color(
                                    0xFF22C55E,
                                  ).withValues(alpha: 0.3),
                                  blurRadius: 8,
                                ),
                              ],
                            ),
                            child: const Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(Icons.call, color: Colors.white, size: 20),
                                SizedBox(width: 6),
                                Text(
                                  'Accept',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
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
          );
        },
      );

      if (mounted) {
        Navigator.of(context).push(_activeCallDialogRoute!);
      }
    };
    signaling.startIncomingCallPolling();
  }

  Future<void> _navigateToCallScreen(CallSession session, int callId) async {
    // 1. Check status one last time to prevent entry into ended/canceled calls
    final status = await SignalingService.instance.checkCallStatus(callId);
    if (status != 'ringing') {
      if (mounted) {
        NeonToast.error(context, 'This call has already ended');
      }
      // If we are coming from a dialog, it will be auto-dismissed by statusTimer eventually,
      // but we should reset handledCallId so it can be re-triggered if needed.
      _handledCallId = null;
      return;
    }

    // 2. Clear active dialog if any
    SignalingService.instance.dismissActiveCallDialog?.call();

    if (!mounted) return;

    final duration = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (p2_0) => WebRTCCallScreen(
          callSession: session,
          isOutgoing: false,
          serverCallId: callId,
          autoAcceptCall:
              true, // User already accepted from dialog/notification
        ),
      ),
    );

    if (duration != null && duration is int && duration >= 0) {
      final m = duration ~/ 60;
      final s = duration % 60;
      if (mounted) {
        NeonToast.success(
          context,
          'Call ended • $m:${s.toString().padLeft(2, '0')}',
        );

        if (session.isRandomCall) {
          Future.delayed(const Duration(milliseconds: 300), () {
            if (mounted) {
              PostCallBottomSheet.show(
                context,
                session,
                Duration(seconds: duration),
              );
            }
          });
        }
      }
    }
  }

  int _unreadNotificationCount = 0;
  int _unreadChatCount = 0;

  Future<void> _fetchLiveAppNotifications() async {
    if (!mounted) return;
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (!auth.isAuthenticated || auth.isGuest) return;

    try {
      final count = await NotificationService().getUnreadCount();
      if (mounted && count != _unreadNotificationCount) {
        setState(() => _unreadNotificationCount = count);
      }
    } catch (e) {}

    // Unread chat count for the Chat tab badge.
    try {
      final chatUnread = await ChatService.instance.getGlobalUnreadCount();
      if (mounted && chatUnread != _unreadChatCount) {
        setState(() => _unreadChatCount = chatUnread);
      }
    } catch (_) {}
  }

  Future<void> _processOfflineGiftNotifications() async {
    if (!mounted) return;

    try {
      final auth = Provider.of<AuthProvider>(context, listen: false);
      if (!auth.isAuthenticated || auth.isGuest) return;

      // Scope keys to the logged-in user so switching accounts doesn't
      // re-show the old account's gifts, and a new device login doesn't
      // flood the screen with all historical gifts.
      final userId = auth.userId ?? '';
      if (userId.isEmpty) return;

      final notifications = await _apiService.fetchGiftNotifications();
      if (notifications.isEmpty) return;

      final prefs = await SharedPreferences.getInstance();
      final userKey = 'shown_gift_ids_$userId';
      final firstCheckKey = 'gift_first_check_$userId';

      final isFirstCheck = !prefs.containsKey(firstCheckKey);
      if (isFirstCheck) {
        // First time this user is seen on this device — mark every existing
        // gift as already shown so we don't replay historical gifts as overlays.
        await prefs.setBool(firstCheckKey, true);
        final allIds = notifications
            .map((n) => (n['id'] ?? '').toString())
            .where((id) => id.isNotEmpty)
            .toList();
        await prefs.setStringList(userKey, allIds);
        return;
      }

      final shownIds = List<String>.from(prefs.getStringList(userKey) ?? []);

      for (final notif in notifications) {
        final giftId = (notif['id'] ?? '').toString();
        if (giftId.isEmpty || shownIds.contains(giftId)) continue;

        shownIds.add(giftId);
        await prefs.setStringList(userKey, shownIds);

        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          GiftPreviewOverlay.show(context, notif);
          await Future.delayed(const Duration(seconds: 4));
        }
      }
    } catch (e) {}
  }

  // Purged dead Eye-blink init.

  void _onUploadChanged() {
    if (UploadManager.instance.status == UploadStatus.done && mounted) {
      if (_currentIndex != 0) _onTabTapped(0);
      _refreshFeedAndScrollTop();
    }
  }

  @override
  void dispose() {
    UploadManager.instance.removeListener(_onUploadChanged);
    HomeScreen.switchToProfileTab = null;
    HomeScreen.switchToMatchTab = null;
    _pollingTimer?.cancel();
    _locationTimer?.cancel();
    _feedScrollController.dispose();
    _preloadPlayer.dispose();
    EyeBlinkService.instance.stop(owner: this);
    super.dispose();
  }

  double _cardHeight(BuildContext context) =>
      // Size the fixed slot to the 5:7 media itself: card width is the screen
      // width minus the 12px horizontal padding on each side; add the 8px
      // top+bottom padding. This makes the slot exactly fit the 5:7 image so
      // photos display at the SAME (taller) ratio they were cropped — no
      // cover-zoom from a taller slot stretching the AspectRatio.
      (MediaQuery.sizeOf(context).width - 24) * 7 / 5 + 16;

  Map<String, dynamic>? _currentFeedPost() {
    if (_feed.isEmpty) return null;
    if (!_feedScrollController.hasClients) return _feed.first;
    final offset = _feedScrollController.offset;
    final feedOffset = (offset - _feedHeaderHeight).clamp(0.0, double.infinity);
    // use a safe fallback height if context unavailable
    final cardH = 700.0;
    final index = (feedOffset / cardH).round().clamp(0, _feed.length - 1);
    return _feed[index];
  }

  bool _isVideoPost(Map<String, dynamic>? post) {
    if (post == null) return false;
    final type = (post['type'] ?? '').toString().toLowerCase();
    final fileUrl =
        (post['video_url'] ?? post['file_url'] ?? '').toString().toLowerCase();
    return type == 'video' ||
        type == 'reel' ||
        fileUrl.endsWith('.mp4') ||
        fileUrl.endsWith('.mov') ||
        fileUrl.endsWith('.webm');
  }

  Future<void> _scrollFeedNext() async {
    if (!_feedScrollController.hasClients) return;
    final position = _feedScrollController.position;
    final cardH = _cardHeight(context);
    final feedOffset =
        (position.pixels - _feedHeaderHeight).clamp(0.0, double.infinity);
    final currentIndex = (feedOffset / cardH).round();
    final nextIndex = currentIndex + 1;
    final target = (_feedHeaderHeight + nextIndex * cardH).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 2) return;
    await _feedScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _scrollFeedPrev() async {
    if (!_feedScrollController.hasClients) return;
    final position = _feedScrollController.position;
    final cardH = _cardHeight(context);
    final feedOffset =
        (position.pixels - _feedHeaderHeight).clamp(0.0, double.infinity);
    final currentIndex = (feedOffset / cardH).round();
    final target = currentIndex <= 0
        ? 0.0
        : (_feedHeaderHeight + (currentIndex - 1) * cardH)
            .clamp(0.0, position.maxScrollExtent);
    if ((target - position.pixels).abs() < 2) return;
    await _feedScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  void _snapToNearestCard() {
    if (!_feedScrollController.hasClients || _feed.isEmpty) return;
    final position = _feedScrollController.position;
    final cardH = _cardHeight(context);
    final feedOffset =
        (position.pixels - _feedHeaderHeight).clamp(0.0, double.infinity);
    final nearest = (feedOffset / cardH).round();
    // Mark the centered card active so it autoplays its custom audio.
    if (nearest != _activeFeedIndex && mounted) {
      setState(() => _activeFeedIndex = nearest);
    }
    final target = (_feedHeaderHeight + nearest * cardH).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if ((target - position.pixels).abs() < 2) return;
    _feedScrollController.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  // â”€â”€ Story Grouping (Task 1) â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€â”€
  /// Groups the flat stories list by user_id â†’ one entry per user in the bar.
  Map<String, List<dynamic>> _groupStoriesByUser(List<dynamic> stories) {
    final map = <String, List<dynamic>>{};
    for (final story in stories) {
      final uid =
          (story['user_id'] ?? story['userId'] ?? story['id'] ?? '').toString();
      map.putIfAbsent(uid, () => []).add(story);
    }
    return map;
  }

  void _openLivePreview() {
    final userId = UserPrefsCache.instance.userId ?? '';
    final profile = _profileService.currentProfileNotifier.value;
    final profileName = profile?.name;
    final userName = (profileName != null && profileName.isNotEmpty)
        ? profileName
        : (profile?.username ?? 'User');
    final profileAvatar = profile?.avatar;
    final userAvatar = (profileAvatar != null && profileAvatar.isNotEmpty)
        ? profileAvatar
        : (profile?.profilePicUrl ?? '');

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => LivePreviewScreen(
          userId: userId,
          userName: userName,
          userAvatar: userAvatar.isNotEmpty ? userAvatar : null,
        ),
      ),
    );
  }

  /// Opens the story viewer with ALL stories for a user, played in sequence.
  Future<void> _openStoryViewer(List<dynamic> userStories) async {
    if (userStories.isEmpty) return;
    final first = userStories.first;
    final username = (first['author_name'] ??
            first['user_name'] ??
            first['username'] ??
            first['name'] ??
            'Story')
        .toString();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (p4_0) =>
            StoryViewScreen(stories: userStories, username: username),
      ),
    );
    // Refresh the story tray on return so deleted/expired stories disappear.
    if (mounted) await _refreshStories();
  }

  Future<void> _refreshStories() async {
    try {
      final s = await _apiService.getActiveStories();
      if (mounted) setState(() => _stories = s);
    } catch (_) {}
  }

  Future<void> _fetchData({bool force = false}) async {
    try {
      final results = await Future.wait([
        _apiService.getActiveStories(),
        _feedController.loadFeed(force: force),
      ]);
      if (mounted) {
        setState(() {
          _stories = results[0] as List;
        });
      }
    } catch (_) {}
  }

  bool _postNeedsMedia(Map<String, dynamic> post) {
    final type = (post['type'] ?? 'image').toString().toLowerCase();
    return type == 'image' || type == 'video' || type == 'reel';
  }

  String _resolvePostMediaUrl(Map<String, dynamic> post) {
    return normalizeMediaUrl(
      post['media_url'] ??
          post['file_url'] ??
          post['image_url'] ??
          post['image'] ??
          post['photo'] ??
          post['raw_file_url'],
      baseUrl: AppEnv.baseUrl,
      folder: '',
    );
  }

  bool _isRenderableFeedPost(Map<String, dynamic> post) {
    if (post['is_locked'] == 1 || post['is_locked'] == true) return true;
    if (!_postNeedsMedia(post)) return true;
    return _resolvePostMediaUrl(post).isNotEmpty;
  }

  Future<dynamic> _openPublishPostScreen(PublishPostScreen screen) async {
    return Navigator.push(
        context, MaterialPageRoute(builder: (p5_0) => screen));
  }

  Future<void> _refreshFeedAndScrollTop() async {
    await FeedController.instance.loadFeed(force: true);
    if (!mounted) return;
    if (_feedScrollController.hasClients) {
      await _feedScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  /// Remove a post from the feed after deletion
  void _removePost(Map<String, dynamic> post) {
    final postId = post['id'] ?? post['post_id'];
    if (postId == null) return;

    _feedController.removePostById(postId);
  }

  Future<void> _handleUpload(String type) async {
    if (type == 'video' || type == 'reel') {
      // Offer camera recorder or gallery for reels/videos
      await _showReelCreateSheet();
      return;
    }
    try {
      final pickedFile = await _picker.pickImage(source: ImageSource.gallery);
      if (pickedFile != null && mounted) {
        // Enforce 5:7 crop for photo posts (matches the home-feed card ratio)
        final croppedFile = await ImageCropper().cropImage(
          sourcePath: pickedFile.path,
          aspectRatio: const CropAspectRatio(ratioX: 5, ratioY: 7),
          compressQuality: 90,
          uiSettings: [
            AndroidUiSettings(
              toolbarTitle: 'Crop Photo',
              toolbarColor: const Color(0xFF0D0B14),
              toolbarWidgetColor: Colors.white,
              backgroundColor: const Color(0xFF0D0B14),
              activeControlsWidgetColor: const Color(0xFFD946EF),
              lockAspectRatio: true,
              // Hide uCrop's bottom rotate/scale bar — it overlaps the Android
              // navigation bar on edge-to-edge devices. Aspect is locked anyway.
              hideBottomControls: true,
            ),
            IOSUiSettings(
              title: 'Crop Photo',
              aspectRatioLockEnabled: true,
              resetAspectRatioEnabled: false,
              aspectRatioPickerButtonHidden: true,
            ),
          ],
        );
        if (croppedFile == null) return; // User cancelled crop

        final result = await _openPublishPostScreen(
          PublishPostScreen(mediaType: type, mediaPath: croppedFile.path),
        );
        if (result == true) await _refreshFeedAndScrollTop();
      }
    } catch (e) {
      if (!mounted) return;
      NeonToast.error(context, 'Error: $e');
    }
  }

  Future<void> _showReelCreateSheet() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (ctx) {
        Future<void> record() async {
          FeedbackFx.play(Fx.tap);
          Navigator.pop(ctx);
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const VideoRecorderScreen()),
          );
          if (mounted) await _refreshFeedAndScrollTop();
        }

        Future<void> gallery() async {
          FeedbackFx.play(Fx.tap);
          Navigator.pop(ctx);
          try {
            final file = await _picker.pickVideo(source: ImageSource.gallery);
            if (file != null && mounted) {
              final result = await _openPublishPostScreen(
                PublishPostScreen(mediaType: 'reel', mediaPath: file.path),
              );
              if (result == true) await _refreshFeedAndScrollTop();
            }
          } catch (_) {}
        }

        return _createSheetShell(
          ctx,
          icon: Icons.movie_filter_rounded,
          iconColors: const [Color(0xFFFF007F), Color(0xFF8B5CF6)],
          title: 'Create a Reel',
          subtitle: 'Record something new or share a video',
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _reelSourceTile(
                      icon: Icons.videocam_rounded,
                      title: 'Record',
                      subtitle: 'Up to 60 seconds',
                      tags: const ['Sounds', 'Beauty', 'Timer'],
                      colors: const [Color(0xFFFF007F), Color(0xFFD946EF)],
                      onTap: record,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _reelSourceTile(
                      icon: Icons.video_library_rounded,
                      title: 'Gallery',
                      subtitle: 'Pick a video',
                      tags: const ['From phone'],
                      colors: const [Color(0xFF06B6D4), Color(0xFF3B82F6)],
                      onTap: gallery,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.stay_current_portrait_rounded,
                    size: 14, color: Colors.white.withValues(alpha: 0.35)),
                const SizedBox(width: 6),
                Text(
                  'Vertical 9:16 videos look best',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.38),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// Shared frame for the create sheets (Create Post, Create a Reel): a
  /// floating card with a pink→cyan neon edge, a handle, and a header with a
  /// glowing icon badge, title, subtitle and a close button.
  Widget _createSheetShell(
    BuildContext ctx, {
    required IconData icon,
    required List<Color> iconColors,
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFFFF007F).withValues(alpha: 0.6),
            const Color(0xFFD946EF).withValues(alpha: 0.2),
            const Color(0xFF06B6D4).withValues(alpha: 0.55),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFD946EF).withValues(alpha: 0.22),
            blurRadius: 30,
            spreadRadius: -6,
          ),
        ],
      ),
      child: Container(
        padding: EdgeInsets.fromLTRB(
            18, 10, 18, 18 + MediaQuery.of(ctx).viewPadding.bottom * 0.5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(27),
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1A1226), Color(0xFF0E0B15)],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: iconColors,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: iconColors.first.withValues(alpha: 0.45),
                        blurRadius: 14,
                        spreadRadius: -3,
                      ),
                    ],
                  ),
                  child: Icon(icon, color: Colors.white, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () => Navigator.pop(ctx),
                  child: Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.07),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1)),
                    ),
                    child: Icon(Icons.close_rounded,
                        color: Colors.white.withValues(alpha: 0.7), size: 18),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            ...children,
          ],
        ),
      ),
    );
  }

  /// One big option tile in the Create Reel sheet: glowing icon, title,
  /// subtitle and small feature tags, on a tinted neon card.
  Widget _reelSourceTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<String> tags,
    required List<Color> colors,
    required Future<void> Function() onTap,
  }) {
    final c = colors.first;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        splashColor: c.withValues(alpha: 0.18),
        highlightColor: c.withValues(alpha: 0.08),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                colors.first.withValues(alpha: 0.22),
                colors.last.withValues(alpha: 0.06),
              ],
            ),
            border: Border.all(color: c.withValues(alpha: 0.35)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: colors,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: c.withValues(alpha: 0.5),
                          blurRadius: 18,
                          spreadRadius: -4,
                        ),
                      ],
                    ),
                    child: Icon(icon, color: Colors.white, size: 26),
                  ),
                  const Spacer(),
                  Icon(Icons.arrow_outward_rounded,
                      color: c.withValues(alpha: 0.8), size: 18),
                ],
              ),
              const SizedBox(height: 22),
              const Spacer(),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 5,
                runSpacing: 5,
                children: [
                  for (final t in tags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: c.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        t,
                        style: TextStyle(
                          color: Color.lerp(c, Colors.white, 0.45),
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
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

  Future<void> _handleCreateStory() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1A1625),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const Text(
                'Create Story',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 16),
              _storySourceTile(ctx, Icons.camera_alt_outlined, 'Camera',
                  'Take a photo', 'camera'),
              _storySourceTile(ctx, Icons.photo_outlined, 'Gallery Photo',
                  'Choose from photos', 'photo'),
              _storySourceTile(ctx, Icons.videocam_outlined, 'Gallery Video',
                  'Choose a video', 'video'),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );

    if (choice == null || !mounted) return;

    try {
      if (choice == 'video') {
        final XFile? picked =
            await _picker.pickVideo(source: ImageSource.gallery);
        if (picked == null || !mounted) return;
        final result = await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                StoryEditorScreen(mediaFile: File(picked.path), type: 'video'),
          ),
        );
        if (result == true && mounted) _fetchData();
        return;
      }

      final XFile? picked = await _picker.pickImage(
        source: choice == 'camera' ? ImageSource.camera : ImageSource.gallery,
      );
      if (picked == null || !mounted) return;

      // Crop to the post shape (5:7) first, so stories match photo posts; the
      // editor then frames it with the Goreto logo.
      final cropped = await ImageCropper().cropImage(
        sourcePath: picked.path,
        aspectRatio: const CropAspectRatio(ratioX: 5, ratioY: 7),
        compressQuality: 92,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop Story',
            toolbarColor: const Color(0xFF0D0B14),
            toolbarWidgetColor: Colors.white,
            backgroundColor: const Color(0xFF0D0B14),
            activeControlsWidgetColor: const Color(0xFFD946EF),
            lockAspectRatio: true,
            hideBottomControls: true,
          ),
          IOSUiSettings(
            title: 'Crop Story',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
            aspectRatioPickerButtonHidden: true,
          ),
        ],
      );
      if (cropped == null || !mounted) return; // cancelled
      final result = await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) =>
              StoryEditorScreen(mediaFile: File(cropped.path), type: 'image'),
        ),
      );
      if (result == true && mounted) _fetchData();
    } catch (e) {
      if (!mounted) return;
      NeonToast.error(context, 'Story upload failed: $e');
    }
  }

  Widget _storySourceTile(BuildContext ctx, IconData icon, String title,
      String subtitle, String value) {
    return ListTile(
      leading: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFD946EF), Color(0xFF8B5CF6)],
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: Colors.white, size: 22),
      ),
      title: Text(title,
          style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w500)),
      subtitle: Text(subtitle,
          style: const TextStyle(color: Colors.white54, fontSize: 12)),
      onTap: () => Navigator.pop(ctx, value),
    );
  }

  Future<void> _openSearch() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SearchScreen()),
    );
  }

  Future<void> _openNotifications() async {
    await SoundService().playNotification();
    if (!mounted) return;

    Navigator.push(
      context,
      MaterialPageRoute(builder: (p6_0) => const NotificationsScreen()),
    ).then((_) {
      if (mounted) {
        _fetchLiveAppNotifications();
      }
    });
  }

  void _showCreatePostOptions() {
    // Guests see this screen too now, so posting has to prompt for an account
    // instead of opening a composer whose upload would fail.
    final auth = Provider.of<AuthProvider>(context, listen: false);
    if (auth.isGuest || !auth.isAuthenticated) {
      LoginRequiredSheet.show(context, feature: 'create a post');
      return;
    }

    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      builder: (ctx) {
        void pick(Future<void> Function() action) {
          FeedbackFx.play(Fx.tap);
          Navigator.pop(ctx);
          action();
        }

        return _createSheetShell(
          ctx,
          icon: Icons.add_rounded,
          iconColors: const [Color(0xFFFF007F), Color(0xFFD946EF)],
          title: 'Create Post',
          subtitle: 'What do you want to share today?',
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _createKindTile(
                      icon: Icons.notes_rounded,
                      title: 'Text',
                      subtitle: 'Share a thought',
                      colors: const [Color(0xFFD946EF), Color(0xFF8B5CF6)],
                      onTap: () => pick(() async {
                        final result = await _openPublishPostScreen(
                          const PublishPostScreen(mediaType: 'text'),
                        );
                        if (result == true) await _refreshFeedAndScrollTop();
                      }),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _createKindTile(
                      icon: Icons.photo_rounded,
                      title: 'Photo',
                      subtitle: 'From gallery',
                      colors: const [Color(0xFF22C55E), Color(0xFF06B6D4)],
                      onTap: () => pick(() => _handleUpload('image')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _createKindTile(
                      icon: Icons.movie_filter_rounded,
                      title: 'Reel',
                      subtitle: 'Record or upload',
                      colors: const [Color(0xFF3B82F6), Color(0xFF06B6D4)],
                      onTap: () => pick(() => _handleUpload('reel')),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  /// A square-ish option in the Create Post sheet: glowing gradient icon,
  /// title and a short hint on a tinted neon card.
  Widget _createKindTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required List<Color> colors,
    required VoidCallback onTap,
  }) {
    final c = colors.first;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        splashColor: c.withValues(alpha: 0.18),
        highlightColor: c.withValues(alpha: 0.08),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(8, 16, 8, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                c.withValues(alpha: 0.2),
                colors.last.withValues(alpha: 0.04),
              ],
            ),
            border: Border.all(color: c.withValues(alpha: 0.35)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: c.withValues(alpha: 0.5),
                      blurRadius: 16,
                      spreadRadius: -4,
                    ),
                  ],
                ),
                child: Icon(icon, color: Colors.white, size: 24),
              ),
              const SizedBox(height: 12),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 11,
                  height: 1.25,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0B14),
      extendBody: true,
      // Swipe left / right on a page to move between the bottom tabs (Home ->
      // Reels -> Match -> Chats -> Profile). Horizontal lists, cards and the
      // feed's vertical scroll win their own drags first. Not on the Match
      // tab: there a left / right swipe on a card means pass / like.
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _currentIndex == 2 ? null : _onBodyDragStart,
        onHorizontalDragUpdate: _currentIndex == 2 ? null : _onBodyDragUpdate,
        onHorizontalDragEnd: _currentIndex == 2 ? null : _onBodySwipe,
        child: AnimatedBuilder(
          animation: _feedController,
          builder: (context, _) {
            // MatchTab manages its own top padding (status bar + header)
            if (_currentIndex == 2) {
              return _buildBody();
            }
            return Padding(
              padding: EdgeInsets.only(top: MediaQuery.of(context).padding.top),
              child: Stack(
                children: [
                  if (_isLoading && _feed.isEmpty && _currentIndex == 0)
                    const Center(
                      child: CircularProgressIndicator(
                        color: GalacticTheme.laserPink,
                      ),
                    )
                  else
                    _buildBody(),
                  _buildUploadIndicator(),
                ],
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: Padding(
        padding: EdgeInsets.only(
          left: 48,
          right: 48,
          bottom: MediaQuery.of(context).padding.bottom + 2,
        ),
        child: Container(
          height: 54,
          decoration: BoxDecoration(
            color: const Color(0xFF0D0B14).withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(36),
            border: Border.all(
              color: const Color(0xFFFF295C).withValues(alpha: 0.15),
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _buildNavItem(Icons.home_rounded, "Home", 0),
              _buildNavItemTap(
                Icons.play_circle_outline_rounded,
                "Reels",
                _openReelsTab,
              ),
              // Center Match button — slightly raised
              GestureDetector(
                onTap: () => _onTabTapped(2),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFF295C), Color(0xFFBF5AF2)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFFFF295C).withValues(alpha: 0.45),
                        blurRadius: 14,
                        spreadRadius: 0,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.local_fire_department_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ),
              _buildNavItem(Icons.chat_bubble_outline_rounded, "Chat", 3,
                  badgeCount: _unreadChatCount),
              _buildNavItem(Icons.person_outline_rounded, "Profile", 4),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNavItemTap(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white54, size: 19),
            const SizedBox(height: 2),
            Text(
              label,
              style: const TextStyle(color: Colors.white38, fontSize: 8.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavItem(IconData icon, String label, int index,
      {int badgeCount = 0}) {
    final isSelected = _currentIndex == index;
    return GestureDetector(
      onTap: () {
        if (!isSelected) FeedbackFx.play(Fx.tick);
        _onTabTapped(index);
      },
      behavior: HitTestBehavior.opaque,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: isSelected
              ? GalacticTheme.laserPink.withValues(alpha: 0.15)
              : Colors.transparent,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  icon,
                  color: isSelected
                      ? GalacticTheme.laserPink
                      : const Color(0xCCFFFFFF),
                  size: 20,
                ),
                if (badgeCount > 0)
                  Positioned(
                    right: -6,
                    top: -5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 1),
                      constraints:
                          const BoxConstraints(minWidth: 15, minHeight: 15),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF0055),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: const Color(0xFF0A0A0A), width: 1.2),
                      ),
                      child: Center(
                        child: Text(
                          badgeCount > 99 ? '99+' : '$badgeCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            height: 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 1),
            if (isSelected)
              Container(
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  color: GalacticTheme.laserPink,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: GalacticTheme.laserPink.withValues(alpha: 0.6),
                      blurRadius: 4,
                    ),
                  ],
                ),
              )
            else
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xB3FFFFFF),
                  fontSize: 8.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// A quick horizontal swipe on a tab's page moves to the next / previous
  /// bottom tab. Reels (tab 1) opens its full-screen page.
  double _bodyDragDx = 0;
  int _bodyDetents = 0;

  void _onBodyDragStart(DragStartDetails d) {
    _bodyDragDx = 0;
    _bodyDetents = 0;
  }

  /// Feather-light vibration while the finger drags sideways (once when the
  /// drag clearly starts, once more when it is far enough to switch tabs).
  void _onBodyDragUpdate(DragUpdateDetails d) {
    _bodyDragDx += d.delta.dx;
    const marks = [24.0, 90.0];
    while (_bodyDetents < marks.length &&
        _bodyDragDx.abs() >= marks[_bodyDetents]) {
      _bodyDetents++;
      FeedbackFx.dragDetent();
    }
  }

  void _onBodySwipe(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    if (v.abs() < 650) return;
    final next = _currentIndex + (v < 0 ? 1 : -1);
    if (next < 0 || next > 4) return;
    _onTabTapped(next, fromSwipe: true);
  }

  void _onTabTapped(int index, {bool fromSwipe = false}) {
    if (index == 1) {
      _openReelsTab();
      return;
    }

    final auth = Provider.of<AuthProvider>(context, listen: false);

    // Guest Gating
    if (auth.isGuest) {
      // Allow Home(0)
      // Block Match(2), Message(3), Profile(4)
      if (index == 2 || index == 3 || index == 4) {
        LoginRequiredSheet.show(
          context,
          feature: index == 2
              ? 'find matches'
              : (index == 3 ? 'chat' : 'view profile'),
        );
        return;
      }
    }

    // A swipe ends with the short "tot"; a tap keeps the tap sound.
    if (fromSwipe) {
      FeedbackFx.play(Fx.settle);
    } else {
      SoundService().playTap();
    }
    final wasHome = _currentIndex == 0;
    setState(() => _currentIndex = index);
    if (wasHome && index != 0) _stopBlink();
    if (!wasHome && index == 0) _initBlinkService();
    UsageTracker.instance.setHomeTab(const [
      'Home feed',
      'Reels',
      'Matches',
      'Chats',
      'Profile'
    ][index.clamp(0, 4)]);
    // Refresh the chat-tab badge shortly after opening Chat (messages get
    // marked read there) or returning to Home.
    if (index == 3 || index == 0) {
      Future.delayed(const Duration(milliseconds: 1200), () {
        if (mounted) _fetchLiveAppNotifications();
      });
    }
  }

  Widget _buildBody() {
    switch (_currentIndex) {
      case 0:
        return _buildHomeContent();
      case 1:
        return const SizedBox.shrink(); // Reels opens immersive route
      case 2:
        return const MatchTab(); // ← Full Match Tab with carousel + Random Call
      case 3:
        return _chatListScreen; // persistent — keeps polling timer alive
      case 4:
        // The body above is already padded below the status bar, so tell the
        // profile there is no top inset left; otherwise its top icons were
        // pushed down a second status-bar height.
        return MediaQuery.removePadding(
          context: context,
          removeTop: true,
          child: _profileScreen, // single persistent instance
        );
      default:
        return _buildHomeContent();
    }
  }

  /// Small floating pill above the bottom bar while a post uploads: a thumb
  /// with a progress ring, what is uploading and how far along, then
  /// "Posted" (tap to see it) or "Failed" with Retry.
  Widget _buildUploadIndicator() {
    return ListenableBuilder(
      listenable: UploadManager.instance,
      builder: (context, _) {
        final um = UploadManager.instance;
        if (um.status == UploadStatus.idle) return const SizedBox.shrink();

        final task = um.task;
        final type = (task?.mediaType ?? '').toLowerCase();
        final isVideo = type == 'reel' || type == 'video';
        final isPhoto = type == 'image' || type == 'photo';
        final kind = isVideo ? 'reel' : (isPhoto ? 'photo' : 'post');
        final thumbPath = isPhoto ? task?.mediaPath : task?.thumbnailPath;
        final uploading = um.status == UploadStatus.uploading;
        final done = um.status == UploadStatus.done;
        final failed = um.status == UploadStatus.failed;
        // Bytes are all sent but the server is still preparing the video.
        final finishing = uploading && um.progress >= 0.995;

        final accent = failed
            ? const Color(0xFFFF5A5F)
            : done
                ? const Color(0xFF10B981)
                : const Color(0xFFD946EF);

        final String title;
        final String subtitle;
        if (failed) {
          title = 'Upload failed';
          subtitle = (um.error ?? '').trim().isEmpty
              ? 'Check your connection'
              : um.error!.trim();
        } else if (done) {
          title = 'Your $kind is live';
          subtitle = 'Tap to see it';
        } else if (finishing) {
          title = 'Finishing up…';
          subtitle = isVideo ? 'Preparing your reel' : 'Almost done';
        } else {
          title = 'Uploading $kind';
          subtitle =
              um.progress > 0 ? '${(um.progress * 100).toInt()}%' : 'Starting…';
        }

        Widget thumb() {
          Widget inner;
          if (thumbPath != null &&
              thumbPath.isNotEmpty &&
              File(thumbPath).existsSync()) {
            inner = Image.file(File(thumbPath),
                width: 36, height: 36, fit: BoxFit.cover, cacheWidth: 108);
          } else {
            inner = Container(
              width: 36,
              height: 36,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFFF007F), Color(0xFF8B5CF6)],
                ),
              ),
              child: Icon(
                isVideo
                    ? Icons.movie_filter_rounded
                    : (isPhoto ? Icons.photo_rounded : Icons.notes_rounded),
                color: Colors.white,
                size: 18,
              ),
            );
          }
          return SizedBox(
            width: 36,
            height: 36,
            child: Stack(
              alignment: Alignment.center,
              children: [
                ClipRRect(
                    borderRadius: BorderRadius.circular(10), child: inner),
                if (uploading)
                  Container(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                if (uploading)
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      value:
                          (um.progress > 0 && !finishing) ? um.progress : null,
                      strokeWidth: 2.4,
                      color: Colors.white,
                      backgroundColor: Colors.white.withValues(alpha: 0.2),
                    ),
                  ),
                if (!uploading)
                  Positioned(
                    right: -1,
                    bottom: -1,
                    child: Container(
                      padding: const EdgeInsets.all(1.5),
                      decoration: const BoxDecoration(
                        color: Color(0xFF120E1A),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        done ? Icons.check_circle_rounded : Icons.error_rounded,
                        color: accent,
                        size: 14,
                      ),
                    ),
                  ),
              ],
            ),
          );
        }

        final pill = Container(
          constraints: const BoxConstraints(maxWidth: 320),
          padding: const EdgeInsets.all(1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              colors: [
                accent.withValues(alpha: 0.75),
                const Color(0xFF06B6D4).withValues(alpha: failed ? 0.2 : 0.45),
              ],
            ),
            boxShadow: [
              BoxShadow(
                color: accent.withValues(alpha: 0.28),
                blurRadius: 18,
                spreadRadius: -4,
              ),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(17),
            child: Container(
              color: const Color(0xF2120E1A),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        thumb(),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: failed
                                      ? const Color(0xFFFF8A8E)
                                      : Colors.white.withValues(alpha: 0.55),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (failed) ...[
                          const SizedBox(width: 8),
                          GestureDetector(
                            onTap: () {
                              FeedbackFx.play(Fx.tap);
                              um.retry();
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFF007F),
                                    Color(0xFFD946EF)
                                  ],
                                ),
                              ),
                              child: const Text(
                                'Retry',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                        if (done) ...[
                          const SizedBox(width: 6),
                          Icon(Icons.chevron_right_rounded,
                              color: Colors.white.withValues(alpha: 0.6),
                              size: 20),
                        ],
                        if (!uploading)
                          GestureDetector(
                            onTap: um.dismiss,
                            behavior: HitTestBehavior.opaque,
                            child: Padding(
                              padding: const EdgeInsets.only(left: 6, right: 2),
                              child: Icon(Icons.close_rounded,
                                  color: Colors.white.withValues(alpha: 0.45),
                                  size: 17),
                            ),
                          ),
                        if (uploading) const SizedBox(width: 6),
                      ],
                    ),
                  ),
                  if (uploading)
                    SizedBox(
                      height: 2.5,
                      child: LinearProgressIndicator(
                        value: (um.progress > 0 && !finishing)
                            ? um.progress
                            : null,
                        backgroundColor: Colors.white.withValues(alpha: 0.06),
                        valueColor:
                            const AlwaysStoppedAnimation(Color(0xFFD946EF)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );

        return Positioned(
          left: 16,
          right: 16,
          // Floats just above the bottom nav bar (54 high + its 2px lift).
          bottom: MediaQuery.of(context).padding.bottom + 54 + 2 + 12,
          child: Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: 1),
              duration: const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              builder: (context, v, child) => Opacity(
                opacity: v,
                child: Transform.translate(
                  offset: Offset(0, (1 - v) * 16),
                  child: child,
                ),
              ),
              child: GestureDetector(
                onTap: done
                    ? () {
                        _refreshFeedAndScrollTop();
                        um.dismiss();
                      }
                    : null,
                child: pill,
              ),
            ),
          ),
        );
      },
    );
  }

  // --- HELPER: NEON CIRCLE BUTTON (For Header) ---
  /// Home top-right: search, notifications and settings in one slim glass
  /// pill with a thin pink→cyan neon edge.
  Widget _buildHeaderActions({
    required VoidCallback onSearch,
    required VoidCallback onNotifications,
    required VoidCallback onSettings,
    int unread = 0,
  }) {
    Widget item(IconData icon, VoidCallback onTap,
        {int badge = 0, String tip = ''}) {
      return Tooltip(
        message: tip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            FeedbackFx.play(Fx.tap);
            onTap();
          },
          child: SizedBox(
            width: 40,
            height: 38,
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                Icon(icon, color: Colors.white, size: 21),
                if (badge > 0)
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Container(
                      constraints:
                          const BoxConstraints(minWidth: 16, minHeight: 16),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFF007F), Color(0xFFD946EF)],
                        ),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: const Color(0xFF0D0A14), width: 1.5),
                      ),
                      child: Text(
                        badge > 99 ? '99+' : '$badge',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            height: 1.1),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    Widget divider() => Container(
          width: 1,
          height: 16,
          color: Colors.white.withValues(alpha: 0.10),
        );

    return Container(
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(colors: [
          const Color(0xFFD946EF).withValues(alpha: 0.65),
          const Color(0xFF06B6D4).withValues(alpha: 0.65),
        ]),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFD946EF).withValues(alpha: 0.18),
            blurRadius: 14,
            spreadRadius: -2,
          ),
        ],
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(
          color: const Color(0xF0120E1A),
          borderRadius: BorderRadius.circular(21),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            item(Icons.search_rounded, onSearch, tip: 'Search'),
            divider(),
            item(
              unread > 0
                  ? Icons.notifications_rounded
                  : Icons.notifications_none_rounded,
              onNotifications,
              badge: unread,
              tip: 'Notifications',
            ),
            divider(),
            item(Icons.settings_outlined, onSettings, tip: 'Settings'),
          ],
        ),
      ),
    );
  }

  Future<void> _onRefreshFeed() async {
    await _feedController.loadFeed(force: true);
  }

  Widget _buildHomeContent() {
    final filteredFeed =
        _feedController.items.where(_isRenderableFeedPost).toList();

    // Guests share this screen, but everything that acts on *your* account
    // (composer, quick post actions, stories, search/notifications/settings)
    // is hidden so guest mode still reads as a browse-only experience.
    final auth = Provider.of<AuthProvider>(context);
    final isGuestView = auth.isGuest || !auth.isAuthenticated;

    return RefreshIndicator(
      onRefresh: _onRefreshFeed,
      color: const Color(0xFFD946EF),
      backgroundColor: const Color(0xFF1A1A2E),
      displacement: 60,
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (notification) {
          // Only snap on the feed's OWN vertical scroll (depth 0). Nested
          // horizontal scrollables — e.g. the "People you may know" strip —
          // bubble up ScrollEndNotifications at depth > 0; ignoring them stops
          // a horizontal swipe from auto-scrolling the feed vertically.
          if (notification.depth == 0) {
            _snapToNearestCard();
          }
          return false;
        },
        child: CustomScrollView(
          controller: _feedScrollController,
          cacheExtent: 500,
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          slivers: [
            // App Bar / Header (Updated)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(
                  top: 8,
                  left: 16,
                  right: 16,
                  bottom: 8,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    // Logo + daily-streak chip
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // App logo + name (same on every tab).
                        const GoretoBrand(),
                        if (_dailyStreak > 0) ...[
                          const SizedBox(width: 10),
                          _buildStreakChip(),
                        ],
                      ],
                    ),
                    // Neon Header Buttons
                    Row(
                      children: [
                        if (_blinkEnabled) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFD946EF)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: const Color(0xFFD946EF)
                                    .withValues(alpha: 0.4),
                                width: 0.8,
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.remove_red_eye_outlined,
                                    color: Color(0xFFD946EF), size: 12),
                                SizedBox(width: 4),
                                Text('Blink',
                                    style: TextStyle(
                                        color: Color(0xFFD946EF),
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600)),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (!isGuestView)
                          _buildHeaderActions(
                            onSearch: _openSearch,
                            onNotifications: _openNotifications,
                            unread: _unreadNotificationCount,
                            onSettings: () {
                              _stopBlink();
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (p7_0) => const SettingsScreen(),
                                ),
                              ).then((_) => _initBlinkService());
                            },
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // 1. Create Post Area (Cyberpunk/Neon) - account holders only
            if (!isGuestView) SliverToBoxAdapter(child: _buildCreatePostArea()),

            // 2. Stories Area - account holders only
            if (!isGuestView)
              SliverToBoxAdapter(child: _buildStoriesArea(_stories)),

            // 2b. Live Strip (only shown when someone is live)
            SliverToBoxAdapter(child: _buildLiveStrip()),

            // 2c. People you may know
            SliverToBoxAdapter(
              child: DiscoveryStrip(
                type: 'users',
                title: 'People you may know',
                icon: Icons.people_alt_outlined,
                accentColor: const Color(0xFFD946EF),
              ),
            ),

            // 2d. Nearby friends — hidden when user has "Appear in Nearby" OFF
            if (_showNearbyStrip)
              const SliverToBoxAdapter(
                child: DiscoveryStrip(
                  type: 'nearby',
                  title: 'Nearby friends',
                  icon: Icons.near_me_outlined,
                  accentColor: Color(0xFF22C55E),
                ),
              ),

            // Marker to measure where the feed starts for snap calculations
            SliverToBoxAdapter(
              child: Builder(builder: (ctx) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!ctx.mounted) return;
                  final ro = ctx.findRenderObject();
                  if (ro == null) return;
                  final viewport = RenderAbstractViewport.of(ro);
                  final h =
                      viewport.getOffsetToReveal(ro as RenderBox, 0).offset;
                  if (h != _feedHeaderHeight)
                    setState(() => _feedHeaderHeight = h);
                });
                return const SizedBox.shrink();
              }),
            ),

            // 3. Main Feed — snapping cards, each fills the viewport
            SliverFixedExtentList(
              itemExtent: _cardHeight(context),
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  final postIndex = index;
                  if (postIndex < 0 || postIndex >= filteredFeed.length) {
                    return const SizedBox.shrink();
                  }
                  final post = filteredFeed[postIndex];
                  final rawPostId =
                      (post['id'] ?? post['post_id'] ?? '').toString();
                  final stablePostKey = rawPostId.isNotEmpty
                      ? rawPostId
                      : (post['created_at'] ??
                              post['timestamp'] ??
                              post['file_url'] ??
                              post['media_url'] ??
                              post['caption'] ??
                              post.hashCode)
                          .toString();
                  final type =
                      (post['type'] ?? 'image').toString().toLowerCase();

                  final fileUrl = (post['video_url'] ?? post['file_url'] ?? '')
                      .toString()
                      .toLowerCase();
                  final isVideo = type == 'video' ||
                      type == 'reel' ||
                      fileUrl.endsWith('.mp4') ||
                      fileUrl.endsWith('.mov');

                  Null uiOnSubscribe() {
                    final authorId = (post['user_id'] ??
                            post['user']?['id'] ??
                            post['author_id'])
                        ?.toString();
                    if (authorId == null) return;
                    setState(() {
                      for (var p in _feedController.items) {
                        final pAuthorId =
                            (p['user_id'] ?? p['user']?['id'] ?? p['author_id'])
                                ?.toString();
                        if (pAuthorId == authorId) {
                          final wasFollowing = p['is_following'] == true ||
                              p['is_following'] == 1 ||
                              p['is_following'] == '1';
                          p['is_following'] = !wasFollowing;
                        }
                      }
                    });
                  }

                  final Widget feedCard = isVideo
                      ? VideoFeedItem(
                          key: ValueKey('feed_$stablePostKey'),
                          post: post,
                          // Guests browse this same feed. Without this the card
                          // defaults to isGuest: false and its login prompt
                          // never fires, so a guest could like and comment.
                          isGuest: isGuestView,
                          onLike: () {},
                          onComment: () {},
                          onShare: () => _feedController.loadFeed(force: true),
                          onSubscribe: uiOnSubscribe,
                          onDeleted: () => _removePost(post),
                        )
                      : PhotoFeedItem(
                          key: ValueKey('feed_$stablePostKey'),
                          post: post,
                          isActive: index == _activeFeedIndex,
                          isGuest: isGuestView,
                          onLike: () {},
                          onComment: () {},
                          onShare: () => _feedController.loadFeed(force: true),
                          onSubscribe: uiOnSubscribe,
                          onDeleted: () => _removePost(post),
                        );

                  // Each card fills its fixed-extent slot; 8px gap top+bottom
                  return RepaintBoundary(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      child: Container(
                        decoration: isVideo
                            ? _videoCardDecoration
                            : _photoCardDecoration,
                        child: ClipRRect(
                          borderRadius:
                              const BorderRadius.all(Radius.circular(20)),
                          child: feedCard,
                        ),
                      ),
                    ),
                  );
                },
                childCount: filteredFeed.length,
                addAutomaticKeepAlives: false,
                addRepaintBoundaries: true,
              ),
            ),

// Bottom Padding for Nav Bar
            const SliverToBoxAdapter(child: SizedBox(height: 100)),
          ],
        ), // end CustomScrollView
      ), // end NotificationListener
    ); // end RefreshIndicator
  }

  // --- 1. NEON / CYBERPUNK CREATE POST AREA (Refined) ---
  Widget _buildCreatePostArea() {
    final user = Provider.of<AuthProvider>(context);
    final firstName = user.name?.split(' ').first ?? 'User';

    return ValueListenableBuilder<UserProfile?>(
      valueListenable: _profileService.currentProfileNotifier,
      builder: (context, currentProfile, _) {
        return FutureBuilder<UserProfile?>(
          future: _currentUserProfileFuture,
          builder: (context, snapshot) {
            final profile = currentProfile ?? snapshot.data;
            final photoUrl = (profile?.avatar.isNotEmpty == true)
                ? profile!.avatar
                : (profile?.profilePicUrl ?? '');

            return Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
              child: _buildComposerCard(
                firstName: firstName,
                photoUrl: photoUrl,
                gender: profile?.gender,
              ),
            );
          },
        );
      },
    );
  }

  /// "What's on your mind" card: avatar with a neon ring, the prompt, a "+"
  /// button, and Photo / Reel / Live chips underneath.
  Widget _buildComposerCard({
    required String firstName,
    required String photoUrl,
    String? gender,
  }) {
    return Container(
      padding: const EdgeInsets.all(1),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            const Color(0xFFFF007F).withValues(alpha: 0.55),
            const Color(0xFFD946EF).withValues(alpha: 0.25),
            const Color(0xFF06B6D4).withValues(alpha: 0.45),
          ],
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFD946EF).withValues(alpha: 0.14),
            blurRadius: 18,
            spreadRadius: -4,
          ),
        ],
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
        decoration: BoxDecoration(
          color: const Color(0xFF120E1A),
          borderRadius: BorderRadius.circular(21),
        ),
        child: Column(
          children: [
            Row(
              children: [
                GestureDetector(
                  onTap: () => _onTabTapped(4),
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFFFF007F), Color(0xFF06B6D4)],
                      ),
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color(0xFF120E1A),
                      ),
                      child: photoUrl.isNotEmpty && !photoUrl.startsWith('http')
                          ? ClipOval(
                              child: Image.file(File(photoUrl),
                                  width: 40, height: 40, fit: BoxFit.cover),
                            )
                          : ProfileAvatar(
                              url: photoUrl, size: 40, gender: gender),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      FeedbackFx.play(Fx.open);
                      _showCreatePostOptions();
                    },
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          "What's on your mind, $firstName?",
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          'Share a photo, a reel or go live',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.45),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: () {
                    FeedbackFx.play(Fx.open);
                    _showCreatePostOptions();
                  },
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF007F), Color(0xFFD946EF)],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color:
                              const Color(0xFFFF007F).withValues(alpha: 0.45),
                          blurRadius: 12,
                          spreadRadius: -2,
                        ),
                      ],
                    ),
                    child: const Icon(Icons.add_rounded,
                        color: Colors.white, size: 22),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 11),
              child: Container(
                  height: 1, color: Colors.white.withValues(alpha: 0.06)),
            ),
            Row(
              children: [
                Expanded(
                  child: _buildComposerChip(
                    icon: Icons.photo_library_rounded,
                    label: 'Photo',
                    color: const Color(0xFF22C55E),
                    onTap: () => _handleUpload('image'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildComposerChip(
                    icon: Icons.movie_filter_rounded,
                    label: 'Reel',
                    color: const Color(0xFF3B82F6),
                    onTap: () => _handleUpload('reel'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _buildComposerChip(
                    icon: Icons.sensors_rounded,
                    label: 'Live',
                    color: const Color(0xFFF43F5E),
                    live: true,
                    onTap: _openLivePreview,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComposerChip({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
    bool live = false,
  }) {
    return GestureDetector(
      onTap: () {
        FeedbackFx.play(Fx.tap);
        onTap();
      },
      child: Container(
        height: 38,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              color.withValues(alpha: 0.20),
              color.withValues(alpha: 0.07),
            ],
          ),
          border: Border.all(color: color.withValues(alpha: 0.38)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: color, size: 15),
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (live) ...[
              const SizedBox(width: 5),
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  boxShadow: [BoxShadow(color: color, blurRadius: 6)],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // --- CREATE STORY CARD ---
  Widget _buildCreateStoryCard() {
    return ValueListenableBuilder<UserProfile?>(
      valueListenable: _profileService.currentProfileNotifier,
      builder: (context, currentProfile, _) {
        return FutureBuilder<UserProfile?>(
          future: _currentUserProfileFuture,
          builder: (context, snapshot) {
            final profile = currentProfile ?? snapshot.data;
            final photoUrl = (profile?.avatar.isNotEmpty == true)
                ? profile!.avatar
                : (profile?.profilePicUrl ?? '');

            final hasPhoto = photoUrl.isNotEmpty;
            return GestureDetector(
              onTap: () {
                FeedbackFx.play(Fx.open);
                _handleCreateStory();
              },
              child: Container(
                width: 94,
                padding: const EdgeInsets.all(1.2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(18),
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFFF007F),
                      Color(0xFFD946EF),
                      Color(0xFF06B6D4)
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFFF007F).withValues(alpha: 0.28),
                      blurRadius: 14,
                      spreadRadius: -3,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(17),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Your photo fills the card (default face if none).
                      if (hasPhoto)
                        _safeStoryImage(photoUrl,
                            fit: BoxFit.cover, memCacheWidth: 220)
                      else
                        DecoratedBox(
                          decoration: const BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0xFF2A1640), Color(0xFF120E1A)],
                            ),
                          ),
                          child: Align(
                            alignment: const Alignment(0, -0.35),
                            child: DefaultAvatar.of(
                                size: 50, gender: profile?.gender),
                          ),
                        ),
                      // Shade for the label.
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.45, 1.0],
                            colors: [Colors.transparent, Color(0xE6000000)],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 10,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFF007F),
                                    Color(0xFFD946EF)
                                  ],
                                ),
                                border:
                                    Border.all(color: Colors.white, width: 2),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFFF007F)
                                        .withValues(alpha: 0.6),
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                              child: const Icon(Icons.add_rounded,
                                  color: Colors.white, size: 18),
                            ),
                            const SizedBox(height: 5),
                            const Text(
                              'Create story',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // --- LIVE STRIP (shown above filter chips when anyone is live) ---
  Widget _buildLiveStrip() {
    if (_homeLiveUsers.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.red,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    '\u25cf LIVE',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w900,
                      letterSpacing: 0.5,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                const Text(
                  'Live Now',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: _fetchHomeLiveUsers,
                  child: const Icon(Icons.refresh_rounded,
                      color: Color(0xFF8E8E93), size: 18),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 96,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              itemCount: _homeLiveUsers.length,
              itemBuilder: (context, index) {
                final u = _homeLiveUsers[index];
                final name = (u['name'] ?? u['user_name'] ?? 'User').toString();
                final avatar =
                    (u['avatar'] ?? u['profile_pic'] ?? '').toString();
                final viewers =
                    int.tryParse((u['viewers'] ?? 0).toString()) ?? 0;
                final userId = (u['user_id'] ?? u['id'] ?? '').toString();
                return GestureDetector(
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => LiveRoomScreen(
                        userId: userId,
                        userName: name,
                        userAvatar: avatar.isNotEmpty ? avatar : null,
                        viewerCount: viewers,
                      ),
                    ),
                  ),
                  child: Container(
                    width: 70,
                    margin: const EdgeInsets.only(right: 10),
                    child: Column(
                      children: [
                        Stack(
                          alignment: Alignment.bottomCenter,
                          clipBehavior: Clip.none,
                          children: [
                            Container(
                              width: 62,
                              height: 62,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                gradient: const LinearGradient(
                                  colors: [
                                    Color(0xFFFF007F),
                                    Color(0xFFD946EF)
                                  ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: const Color(0xFFFF007F)
                                        .withValues(alpha: 0.45),
                                    blurRadius: 10,
                                    spreadRadius: 1,
                                  ),
                                ],
                              ),
                              padding: const EdgeInsets.all(2.5),
                              child: CircleAvatar(
                                backgroundColor: const Color(0xFF1A1A1A),
                                backgroundImage: avatar.isNotEmpty &&
                                        avatar.startsWith('http')
                                    ? CachedNetworkImageProvider(avatar)
                                    : null,
                                child:
                                    avatar.isEmpty || !avatar.startsWith('http')
                                        ? Text(
                                            name.isNotEmpty
                                                ? name[0].toUpperCase()
                                                : '?',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                              fontSize: 18,
                                            ),
                                          )
                                        : null,
                              ),
                            ),
                            Positioned(
                              bottom: -4,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.red,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                      color: const Color(0xFF0A0A0F),
                                      width: 1.5),
                                ),
                                child: const Text(
                                  'LIVE',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 8,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          name,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w500),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // --- 2. STORIES AREA â€” grouped by user (Task 1) ---
  Widget _buildStoriesArea(List<dynamic> stories) {
    // Group flat list â†’ one circle per user
    final grouped = _groupStoriesByUser(stories);
    final userIds = grouped.keys.toList();
    // Your own story comes first, right after the "create" card.
    final myId = UserPrefsCache.instance.userId ?? '';
    if (myId.isNotEmpty && userIds.remove(myId)) userIds.insert(0, myId);

    return Container(
      height: 164,
      margin: const EdgeInsets.only(bottom: 16),
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: userIds.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) return _buildCreateStoryCard();
          final uid = userIds[index - 1];
          final userStories = grouped[uid]!;
          return Padding(
            padding: const EdgeInsets.only(left: 10),
            // Pass the FULL list for this user â€” one circle, all stories
            child: _buildUserStoryCard(userStories),
          );
        },
      ),
    );
  }

  String _normalizeStoryUrl(dynamic raw) {
    if (raw == null) return '';
    String value = raw.toString().trim();
    if (value.isEmpty) return '';
    if (value.startsWith('[')) {
      try {
        final cleaned = value.replaceAll(RegExp(r'[\[\]"\s]'), '');
        final first = cleaned.split(',').first.trim();
        if (first.isNotEmpty) value = first;
      } catch (_) {}
    }
    return value;
  }

  bool _isVideoStory(Map<String, dynamic> story) {
    final type = (story['type'] ?? '').toString().toLowerCase();
    final mediaUrl = _normalizeStoryUrl(
      story['file_url'] ??
          story['media_url'] ??
          story['image'] ??
          story['image_url'],
    ).toLowerCase();
    return type == 'video' ||
        mediaUrl.endsWith('.mp4') ||
        mediaUrl.endsWith('.mov') ||
        mediaUrl.endsWith('.m4v') ||
        mediaUrl.endsWith('.webm');
  }

  String _resolveStoryPreviewMediaUrl(Map<String, dynamic> story) {
    final thumb = _normalizeStoryUrl(
      story['thumbnail_url'] ?? story['thumb_url'] ?? story['image_url'],
    );
    if (thumb.isNotEmpty) return thumb;

    final media = _normalizeStoryUrl(
      story['file_url'] ?? story['media_url'] ?? story['image'],
    );

    // For video stories without thumbnail, return empty so placeholder asset is used.
    if (_isVideoStory(story) && media.isNotEmpty) return '';
    return media;
  }

  Widget _storyPlaceholder({bool showPlay = false}) {
    return Container(
      color: const Color(0xFF1E1E1E),
      child: Stack(
        fit: StackFit.expand,
        children: [
          SvgPicture.asset(_storyPlaceholderAsset, fit: BoxFit.cover),
          Container(color: Colors.black.withValues(alpha: 0.25)),
          if (showPlay)
            const Center(
              child: Icon(
                Icons.play_circle_fill_rounded,
                color: Colors.white70,
                size: 34,
              ),
            ),
        ],
      ),
    );
  }

  Widget _safeStoryImage(
    String url, {
    bool showPlay = false,
    int memCacheWidth = 400,
    // Width-only decode preserves aspect ratio. Setting both forces a square
    // decode that STRETCHES the thumbnail.
    int? memCacheHeight,
    BoxFit fit = BoxFit.cover,
  }) {
    if (url.isEmpty) {
      return _storyPlaceholder(showPlay: showPlay);
    }

    if (url.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: url,
        fit: fit,
        memCacheWidth: memCacheWidth,
        memCacheHeight: memCacheHeight,
        placeholder: (_, __) => _storyPlaceholder(showPlay: showPlay),
        errorWidget: (_, __, ___) => _storyPlaceholder(showPlay: showPlay),
      );
    }

    return Image.file(
      File(url),
      fit: fit,
      errorBuilder: (_, __, ___) => _storyPlaceholder(showPlay: showPlay),
    );
  }

  Widget _safeStoryAvatar(String avatarUrl, {double size = 28}) {
    Widget img;
    if (avatarUrl.isEmpty) {
      img = _storyPlaceholder();
    } else if (avatarUrl.startsWith('http')) {
      img = CachedNetworkImage(
        imageUrl: avatarUrl,
        fit: BoxFit.cover,
        memCacheWidth: 200,
        placeholder: (_, __) => _storyPlaceholder(),
        errorWidget: (_, __, ___) => _storyPlaceholder(),
      );
    } else {
      img = Image.file(
        File(avatarUrl),
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _storyPlaceholder(),
      );
    }
    // SizedBox enforces a perfect square so ClipOval always clips to a circle.
    return SizedBox(
      width: size,
      height: size,
      child: ClipOval(child: img),
    );
  }

  // --- UPDATED USER STORY CARD â€” receives ALL stories for one user ---
  Widget _buildUserStoryCard(List<dynamic> userStories) {
    // Use the LATEST story (last in list) as the thumbnail
    final storyRaw = userStories.last;
    final story = storyRaw is Map
        ? Map<String, dynamic>.from(storyRaw)
        : <String, dynamic>{};
    final imageUrl = _resolveStoryPreviewMediaUrl(story);
    // stories.php returns the display name as `user_name` (and handle as
    // `user_handle`) — include them so the tray shows the real name, not 'User'.
    final myId = UserPrefsCache.instance.userId ?? '';
    final storyOwner = (story['user_id'] ?? story['userId'] ?? '').toString();
    final name = (myId.isNotEmpty && storyOwner == myId)
        ? 'Your story'
        : (story['author_name'] ??
                story['user_name'] ??
                story['name'] ??
                story['username'] ??
                story['user_handle'] ??
                'User')
            .toString();
    final userAvatar = _normalizeStoryUrl(
      story['author_avatar'] ??
          story['avatar_url'] ??
          story['userImage'] ??
          story['user_avatar'] ??
          story['profile_pic'] ??
          story['user_profile_pic'],
    );
    final isVideoStory = _isVideoStory(story);
    final storyCount = userStories.length;

    return GestureDetector(
      onTap: () => _openStoryViewer(userStories),
      child: Container(
        width: 100,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFD946EF), width: 1.5),
          boxShadow: const [
            BoxShadow(
              color: Color(0xFFD946EF),
              blurRadius: 14,
              spreadRadius: -1,
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(19),
          child: Stack(
            children: [
              Positioned.fill(
                child: _safeStoryImage(
                  imageUrl,
                  showPlay: isVideoStory && imageUrl.isEmpty,
                ),
              ),
              Positioned.fill(
                child: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Colors.black87],
                      stops: [0.5, 1.0],
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 8,
                left: 8,
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    border: GradientBoxBorder(
                      gradient: LinearGradient(
                        colors: [Color(0xFFD946EF), Color(0xFF06B6D4)],
                      ),
                      width: 2,
                    ),
                  ),
                  child: _safeStoryAvatar(userAvatar),
                ),
              ),
              // Username label
              Positioned(
                bottom: 8,
                left: 10,
                right: 4,
                child: Text(
                  name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              // Story count badge (only shown when user has >1 story)
              if (storyCount > 1)
                Positioned(
                  top: 8,
                  right: 8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFFF007F), Color(0xFF00E5FF)],
                      ),
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFFF007F).withValues(alpha: 0.5),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                    child: Text(
                      '$storyCount',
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
        ),
      ),
    );
  }
}
