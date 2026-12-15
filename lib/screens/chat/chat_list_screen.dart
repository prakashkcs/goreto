import 'package:love_vibe_pro/widgets/swipe_feel.dart';
import 'package:love_vibe_pro/screens/home_screen.dart';
import 'dart:async';
import 'package:love_vibe_pro/services/nickname_store.dart';
import 'package:flutter/material.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:love_vibe_pro/models/message.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/screens/chat/chat_screen.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/screens/chat/group_chat_list_tab.dart';
import 'package:love_vibe_pro/services/socket_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:love_vibe_pro/utils/date_util.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/widgets/guest_gate.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  final ChatService _chatService = ChatService.instance;
  final SocketService _socket = SocketService.instance;

  List<Conversation> _direct = [];       // friends + accepted + pending_sent
  List<Conversation> _requests = [];     // pending_received
  String _searchQuery = '';
  bool _isLoading = true;
  bool _showSearch = false;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  Timer? _pollTimer;
  bool _leavingToProfile = false;
  StreamSubscription<dynamic>? _newMsgSub;
  StreamSubscription<dynamic>? _statusSub;
  StreamSubscription<dynamic>? _typingSub;
  /// Users typing to me right now → their auto-clear timer.
  final Map<String, Timer> _typing = {};
  final Map<String, bool> _onlineMap = {};
  final Map<String, DateTime?> _lastSeenMap = {};
  final List<String> _subscribedIds = [];

  /// Signed out / guest: sign-in page, and no polling with a dead token.
  bool _guest = false;

  @override
  void initState() {
    super.initState();
    _guest = !isSignedIn(context);
    if (_guest) {
      _isLoading = false;
      return;
    }
    NicknameStore.load();
    NicknameStore.changes.addListener(_onNicknameChanged);
    final cached = _chatService.cachedConversations;
    if (cached.isNotEmpty) {
      _direct   = cached.where((c) => !c.showInRequests).toList();
      _requests = cached.where((c) =>  c.showInRequests).toList();
      _isLoading = false;
    }
    _loadConversations();
    _startPolling();
    _newMsgSub = _socket.onNewMessage.listen((_) {
      if (mounted) _loadConversations(isPolling: true);
    });
    _typingSub = _socket.onTyping.listen((data) {
      final uid = data['sender_id']?.toString();
      if (uid == null || !mounted) return;
      _typing.remove(uid)?.cancel();
      if (data['is_typing'] == true) {
        _typing[uid] = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _typing.remove(uid));
        });
      }
      setState(() {});
    });
    _statusSub = _socket.onOnlineStatus.listen((data) {
      final uid = data['user_id']?.toString();
      if (uid == null || !mounted) return;
      final online = data['is_online'] == true;
      final rawLastSeen = data['last_seen']?.toString();
      setState(() {
        _onlineMap[uid] = online;
        if (!online && rawLastSeen != null) {
          _lastSeenMap[uid] = DateUtil.parseServerTime(rawLastSeen);
        }
      });
    });
  }

  void _startPolling() {
    _pollTimer?.cancel();
    final interval = _socket.isConnected
        ? const Duration(seconds: 10)
        : const Duration(seconds: 4);
    _pollTimer = Timer.periodic(interval, (_) {
      if (mounted) _loadConversations(isPolling: true);
    });
  }

  @override
  void _onNicknameChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    NicknameStore.changes.removeListener(_onNicknameChanged);
    _pollTimer?.cancel();
    _newMsgSub?.cancel();
    _statusSub?.cancel();
    _typingSub?.cancel();
    for (final t in _typing.values) {
      t.cancel();
    }
    for (final id in _subscribedIds) {
      _socket.unsubscribeStatus(id);
    }
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _loadConversations({bool isPolling = false}) async {
    try {
      final all = await _chatService.getConversations();
      if (mounted) {
        setState(() {
          final filtered = _searchQuery.isEmpty
              ? all
              : all.where((c) {
                  final q = _searchQuery.toLowerCase();
                  return c.otherUserName.toLowerCase().contains(q) ||
                      (NicknameStore.of(c.otherUserId) ?? '').toLowerCase().contains(q);
                }).toList();

          _requests = filtered.where((c) => c.showInRequests).toList();
          _direct   = filtered.where((c) => !c.showInRequests).toList();
          if (!isPolling) _isLoading = false;
        });
        _subscribeToStatuses();
      }
    } catch (e) {
      if (mounted && !isPolling) {
        setState(() => _isLoading = false);
        NeonToast.error(context, 'Error loading conversations: $e');
      }
    }
  }

  void _subscribeToStatuses() {
    final allIds = [..._direct, ..._requests].map((c) => c.otherUserId).toList();
    final newIds = allIds.where((id) => !_subscribedIds.contains(id)).toList();
    for (final id in newIds) {
      _socket.subscribeStatus(id);
      _subscribedIds.add(id);
    }
    if (allIds.isNotEmpty) {
      _socket.getOnlineStatuses(allIds).then((statuses) {
        if (!mounted) return;
        setState(() => statuses.forEach((uid, online) => _onlineMap[uid] = online));
      });
    }
  }

  String _formatLastSeen(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    return DateFormat.Md().format(time);
  }

  void _openConversation(Conversation conv) {
    HapticFeedback.mediumImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ChatScreen(
          userId: conv.otherUserId,
          userName: conv.otherUserName,
          userAvatar: conv.otherUserAvatar,
        ),
      ),
    ).then((_) => _loadConversations());
  }

  void _showDeleteDialog(Conversation conv) {
    HapticFeedback.mediumImpact();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(20))),
        title: const Text('Delete Conversation', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: Text(
          'Delete all messages with ${conv.otherUserName}? This cannot be undone.',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.7)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Cancel', style: TextStyle(color: Colors.white.withValues(alpha: 0.6))),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              final ok = await _chatService.deleteConversation(conv.otherUserId);
              if (mounted) {
                if (ok) {
                  setState(() {
                    _direct.removeWhere((c) => c.id == conv.id);
                    _requests.removeWhere((c) => c.id == conv.id);
                  });
                  NeonToast.success(context, 'Conversation deleted');
                } else {
                  NeonToast.error(context, 'Failed to delete conversation');
                }
              }
            },
            child: const Text('Delete', style: TextStyle(color: Color(0xFFFF4444), fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  // Fix: compare calendar dates not duration
  String _formatTime(DateTime time) {
    final now = DateTime.now();
    final today  = DateTime(now.year,  now.month,  now.day);
    final msgDay = DateTime(time.year, time.month, time.day);
    final dayDiff = today.difference(msgDay).inDays;

    if (dayDiff == 0) return DateFormat.jm().format(time);
    if (dayDiff == 1) return 'Yesterday';
    if (dayDiff < 7)  return DateFormat.E().format(time);
    return DateFormat.Md().format(time);
  }

  String _getLastMessagePreview(Conversation conv) {
    final msg = conv.lastMessage;
    if (msg == null) return 'No messages';
    if ((msg.storyReplyMedia ?? '').isNotEmpty) {
      final c = (msg.content ?? '').trim();
      final mine = msg.senderId == _chatService.currentUserId;
      if (c.isNotEmpty && c.runes.length <= 4 &&
          !RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(c)) {
        return mine ? 'You reacted $c to their story' : 'Reacted $c to your story';
      }
      return mine ? 'You replied to their story: $c' : 'Replied to your story: $c';
    }
    switch (msg.type) {
      case MessageType.text:  return msg.content ?? '';
      case MessageType.image: return '📷 Photo';
      case MessageType.video: return '🎥 Video';
      case MessageType.voice:
        final d = msg.voiceDuration;
        return d != null ? '🎤 ${d.inSeconds}s voice message' : '🎤 Voice message';
      case MessageType.call:  return '📞 ${msg.content ?? "Call"}';
    }
  }

  // ── Look ────────────────────────────────────────────────────────────────
  static const _bg = Color(0xFF0D0B14);
  static const _card = Color(0xFF15121F);
  static const _pink = Color(0xFFFF2D7A);
  static const _violet = Color(0xFFB04DFF);
  static const _green = Color(0xFF22C55E);
  static const _amber = Color(0xFFFF9F0A);
  static const _grad = LinearGradient(
    colors: [Color(0xFFFF2D7A), Color(0xFFB04DFF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  bool _online(String uid) => _onlineMap[uid] ?? false;

  @override
  Widget build(BuildContext context) {
    if (_guest) return const GuestGate(feature: 'chat', icon: Icons.chat_bubble_rounded);
    return Scaffold(
      backgroundColor: _bg,
      body: DefaultTabController(
        length: 2,
        child: Stack(
          children: [
            // Soft neon glow behind the header.
            Positioned(
              top: -120,
              left: -60,
              right: -60,
              height: 300,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      colors: [_violet.withValues(alpha: 0.22), Colors.transparent],
                    ),
                  ),
                ),
              ),
            ),
            Column(
              children: [
                _buildHeader(),
                _buildSearchBar(),
                _buildTabs(),
                Expanded(
                  // Swiping past Groups (the last tab) carries on to the
                  // Profile tab, and swiping back past Direct (the first
                  // tab) carries on to the Matches tab, like the rest of
                  // the bottom tabs.
                  child: Builder(builder: (tabCtx) {
                    return NotificationListener<OverscrollNotification>(
                      onNotification: (n) {
                        final ctrl = DefaultTabController.maybeOf(tabCtx);
                        if (n.metrics.axis == Axis.horizontal &&
                            ctrl != null &&
                            ctrl.index == ctrl.length - 1 &&
                            n.overscroll > 6 &&
                            !_leavingToProfile) {
                          _leavingToProfile = true;
                          HomeScreen.switchToProfileTab?.call();
                          Future.delayed(const Duration(milliseconds: 600),
                              () => _leavingToProfile = false);
                        } else if (n.metrics.axis == Axis.horizontal &&
                            ctrl != null &&
                            ctrl.index == 0 &&
                            n.overscroll < -6 &&
                            !_leavingToProfile) {
                          _leavingToProfile = true;
                          HomeScreen.switchToMatchTab?.call();
                          Future.delayed(const Duration(milliseconds: 600),
                              () => _leavingToProfile = false);
                        }
                        return false;
                      },
                      // Light vibration while dragging, "tot" once the
                      // page has settled.
                      child: SwipeFeel(
                        child: TabBarView(
                          // Clamping (not iOS bounce) so the edges report an
                          // overscroll and the swipe can carry on to the
                          // neighbouring bottom tab on iOS too.
                          physics: const ClampingScrollPhysics(),
                          children: [
                            _isLoading
                                ? const Center(child: CircularProgressIndicator(color: _pink, strokeWidth: 2.4))
                                : _buildDirectTab(),
                            const GroupChatListTab(),
                          ],
                        ),
                      ),
                    );
                  }),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    final onlineCount = _direct.where((c) => _online(c.otherUserId)).length;
    final unread = _direct.fold<int>(0, (a, c) => a + c.unreadCount);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    colors: [Colors.white, Color(0xFFF5D0FE)],
                  ).createShader(r),
                  child: const Text('Chats',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.5)),
                ),
                const SizedBox(height: 2),
                Row(children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: onlineCount > 0 ? _green : Colors.white24,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    [
                      onlineCount > 0 ? '$onlineCount online' : 'Nobody online',
                      if (unread > 0) '$unread unread',
                    ].join('  ·  '),
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12),
                  ),
                ]),
              ],
            ),
          ),
          _headerButton(
            icon: Icons.mark_email_unread_rounded,
            badge: _requests.length,
            onTap: _openRequests,
          ),
        ],
      ),
    );
  }

  Widget _headerButton({required IconData icon, int badge = 0, required VoidCallback onTap}) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
          if (badge > 0)
            Positioned(
              top: -4,
              right: -4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                constraints: const BoxConstraints(minWidth: 18),
                decoration: BoxDecoration(
                  color: _amber,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: _bg, width: 2),
                ),
                child: Text('$badge',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w900)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Container(
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _showSearch
                ? _violet.withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.06),
          ),
        ),
        child: Row(children: [
          const SizedBox(width: 12),
          Icon(Icons.search_rounded, color: Colors.white.withValues(alpha: 0.45), size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _searchCtrl,
              focusNode: _searchFocus,
              onTap: () => setState(() => _showSearch = true),
              style: const TextStyle(color: Colors.white, fontSize: 14),
              cursorColor: _pink,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search chats',
                hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 14),
                border: InputBorder.none,
              ),
              onChanged: (v) {
                setState(() => _searchQuery = v);
                _loadConversations(isPolling: true);
              },
            ),
          ),
          if (_searchQuery.isNotEmpty)
            GestureDetector(
              onTap: () {
                setState(() {
                  _searchQuery = '';
                  _showSearch = false;
                  _searchCtrl.clear();
                });
                _searchFocus.unfocus();
                _loadConversations();
              },
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Icon(Icons.close_rounded, color: Colors.white.withValues(alpha: 0.5), size: 18),
              ),
            ),
        ]),
      ),
    );
  }

  Widget _buildTabs() {
    return Container(
      height: 40,
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 6),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: TabBar(
        dividerColor: Colors.transparent,
        indicatorSize: TabBarIndicatorSize.tab,
        indicator: BoxDecoration(
          gradient: _grad,
          borderRadius: BorderRadius.circular(10),
          boxShadow: [BoxShadow(color: _pink.withValues(alpha: 0.35), blurRadius: 10)],
        ),
        labelColor: Colors.white,
        unselectedLabelColor: Colors.white54,
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
        unselectedLabelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        splashFactory: NoSplash.splashFactory,
        overlayColor: WidgetStateProperty.all(Colors.transparent),
        tabs: const [Tab(text: 'Direct'), Tab(text: 'Groups')],
      ),
    );
  }

  void _openRequests() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _MessageRequestsScreen(
          requests: _requests,
          onRefresh: _loadConversations,
        ),
      ),
    ).then((_) => _loadConversations());
  }

  Widget _buildDirectTab() {
    final active = _direct.where((c) => _online(c.otherUserId)).toList();
    return RefreshIndicator(
      color: _pink,
      backgroundColor: _card,
      onRefresh: _loadConversations,
      child: ListView(
        padding: const EdgeInsets.only(bottom: 110),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const _ChatStreakCard(),
          if (active.isNotEmpty && _searchQuery.isEmpty) _buildActiveStrip(active),
          if (_requests.isNotEmpty) _buildRequestsFolderRow(),
          if (_direct.isEmpty && _requests.isEmpty)
            _buildEmptyState()
          else ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: Text('MESSAGES',
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.35),
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2)),
            ),
            ..._direct.map((c) => _buildConversationItem(c)),
          ],
        ],
      ),
    );
  }

  /// Friends online right now, one tap to open the chat.
  Widget _buildActiveStrip(List<Conversation> active) {
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
        itemCount: active.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (_, i) {
          final c = active[i];
          final first = NicknameStore.display(c.otherUserId, c.otherUserName).split(' ').first;
          return GestureDetector(
            onTap: () => _openConversation(c),
            child: SizedBox(
              width: 60,
              child: Column(children: [
                Stack(children: [
                  Container(
                    padding: const EdgeInsets.all(2.2),
                    decoration: const BoxDecoration(shape: BoxShape.circle, gradient: _grad),
                    child: Container(
                      padding: const EdgeInsets.all(2),
                      decoration: const BoxDecoration(color: _bg, shape: BoxShape.circle),
                      child: _avatar(c, 50),
                    ),
                  ),
                  Positioned(
                    right: 3,
                    bottom: 3,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: _green,
                        shape: BoxShape.circle,
                        border: Border.all(color: _bg, width: 2.4),
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 5),
                Text(first,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w600)),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _avatar(Conversation c, double size) {
    final url = c.otherUserAvatar;
    return ClipOval(
      child: url != null && url.isNotEmpty
          ? CachedNetworkImage(
              imageUrl: url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              memCacheWidth: (size * 3).round(),
              placeholder: (_, __) => DefaultAvatar(size: size),
              errorWidget: (_, __, ___) => DefaultAvatar(size: size),
            )
          : DefaultAvatar(size: size),
    );
  }

  Widget _buildRequestsFolderRow() {
    final previews = _requests.take(3).toList();
    final previewWidth = 34.0 + (previews.length - 1) * 18.0;
    return GestureDetector(
      onTap: _openRequests,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [
            _amber.withValues(alpha: 0.16),
            _amber.withValues(alpha: 0.04),
          ]),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _amber.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            SizedBox(
              width: previewWidth,
              height: 34,
              child: Stack(
                children: [
                  for (int i = 0; i < previews.length; i++)
                    Positioned(
                      left: i * 18.0,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: _bg, width: 2),
                        ),
                        child: _avatar(previews[i], 30),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Message requests',
                      style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    _requests.length == 1
                        ? '${_requests[0].otherUserName} wants to chat'
                        : '${_requests.length} people want to chat',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: _amber, borderRadius: BorderRadius.circular(10)),
              child: Text('${_requests.length}',
                  style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900)),
            ),
            const SizedBox(width: 2),
            const Icon(Icons.chevron_right_rounded, color: _amber, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Padding(
      padding: const EdgeInsets.only(top: 70),
      child: Column(
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [
                _pink.withValues(alpha: 0.18),
                _violet.withValues(alpha: 0.18),
              ]),
              border: Border.all(color: _violet.withValues(alpha: 0.35)),
              boxShadow: [BoxShadow(color: _violet.withValues(alpha: 0.25), blurRadius: 30)],
            ),
            child: const Icon(Icons.forum_rounded, color: Colors.white, size: 42),
          ),
          const SizedBox(height: 20),
          Text(_searchQuery.isNotEmpty ? 'No chats found' : 'No messages yet',
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(
            _searchQuery.isNotEmpty
                ? 'Try another name'
                : 'Say hi to someone from Matches or Nearby',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _buildConversationItem(Conversation conv, {bool isRequest = false}) {
    final isMyMessage = conv.lastMessage?.senderId == _chatService.currentUserId;
    final unread = conv.unreadCount > 0;
    final online = _online(conv.otherUserId);
    final typing = _typing.containsKey(conv.otherUserId);
    final accent = isRequest ? _amber : _pink;

    return InkWell(
      onTap: () => _openConversation(conv),
      onLongPress: () => _showDeleteDialog(conv),
      splashColor: _violet.withValues(alpha: 0.08),
      highlightColor: Colors.white.withValues(alpha: 0.03),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: unread ? accent.withValues(alpha: 0.06) : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: conv.otherUserId)));
              },
              child: Stack(
                children: [
                  Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: unread ? _grad : null,
                      border: unread
                          ? null
                          : Border.all(color: Colors.white.withValues(alpha: 0.08), width: 1.5),
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(1.5),
                      decoration: const BoxDecoration(color: _bg, shape: BoxShape.circle),
                      child: _avatar(conv, 50),
                    ),
                  ),
                  if (online)
                    Positioned(
                      bottom: 3,
                      right: 3,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: _green,
                          shape: BoxShape.circle,
                          border: Border.all(color: _bg, width: 2.4),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          NicknameStore.display(conv.otherUserId, conv.otherUserName),
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: unread ? FontWeight.w800 : FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      if (conv.isFriend) ...[
                        const SizedBox(width: 5),
                        const Icon(Icons.favorite_rounded, color: _pink, size: 12),
                      ],
                      if (conv.requestStatus == 'pending_sent') ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text('Pending',
                              style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.5),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w700)),
                        ),
                      ],
                      const Spacer(),
                      Text(
                        _formatTime(conv.updatedAt),
                        style: TextStyle(
                          color: unread ? accent : Colors.white.withValues(alpha: 0.4),
                          fontSize: 11,
                          fontWeight: unread ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (isMyMessage && !typing) ...[
                        Builder(builder: (_) {
                          final status = conv.lastMessage?.status;
                          final isRead = status == MessageStatus.read;
                          final isDel = status == MessageStatus.delivered;
                          return Icon(
                            (isRead || isDel) ? Icons.done_all_rounded : Icons.done_rounded,
                            color: isRead ? const Color(0xFF38BDF8) : Colors.white38,
                            size: 15,
                          );
                        }),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: typing
                            ? const _TypingDots()
                            : Text(
                                _getLastMessagePreview(conv),
                                style: TextStyle(
                                  color: unread ? Colors.white : Colors.white.withValues(alpha: 0.5),
                                  fontSize: 13,
                                  fontWeight: unread ? FontWeight.w600 : FontWeight.w400,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                      ),
                      if (unread) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          constraints: const BoxConstraints(minWidth: 20),
                          decoration: BoxDecoration(
                            gradient: isRequest
                                ? const LinearGradient(colors: [_amber, Color(0xFFFF6B00)])
                                : _grad,
                            borderRadius: BorderRadius.circular(10),
                            boxShadow: [BoxShadow(color: accent.withValues(alpha: 0.4), blurRadius: 8)],
                          ),
                          child: Text(
                            conv.unreadCount > 99 ? '99+' : '${conv.unreadCount}',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900),
                          ),
                        ),
                      ] else if (!online && _lastSeenMap[conv.otherUserId] != null) ...[
                        const SizedBox(width: 8),
                        Text(_formatLastSeen(_lastSeenMap[conv.otherUserId]!),
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.3), fontSize: 10)),
                      ],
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

}

/// "typing" with three bouncing dots.
class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      const Text('typing',
          style: TextStyle(color: Color(0xFFE879F9), fontSize: 13, fontWeight: FontWeight.w700)),
      const SizedBox(width: 4),
      AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Row(
          children: List.generate(3, (i) {
            final t = ((_c.value + i * 0.2) % 1.0);
            final up = t < 0.5 ? t * 2 : (1 - t) * 2;
            return Container(
              margin: const EdgeInsets.only(right: 3),
              width: 4.5,
              height: 4.5,
              transform: Matrix4.translationValues(0, -3 * up, 0),
              decoration: BoxDecoration(
                color: const Color(0xFFE879F9).withValues(alpha: 0.5 + 0.5 * up),
                shape: BoxShape.circle,
              ),
            );
          }),
        ),
      ),
    ]);
  }
}

class _MessageRequestsScreen extends StatelessWidget {
  final List<Conversation> requests;
  final VoidCallback onRefresh;

  const _MessageRequestsScreen({required this.requests, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0D0B14),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0D0B14),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Message Requests',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
            Text('${requests.length} request${requests.length == 1 ? '' : 's'}',
                style: const TextStyle(color: Color(0xFFFF9F0A), fontSize: 12)),
          ],
        ),
      ),
      body: requests.isEmpty
          ? const Center(
              child: Text('No message requests', style: TextStyle(color: Colors.white38, fontSize: 15)),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: requests.length,
              itemBuilder: (context, i) => _RequestItem(
                conv: requests[i],
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ChatScreen(
                        userId: requests[i].otherUserId,
                        userName: requests[i].otherUserName,
                        userAvatar: requests[i].otherUserAvatar,
                      ),
                    ),
                  ).then((_) => onRefresh());
                },
              ),
            ),
    );
  }
}

class _RequestItem extends StatelessWidget {
  final Conversation conv;
  final VoidCallback onTap;

  const _RequestItem({required this.conv, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [
            const Color(0xFFFF9F0A).withValues(alpha: 0.12),
            const Color(0xFF15121F),
          ]),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFFF9F0A).withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            ClipOval(
              child: conv.otherUserAvatar != null && conv.otherUserAvatar!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: conv.otherUserAvatar!,
                      width: 52, height: 52, fit: BoxFit.cover,
                    )
                  : const DefaultAvatar(size: 52),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(conv.otherUserName,
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 3),
                  Text(
                    conv.lastMessage?.content ?? 'Sent a message request',
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white38, size: 18),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// Chat streak card — shows the user's consecutive-day chat streak + a nudge.
// ═══════════════════════════════════════════════════════════════════════════
class _ChatStreakCard extends StatefulWidget {
  const _ChatStreakCard();

  @override
  State<_ChatStreakCard> createState() => _ChatStreakCardState();
}

class _ChatStreakCardState extends State<_ChatStreakCard> {
  static const _dismissKey = 'chat_streak_card_dismissed';

  Map<String, dynamic>? _chat;
  bool _loaded = false;
  String? _dismissedFor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _dismissedFor = prefs.getString(_dismissKey);
    final info = await ApiService().getStreakInfo();
    if (!mounted) return;
    setState(() {
      _chat = info?['chat_streak'] is Map
          ? Map<String, dynamic>.from(info!['chat_streak'])
          : null;
      _loaded = true;
    });
  }

  /// Identifies what the card is currently saying. Dismissing hides the card
  /// until this changes (the streak starts, grows or resets), so the user
  /// isn't nagged with the same "Start a chat streak" message again.
  String _signature(int display, int current) {
    if (display > 0) return 'started:$display';
    if (current > 0) return 'building:$current';
    return 'idle';
  }

  Future<void> _dismiss(String signature) async {
    setState(() => _dismissedFor = signature);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_dismissKey, signature);
  }

  int _i(dynamic v) => int.tryParse('${v ?? 0}') ?? 0;

  String _fmtLeft(int s) {
    final h = s ~/ 3600, m = (s % 3600) ~/ 60;
    if (h >= 24) {
      final d = h ~/ 24, rh = h % 24;
      return rh > 0 ? '${d}d ${rh}h' : '${d}d';
    }
    if (h > 0) return m > 0 ? '${h}h ${m}m' : '${h}h';
    return '${m}m';
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded || _chat == null) return const SizedBox.shrink();
    final display = _i(_chat!['display_streak']);
    final current = _i(_chat!['current_streak']);
    final threshold = _chat!['start_threshold'] == null
        ? 3
        : _i(_chat!['start_threshold']);
    final secondsLeft = _i(_chat!['seconds_left']);
    final signature = _signature(display, current);
    if (_dismissedFor == signature) return const SizedBox.shrink();

    final bool started = display > 0;
    final IconData icon =
        started ? Icons.local_fire_department_rounded : Icons.forum_rounded;
    final Color color =
        started ? const Color(0xFFFF6B35) : const Color(0xFF22D3EE);

    String title;
    String subtitle;
    if (started) {
      title = '$display-day chat streak';
      subtitle = secondsLeft > 0
          ? 'Keep it alive — resets in ${_fmtLeft(secondsLeft)}'
          : 'Send a message today to keep it going';
    } else if (current > 0) {
      final left = (threshold - current).clamp(1, threshold);
      title = 'Chat streak building ($current/$threshold)';
      subtitle = 'Chat $left more day${left == 1 ? '' : 's'} in a row to start it';
    } else {
      title = 'Start a chat streak';
      subtitle = 'Chat $threshold days in a row to begin 🔥';
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [color.withValues(alpha: 0.18), color.withValues(alpha: 0.05)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.6),
                        fontSize: 12)),
              ],
            ),
          ),
          if (started)
            Text('🔥 $display',
                style: TextStyle(
                    color: color, fontWeight: FontWeight.w800, fontSize: 18)),
          const SizedBox(width: 4),
          Semantics(
            button: true,
            label: 'Dismiss',
            child: InkWell(
              onTap: () => _dismiss(signature),
              customBorder: const CircleBorder(),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(Icons.close_rounded,
                    size: 16, color: Colors.white.withValues(alpha: 0.45)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
