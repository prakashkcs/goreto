import 'dart:io';
import 'package:love_vibe_pro/services/device_identity.dart';
import 'package:love_vibe_pro/models/message.dart';
import 'package:love_vibe_pro/utils/date_util.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'dart:typed_data';

/// ChatService - REST wrapper for live chat functionality powered by /chat.php
class ChatService {
  // Singleton pattern
  ChatService._();
  static final ChatService _instance = ChatService._();
  static ChatService get instance => _instance;

  // Mock data store
  final List<Conversation> _conversations = [];
  final Map<String, List<Message>> _messages = {};

  /// Returns the current in-memory conversation list synchronously.
  /// Empty on cold start; populated after the first [getConversations] call.
  List<Conversation> get cachedConversations => List.unmodifiable(_conversations);

  // Block state caches
  final Map<String, bool> _blockedByMeMap = {};
  final Map<String, bool> _blockedByThemMap = {};
  final Map<String, bool> _isFriendMap = {};
  final Map<String, String> _requestStatusMap = {};
  // Privacy: whether the other user accepts messages from strangers (non-friends)
  final Map<String, bool> _allowUnknownInboxMap = {};

  // Cached Dio — created once, reused for all requests (HTTP keep-alive)
  Dio? _dio;
  String? _cachedToken;

  bool isBlockedByMe(String userId) => _blockedByMeMap[userId] ?? false;
  bool isBlockedByThem(String userId) => _blockedByThemMap[userId] ?? false;
  bool isFriend(String userId) => _isFriendMap[userId] ?? false;
  String requestStatus(String userId) => _requestStatusMap[userId] ?? 'none';
  // Returns false only when the server explicitly said strangers are blocked.
  // Defaults true so we never accidentally block messaging when the field is absent.
  bool allowsUnknownInbox(String userId) => _allowUnknownInboxMap[userId] ?? true;

  // Current user ID (loaded from SharedPreferences)
  String _currentUserId = '';
  bool _userIdLoaded = false;

  void setCurrentUserId(String userId) {
    _currentUserId = userId;
    _userIdLoaded = true;
  }

  /// Ensure the current user ID is loaded from SharedPreferences
  Future<void> _ensureUserIdLoaded() async {
    if (_userIdLoaded && _currentUserId.isNotEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final storedId = prefs.getString('user_id') ?? '';
    if (storedId.isNotEmpty) {
      _currentUserId = storedId;
      _userIdLoaded = true;
    }
  }

  String get currentUserId => _currentUserId;

  // Dio client initialization
  /// Returns a cached [Dio] instance, creating it only once.
  /// Reusing the instance keeps TCP connections alive (HTTP keep-alive),
  /// eliminating the ~200 ms TCP handshake overhead on every request.
  Future<Dio> _ensureInitializedDio() async {
    if (_dio != null) return _dio!;

    final prefs = await SharedPreferences.getInstance();
    var baseUrl = prefs.getString('api_base_url') ??
        'https://goreto.org/ekloadmin/api/v1/';
    if (!baseUrl.endsWith('/')) baseUrl = '$baseUrl/';

    // Cache token once; call updateToken() after login/logout to refresh.
    _cachedToken =
        prefs.getString('app_token') ?? prefs.getString('auth_token');

    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 8),
        headers: {
          'Accept': 'application/json',
          'User-Agent': 'GoretoApp/1.0 (Android; Flutter)',
        },
      ),
    );

    const appId = 'love_vibe_pro';
    const appSecret =
        'Ib47RTmAiMO66Vg2kY5gzMYekBNpctMusB7AWAHZDR0IEA1en09r8y1ZDFYM52ni';

    _dio!.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          // Auth token from memory — no disk I/O per request.
          final token = _cachedToken;
          if (token != null && token.isNotEmpty) {
            options.headers['Authorization'] = 'Bearer $token';
          }
          // HMAC-SHA256 app signature (matches server enforce_app_signature check).
          final ts =
              (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
          final method = options.method.toUpperCase();
          final path = options.uri.toString();
          // Signature body. FormData (multipart, e.g. voice/media uploads) is
          // NOT json-encodable — jsonEncode() throws and kills the request,
          // which surfaced as a bogus "No internet connection". Multipart is
          // signed with an empty body (matches the server + api_service).
          String body;
          if (options.data is String) {
            body = options.data as String;
          } else if (options.data == null || options.data is FormData) {
            body = '';
          } else {
            try {
              body = jsonEncode(options.data);
            } catch (_) {
              body = '';
            }
          }
          final base = '$appId|$ts|$method|$path|$body';
          final sig = Hmac(sha256, utf8.encode(appSecret))
              .convert(utf8.encode(base))
              .toString();
          options.headers.addAll(DeviceIdentity.headers);
          options.headers['X-App-ID'] = appId;
          options.headers['X-App-Timestamp'] = ts;
          options.headers['X-App-Signature'] = sig;
          return handler.next(options);
        },
      ),
    );

    return _dio!;
  }

  /// Call after login / token refresh so the cached auth header stays current.
  void updateToken(String? token) => _cachedToken = token;

  /// Call on logout to force full re-initialisation on next request.
  void resetDio() {
    _dio = null;
    _cachedToken = null;
  }

  /// Wipe ALL per-account in-memory state on logout. ChatService is a singleton
  /// that survives the logout→login transition (the Dart process keeps running),
  /// so without this the next account that logs in would see the previous user's
  /// conversations, messages, and block/friend state — and, because
  /// `_userIdLoaded` would still be true, would even query with the OLD user id.
  void clearForLogout() {
    _conversations.clear();
    _messages.clear();
    _blockedByMeMap.clear();
    _blockedByThemMap.clear();
    _isFriendMap.clear();
    _requestStatusMap.clear();
    _allowUnknownInboxMap.clear();
    _currentUserId = '';
    _userIdLoaded = false;
    _fetchingConversations = false;
    _dio = null;
    _cachedToken = null;
  }

  /// Get all conversations for current user
  bool _fetchingConversations = false;

  Future<List<Conversation>> getConversations() async {
    await _ensureUserIdLoaded();

    // Return cache immediately; fetch fresh data in background
    if (_conversations.isNotEmpty) {
      _fetchConversationsFromNetwork();
      return List.from(_conversations);
    }

    return _fetchConversationsFromNetwork();
  }

  Future<List<Conversation>> _fetchConversationsFromNetwork() async {
    if (_fetchingConversations) return _conversations;
    _fetchingConversations = true;
    try {
      final dio = await _ensureInitializedDio();
      final response = await dio.get(
        'chat.php',
        queryParameters: {'action': 'get_conversations'},
      );
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);

      if (payload is Map<String, dynamic> && payload['status'] == 'success') {
        final List<dynamic> data = payload['conversations'] ?? [];
        _conversations.clear();
        for (var item in data) {
          final conv = _parseConversation(item);
          _conversations.add(conv);
          if (conv.unreadCount > 0) markDelivered(conv.id);
        }
      }
    } catch (e) {}
    _fetchingConversations = false;
    return _conversations;
  }

  String _extractOtherUserId(String conversationId) {
    final raw = conversationId.replaceFirst('conv_', '');
    final parts = raw.split('_');
    if (parts.length == 2) {
      return parts[0] == _currentUserId ? parts[1] : parts[0];
    }
    return raw.replaceAll(_currentUserId, '').replaceAll('_', '');
  }

  /// Get messages for a conversation
  Future<List<Message>> getMessages(String conversationId, {String? withUserId}) async {
    await _ensureUserIdLoaded();
    final dio = await _ensureInitializedDio();
    final String otherUserId = withUserId ?? _extractOtherUserId(conversationId);

    try {
      final response = await dio.get(
        'chat.php',
        queryParameters: {
          'action': 'get_messages',
          'with_user_id': otherUserId,
        },
      );
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);

      if (payload is Map<String, dynamic> && payload['status'] == 'success') {
        _blockedByMeMap[otherUserId] = payload['is_blocked_by_me'] ?? false;
        _blockedByThemMap[otherUserId] = payload['is_blocked_by_them'] ?? false;
        _isFriendMap[otherUserId] = payload['is_friend'] == true || payload['is_friend'] == 1;
        _requestStatusMap[otherUserId] = payload['request_status']?.toString() ?? 'none';
        // allow_unknown_inbox: absent → default true (don't block unless server says so)
        final rawAllow = payload['allow_unknown_inbox'];
        _allowUnknownInboxMap[otherUserId] =
            rawAllow == null || rawAllow == true || rawAllow == 1;

        final List<dynamic> data = payload['messages'] ?? [];
        final parsed = data.map((e) => _parseMessage(e)).toList();
        _messages[conversationId] = parsed;
      }
    } catch (_) {}

    return _messages[conversationId] ?? [];
  }

  /// Get ONLY new messages for active chat (fast polling)
  Future<List<Message>> getNewMessages(
    String conversationId,
    String lastMessageId, {
    String? withUserId,
  }) async {
    await _ensureUserIdLoaded();
    final dio = await _ensureInitializedDio();
    final String otherUserId = withUserId ?? _extractOtherUserId(conversationId);

    try {
      final response = await dio.get(
        'chat.php',
        queryParameters: {
          'action': 'get_new_messages',
          'with_user_id': otherUserId,
          'last_id': lastMessageId,
        },
      );
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);

      if (payload is Map<String, dynamic> && payload['status'] == 'success') {
        final List<dynamic> updates = payload['status_updates'] ?? [];
        if (updates.isNotEmpty && _messages.containsKey(conversationId)) {
          var mList = _messages[conversationId]!;
          for (var item in updates) {
            final id = item['id'].toString();
            final statusStr = item['status'];
            final MessageStatus st = statusStr == 'read'
                ? MessageStatus.read
                : (statusStr == 'delivered'
                    ? MessageStatus.delivered
                    : MessageStatus.sent);

            final index = mList.indexWhere((m) => m.id == id);
            if (index != -1 && mList[index].status != st) {
              mList[index] = mList[index].copyWith(
                status: st,
                readAt: item['read_at'] != null
                    ? DateUtil.parseServerTime(item['read_at'].toString())
                    : null,
              );
            }
          }
        }

        // Apply message meta (reactions, edits, unsends, pins) so changes the
        // OTHER user makes propagate to this device — get_new_messages otherwise
        // only returns brand-new rows, not updates to existing ones.
        final List<dynamic> meta = payload['message_meta'] ?? [];
        if (meta.isNotEmpty && _messages.containsKey(conversationId)) {
          final mList = _messages[conversationId]!;
          bool truthy(dynamic v) => v == 1 || v == '1' || v == true;
          for (final item in meta) {
            final id = item['id'].toString();
            if (_isHeld(id)) continue; // local change not saved server-side yet
            final index = mList.indexWhere((m) => m.id == id);
            if (index == -1) continue;
            final cur = mList[index];
            final reaction =
                (item['reaction']?.toString().isNotEmpty ?? false)
                    ? item['reaction'].toString()
                    : null;
            final reactionBy = item['reaction_by']?.toString();
            final isEdited = truthy(item['is_edited']);
            final isDeleted = truthy(item['is_deleted']);
            final isPinned = truthy(item['is_pinned']);
            final newContent = isDeleted
                ? null
                : (isEdited ? (item['content']?.toString() ?? cur.content) : cur.content);
            if (cur.reaction != reaction ||
                cur.reactionBy != reactionBy ||
                cur.isEdited != isEdited ||
                cur.isDeleted != isDeleted ||
                cur.isPinned != isPinned ||
                cur.content != newContent) {
              // Build directly (copyWith can't clear a reaction back to null).
              mList[index] = Message(
                id: cur.id,
                senderId: cur.senderId,
                receiverId: cur.receiverId,
                conversationId: cur.conversationId,
                type: cur.type,
                content: newContent,
                mediaUrl: isDeleted ? null : cur.mediaUrl,
                mediaThumbnail: isDeleted ? null : cur.mediaThumbnail,
                voiceDuration: cur.voiceDuration,
                status: cur.status,
                createdAt: cur.createdAt,
                readAt: cur.readAt,
                isEdited: isEdited,
                isDeleted: isDeleted,
                isPinned: isPinned,
                reaction: reaction,
                reactionBy: reactionBy,
                forwardedFrom: cur.forwardedFrom,
                storyReplyMedia: cur.storyReplyMedia,
              );
            }
          }
        }

        final List<dynamic> data = payload['messages'] ?? [];
        if (data.isNotEmpty) {
          final newParsed = data.map((e) => _parseMessage(e)).toList();

          if (!_messages.containsKey(conversationId)) {
            _messages[conversationId] = [];
          }
          // Deduplicate: skip messages already in cache (e.g. just sent via sendMessage)
          final existingIds =
              _messages[conversationId]!.map((m) => m.id).toSet();
          final deduped =
              newParsed.where((m) => !existingIds.contains(m.id)).toList();
          _messages[conversationId]!.addAll(deduped);
          return deduped;
        }

        if (updates.isNotEmpty) {
          return []; // This signals no *new* messages, but state changed
        }
      }
    } catch (_) {}
    return [];
  }

  /// Send a message (text or call log)
  String? _lastChatStreakDate; // YYYY-MM-DD of last chat-streak check-in

  /// Fire-and-forget chat-streak check-in, at most once per local day.
  void _bumpChatStreak(Dio dio) {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (_lastChatStreakDate == today) return;
    _lastChatStreakDate = today;
    () async {
      try {
        await dio.post(
          'api_streak.php',
          queryParameters: {'action': 'chat_checkin'},
          options: Options(responseType: ResponseType.plain),
        );
      } catch (_) {}
    }();
  }

  Future<Message> sendMessage({
    required String receiverId,
    required String content,
    MessageType type = MessageType.text,
    // When starting a brand-new conversation (e.g. a story reply), the caller
    // can supply the recipient's name/avatar so the chat shows the real person
    // immediately instead of a "User <id>" placeholder until it syncs.
    String? recipientName,
    String? recipientAvatar,
    // When set, this message is a reply to the sender's story; the URL is the
    // story image, shown as a thumbnail above the reply text in chat.
    String? storyReplyMedia,
  }) async {
    final dio = await _ensureInitializedDio();

    final bool isStoryReply =
        storyReplyMedia != null && storyReplyMedia.trim().isNotEmpty;
    final response = await dio.post(
      'chat.php',
      data: {
        'action': 'send_message',
        'receiver_id': receiverId,
        'type': isStoryReply ? 'story_reply' : type.name,
        'content': content,
        if (isStoryReply) 'story_media': storyReplyMedia,
      },
    );

    dynamic payload = response.data;
    if (payload is String) payload = jsonDecode(payload);

    // Surface backend errors (subscriber_only_dm gate, block, pending request)
    // — without this the caller silently created a fake "sent" message even
    // though the server rejected it.
    if (payload is Map &&
        payload['status'] != null &&
        payload['status'] != 'success' &&
        payload['status'] != true) {
      final msg = payload['message']?.toString() ?? 'Could not send message';
      throw Exception(msg);
    }

    // Advance the chat streak (consecutive days the user chats). Throttled to
    // once/day on the client; the server also dedupes per day.
    _bumpChatStreak(dio);

    Message message = _parseMessage(
      payload['message'] ??
          {
            'sender_id': _currentUserId,
            'receiver_id': receiverId,
            'type': isStoryReply ? 'story_reply' : type.name,
            'content': content,
            'status': 'sent',
            if (isStoryReply) 'media_thumbnail': storyReplyMedia,
            // UTC + 'Z' so parseServerTime (which assumes UTC for naive
            // strings) doesn't double-apply the local offset and push the
            // message into the future / onto the wrong date divider.
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
    );
    // Ensure the locally-shown bubble carries the story thumbnail even if the
    // server response omitted media_thumbnail.
    if (isStoryReply) {
      message = message.copyWith(storyReplyMedia: storyReplyMedia);
    }

    final convId = _getConversationId(receiverId);
    if (!_messages.containsKey(convId)) _messages[convId] = [];
    _messages[convId]!.add(message);
    _updateConversationWithMessage(receiverId, message,
        otherUserName: recipientName, otherUserAvatar: recipientAvatar);

    return message;
  }

  /// Send a media message (image/video)
  Future<Message> sendMediaMessage({
    required String receiverId,
    required MessageType type,
    required String mediaPath,
    String? thumbnail,
  }) async {
    final dio = await _ensureInitializedDio();

    String fileName = mediaPath.split('/').last;
    FormData formData = FormData.fromMap({
      'action': 'send_message',
      'receiver_id': receiverId,
      'type': type == MessageType.image ? 'image' : 'video',
      'file': await MultipartFile.fromFile(mediaPath, filename: fileName),
    });

    final response = await dio.post('chat.php', data: formData);
    dynamic payload = response.data;
    if (payload is String) payload = jsonDecode(payload);

    final Message message = _parseMessage(payload['message']);

    final convId = _getConversationId(receiverId);
    if (!_messages.containsKey(convId)) _messages[convId] = [];
    _messages[convId]!.insert(0, message);
    _updateConversationWithMessage(receiverId, message);

    return message;
  }

  /// Send a voice message
  Future<Message> sendVoiceMessage({
    required String receiverId,
    required String audioPath,
    required Duration duration,
  }) async {
    final dio = await _ensureInitializedDio();

    final file = File(audioPath);
    final fileSize = await file.exists() ? await file.length() : 0;
    if (fileSize < 1024) {
      // Files under 1 KB are empty container headers — recording failed silently.
      throw Exception('Recording failed. Check microphone access and try again.');
    }

    String fileName = audioPath.split('/').last;
    FormData formData = FormData.fromMap({
      'action': 'send_message',
      'receiver_id': receiverId,
      'type': 'voice',
      'voice_duration': duration.inSeconds,
      'file': await MultipartFile.fromFile(audioPath, filename: fileName),
    });

    // Voice file uploads need a longer timeout than regular text messages.
    // The default 8s receive timeout fires before even small audio files
    // finish uploading on a slow mobile connection.
    final response = await dio.post(
      'chat.php',
      data: formData,
      options: Options(
        sendTimeout: const Duration(seconds: 60),
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    dynamic payload = response.data;
    if (payload is String) payload = jsonDecode(payload);

    // Surface backend errors (gate blocks, etc.)
    if (payload is Map &&
        payload['status'] != null &&
        payload['status'] != 'success' &&
        payload['status'] != true) {
      final msg = payload['message']?.toString() ?? 'Could not send voice message';
      throw Exception(msg);
    }

    final Message message = _parseMessage(
      payload['message'] ??
          {
            'sender_id': _currentUserId,
            'receiver_id': receiverId,
            'type': 'voice',
            'content': '',
            'media_url': '',
            'voice_duration': duration.inSeconds,
            'status': 'sent',
            // UTC + 'Z' so parseServerTime (which assumes UTC for naive
            // strings) doesn't double-apply the local offset and push the
            // message into the future / onto the wrong date divider.
            'created_at': DateTime.now().toUtc().toIso8601String(),
          },
    );

    final convId = _getConversationId(receiverId);
    if (!_messages.containsKey(convId)) _messages[convId] = [];
    _messages[convId]!.insert(0, message);
    _updateConversationWithMessage(receiverId, message);

    return message;
  }

  /// Mark messages as delivered
  Future<void> markDelivered(String conversationId) async {
    final dio = await _ensureInitializedDio();
    String otherUserId = conversationId
        .replaceFirst('conv_${_currentUserId}_', '')
        .replaceFirst('conv_', '')
        .replaceAll(_currentUserId, '')
        .replaceAll('_', '');

    try {
      await dio.post(
        'chat.php',
        data: {'action': 'mark_delivered', 'sender_id': otherUserId},
      );
    } catch (_) {}
  }

  /// Mark messages as read
  Future<void> markAsRead(String conversationId) async {
    final dio = await _ensureInitializedDio();
    String otherUserId = conversationId
        .replaceFirst('conv_${_currentUserId}_', '')
        .replaceFirst('conv_', '')
        .replaceAll(_currentUserId, '')
        .replaceAll('_', '');

    try {
      await dio.post(
        'chat.php',
        data: {'action': 'mark_read', 'sender_id': otherUserId},
      );

      final messages = _messages[conversationId] ?? [];
      for (int i = 0; i < messages.length; i++) {
        if (messages[i].receiverId == _currentUserId &&
            messages[i].readAt == null) {
          _messages[conversationId]![i] = messages[i].copyWith(
            status: MessageStatus.read,
            readAt: DateTime.now(),
          );
        }
      }
    } catch (_) {}
  }

  /// Edit a message's text (sender only).
  Future<bool> editMessage(String messageId, String newContent) async {
    final dio = await _ensureInitializedDio();
    try {
      final r = await dio.post('chat.php', data: {
        'action': 'edit_message',
        'message_id': messageId,
        'content': newContent,
      });
      return _ok(r.data);
    } catch (_) {
      return false;
    }
  }

  /// Unsend a message. scope = 'me' (hide for self) or 'everyone' (delete for all).
  Future<bool> unsendMessage(String messageId, {required String scope}) async {
    final dio = await _ensureInitializedDio();
    try {
      final r = await dio.post('chat.php', data: {
        'action': 'unsend_message',
        'message_id': messageId,
        'scope': scope,
      });
      return _ok(r.data);
    } catch (_) {
      return false;
    }
  }

  /// Forward a message to another user.
  Future<bool> forwardMessage(String messageId, String toUserId) async {
    final dio = await _ensureInitializedDio();
    try {
      final r = await dio.post('chat.php', data: {
        'action': 'forward_message',
        'message_id': messageId,
        'to_user_id': toUserId,
      });
      return _ok(r.data);
    } catch (_) {
      return false;
    }
  }

  /// Toggle pin on a message (one pinned message per conversation).
  Future<bool> pinMessage(String messageId) async {
    final dio = await _ensureInitializedDio();
    try {
      final r = await dio.post('chat.php', data: {
        'action': 'pin_message',
        'message_id': messageId,
      });
      return _ok(r.data);
    } catch (_) {
      return false;
    }
  }

  /// Toggle an emoji reaction on a message.
  Future<bool> reactMessage(String messageId, String emoji) async {
    final dio = await _ensureInitializedDio();
    try {
      final r = await dio.post('chat.php', data: {
        'action': 'react_message',
        'message_id': messageId,
        'emoji': emoji,
      });
      return _ok(r.data);
    } catch (_) {
      return false;
    }
  }

  bool _ok(dynamic data) {
    try {
      final m = data is String ? jsonDecode(data) : data;
      return m is Map && m['status'] == 'success';
    } catch (_) {
      return false;
    }
  }

  /// Get unread count for a conversation (local memory)
  Future<int> getUnreadCount(String conversationId) async {
    final messages = _messages[conversationId] ?? [];
    return messages
        .where((m) => m.receiverId == _currentUserId && m.readAt == null)
        .length;
  }

  /// Get total global unread count from server
  Future<int> getGlobalUnreadCount() async {
    try {
      final dio = await _ensureInitializedDio();
      final response = await dio.get(
        'chat.php',
        queryParameters: {'action': 'get_unread_count'},
      );
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);

      if (payload is Map<String, dynamic> && payload['status'] == 'success') {
        return int.tryParse(payload['unread_count']?.toString() ?? '0') ?? 0;
      }
    } catch (_) {}
    return 0;
  }

  // Helper methods
  String _getConversationId(String otherUserId) {
    final ids = [_currentUserId, otherUserId]..sort();
    return 'conv_${ids[0]}_${ids[1]}';
  }

  Message _parseMessage(Map<String, dynamic> json) {
    MessageType mType = MessageType.text;
    if (json['type'] == 'image') mType = MessageType.image;
    if (json['type'] == 'video') mType = MessageType.video;
    if (json['type'] == 'voice') mType = MessageType.voice;
    if (json['type'] == 'call') mType = MessageType.call;

    MessageStatus mStatus = MessageStatus.sent;
    if (json['status'] == 'delivered') mStatus = MessageStatus.delivered;
    if (json['status'] == 'read') mStatus = MessageStatus.read;

    return Message(
      id: json['id']?.toString() ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      senderId: json['sender_id']?.toString() ?? '',
      receiverId: json['receiver_id']?.toString() ?? '',
      conversationId: json['conversation_id']?.toString(),
      type: mType,
      content: json['content']?.toString(),
      mediaUrl: json['media_url']?.toString(),
      mediaThumbnail: json['media_thumbnail']?.toString(),
      voiceDuration: json['voice_duration'] != null
          ? Duration(
              seconds: int.tryParse(json['voice_duration'].toString()) ?? 0,
            )
          : null,
      status: mStatus,
      createdAt: json['created_at'] != null
          ? DateUtil.parseServerTime(json['created_at'].toString())
          : DateTime.now(),
      readAt: json['read_at'] != null
          ? DateUtil.parseServerTime(json['read_at'].toString())
          : null,
      // Parse the message-action fields so reactions / pins / edits / forwards
      // show immediately on load (not 4s later via the meta poll).
      isEdited: _truthy(json['is_edited']),
      isDeleted: _truthy(json['is_deleted']),
      isPinned: _truthy(json['is_pinned']),
      reaction: (json['reaction']?.toString().isNotEmpty ?? false)
          ? json['reaction'].toString()
          : null,
      reactionBy: json['reaction_by']?.toString(),
      forwardedFrom: json['forwarded_from']?.toString(),
      // Story replies carry the story image in media_thumbnail; surface it so
      // the bubble can render the "Replied to your story" thumbnail header.
      storyReplyMedia: json['type'] == 'story_reply'
          ? ((json['media_thumbnail'] ?? json['media_url'])?.toString())
          : null,
    );
  }

  bool _truthy(dynamic v) => v == 1 || v == '1' || v == true;

  Conversation _parseConversation(Map<String, dynamic> json) {
    return Conversation(
      id: json['id']?.toString() ??
          _getConversationId(json['other_user_id']?.toString() ?? ''),
      participantIds: [_currentUserId, json['other_user_id']?.toString() ?? ''],
      otherUserId: json['other_user_id']?.toString() ?? '',
      otherUserName: json['other_user_name']?.toString() ?? 'User',
      otherUserAvatar: json['other_user_avatar']?.toString(),
      lastMessage: json['last_message'] != null
          ? _parseMessage(json['last_message'])
          : null,
      unreadCount: int.tryParse(json['unread_count']?.toString() ?? '0') ?? 0,
      updatedAt: json['updated_at'] != null
          ? DateUtil.parseServerTime(json['updated_at'].toString())
          : DateTime.now(),
      isFriend: json['is_friend'] == true || json['is_friend'] == 1,
      requestStatus: json['request_status']?.toString() ?? 'none',
    );
  }

  /// Accept a message request from [requesterId]
  Future<bool> acceptRequest(String requesterId) async {
    final dio = await _ensureInitializedDio();
    try {
      final response = await dio.post('chat.php', data: {
        'action': 'accept_request',
        'requester_id': requesterId,
      });
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);
      if (payload['status'] == 'success') {
        _requestStatusMap[requesterId] = 'accepted';
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Decline a message request from [requesterId] (deletes messages too)
  Future<bool> declineRequest(String requesterId) async {
    final dio = await _ensureInitializedDio();
    try {
      final response = await dio.post('chat.php', data: {
        'action': 'decline_request',
        'requester_id': requesterId,
      });
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);
      if (payload['status'] == 'success') {
        _requestStatusMap.remove(requesterId);
        _conversations.removeWhere((c) => c.otherUserId == requesterId);
        final convId = _getConversationId(requesterId);
        _messages.remove(convId);
        return true;
      }
    } catch (_) {}
    return false;
  }

  void _updateConversationWithMessage(String otherUserId, Message message,
      {String? otherUserName, String? otherUserAvatar}) {
    final convId = _getConversationId(otherUserId);
    final convIndex = _conversations.indexWhere((c) => c.id == convId);

    if (convIndex >= 0) {
      _conversations[convIndex] = _conversations[convIndex].copyWith(
        lastMessage: message,
        updatedAt: message.createdAt,
      );
    } else {
      final name = (otherUserName != null && otherUserName.trim().isNotEmpty)
          ? otherUserName.trim()
          : 'User $otherUserId';
      final avatar =
          (otherUserAvatar != null && otherUserAvatar.startsWith('http'))
              ? otherUserAvatar
              : 'https://i.pravatar.cc/150?u=$otherUserId';
      _conversations.add(
        Conversation(
          id: convId,
          participantIds: [_currentUserId, otherUserId],
          otherUserId: otherUserId,
          otherUserName: name,
          otherUserAvatar: avatar,
          lastMessage: message,
          updatedAt: message.createdAt,
        ),
      );
    }
  }

  /// Get cached messages for UI sync
  List<Message> getCachedMessages(String conversationId) {
    return _messages[conversationId] ?? [];
  }

  // ── Local actions (edit / pin / react / unsend) ───────────────────────────
  // The chat screen updates its own list instantly, but it rebuilds from this
  // cache on every poll. If the cache still held the old version, the change
  // flickered back and forth. Mirror local changes here, and for a few
  // seconds ignore server "meta" for that message (a poll that left before
  // the server saved the change would otherwise undo it again).
  final Map<String, DateTime> _metaHold = {};

  void holdMessage(String messageId) {
    _metaHold[messageId] = DateTime.now().add(const Duration(seconds: 8));
  }

  bool _isHeld(String messageId) {
    final until = _metaHold[messageId];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _metaHold.remove(messageId);
      return false;
    }
    return true;
  }

  void upsertCachedMessage(String conversationId, Message message) {
    final list = _messages[conversationId];
    if (list == null) return;
    final i = list.indexWhere((m) => m.id == message.id);
    if (i != -1) list[i] = message;
    holdMessage(message.id);
  }

  void removeCachedMessage(String conversationId, String messageId) {
    _messages[conversationId]?.removeWhere((m) => m.id == messageId);
    holdMessage(messageId);
  }

  /// Delete a conversation (removes all messages between two users)
  Future<bool> deleteConversation(String otherUserId) async {
    await _ensureUserIdLoaded();
    final dio = await _ensureInitializedDio();

    try {
      final response = await dio.post(
        'chat.php',
        data: {
          'action': 'delete_conversation',
          'other_user_id': otherUserId,
        },
      );
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);

      if (payload is Map<String, dynamic> && payload['status'] == 'success') {
        // Remove from local cache
        _conversations.removeWhere((c) => c.otherUserId == otherUserId);
        final convId = _getConversationId(otherUserId);
        _messages.remove(convId);
        return true;
      }
    } catch (_) {}
    return false;
  }
}
