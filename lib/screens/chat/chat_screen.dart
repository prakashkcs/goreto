import 'dart:async';
import 'package:love_vibe_pro/widgets/message_banner.dart';
import 'package:love_vibe_pro/services/nickname_store.dart';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:image_picker/image_picker.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:love_vibe_pro/core/theme.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/models/message.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/models/call_session.dart';
import 'package:love_vibe_pro/screens/chat/call/webrtc_call_screen.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/chat_link_text.dart';
import 'package:love_vibe_pro/services/subscription_plan_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:love_vibe_pro/config/app_env.dart';
import 'package:love_vibe_pro/widgets/manage_user_sheet.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/socket_service.dart';
import 'package:love_vibe_pro/services/chat_package_service.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/services/wallet_service.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:dio/dio.dart';
import 'package:gal/gal.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:video_player/video_player.dart';
import 'package:chewie/chewie.dart';
import 'package:love_vibe_pro/services/fast_audio_source.dart';
import 'package:love_vibe_pro/utils/date_util.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/widgets/gift_thanks.dart';
import 'package:love_vibe_pro/widgets/reaction_bar.dart';
import 'package:love_vibe_pro/services/gift_catalog.dart';
import 'package:love_vibe_pro/widgets/guest_gate.dart';

class ChatScreen extends StatefulWidget {
  final String userId;
  final String userName;
  final String? userAvatar;

  /// Sent automatically once the chat opens (e.g. a gift thank-you).
  final String? initialMessage;

  const ChatScreen({
    super.key,
    required this.userId,
    required this.userName,
    this.userAvatar,
    this.initialMessage,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

String _friendlyError(Object e) {
  if (e is DioException) {
    final serverMsg = e.response?.data is Map
        ? e.response!.data['message']?.toString()
        : null;
    if (serverMsg != null && serverMsg.isNotEmpty) return serverMsg;
    final code = e.response?.statusCode;
    if (code != null) {
      if (code >= 500) return 'Server error. Please try again.';
      if (code == 401 || code == 403) return 'Session expired. Please log in again.';
      if (code == 404) return 'Content not found.';
    }
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return 'Connection timed out. Check your internet.';
    }
    return 'No internet connection.';
  }
  if (e is SocketException) return 'No internet connection.';
  // Plain Exception('...') — surface the server message (e.g. "Start a chat
  // session to message this user.") so callers can detect specific cases
  // instead of collapsing everything to a generic error.
  final s = e.toString();
  if (s.startsWith('Exception: ')) {
    final m = s.substring(11).trim();
    if (m.isNotEmpty) return m;
  }
  return 'Something went wrong. Please try again.';
}

class _ChatScreenState extends State<ChatScreen> with WidgetsBindingObserver {
  /// Signed out / guest: sign-in page instead of the chat.
  bool _guest = false;
  final ChatService _chatService = ChatService.instance;
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final FocusNode _focusNode = FocusNode();
  final AudioRecorder _audioRecorder = AudioRecorder();
  final AudioPlayer _audioPlayer = AudioPlayer();
  final ImagePicker _picker = ImagePicker();

  List<Message> _messages = [];
  bool _isLoading = true;
  bool _isRecording = false;
  bool _isSending = false;
  bool _isRestricted = false;
  bool _isCheckedRestriction = false;
  Duration _recordDuration = Duration.zero;
  Timer? _recordTimer;
  String? _recordedFilePath;

  // Message being played
  String? _playingMessageId;
  Duration _playPosition = Duration.zero;
  StreamSubscription? _positionSub;
  StreamSubscription? _completionSub;

  // Live Sync
  Timer? _liveSyncTimer;
  bool _isSyncingMessages = false;
  int _emptyPollStreak = 0;

  bool _isBlockedByMe = false;
  bool _isBlockedByThem = false;

  bool _isFriend = false;
  String _requestStatus = 'none';
  bool _allowsUnknownInbox = true; // false = recipient blocks strangers
  // True when the viewer has an active paid chat-time session (or subscription)
  // with this creator — bypasses the friends-only block until it expires.
  bool _hasPaidChatAccess = false;

  bool _isDownloading = false;
  final Map<String, Uint8List?> _thumbCache = {};

  // Socket / real-time
  final SocketService _socket = SocketService.instance;
  bool _otherUserOnline = false;
  DateTime? _otherUserLastSeen;
  bool _isOtherTyping = false;
  Timer? _typingResetTimer;
  final List<StreamSubscription<dynamic>> _socketSubs = [];

  // Chat time-package state for this conversation.
  List<ChatPackage> _targetPackages = [];
  int _freeMinLeft = 0;
  bool _hasSubscriptionPlans = false;
  bool _hasFreeChatPlan = false; // plan with freeUnlimitedChat (can_message_first=false)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _guest = !isSignedIn(context);
    if (_guest) return;
    NicknameStore.load();
    NicknameStore.changes.addListener(_onNicknameChanged);
    MessageBanner.openChatUserId = widget.userId;
    MessageBanner.dismiss();
    _loadMessages();
    _startLiveSync();
    _initSocket();
    // Load packages first, then evaluate restriction (so we know if packages exist).
    _loadTargetPpmSettings().then((_) {
      if (mounted) _checkInitialRestriction();
    });
    final first = widget.initialMessage?.trim() ?? '';
    if (first.isNotEmpty) {
      GiftCatalog.load(); // so a gift thank-you shows its picture
      Future.delayed(const Duration(milliseconds: 650), () {
        if (!mounted) return;
        _messageController.text = first;
        _sendTextMessage();
      });
    }
  }

  Future<void> _loadTargetPpmSettings() async {
    try {
      final sellerId = int.tryParse(widget.userId) ?? 0;
      if (sellerId <= 0) return;

      // Load packages, session, and creator subscription plans in parallel.
      final results = await Future.wait([
        ChatPackageService.instance.listPackages(sellerId),
        ChatPackageService.instance.checkSession(sellerId),
        SubscriptionPlanService().getCreatorPlans(sellerId),
      ]);

      final pkgResult = results[0] as ({List<ChatPackage> packages, int freeMinLeft});
      final subPlans = results[2] as List<Map<String, dynamic>>;

      if (!mounted) return;
      setState(() {
        _targetPackages = pkgResult.packages;
        _freeMinLeft = pkgResult.freeMinLeft;
        _hasSubscriptionPlans = subPlans.isNotEmpty;
        _hasFreeChatPlan = subPlans.any((p) {
          final v = p['can_message_first'];
          return v == 0 || v == '0' || v == false;
        });
      });
    } catch (_) {}
  }

  void _startLiveSync() {
    _liveSyncTimer?.cancel();
    // Socket handles new messages in real time; this poll also syncs reactions /
    // pins / edits (message_meta), which the socket doesn't broadcast — so keep
    // it reasonably brisk (4s) even when connected so those reach the other user
    // quickly. Disconnected → adaptive polling (500ms → 1500ms).
    final Duration interval;
    if (_socket.isConnected) {
      interval = const Duration(seconds: 4);
    } else {
      interval = _emptyPollStreak > 10
          ? const Duration(milliseconds: 1500)
          : const Duration(milliseconds: 500);
    }
    _liveSyncTimer = Timer(interval, () {
      if (!mounted) return;
      _syncNewMessages().then((_) => _startLiveSync());
    });
  }

  Future<void> _syncNewMessages() async {
    if (!mounted || _isRestricted || _isSyncingMessages) return;
    _isSyncingMessages = true;

    // Find the highest message ID we currently know about
    String lastId = '0';
    if (_messages.isNotEmpty) {
      int maxVal = 0;
      for (var m in _messages) {
        final val = int.tryParse(m.id) ?? 0;
        if (val > maxVal) maxVal = val;
      }
      lastId = maxVal.toString();
    }

    try {
      final convId = _getConversationId();
      final newMsgs = await _chatService.getNewMessages(convId, lastId, withUserId: widget.userId);

      if (mounted) {
        // Merge: preserve locally-added messages (socket-sent) not yet
        // reflected in the HTTP cache, so they don't vanish mid-sync.
        final cached = _chatService.getCachedMessages(convId);
        final cachedReversed = List<Message>.from(cached.reversed);
        final cachedIds = cachedReversed.map((m) => m.id).toSet();
        final pendingLocal =
            _messages.where((m) => !cachedIds.contains(m.id)).toList();
        final merged = [...pendingLocal, ...cachedReversed];

        // Only rebuild when the visible list actually changed. Avoids a
        // setState + re-sort on every poll tick (key for low-end smoothness).
        if (_messagesChanged(merged)) {
          setState(() => _messages = merged);
        }

        if (newMsgs.isNotEmpty) {
          _emptyPollStreak = 0;
          // Incoming-message sound is handled app-wide by SocketService, so we
          // don't double-play it here.
          _chatService.markAsRead(convId);
        } else {
          _emptyPollStreak++;
        }
      }
    } catch (_) {
    } finally {
      _isSyncingMessages = false;
    }
  }

  Future<void> _checkInitialRestriction() async {
    try {
      final creatorId = int.tryParse(widget.userId);
      if (creatorId == null) return;

      // 1. Already chatting — no restriction.
      if (_messages.isNotEmpty) {
        if (mounted) setState(() => _isCheckedRestriction = true);
        return;
      }

      // 2. Active chat-time session — bypass package gate AND friends-only gate.
      final session = ChatPackageService.instance.current;
      if (session != null && session.active && session.sellerId == creatorId) {
        if (mounted) {
          setState(() {
            _hasPaidChatAccess = true;
            _isCheckedRestriction = true;
          });
        }
        return;
      }

      // 3. Creator has no packages AND no subscription plans → nothing to restrict.
      if (_targetPackages.isEmpty && !_hasSubscriptionPlans) {
        if (mounted) setState(() { _isRestricted = false; _isCheckedRestriction = true; });
        return;
      }

      // 4. Creator has a "free unlimited chat" plan → check if viewer is subscribed.
      if (_hasFreeChatPlan) {
        final isSubscribed = await SubscriptionPlanService().isSubscribedTo(creatorId);
        if (isSubscribed) {
          if (mounted) setState(() { _hasPaidChatAccess = true; _isRestricted = false; _isCheckedRestriction = true; });
          return;
        }
      }

      // 5. Has packages → viewer must buy one.
      if (_targetPackages.isNotEmpty) {
        if (mounted) setState(() { _isRestricted = true; _isCheckedRestriction = true; });
        return;
      }

      // 6. Has subscription plans but no packages → no package gate (can still message).
      if (mounted) setState(() { _isRestricted = false; _isCheckedRestriction = true; });
    } catch (_) {
      // Fail OPEN: a transient error loading packages/session must not wrongly
      // show "Message Restricted" for users who have no paid gate at all (the
      // server still enforces real package/stranger gates on send). Retry the
      // check shortly to pick up the real state.
      if (mounted) {
        setState(() { _isRestricted = false; _isCheckedRestriction = true; });
        Future.delayed(const Duration(seconds: 4), () {
          if (mounted) _checkInitialRestriction();
        });
      }
    }
  }

  void _initSocket() {
    // Subscribe to other user's online status
    _socket.subscribeStatus(widget.userId);

    // Online status changes
    _socketSubs.add(_socket.onOnlineStatus.listen((data) {
      if (!mounted) return;
      final uid = data['user_id']?.toString();
      if (uid != widget.userId) return;
      final online = data['is_online'] == true;
      final rawLastSeen = data['last_seen']?.toString();
      setState(() {
        _otherUserOnline = online;
        if (!online) {
          // Use server-provided last_seen (null when privacy_show_last_seen = 0)
          _otherUserLastSeen = rawLastSeen != null
              ? DateUtil.parseServerTime(rawLastSeen)
              : null;
        }
      });
    }));

    // Incoming messages
    _socketSubs.add(_socket.onNewMessage.listen((msg) {
      if (!mounted) return;
      if (msg.senderId != widget.userId) return;
      setState(() {
        if (!_messages.any((m) => m.id == msg.id)) {
          _messages.insert(0, msg);
          _emptyPollStreak = 0;
        }
      });
      // Sound is played once, app-wide, by SocketService — not here (avoids
      // double tone when the chat screen is open).
      _socket.markRead(widget.userId);
    }));

    // Real-time message actions (reaction / pin / unsend / edit) from the peer.
    _socketSubs.add(_socket.onMessageAction.listen((data) {
      if (!mounted) return;
      _handleIncomingMessageAction(data);
    }));

    // Read receipts (other user read our messages)
    _socketSubs.add(_socket.onReadReceipt.listen((data) {
      if (!mounted) return;
      final readerId = data['reader_id']?.toString();
      if (readerId != widget.userId) return;
      setState(() {
        _messages = _messages
            .map((m) => m.senderId == _socket.currentUserId &&
                    m.status != MessageStatus.read
                ? m.copyWith(
                    status: MessageStatus.read, readAt: DateTime.now())
                : m)
            .toList();
      });
    }));

    // Delivered receipts
    _socketSubs.add(_socket.onDelivered.listen((data) {
      if (!mounted) return;
      final msgId = data['message_id']?.toString();
      if (msgId == null) return;
      setState(() {
        _messages = _messages
            .map((m) => m.id == msgId && m.status == MessageStatus.sent
                ? m.copyWith(status: MessageStatus.delivered)
                : m)
            .toList();
      });
    }));

    // Typing indicator
    _socketSubs.add(_socket.onTyping.listen((data) {
      if (!mounted) return;
      final sid = data['sender_id']?.toString();
      if (sid != widget.userId) return;
      final typing = data['is_typing'] == true;
      setState(() => _isOtherTyping = typing);
      if (typing) {
        _typingResetTimer?.cancel();
        _typingResetTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _isOtherTyping = false);
        });
      }
    }));

    // Mark existing messages as read on open
    _socket.markRead(widget.userId);
  }

  void _onNicknameChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    NicknameStore.changes.removeListener(_onNicknameChanged);
    if (MessageBanner.openChatUserId == widget.userId) {
      MessageBanner.openChatUserId = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    _liveSyncTimer?.cancel();
    _messageController.dispose();
    _scrollController.dispose();
    _focusNode.dispose();
    _recordTimer?.cancel();
    _typingResetTimer?.cancel();
    _myTypingTimer?.cancel();
    _positionSub?.cancel();
    _completionSub?.cancel();
    _audioRecorder.dispose();
    _audioPlayer.dispose();
    for (final sub in _socketSubs) {
      sub.cancel();
    }
    _socket.unsubscribeStatus(widget.userId);
    _socket.sendTyping(widget.userId, isTyping: false);
    super.dispose();
  }

  Future<void> _loadMessages() async {
    try {
      final convId = _getConversationId();
      // Show cached messages instantly (they already carry reactions/pins) so
      // the chat doesn't wait on the network round-trip to render them.
      final cached = _chatService.getCachedMessages(convId);
      if (cached.isNotEmpty && mounted) {
        setState(() {
          _messages = cached.reversed.toList();
          _isLoading = false;
          // There is a chat history, so messaging is allowed: show the input
          // now instead of a second spinner while the check runs.
          _isRestricted = false;
          _isCheckedRestriction = true;
        });
      }
      final messages = await _chatService.getMessages(convId, withUserId: widget.userId);
      if (mounted) {
        setState(() {
          _messages = messages.reversed.toList();
          _isLoading = false;
          _isBlockedByMe = _chatService.isBlockedByMe(widget.userId);
          _isBlockedByThem = _chatService.isBlockedByThem(widget.userId);
          _isFriend = _chatService.isFriend(widget.userId);
          _requestStatus = _chatService.requestStatus(widget.userId);
          _allowsUnknownInbox = _chatService.allowsUnknownInbox(widget.userId);
        });
        _chatService.markAsRead(convId);

        // After loading, if we have messages, we are definitely NOT restricted
        if (_messages.isNotEmpty) {
          setState(() {
            _isRestricted = false;
            _isCheckedRestriction = true;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoading = false);
        NeonToast.error(context, _friendlyError(e));
      }
    }
  }

  /// Cheap field-level diff so the poll only triggers a rebuild when something
  /// the UI actually shows has changed (count, status, content, reaction…).
  bool _messagesChanged(List<Message> next) {
    if (next.length != _messages.length) return true;
    for (int i = 0; i < next.length; i++) {
      final a = next[i];
      final b = _messages[i];
      if (a.id != b.id ||
          a.status != b.status ||
          a.content != b.content ||
          a.reaction != b.reaction ||
          a.isEdited != b.isEdited ||
          a.isDeleted != b.isDeleted ||
          a.isPinned != b.isPinned) {
        return true;
      }
    }
    return false;
  }

  String _getConversationId() {
    final ids = [_chatService.currentUserId, widget.userId]..sort();
    return 'conv_${ids[0]}_${ids[1]}';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_socket.isConnected) _socket.connect();
      _startLiveSync();
    }
  }

  void _hapticFeedback() => FeedbackFx.play(Fx.send);

  // Typing indicator: send while user is typing, clear 2s after they stop
  Timer? _myTypingTimer;

  DateTime _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);

  void _onTextChanged(String text) {
    if (!_socket.isConnected) return;
    _myTypingTimer?.cancel();
    if (text.trim().isEmpty) {
      // Cleared the box: stop the indicator right away.
      _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
      _socket.sendTyping(widget.userId, isTyping: false);
      return;
    }
    // First keystroke goes out at once; then a refresh every 1.5 s keeps
    // the other side's 4 s timeout alive without flooding the socket.
    final now = DateTime.now();
    if (now.difference(_lastTypingSent) > const Duration(milliseconds: 1500)) {
      _lastTypingSent = now;
      _socket.sendTyping(widget.userId, isTyping: true);
    }
    _myTypingTimer = Timer(const Duration(milliseconds: 2500), () {
      _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
      if (_socket.isConnected) {
        _socket.sendTyping(widget.userId, isTyping: false);
      }
    });
  }

  Future<void> _sendTextMessage() async {
    if (_isSending) return;
    final text = _messageController.text.trim();
    if (text.isEmpty) return;

    _messageController.clear();
    _myTypingTimer?.cancel();
    _lastTypingSent = DateTime.fromMillisecondsSinceEpoch(0);
    if (_socket.isConnected) _socket.sendTyping(widget.userId, isTyping: false);
    _hapticFeedback();

    // Optimistic: show message immediately with "sending" status
    final tempId = '${DateTime.now().millisecondsSinceEpoch}';
    final optimisticMsg = Message(
      id: 'tmp_$tempId',
      senderId: _chatService.currentUserId,
      receiverId: widget.userId,
      type: MessageType.text,
      content: text,
      status: MessageStatus.sending,
      createdAt: DateTime.now(),
    );
    setState(() {
      _messages.insert(0, optimisticMsg);
      _isSending = true;
    });

    try {
      // Try socket first, fall back to HTTP
      Message? message;
      if (_socket.isConnected) {
        message = await _socket.sendMessage(
          receiverId: widget.userId,
          content: text,
          tempId: tempId,
        );
      }
      message ??= await _chatService.sendMessage(
        receiverId: widget.userId,
        content: text,
      );

      if (mounted) {
        setState(() {
          final idx = _messages.indexWhere((m) => m.id == optimisticMsg.id);
          if (idx != -1) {
            _messages[idx] = message!;
          } else if (!_messages.any((m) => m.id == message!.id)) {
            _messages.insert(0, message!);
          }
          _isSending = false;
          _emptyPollStreak = 0;
        });
        if (!_socket.isConnected) _syncNewMessages();
      }
    } catch (e) {
      if (mounted) {
        // Remove the optimistic message on failure
        setState(() {
          _messages.removeWhere((m) => m.id == optimisticMsg.id);
          _isSending = false;
        });
        final errMsg = _friendlyError(e);
        // "Paid chat only" / session required — the recipient turned on paid
        // chat. Switch to the buy-package gate immediately so they can't keep
        // trying to send for free.
        final isSessionReq = (e is DioException &&
                e.response?.data is Map &&
                (e.response!.data as Map)['error_code'] == 'session_required') ||
            errMsg.toLowerCase().contains('chat session');
        if (isSessionReq) {
          setState(() {
            _isRestricted = true;
            _isCheckedRestriction = true;
          });
          NeonToast.info(context, errMsg);
          return;
        }
        NeonToast.error(context, errMsg);
        if (errMsg.toLowerCase().contains("stranger") ||
            errMsg.toLowerCase().contains("unknown") ||
            errMsg.toLowerCase().contains("privacy")) {
          // Server confirmed this user doesn't accept messages from strangers.
          // Flip the flag so the input disappears without needing a full reload.
          setState(() => _allowsUnknownInbox = false);
        } else if (errMsg.toLowerCase().contains("block") ||
            errMsg.toLowerCase().contains("unavail")) {
          _loadMessages();
        }
      }
    }
  }

  Future<void> _pickAndSendMedia(
    ImageSource source, {
    bool isVideo = false,
  }) async {
    if (_isSending) return;
    try {
      final XFile? file = isVideo
          ? await _picker.pickVideo(source: source)
          : await _picker.pickImage(source: source, imageQuality: 80);

      if (file == null) return;

      _hapticFeedback();
      setState(() => _isSending = true);

      final message = await _chatService.sendMediaMessage(
        receiverId: widget.userId,
        type: isVideo ? MessageType.video : MessageType.image,
        mediaPath: file.path,
      );

      setState(() {
        _messages.insert(0, message);
        _isSending = false;
      });
    } catch (e) {
      setState(() => _isSending = false);
      NeonToast.error(context, _friendlyError(e));
    }
  }

  Future<void> _startRecording() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted) {
      _showPermissionDialog('microphone');
      return;
    }

    try {
      if (await _audioRecorder.hasPermission()) {
        final dir = await getTemporaryDirectory();
        final path = p.join(
          dir.path,
          'voice_${DateTime.now().millisecondsSinceEpoch}.m4a',
        );
        await _audioRecorder.start(
          const RecordConfig(
            encoder: AudioEncoder.aacLc,
            bitRate: 32000,
            sampleRate: 16000,
            numChannels: 1,
          ),
          path: path,
        );

        setState(() {
          _isRecording = true;
          _recordDuration = Duration.zero;
        });

        _recordTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
          setState(() {
            _recordDuration = Duration(seconds: _recordDuration.inSeconds + 1);
          });
        });
      }
    } catch (e) {
      NeonToast.error(context, 'Could not start recording. Check microphone permission.');
    }
  }

  Future<void> _stopAndSendRecording() async {
    if (_isSending || !_isRecording) return;
    _isRecording = false; // Toggle immediately to prevent double-calls
    _recordTimer?.cancel();

    try {
      final path = await _audioRecorder.stop();
      if (path != null && _recordDuration.inSeconds > 0) {
        _hapticFeedback();
        setState(() => _isSending = true);

        final message = await _chatService.sendVoiceMessage(
          receiverId: widget.userId,
          audioPath: path,
          duration: _recordDuration,
        );

        setState(() {
          _messages.insert(0, message);
          _isRecording = false;
          _isSending = false;
          _recordDuration = Duration.zero;
        });
      } else {
        setState(() {
          _isRecording = false;
          _recordDuration = Duration.zero;
        });
      }
    } catch (e) {
      setState(() {
        _isRecording = false;
        _isSending = false;
        _recordDuration = Duration.zero;
      });
      NeonToast.error(context, _friendlyError(e));
    }
  }

  void _cancelRecording() {
    _recordTimer?.cancel();
    _audioRecorder.stop();
    setState(() {
      _isRecording = false;
      _recordDuration = Duration.zero;
    });
  }

  Future<void> _playVoiceMessage(Message message) async {
    if (_playingMessageId == message.id) {
      await _audioPlayer.pause();
      _positionSub?.cancel();
      _completionSub?.cancel();
      setState(() => _playingMessageId = null);
      return;
    }
    _positionSub?.cancel();
    _completionSub?.cancel();
    try {
      if (message.mediaUrl != null) {
        String url = message.mediaUrl!;
        if (!url.startsWith('http')) {
          final baseUrl = AppEnv.baseUrl.replaceAll('/api/v1/', '/');
          url = '$baseUrl$url';
        }
        setState(() {
          _playingMessageId = message.id;
          _playPosition = Duration.zero;
        });
        _positionSub = _audioPlayer.onPositionChanged.listen((pos) {
          if (mounted) setState(() => _playPosition = pos);
        });
        _completionSub = _audioPlayer.onPlayerComplete.listen((_) {
          if (mounted) setState(() { _playingMessageId = null; _playPosition = Duration.zero; });
        });
        await _audioPlayer.play(await FastAudio.source(url));
      }
    } catch (e) {
      _positionSub?.cancel();
      _completionSub?.cancel();
      if (mounted) setState(() => _playingMessageId = null);
      if (mounted) NeonToast.error(context, 'Error playing audio');
    }
  }

  Future<Uint8List?> _getVideoThumbnail(String url) async {
    if (_thumbCache.containsKey(url)) return _thumbCache[url];
    try {
      final data = await VideoThumbnail.thumbnailData(
        video: url,
        maxWidth: 480,
        quality: 75,
      );
      _thumbCache[url] = data;
      return data;
    } catch (_) {
      _thumbCache[url] = null;
      return null;
    }
  }

  Future<String> _addWatermark(String imagePath) async {
    final bytes = await File(imagePath).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final src = frame.image;
    final w = src.width.toDouble();
    final h = src.height.toDouble();

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImage(src, Offset.zero, Paint());

    const label = 'goreto';
    const fontSize = 22.0;
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(
      textAlign: TextAlign.left,
      fontSize: fontSize,
      fontWeight: FontWeight.bold,
    ))
      ..pushStyle(ui.TextStyle(
          color: Colors.white, fontSize: fontSize, fontWeight: FontWeight.bold))
      ..addText(label);
    final para = pb.build()
      ..layout(const ui.ParagraphConstraints(width: 200));

    const pillH = 36.0;
    const hPad = 16.0;
    final pillW = para.longestLine + hPad * 2 + 8;
    final rx = w - pillW - 16;
    final ry = h - pillH - 16;

    canvas.drawRRect(
      RRect.fromLTRBR(rx, ry, rx + pillW, ry + pillH, const Radius.circular(8)),
      Paint()..color = Colors.black.withValues(alpha: 0.55),
    );
    canvas.drawRRect(
      RRect.fromLTRBR(rx, ry, rx + 4, ry + pillH, const Radius.circular(4)),
      Paint()..color = const Color(0xFFD946EF),
    );
    canvas.drawParagraph(para, Offset(rx + hPad + 4, ry + (pillH - fontSize) / 2));

    final picture = recorder.endRecording();
    final img = await picture.toImage(src.width, src.height);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    final wmPath = '${imagePath}_wm.png';
    await File(wmPath).writeAsBytes(byteData!.buffer.asUint8List());
    return wmPath;
  }

  Future<void> _downloadMedia(String url, String type) async {
    if (_isDownloading) return;
    setState(() => _isDownloading = true);
    try {
      final hasAccess = await Gal.requestAccess(toAlbum: true);
      if (!hasAccess) {
        if (mounted) NeonToast.error(context, 'Gallery permission denied');
        return;
      }
      final dir = await getTemporaryDirectory();
      final ext = type == 'image' ? 'jpg' : 'mp4';
      final path =
          '${dir.path}/goreto_${DateTime.now().millisecondsSinceEpoch}.$ext';
      await Dio().download(url, path);
      if (type == 'image') {
        final wmPath = await _addWatermark(path);
        await Gal.putImage(wmPath, album: 'Goreto');
      } else {
        await Gal.putVideo(path, album: 'Goreto');
      }
      if (mounted) NeonToast.success(context, 'Saved to gallery ✓');
    } catch (_) {
      if (mounted) NeonToast.error(context, 'Download failed');
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  void _openMediaViewer(String url, String type) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _ChatMediaViewerScreen(
          url: url,
          type: type,
          onDownload: () => _downloadMedia(url, type),
        ),
      ),
    );
  }

  void _showPermissionDialog(String type) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: GalacticTheme.laserPink, width: 1.5),
        ),
        title: const Row(
          children: [
            Icon(Icons.warning_amber, color: GalacticTheme.laserPink),
            SizedBox(width: 8),
            Text('Permission Required', style: TextStyle(color: Colors.white)),
          ],
        ),
        content: Text(
          'Please grant $type permission to use this feature.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              openAppSettings();
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: GalacticTheme.laserPink,
            ),
            child: const Text(
              'Open Settings',
              style: TextStyle(color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _startCall(bool isVideo) async {
    _hapticFeedback();
    // No ring here: the call screen starts the ringback loop itself, and a
    // second copy of the same sound made the start sound doubled.

    // Check permissions
    if (isVideo) {
      final cameraStatus = await Permission.camera.request();
      if (!cameraStatus.isGranted) {
        _showPermissionDialog('camera');
        return;
      }
    }
    final micStatus = await Permission.microphone.request();
    if (!micStatus.isGranted) {
      _showPermissionDialog('microphone');
      return;
    }

    final callSession = CallSession(
      callerId: _chatService.currentUserId,
      callerName: 'You',
      receiverId: widget.userId,
      receiverName: widget.userName,
      receiverAvatar: widget.userAvatar,
      type: isVideo ? CallType.video : CallType.audio,
      state: CallState.outgoing,
    );

    final duration = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WebRTCCallScreen(
          callSession: callSession,
          isOutgoing: true,
          isTargetOnline: _otherUserOnline,
        ),
      ),
    );

    if (duration != null && duration is int) {
      String callLog = '';
      if (duration == 0) {
        callLog = 'Missed ${isVideo ? 'video' : 'voice'} call';
      } else {
        final m = duration ~/ 60;
        final s = duration % 60;
        callLog =
            '${isVideo ? 'Video' : 'Voice'} call • $m:${s.toString().padLeft(2, '0')}';
      }

      try {
        final msg = await _chatService.sendMessage(
          receiverId: widget.userId,
          type: MessageType.call,
          content: callLog,
        );
        // Insert immediately so the call log appears without waiting for next sync tick
        if (mounted) {
          setState(() => _messages.insert(0, msg));
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_scrollController.hasClients) {
              _scrollController.jumpTo(0);
            }
          });
        }
      } catch (_) {
        // If network fails, the call log will appear on next message poll
      }
    }
  }

  void _showAttachOptions() {
    _hapticFeedback();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        padding: const EdgeInsets.all(20),
        decoration: const BoxDecoration(
          color: Color(0xFF121212),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: Color(0xFFD946EF), width: 1)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Attach Media',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 20),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildAttachOption(
                  icon: Icons.photo_library,
                  label: 'Gallery',
                  color: const Color(0xFFD946EF),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndSendMedia(ImageSource.gallery);
                  },
                ),
                _buildAttachOption(
                  icon: Icons.camera_alt,
                  label: 'Camera',
                  color: const Color(0xFF06B6D4),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndSendMedia(ImageSource.camera);
                  },
                ),
                _buildAttachOption(
                  icon: Icons.videocam,
                  label: 'Video',
                  color: const Color(0xFFF97316),
                  onTap: () {
                    Navigator.pop(context);
                    _pickAndSendMedia(ImageSource.gallery, isVideo: true);
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildAttachOption({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(color: color.withValues(alpha: 0.3)),
            ),
            child: Icon(icon, color: color, size: 28),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_guest) return const GuestGate(feature: 'chat', icon: Icons.chat_bubble_rounded);
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final isKeyboardOpen = keyboardHeight > 0;
    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: const Color(0xFF0D0B14),
      appBar: _buildAppBar(),
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF14101F), Color(0xFF0D0B14), Color(0xFF0A0910)],
          ),
        ),
        child: Column(
          children: [
            _buildPinnedBanner(),
            Expanded(
              child: _isLoading
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: GalacticTheme.laserPink,
                      ),
                    )
                  : _buildMessageList(),
            ),
            if (_isRestricted)
              _buildRestrictedInput()
            // Still checking whether messaging is allowed: keep the input's
            // space empty (one spinner on screen is enough).
            else if (!_isCheckedRestriction)
              SizedBox(height: 66 + MediaQuery.of(context).padding.bottom)
            // Someone messaged us first (we're the receiver of a pending
            // request): let us reply directly — sending accepts the request
            // server-side — instead of forcing a separate Accept step.
            else if (_requestStatus == 'pending_received')
              _buildInputArea()
            // Respect the recipient's "Allow only messages from friends" toggle:
            // when it's ON (they don't accept unknown inbox) and we aren't
            // friends, show the restriction instead of the message input —
            // UNLESS the viewer bought an active chat-time package / subscribed,
            // in which case they may message until that access expires.
            // If they messaged ME first, I can always reply — even if they only
            // accept messages from followers. (Socket-sent messages don't create
            // a message_request row, so rely on the actual message history.)
            else if (!_isFriend &&
                !_allowsUnknownInbox &&
                !_hasPaidChatAccess &&
                !_theyMessagedMe)
              _buildStrangerBlockedBar()
            else
              _buildInputArea(),
          ],
        ),
      ),
    );
  }

  Widget _buildRequestPendingBar() {
    final navPadding = MediaQuery.of(context).padding.bottom;
    final bottomPadding = navPadding > 0 ? navPadding + 10.0 : 20.0;
    return Container(
      padding: EdgeInsets.only(left: 16, right: 16, top: 16, bottom: bottomPadding),
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E14),
        border: Border(
          top: BorderSide(color: const Color(0xFFF97316).withValues(alpha: 0.3)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.mail_outline, color: Color(0xFFF97316), size: 28),
          const SizedBox(height: 8),
          Text(
            '${widget.userName} sent you a message request',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 4),
          const Text(
            'Accept to reply, call, and use all features.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _declineRequest,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: Colors.red),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('Decline',
                      style: TextStyle(color: Colors.red)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _acceptRequest,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFF97316),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('Accept',
                      style: TextStyle(
                          color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStrangerBlockedBar() {
    final navPadding = MediaQuery.of(context).padding.bottom;
    final bottomPadding = navPadding > 0 ? navPadding + 10.0 : 20.0;

    final String subtitle;
    if (_hasSubscriptionPlans) {
      subtitle = 'Follow each other, or subscribe to ${widget.userName} to message them.';
    } else {
      subtitle = 'Follow each other to start a conversation.';
    }

    return Container(
      padding: EdgeInsets.only(left: 24, right: 24, top: 20, bottom: bottomPadding),
      decoration: BoxDecoration(
        color: const Color(0xFF0E0E14),
        border: Border(
          top: BorderSide(color: const Color(0xFFD946EF).withValues(alpha: 0.25)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, color: Color(0xFFD946EF), size: 28),
          const SizedBox(height: 10),
          Text(
            '${widget.userName} only accepts messages from followers',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Future<void> _acceptRequest() async {
    try {
      await _chatService.acceptRequest(widget.userId);
      if (mounted) {
        setState(() {
          _requestStatus = 'accepted';
          _isFriend = _chatService.isFriend(widget.userId);
        });
        NeonToast.success(context, 'Message request accepted!');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, 'Failed to accept request');
    }
  }

  Future<void> _declineRequest() async {
    try {
      await _chatService.declineRequest(widget.userId);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) NeonToast.error(context, 'Failed to decline request');
    }
  }

  Widget _buildRestrictedInput() {
    final bottomInset = MediaQuery.of(context).padding.bottom;
    final hasPackages = _targetPackages.isNotEmpty;
    final hasFreeChatSub = _hasFreeChatPlan && _hasSubscriptionPlans;

    final String reason;
    if (hasPackages && hasFreeChatSub) {
      reason = 'Subscribe to ${widget.userName} for free unlimited chat, or buy a chat time package.';
    } else if (hasPackages) {
      reason = 'Buy a chat time package to start messaging ${widget.userName}.';
    } else if (hasFreeChatSub) {
      reason = 'Subscribe to ${widget.userName} to get free unlimited chat time.';
    } else {
      reason = 'Messaging ${widget.userName} requires a subscription or chat package.';
    }

    return Container(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1A1A),
        border: Border(
          top: BorderSide(
            color: GalacticTheme.laserPink.withValues(alpha: 0.2),
            width: 1,
          ),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, color: GalacticTheme.laserPink, size: 32),
          const SizedBox(height: 12),
          const Text(
            'Message Restricted',
            style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            reason,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 14),
          ),
          if (hasPackages) ...[
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _showPlansSheet,
                style: ElevatedButton.styleFrom(
                  backgroundColor: GalacticTheme.laserPink,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                ),
                child: const Text('Buy Chat Package', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _showPlansSheet() {
    final sellerId = int.tryParse(widget.userId);
    if (sellerId == null) return;
    if (_targetPackages.isEmpty && _freeMinLeft == 0) {
      _loadTargetPpmSettings().then((_) {
        if (mounted) _showBuyPackageSheet(sellerId);
      });
    } else {
      _showBuyPackageSheet(sellerId);
    }
  }

  /// Line under the name: typing / online / last seen / request state.
  (String, Color)? _statusLine() {
    const green = Color(0xFF22C55E);
    if (_isOtherTyping) return ('typing…', const Color(0xFFE879F9));
    if (_requestStatus == 'pending_received' && !_bothHaveMessaged && !_isFriend) {
      return ('Message request', const Color(0xFFF97316));
    }
    if (_requestStatus == 'pending_sent' && !_bothHaveMessaged && !_isFriend) {
      return ('Request sent', Colors.white38);
    }
    if (_otherUserOnline) return ('Online now', green);
    if (_otherUserLastSeen != null) {
      return ('Last seen ${_formatLastSeen(_otherUserLastSeen!)}', Colors.white54);
    }
    if (_isFriend) return ('Friends', Colors.white54);
    return null;
  }

  Widget _appBarIcon(IconData icon, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 38,
        height: 38,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.07),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Icon(icon, color: Colors.white, size: 19),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    final status = _statusLine();
    final avatar = widget.userAvatar;
    return AppBar(
      backgroundColor: const Color(0xFF110E1A),
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      titleSpacing: 0,
      leadingWidth: 52,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(
          height: 1,
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              Colors.transparent,
              const Color(0xFFFF2D7A).withValues(alpha: 0.45),
              const Color(0xFFB04DFF).withValues(alpha: 0.45),
              Colors.transparent,
            ]),
          ),
        ),
      ),
      leading: Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Center(
          child: _appBarIcon(Icons.arrow_back_ios_new_rounded, () => Navigator.pop(context)),
        ),
      ),
      title: GestureDetector(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => ProfileScreen(userId: widget.userId)),
        ),
        child: Row(
          children: [
            Stack(
              children: [
                Container(
                  padding: const EdgeInsets.all(1.8),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Color(0xFFFF2D7A), Color(0xFFB04DFF)]),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(1.5),
                    decoration: const BoxDecoration(color: Color(0xFF110E1A), shape: BoxShape.circle),
                    child: ClipOval(
                      child: avatar != null && avatar.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: avatar,
                              width: 36,
                              height: 36,
                              fit: BoxFit.cover,
                              // Only width: keeps the photo's aspect ratio.
                              memCacheWidth: 144,
                              placeholder: (_, __) => const DefaultAvatar(size: 36),
                              errorWidget: (_, __, ___) => const DefaultAvatar(size: 36),
                            )
                          : const DefaultAvatar(size: 36),
                    ),
                  ),
                ),
                if (_otherUserOnline)
                  Positioned(
                    right: 1,
                    bottom: 1,
                    child: Container(
                      width: 11,
                      height: 11,
                      decoration: BoxDecoration(
                        color: const Color(0xFF22C55E),
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xFF110E1A), width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Flexible(
                      child: Text(
                        NicknameStore.display(widget.userId, widget.userName),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (_isFriend) ...[
                      const SizedBox(width: 5),
                      const Icon(Icons.favorite_rounded, color: Color(0xFFFF2D7A), size: 12),
                    ],
                  ]),
                  if (status != null)
                    Text(
                      status.$1,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: status.$2,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        fontStyle: _isOtherTyping ? FontStyle.italic : FontStyle.normal,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        _buildCallButton(Icons.call_rounded, false),
        _buildCallButton(Icons.videocam_rounded, true),
        _appBarIcon(
          Icons.more_horiz_rounded,
          () => ManageUserSheet.show(
            context,
            userId: widget.userId,
            userName: widget.userName,
            userAvatar: widget.userAvatar,
            // Nicknames are for friends only (mutual follow / accepted).
            showNickname: _isFriend,
            onActionTaken: () {
              _loadMessages();
            },
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }

  /// The other user has sent me at least one message (they reached out first),
  /// so I'm allowed to reply even if they only accept messages from followers.
  bool get _theyMessagedMe =>
      _messages.any((m) => m.senderId == widget.userId);

  bool get _bothHaveMessaged {
    if (_messages.isEmpty) return false;
    final myId = _chatService.currentUserId;
    return _messages.any((m) => m.senderId == myId) &&
        _messages.any((m) => m.senderId == widget.userId);
  }

  Widget _buildCallButton(IconData icon, bool isVideo) {
    final canCall = _isFriend || _requestStatus == 'accepted' || _bothHaveMessaged;
    if (!canCall) return const SizedBox.shrink();
    return _appBarIcon(icon, () => _startCall(isVideo));
  }

  String _msgPreview(Message m) {
    final t = (m.content ?? '').trim();
    if (t.isNotEmpty) return t;
    switch (m.type) {
      case MessageType.image:
        return '📷 Photo';
      case MessageType.video:
        return '🎬 Video';
      case MessageType.voice:
        return '🎤 Voice message';
      default:
        return 'Message';
    }
  }

  /// Sticky banner showing the conversation's pinned message — stays until
  /// unpinned. Tap the ✕ or long-press for the Unpin option.
  Widget _buildPinnedBanner() {
    Message? pinned;
    for (final m in _messages) {
      if (m.isPinned && !m.isDeleted) {
        pinned = m;
        break;
      }
    }
    if (pinned == null) return const SizedBox.shrink();
    final p = pinned;
    return GestureDetector(
      onLongPress: () => _showPinnedOptions(p),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF15151F),
          border: Border(
            left: const BorderSide(color: GalacticTheme.laserPink, width: 3),
            bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
          ),
        ),
        child: Row(
          children: [
            const Icon(Icons.push_pin,
                color: GalacticTheme.laserPink, size: 16),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Pinned message',
                      style: TextStyle(
                          color: GalacticTheme.laserPink,
                          fontSize: 10,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 1),
                  Text(_msgPreview(p),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 12)),
                ],
              ),
            ),
            GestureDetector(
              onTap: () => _togglePin(p),
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.close,
                    color: Colors.white.withValues(alpha: 0.5), size: 16),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showPinnedOptions(Message m) {
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF15151F),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 10),
              _msgActionTile(ctx, Icons.push_pin_outlined, 'Unpin message',
                  () => _togglePin(m)),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMessageList() {
    // Render strictly newest-first (reverse:true puts index 0 at the bottom).
    final ordered = List<Message>.of(_messages)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return ListView.builder(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      controller: _scrollController,
      reverse: true,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: ordered.length,
      // RepaintBoundary per row keeps message repaints isolated — smoother
      // scrolling and less GPU work on low-end devices.
      addRepaintBoundaries: true,
      cacheExtent: 600,
      itemBuilder: (context, index) {
        final message = ordered[index];
        final isMe = message.senderId == _chatService.currentUserId;
        final showDate = index == ordered.length - 1 ||
            !_isSameDay(ordered[index + 1].createdAt, message.createdAt);

        return RepaintBoundary(
          child: Column(
            children: [
              if (showDate) _buildDateDivider(message.createdAt),
              _buildMessageBubble(message, isMe),
            ],
          ),
        );
      },
    );
  }

  String _formatLastSeen(DateTime dt) {
    final now = DateTime.now();
    final diff = now.difference(dt);
    final timeStr = DateFormat('h:mm a').format(dt); // e.g. "2:35 PM"

    if (diff.inSeconds < 60) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (_isSameDay(dt, now)) return 'today at $timeStr';
    if (_isSameDay(dt, now.subtract(const Duration(days: 1)))) {
      return 'yesterday at $timeStr';
    }
    if (diff.inDays < 7) return '${DateFormat('EEEE').format(dt)} at $timeStr'; // "Monday at 9:04 AM"
    return DateFormat('MMM d').format(dt); // "Jan 5"
  }

  bool _isSameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  Widget _buildDateDivider(DateTime date) {
    final now = DateTime.now();
    String text;
    if (_isSameDay(date, now)) {
      text = 'Today';
    } else if (_isSameDay(date, now.subtract(const Duration(days: 1)))) {
      text = 'Yesterday';
    } else {
      text = DateFormat.MMMd().format(date);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Row(children: [
        Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: 0.05))),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 10),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            text,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 11,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
            ),
          ),
        ),
        Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: 0.05))),
      ]),
    );
  }

  Widget _buildMessageBubble(Message message, bool isMe) {
    final timeText = DateFormat.jm().format(message.createdAt);
    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: Column(
          crossAxisAlignment:
              isMe ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            GestureDetector(
              onLongPress: () => _showMessageActions(message, isMe),
              child: Container(
                padding: message.isDeleted
                    ? const EdgeInsets.symmetric(horizontal: 14, vertical: 10)
                    : _getBubblePadding(message),
                decoration: BoxDecoration(
                  gradient: message.isDeleted
                      ? const LinearGradient(
                          colors: [Color(0xFF26262F), Color(0xFF202028)])
                      : (isMe
                          // Own messages: calm violet-indigo, not pink.
                          ? const LinearGradient(
                              colors: [Color(0xFF8B5CF6), Color(0xFF5B5BD6)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : const LinearGradient(
                              colors: [Color(0xFF1F1A2E), Color(0xFF1A1626)],
                            )),
                  borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(20),
                    topRight: const Radius.circular(20),
                    bottomLeft: Radius.circular(isMe ? 20 : 6),
                    bottomRight: Radius.circular(isMe ? 6 : 20),
                  ),
                  border: isMe
                      ? null
                      : Border.all(color: Colors.white.withValues(alpha: 0.07)),
                  boxShadow: [
                    BoxShadow(
                      color: isMe
                          ? const Color(0xFF7C3AED).withValues(alpha: 0.22)
                          : Colors.black.withValues(alpha: 0.25),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: isMe
                      ? CrossAxisAlignment.end
                      : CrossAxisAlignment.start,
                  children: [
                    if (message.isPinned && !message.isDeleted)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.push_pin,
                                size: 11,
                                color: Colors.white.withValues(alpha: 0.6)),
                            const SizedBox(width: 3),
                            Text('Pinned',
                                style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.6),
                                    fontSize: 9)),
                          ],
                        ),
                      ),
                    if (message.forwardedFrom != null &&
                        message.forwardedFrom!.isNotEmpty &&
                        !message.isDeleted)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.shortcut,
                                size: 11,
                                color: Colors.white.withValues(alpha: 0.55)),
                            const SizedBox(width: 3),
                            Text('Forwarded',
                                style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.55),
                                    fontSize: 9,
                                    fontStyle: FontStyle.italic)),
                          ],
                        ),
                      ),
                    message.isDeleted
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.block,
                                  size: 13,
                                  color: Colors.white.withValues(alpha: 0.45)),
                              const SizedBox(width: 5),
                              Text(
                                isMe
                                    ? 'You unsent a message'
                                    : 'This message was deleted',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.5),
                                  fontSize: 13,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ],
                          )
                        : _buildMessageContent(message, isMe),
                    const SizedBox(height: 3),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (message.isEdited && !message.isDeleted) ...[
                          Text('edited',
                              style: TextStyle(
                                color: isMe
                                    ? Colors.white.withValues(alpha: 0.55)
                                    : Colors.white.withValues(alpha: 0.35),
                                fontSize: 9,
                                fontStyle: FontStyle.italic,
                              )),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          timeText,
                          style: TextStyle(
                            color: isMe
                                ? Colors.white.withValues(alpha: 0.65)
                                : Colors.white.withValues(alpha: 0.4),
                            fontSize: 10,
                          ),
                        ),
                        if (isMe && !message.isDeleted) ...[
                          const SizedBox(width: 4),
                          _buildTick(message),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (message.reaction != null && message.reaction!.isNotEmpty)
              Transform.translate(
                offset: const Offset(0, -6),
                child: PopReactionBadge(emoji: message.reaction!),
              ),
          ],
        ),
      ),
    );
  }

  // ── Message hold-actions ──────────────────────────────────────────────────
  void _showMessageActions(Message message, bool isMe) {
    if (message.isDeleted) return;
    HapticFeedback.mediumImpact();
    final myId = _chatService.currentUserId;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
          color: Color(0xFF15151F),
          borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2)),
              ),
              const SizedBox(height: 14),
              // React row — for the other person's messages.
              if (!isMe)
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Center(
                    child: AnimatedReactionBar(
                      emojis: const ['❤️', '😂', '👍', '😮', '😢', '🙏'],
                      selected: message.reactionBy == myId ? message.reaction : null,
                      onPick: (e) {
                        Navigator.pop(ctx);
                        _applyLocalReaction(message, e); // instant locally
                        _chatService.reactMessage(message.id, e); // persist
                        final updated = _messages.firstWhere(
                            (m) => m.id == message.id,
                            orElse: () => message);
                        _socket.sendMessageAction({
                          'receiver_id': widget.userId,
                          'action': 'reaction',
                          'message_id': message.id,
                          'emoji': updated.reaction ?? '',
                        }); // realtime to peer
                      },
                    ),
                  ),
                ),
              if (isMe) ...[
                if (message.type == MessageType.text)
                  _msgActionTile(ctx, Icons.edit_outlined, 'Edit',
                      () => _editMessage(message)),
                _msgActionTile(ctx, Icons.forward_rounded, 'Forward',
                    () => _forwardMessage(message)),
                _msgActionTile(
                    ctx,
                    message.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    message.isPinned ? 'Unpin' : 'Pin',
                    () => _togglePin(message)),
                _msgActionTile(ctx, Icons.delete_outline_rounded, 'Unsend',
                    () => _unsendMessage(message),
                    danger: true),
              ],
              if (!isMe) ...[
                _msgActionTile(
                    ctx,
                    message.isPinned ? Icons.push_pin : Icons.push_pin_outlined,
                    message.isPinned ? 'Unpin' : 'Pin',
                    () => _togglePin(message)),
                _msgActionTile(ctx, Icons.forward_rounded, 'Forward',
                    () => _forwardMessage(message)),
              ],
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _msgActionTile(BuildContext ctx, IconData icon, String label,
      VoidCallback onTap,
      {bool danger = false}) {
    final color = danger ? const Color(0xFFFF4D6D) : Colors.white;
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color, size: 22),
      title: Text(label,
          style: TextStyle(
              color: color, fontSize: 15, fontWeight: FontWeight.w500)),
      onTap: () {
        Navigator.pop(ctx);
        onTap();
      },
    );
  }

  Future<void> _editMessage(Message message) async {
    final controller = TextEditingController(text: message.content ?? '');
    final newText = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A28),
        title: const Text('Edit message',
            style: TextStyle(color: Colors.white, fontSize: 16)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: null,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
              hintText: 'Edit your message',
              hintStyle: TextStyle(color: Colors.white38)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx),
              child: const Text('Cancel',
                  style: TextStyle(color: Colors.white54))),
          TextButton(
              onPressed: () => Navigator.pop(dctx, controller.text.trim()),
              child: const Text('Save',
                  style: TextStyle(color: Color(0xFFD946EF)))),
        ],
      ),
    );
    if (newText == null || newText.isEmpty || newText == message.content) return;
    // Optimistic local edit + realtime relay.
    final idx = _messages.indexWhere((m) => m.id == message.id);
    if (idx != -1) {
      setState(() => _messages[idx] =
          _messages[idx].copyWith(content: newText, isEdited: true));
      _commitLocal([message.id]);
    }
    _socket.sendMessageAction({
      'receiver_id': widget.userId,
      'action': 'edit',
      'message_id': message.id,
      'content': newText,
    });
    final ok = await _chatService.editMessage(message.id, newText);
    if (!ok && mounted) {
      NeonToast.error(context, 'Could not edit message');
      _loadMessages();
    }
  }

  Future<void> _unsendMessage(Message message) async {
    final isMine = message.senderId == _chatService.currentUserId;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: const BoxDecoration(
            color: Color(0xFF15151F),
            borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 14),
              const Text('Unsend message',
                  style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 15)),
              const SizedBox(height: 6),
              _msgActionTile(ctx, Icons.person_outline, 'Delete for me', () {
                // Instant: remove locally, then sync.
                final idx = _messages.indexWhere((m) => m.id == message.id);
                if (idx != -1) setState(() => _messages.removeAt(idx));
                _dropLocal(message.id);
                _chatService.unsendMessage(message.id, scope: 'me');
              }),
              if (isMine)
                _msgActionTile(
                    ctx, Icons.groups_outlined, 'Unsend for everyone', () {
                  final idx =
                      _messages.indexWhere((m) => m.id == message.id);
                  if (idx != -1) {
                    setState(() => _messages[idx] = _messages[idx]
                        .copyWith(isDeleted: true, content: ''));
                    _commitLocal([message.id]);
                  }
                  _chatService.unsendMessage(message.id, scope: 'everyone');
                  _socket.sendMessageAction({
                    'receiver_id': widget.userId,
                    'action': 'unsend',
                    'message_id': message.id,
                  }); // realtime to peer
                }, danger: true),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  /// Apply a real-time action the peer performed (reaction / pin / unsend /
  /// edit) so it shows instantly — no waiting for the HTTP poll.
  void _handleIncomingMessageAction(Map<String, dynamic> data) {
    final fromId = data['from_id']?.toString();
    if (fromId != widget.userId) return; // only this chat's peer
    final action = data['action']?.toString();
    bool truthy(dynamic v) => v == true || v == 1 || v == '1';

    // Real-time paid-chat-only toggle from the peer: when they allow free chat
    // again, drop the restriction immediately (no need to reopen the chat).
    if (action == 'paid_chat') {
      if (!mounted) return;
      final enabled = truthy(data['enabled']);
      if (enabled) {
        setState(() {
          _isRestricted = true;
          _isCheckedRestriction = true;
        });
      } else {
        setState(() {
          _isRestricted = false;
          _isCheckedRestriction = true;
        });
        // Recompute in case the peer still has packages / other gates.
        _loadTargetPpmSettings().then((_) {
          if (mounted) _checkInitialRestriction();
        });
      }
      return;
    }

    final messageId = data['message_id']?.toString();
    if (messageId == null) return;
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) {
      // We don't have this message yet — let the next sync pull it in.
      _syncNewMessages();
      return;
    }
    setState(() {
      final cur = _messages[idx];
      switch (action) {
        case 'reaction':
          final emoji = (data['emoji']?.toString().isNotEmpty ?? false)
              ? data['emoji'].toString()
              : null;
          _messages[idx] = emoji == null
              ? cur.copyWith(clearReaction: true)
              : cur.copyWith(reaction: emoji, reactionBy: fromId);
          break;
        case 'pin':
          final pinned = truthy(data['is_pinned']);
          if (pinned) {
            for (int i = 0; i < _messages.length; i++) {
              if (_messages[i].isPinned) {
                _messages[i] = _messages[i].copyWith(isPinned: false);
              }
            }
          }
          _messages[idx] = _messages[idx].copyWith(isPinned: pinned);
          break;
        case 'unsend':
          _messages[idx] = cur.copyWith(isDeleted: true, content: '');
          break;
        case 'edit':
          _messages[idx] = cur.copyWith(
              content: data['content']?.toString() ?? cur.content,
              isEdited: true);
          break;
      }
    });
    _commitLocal(action == 'pin'
        ? _messages.map((m) => m.id).where((id) => id.isNotEmpty).toList()
        : [messageId]);
  }

  /// Mirror the screen's current version of these messages into the chat
  /// cache. The poll rebuilds the list from that cache; without this an edit /
  /// pin / reaction flickered back to the old value until the server caught up.
  void _commitLocal(Iterable<String> ids) {
    final convId = _getConversationId();
    for (final id in ids) {
      final m = _messages.firstWhere((x) => x.id == id,
          orElse: () => Message(
              id: '',
              senderId: '',
              receiverId: '',
              type: MessageType.text,
              createdAt: DateTime.now()));
      if (m.id.isNotEmpty) _chatService.upsertCachedMessage(convId, m);
    }
  }

  /// "Delete for me": gone from the screen AND the cache, so the next poll
  /// can't bring it back.
  void _dropLocal(String id) {
    _chatService.removeCachedMessage(_getConversationId(), id);
  }

  /// Optimistically toggle a reaction locally so it shows instantly, then sync.
  void _applyLocalReaction(Message m, String emoji) {
    final myId = _chatService.currentUserId;
    final idx = _messages.indexWhere((x) => x.id == m.id);
    if (idx == -1) return;
    final cur = _messages[idx];
    final toggleOff = cur.reaction == emoji && cur.reactionBy == myId;
    setState(() {
      _messages[idx] = toggleOff
          ? cur.copyWith(clearReaction: true)
          : cur.copyWith(reaction: emoji, reactionBy: myId);
    });
    _commitLocal([m.id]);
  }

  Future<void> _togglePin(Message message) async {
    final newVal = !message.isPinned;
    final pinTouched = <String>{
      message.id,
      ..._messages.where((m) => m.isPinned).map((m) => m.id),
    };
    // Instant: only one pinned message per chat, so clear others, set this.
    setState(() {
      for (int i = 0; i < _messages.length; i++) {
        if (_messages[i].isPinned) {
          _messages[i] = _messages[i].copyWith(isPinned: false);
        }
      }
      final idx = _messages.indexWhere((m) => m.id == message.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(isPinned: newVal);
      }
    });
    _commitLocal(pinTouched);
    _socket.sendMessageAction({
      'receiver_id': widget.userId,
      'action': 'pin',
      'message_id': message.id,
      'is_pinned': newVal ? 1 : 0,
    }); // realtime to peer
    final ok = await _chatService.pinMessage(message.id);
    if (!ok && mounted) {
      NeonToast.error(context, 'Could not pin message');
      _loadMessages(); // revert from server on failure
    }
  }

  Future<void> _forwardMessage(Message message) async {
    if (_chatService.cachedConversations.isEmpty) {
      await _chatService.getConversations();
    }
    final list = _chatService.cachedConversations
        .where((c) => c.otherUserId != widget.userId)
        .toList();
    if (!mounted) return;
    String query = '';
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Container(
          height: MediaQuery.of(ctx).size.height * 0.7,
          decoration: const BoxDecoration(
              color: Color(0xFF15151F),
              borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
          child: StatefulBuilder(
            builder: (ctx, setSheet) {
              final q = query.trim().toLowerCase();
              final filtered = q.isEmpty
                  ? list
                  : list
                      .where((c) =>
                          c.otherUserName.toLowerCase().contains(q))
                      .toList();
              return Column(
                children: [
                  const SizedBox(height: 12),
                  const Text('Forward to',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 15)),
                  const SizedBox(height: 10),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: TextField(
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      onChanged: (v) => setSheet(() => query = v),
                      decoration: InputDecoration(
                        hintText: 'Search people…',
                        hintStyle: const TextStyle(color: Colors.white38),
                        prefixIcon: const Icon(Icons.search,
                            color: Colors.white38, size: 20),
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFF202028),
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(q.isEmpty ? 'No other chats' : 'No matches',
                                style: const TextStyle(color: Colors.white38)))
                        : ListView.builder(
                            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                            itemCount: filtered.length,
                            itemBuilder: (_, i) {
                              final c = filtered[i];
                              final hasAvatar = c.otherUserAvatar != null &&
                                  c.otherUserAvatar!.startsWith('http');
                              return ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: const Color(0xFF3B82F6),
                                  backgroundImage: hasAvatar
                                      ? NetworkImage(c.otherUserAvatar!)
                                      : null,
                                  child: hasAvatar
                                      ? null
                                      : Text(
                                          c.otherUserName.isNotEmpty
                                              ? c.otherUserName[0].toUpperCase()
                                              : '?',
                                          style: const TextStyle(
                                              color: Colors.white)),
                                ),
                                title: Text(c.otherUserName,
                                    style:
                                        const TextStyle(color: Colors.white)),
                                onTap: () async {
                                  Navigator.pop(ctx);
                                  final ok = await _chatService.forwardMessage(
                                      message.id, c.otherUserId);
                                  if (mounted) {
                                    if (ok) {
                                      NeonToast.success(context,
                                          'Forwarded to ${c.otherUserName}');
                                    } else {
                                      NeonToast.error(
                                          context, 'Could not forward');
                                    }
                                  }
                                },
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  EdgeInsets _getBubblePadding(Message message) {
    switch (message.type) {
      case MessageType.image:
      case MessageType.video:
        return const EdgeInsets.all(4);
      case MessageType.voice:
      case MessageType.call:
        return const EdgeInsets.symmetric(horizontal: 12, vertical: 8);
      default:
        return const EdgeInsets.symmetric(horizontal: 16, vertical: 10);
    }
  }

  /// Single tick  = sent to server (recipient offline)
  /// Double tick gray = delivered to device (recipient online / status=delivered)
  /// Double tick blue = seen (status=read)
  Widget _buildTick(Message message) {
    if (message.status == MessageStatus.read) {
      return const Icon(Icons.done_all, color: Color(0xFF29B6F6), size: 14);
    }
    if (message.status == MessageStatus.delivered ||
        (message.status == MessageStatus.sent && _otherUserOnline)) {
      return Icon(Icons.done_all, color: Colors.white.withValues(alpha: 0.55), size: 14);
    }
    // sent + recipient offline, or still sending
    return Icon(Icons.done, color: Colors.white.withValues(alpha: 0.35), size: 14);
  }

  Widget _buildMessageContent(Message message, bool isMe) {
    // Story reply: show the story thumbnail + a "Replied to your story" header
    // above the reply text (Instagram-style).
    if (message.storyReplyMedia != null &&
        message.storyReplyMedia!.isNotEmpty) {
      return _buildStoryReplyContent(message, isMe);
    }
    switch (message.type) {
      case MessageType.image:
        return _buildImageMessage(message);
      case MessageType.video:
        return _buildVideoMessage(message);
      case MessageType.voice:
        return _buildVoiceMessage(message, isMe);
      case MessageType.call:
        return _buildCallMessage(message, isMe);
      case MessageType.text:
      default:
        final gift = GiftThanks.parse(message.content);
        if (gift != null) return GiftChatCard(info: gift, isMe: isMe);
        return ChatLinkText(
          message.content ?? '',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            height: 1.3,
          ),
        );
    }
  }

  Widget _buildStoryReplyContent(Message message, bool isMe) {
    final text = (message.content ?? '').trim();
    // A reaction is sent as a story reply that is only an emoji.
    final isReaction = text.isNotEmpty &&
        text.runes.length <= 4 &&
        !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(text);
    final label = isReaction
        ? (isMe ? 'You reacted to their story' : 'Reacted to your story')
        : (isMe ? 'You replied to their story' : 'Replied to your story');
    final url = message.storyReplyMedia!;
    final isVideo = RegExp(r'\.(mp4|mov|m4v|webm|3gp)(\?|$)', caseSensitive: false)
        .hasMatch(url);

    Widget tile(Widget child) => Container(
          width: 84,
          height: 120,
          decoration: BoxDecoration(
            color: Colors.white12,
            borderRadius: BorderRadius.circular(12),
          ),
          child: child,
        );

    final thumb = ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: isVideo
          ? tile(const Center(
              child: Icon(Icons.play_circle_fill_rounded,
                  color: Colors.white70, size: 32)))
          : CachedNetworkImage(
              imageUrl: url,
              width: 84,
              height: 120,
              fit: BoxFit.cover,
              memCacheWidth: 252,
              placeholder: (_, __) => tile(const SizedBox()),
              errorWidget: (_, __, ___) => tile(const Center(
                  child: Icon(Icons.image_outlined,
                      color: Colors.white30, size: 24))),
            ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
                isReaction
                    ? Icons.favorite_rounded
                    : Icons.auto_stories_rounded,
                size: 13,
                color: Colors.white.withValues(alpha: 0.65)),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.65),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (isReaction)
          Stack(
            clipBehavior: Clip.none,
            children: [
              thumb,
              Positioned(
                right: -10,
                bottom: -10,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1A1626),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.15)),
                  ),
                  child: Text(text, style: const TextStyle(fontSize: 24)),
                ),
              ),
            ],
          )
        else ...[
          thumb,
          if (text.isNotEmpty) ...[
            const SizedBox(height: 7),
            Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 14.5,
                height: 1.3,
              ),
            ),
          ],
        ],
        if (isReaction) const SizedBox(height: 8),
      ],
    );
  }

  Widget _buildCallMessage(Message message, bool isMe) {
    final isVideo = message.content?.contains('video') == true ||
        message.content?.contains('Video') == true;
    final isMissed = message.content?.contains('Missed') == true;

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: isMissed
                ? Colors.red.withValues(alpha: 0.15)
                : isMe
                    ? Colors.white.withValues(alpha: 0.2)
                    : GalacticTheme.laserPink.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(
            isVideo ? Icons.videocam : Icons.call,
            color: isMissed ? Colors.redAccent : Colors.white,
            size: 18,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          message.content ?? 'Call',
          style: TextStyle(
            color: isMissed ? Colors.red.shade200 : Colors.white,
            fontSize: 14,
            fontWeight: isMissed ? FontWeight.w500 : FontWeight.normal,
          ),
        ),
      ],
    );
  }

  Widget _buildImageMessage(Message message) {
    final url = message.mediaUrl;
    if (url == null) {
      return Container(
        width: 200, height: 150,
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.image, color: Colors.white38),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Stack(
        children: [
          GestureDetector(
            onTap: () => _openMediaViewer(url, 'image'),
            child: url.startsWith('http')
                ? CachedNetworkImage(
                    imageUrl: url,
                    width: 200,
                    fit: BoxFit.cover,
                    memCacheWidth: 600,
                    placeholder: (_, __) => Container(
                      width: 200,
                      height: 150,
                      color: const Color(0xFF2A2A2A),
                      child: const Center(
                          child: CircularProgressIndicator(
                              color: Color(0xFFD946EF))),
                    ),
                  )
                : Image.file(File(url), width: 200, fit: BoxFit.cover),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(8, 20, 8, 6),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.7)
                  ],
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  GestureDetector(
                    onTap: () => _downloadMedia(url, 'image'),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.5),
                        shape: BoxShape.circle,
                      ),
                      child: _isDownloading
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.download_rounded,
                              color: Colors.white, size: 16),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVideoMessage(Message message) {
    final url = message.mediaUrl;
    if (url == null) {
      return Container(
        width: 200, height: 150,
        decoration: BoxDecoration(
          color: const Color(0xFF2A2A2A),
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.videocam_off, color: Colors.white38),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: 200,
        height: 150,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List?>(
              future: _getVideoThumbnail(url),
              builder: (context, snapshot) {
                if (snapshot.hasData && snapshot.data != null) {
                  return Image.memory(snapshot.data!, fit: BoxFit.cover);
                }
                if (message.mediaThumbnail != null) {
                  return CachedNetworkImage(
                    imageUrl: message.mediaThumbnail!,
                    fit: BoxFit.cover,
                    memCacheWidth: 600,
                  );
                }
                return Container(color: const Color(0xFF2A2A2A));
              },
            ),
            Container(color: Colors.black.withValues(alpha: 0.35)),
            Center(
              child: GestureDetector(
                onTap: () => _openMediaViewer(url, 'video'),
                child: Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                        colors: [Color(0xFFD946EF), Color(0xFF7C3AED)]),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color:
                            const Color(0xFFD946EF).withValues(alpha: 0.4),
                        blurRadius: 12,
                      )
                    ],
                  ),
                  child: const Icon(Icons.play_arrow_rounded,
                      color: Colors.white, size: 28),
                ),
              ),
            ),
            Positioned(
              right: 8,
              bottom: 8,
              child: GestureDetector(
                onTap: () => _downloadMedia(url, 'video'),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    shape: BoxShape.circle,
                  ),
                  child: _isDownloading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2))
                      : const Icon(Icons.download_rounded,
                          color: Colors.white, size: 16),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceMessage(Message message, bool isMe) {
    final isPlaying = _playingMessageId == message.id;
    final total = message.voiceDuration ?? Duration.zero;
    final totalMs = total.inMilliseconds > 0 ? total.inMilliseconds : 1;
    final posMs = isPlaying ? _playPosition.inMilliseconds : 0;
    final progress = (posMs / totalMs).clamp(0.0, 1.0);

    String fmt(Duration d) =>
        '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

    return GestureDetector(
      onTap: () => _playVoiceMessage(message),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isMe
                    ? [
                        Colors.white.withValues(alpha: 0.35),
                        Colors.white.withValues(alpha: 0.15),
                      ]
                    : [const Color(0xFFD946EF), const Color(0xFF9B5DE5)],
              ),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: (isMe ? Colors.white : const Color(0xFFD946EF))
                      .withValues(alpha: 0.2),
                  blurRadius: 8,
                ),
              ],
            ),
            child: Icon(
              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              color: Colors.white,
              size: 22,
            ),
          ),
          const SizedBox(width: 10),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 140,
                height: 34,
                child: CustomPaint(
                  painter: _WaveformPainter(
                    progress: progress,
                    color: isMe ? Colors.white : const Color(0xFFD946EF),
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  Text(
                    isPlaying ? fmt(_playPosition) : fmt(total),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  if (total.inSeconds > 0)
                    Text(
                      ' / ${fmt(total)}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.4),
                        fontSize: 10,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildInputArea() {
    final navPadding = MediaQuery.of(context).padding.bottom;
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;
    final double bottomPadding = navPadding > 0 ? navPadding + 10.0 : 20.0;

    if (_isBlockedByMe) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          top: 16,
          bottom: bottomPadding + 6.0,
        ),
        color: const Color(0xFF0E0E14),
        child: Column(
          children: [
            const Text(
              'You have blocked this user.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () async {
                try {
                  await ApiService().unblockUser(blockedId: widget.userId);
                  NeonToast.success(context, 'User unblocked!');
                  setState(() {
                    _isBlockedByMe = false;
                  });
                } catch (e) {
                  NeonToast.error(context, 'Failed to unblock.');
                }
              },
              child: const Text(
                'Unblock',
                style: TextStyle(
                  color: GalacticTheme.laserPink,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (_isBlockedByThem) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.only(
          left: 12,
          right: 12,
          top: 20,
          bottom: bottomPadding + 10,
        ),
        color: const Color(0xFF0E0E14),
        child: const Center(
          child: Text(
            'User is unavailable.',
            style: TextStyle(color: Colors.white54, fontSize: 14),
          ),
        ),
      );
    }

    return Container(
      padding: EdgeInsets.only(
        left: 10,
        right: 10,
        top: 8,
        bottom: bottomPadding,
      ),
      decoration: const BoxDecoration(
        color: Colors.transparent,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // "5 min free remaining / Start Free" PPM bar removed per product decision.
          _isRecording ? _buildRecordingUI() : _buildNormalInputUI(),
        ],
      ),
    );
  }

  Future<void> _showBuyPackageSheet(int sellerId) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _BuyPackageSheet(
        sellerId: sellerId,
        packages: _targetPackages,
        freeMinLeft: _freeMinLeft,
        onBought: (state) {
          if (mounted) {
            setState(() {
              _isRestricted = false;
              _freeMinLeft = 0;
            });
            NeonToast.success(
                context, '${state.minutesTotal}-min chat started!');
          }
        },
      ),
    );
  }

  Widget _buildNormalInputUI() {
    final hasText = _messageController.text.trim().isNotEmpty;
    final focused = _focusNode.hasFocus;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.only(left: 4, right: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1626),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: focused
                    ? const Color(0xFFB04DFF).withValues(alpha: 0.55)
                    : Colors.white.withValues(alpha: 0.07),
              ),
              boxShadow: focused
                  ? [BoxShadow(color: const Color(0xFFB04DFF).withValues(alpha: 0.18), blurRadius: 14)]
                  : null,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // Attach (photo, video, ...)
                GestureDetector(
                  onTap: _showAttachOptions,
                  child: Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [
                        const Color(0xFFFF2D7A).withValues(alpha: 0.22),
                        const Color(0xFFB04DFF).withValues(alpha: 0.22),
                      ]),
                    ),
                    child: const Icon(Icons.add_rounded, color: Colors.white, size: 22),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _messageController,
                    focusNode: _focusNode,
                    onChanged: (text) {
                      setState(() {});
                      _onTextChanged(text);
                    },
                    cursorColor: const Color(0xFFFF2D7A),
                    style: const TextStyle(color: Colors.white, fontSize: 15),
                    decoration: InputDecoration(
                      hintText: 'Message…',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.35),
                        fontSize: 15,
                      ),
                      border: InputBorder.none,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(vertical: 13),
                    ),
                    maxLines: 5,
                    minLines: 1,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        // Send / record voice
        GestureDetector(
          onTap: hasText ? _sendTextMessage : _startRecording,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [Color(0xFFFF2D7A), Color(0xFFB04DFF)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFFF2D7A).withValues(alpha: hasText ? 0.45 : 0.2),
                  blurRadius: hasText ? 14 : 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: Icon(
                hasText ? Icons.send_rounded : Icons.mic_rounded,
                key: ValueKey(hasText),
                color: Colors.white,
                size: 21,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildRecordingUI() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFD946EF).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: const Color(0xFFD946EF).withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          // Recording indicator
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: const Color(0xFFFF007F),
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFFFF007F).withValues(alpha: 0.5),
                  blurRadius: 8,
                  spreadRadius: 2,
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          // Duration
          Text(
            '${_recordDuration.inMinutes}:${(_recordDuration.inSeconds % 60).toString().padLeft(2, '0')}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Recording...',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.6),
              fontSize: 14,
            ),
          ),
          const Spacer(),
          // Cancel button
          GestureDetector(
            onTap: _cancelRecording,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
              ),
              child: const Text(
                'Cancel',
                style: TextStyle(
                  color: Colors.red,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          // Send button
          GestureDetector(
            onTap: _stopAndSendRecording,
            child: Container(
              padding: const EdgeInsets.all(10),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFFD946EF), Color(0xFF06B6D4)],
                ),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.send, color: Colors.white, size: 20),
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final double progress;
  final Color color;

  static const List<double> _heights = [
    8, 14, 10, 22, 7, 18, 28, 12, 20, 6,
    26, 11, 17, 8, 24, 15, 9, 22, 7, 18,
    13, 20, 6, 24, 16, 10, 8, 19, 28, 11,
  ];

  const _WaveformPainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 30;
    const barW = 2.5;
    final gap = (size.width - bars * barW) / (bars - 1);

    for (int i = 0; i < bars; i++) {
      final isActive = (i / bars) <= progress;
      final h = _heights[i].clamp(4.0, size.height);
      final x = i * (barW + gap) + barW / 2;
      final y1 = (size.height - h) / 2;

      canvas.drawLine(
        Offset(x, y1),
        Offset(x, y1 + h),
        Paint()
          ..color = isActive ? color : color.withValues(alpha: 0.22)
          ..strokeWidth = barW
          ..strokeCap = StrokeCap.round,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      progress != old.progress || color != old.color;
}

// ── Buy-package bottom sheet ──────────────────────────────────────────────────
class _BuyPackageSheet extends StatefulWidget {
  final int sellerId;
  final List<ChatPackage> packages;
  final int freeMinLeft;
  final void Function(ChatSessionState state) onBought;

  const _BuyPackageSheet({
    required this.sellerId,
    required this.packages,
    required this.freeMinLeft,
    required this.onBought,
  });

  @override
  State<_BuyPackageSheet> createState() => _BuyPackageSheetState();
}

class _BuyPackageSheetState extends State<_BuyPackageSheet> {
  int _loadingId = -1;
  int? _coinBalance;

  @override
  void initState() {
    super.initState();
    _loadBalance();
  }

  Future<void> _loadBalance() async {
    try {
      final info = await WalletService().getWalletBalance();
      if (mounted) setState(() => _coinBalance = info.coins);
    } catch (_) {}
  }

  Future<void> _buy(int pkgId) async {
    if (_loadingId >= 0) return;
    setState(() => _loadingId = pkgId);
    try {
      final state = await ChatPackageService.instance.buyPackage(
        sellerId: widget.sellerId,
        packageId: pkgId,
      );
      if (mounted) {
        if (state.coinsPaid > 0 && _coinBalance != null) {
          setState(() => _coinBalance = (_coinBalance! - state.coinsPaid).clamp(0, 999999));
        }
        Navigator.pop(context);
        widget.onBought(state);
      }
    } catch (e) {
      if (mounted) {
        NeonToast.error(context, _friendlyError(e));
      }
    } finally {
      if (mounted) setState(() => _loadingId = -1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);

    return SafeArea(
      top: false,
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF12121E),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: EdgeInsets.fromLTRB(20, 16, 20, 20 + mq.viewInsets.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40, height: 4,
              margin: const EdgeInsets.only(bottom: 18),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Start Chat Session',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w800)),
                if (_coinBalance != null)
                  Row(
                    children: [
                      const CoinIcon(size: 16, color: Colors.amber),
                      const SizedBox(width: 4),
                      Text(
                        '$_coinBalance',
                        style: const TextStyle(
                            color: Colors.amber,
                            fontSize: 14,
                            fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text('Choose a time package to unlock messaging',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5),
                    fontSize: 13)),
            const SizedBox(height: 20),

            ...widget.packages.map((p) => _tile(
                  id: p.id,
                  label: p.name,
                  subtitle: '${p.minutes} minutes',
                  coins: p.priceCoins,
                  minutes: p.minutes,
                  isFree: p.isFree,
                )),
            if (widget.packages.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Text('No packages available',
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.4),
                        fontSize: 14)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _tile({
    required int id,
    required String label,
    required String subtitle,
    required int coins,
    required int minutes,
    required bool isFree,
  }) {
    final loading = _loadingId == id;
    return GestureDetector(
      onTap: () => _buy(id),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: isFree
              ? [const Color(0xFF22C55E).withValues(alpha: 0.2),
                 const Color(0xFF06B6D4).withValues(alpha: 0.1)]
              : [const Color(0xFFFF007F).withValues(alpha: 0.12),
                 const Color(0xFFD946EF).withValues(alpha: 0.08)]),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isFree
                ? const Color(0xFF22C55E).withValues(alpha: 0.4)
                : const Color(0xFFFF007F).withValues(alpha: 0.3),
          ),
        ),
        child: Row(children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: isFree
                  ? [const Color(0xFF22C55E), const Color(0xFF06B6D4)]
                  : [const Color(0xFFFF007F), const Color(0xFFD946EF)]),
            ),
            child: Icon(
              isFree ? Icons.card_giftcard_rounded : Icons.timer_rounded,
              color: Colors.white, size: 18,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w700)),
                Text(subtitle,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.5),
                        fontSize: 12)),
              ],
            ),
          ),
          if (loading)
            const SizedBox(
                width: 22, height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Color(0xFFFF007F)))
          else if (isFree || coins == 0)
            const Text('FREE',
                style: TextStyle(
                    color: Color(0xFF22C55E),
                    fontWeight: FontWeight.w900,
                    fontSize: 13))
          else
            Row(children: [
              const CoinIcon(size: 16, color: Colors.amber),
              const SizedBox(width: 4),
              Text('$coins',
                  style: const TextStyle(
                      color: Colors.amber,
                      fontWeight: FontWeight.w800,
                      fontSize: 15)),
            ]),
        ]),
      ),
    );
  }
}

class _ChatMediaViewerScreen extends StatefulWidget {
  final String url;
  final String type;
  final VoidCallback onDownload;

  const _ChatMediaViewerScreen({
    required this.url,
    required this.type,
    required this.onDownload,
  });

  @override
  State<_ChatMediaViewerScreen> createState() =>
      _ChatMediaViewerScreenState();
}

class _ChatMediaViewerScreenState extends State<_ChatMediaViewerScreen> {
  VideoPlayerController? _vpCtrl;
  ChewieController? _chewieCtrl;

  @override
  void initState() {
    super.initState();
    if (widget.type == 'video') {
      _vpCtrl =
          VideoPlayerController.networkUrl(Uri.parse(widget.url));
      _vpCtrl!.initialize().then((_) {
        if (!mounted) return;
        _chewieCtrl = ChewieController(
          videoPlayerController: _vpCtrl!,
          autoPlay: true,
          looping: false,
          materialProgressColors: ChewieProgressColors(
            playedColor: const Color(0xFFD946EF),
            handleColor: const Color(0xFFFF007F),
            bufferedColor: Colors.white24,
            backgroundColor: Colors.black26,
          ),
        );
        setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _chewieCtrl?.dispose();
    _vpCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          IconButton(
            icon: const Icon(Icons.download_rounded),
            onPressed: widget.onDownload,
            tooltip: 'Save to gallery',
          ),
        ],
      ),
      body: Center(
        child: widget.type == 'video'
            ? (_chewieCtrl != null
                ? Chewie(controller: _chewieCtrl!)
                : const CircularProgressIndicator(
                    color: Color(0xFFD946EF)))
            : InteractiveViewer(
                minScale: 0.5,
                maxScale: 5.0,
                child: CachedNetworkImage(
                  imageUrl: widget.url,
                  fit: BoxFit.contain,
                  placeholder: (_, __) => const CircularProgressIndicator(
                      color: Color(0xFFD946EF)),
                  errorWidget: (_, __, ___) => const Icon(
                      Icons.broken_image,
                      color: Colors.white38,
                      size: 64),
                ),
              ),
      ),
    );
  }
}
