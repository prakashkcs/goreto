/// One gift this user received (gift_notifications.php?action=list).
class GiftItem {
  final String id;
  final String giftId;
  final String senderId;
  final String senderName;
  final String senderUsername;
  final String senderAvatar;
  final String senderGender;
  final String giftName;
  final String emoji;
  final String imageUrl;
  final int coins;
  final String message;

  /// post / photo / video / reel / live / chat / profile ...
  final String contextType;
  final String contextId;
  final String contextThumb;
  final DateTime createdAt;

  const GiftItem({
    required this.id,
    required this.giftId,
    required this.senderId,
    required this.senderName,
    required this.senderUsername,
    required this.senderAvatar,
    required this.senderGender,
    required this.giftName,
    required this.emoji,
    required this.imageUrl,
    required this.coins,
    required this.message,
    required this.contextType,
    required this.contextId,
    required this.contextThumb,
    required this.createdAt,
  });

  static String _s(dynamic v) {
    final t = (v ?? '').toString().trim();
    return t.toLowerCase() == 'null' ? '' : t;
  }

  factory GiftItem.fromJson(Map<String, dynamic> j) {
    final created = _s(j['created_at']);
    // Server time is UTC without a zone; read it as UTC, show local.
    final dt = DateTime.tryParse(created.contains('T') || created.isEmpty
            ? created
            : '${created.replaceFirst(' ', 'T')}Z')
        ?.toLocal();
    final emoji = _s(j['emoji']);
    return GiftItem(
      id: _s(j['id']),
      giftId: _s(j['gift_id']),
      senderId: _s(j['sender_id']),
      senderName: _s(j['sender_name']).isEmpty ? 'Someone' : _s(j['sender_name']),
      senderUsername: _s(j['sender_username']),
      senderAvatar: _s(j['sender_avatar']),
      senderGender: _s(j['sender_gender']),
      giftName: _s(j['gift_name']).isEmpty ? (_s(j['name']).isEmpty ? 'Gift' : _s(j['name'])) : _s(j['gift_name']),
      emoji: emoji.isEmpty ? '🎁' : emoji,
      imageUrl: _s(j['gif_url']).isNotEmpty ? _s(j['gif_url']) : _s(j['thumb_image']),
      coins: int.tryParse(_s(j['coin_price']).isEmpty ? _s(j['price']) : _s(j['coin_price'])) ?? 0,
      message: _s(j['message']),
      contextType: _s(j['context_type']).toLowerCase(),
      contextId: _s(j['context_id']),
      contextThumb: _s(j['context_thumb']),
      createdAt: dt ?? DateTime.now(),
    );
  }

  bool get hasImage => imageUrl.startsWith('http');

  /// Where it was sent, for people.
  String get contextLabel {
    switch (contextType) {
      case 'post':
      case 'photo':
      case 'image':
        return 'on your post';
      case 'video':
      case 'reel':
      case 'reels':
        return 'on your reel';
      case 'live':
        return 'in your live';
      case 'chat':
      case 'message':
        return 'in chat';
      case 'profile':
        return 'on your profile';
      case 'call':
      case 'video_call':
        return 'in a call';
      default:
        return '';
    }
  }
}

/// All gifts from one person, newest first.
class GiftGroup {
  final String senderId;
  final List<GiftItem> gifts;
  GiftGroup(this.senderId, this.gifts);

  GiftItem get latest => gifts.first;
  int get totalCoins => gifts.fold(0, (s, g) => s + g.coins);

  /// Gift kinds with counts, most first: [(Rose x3), (Fire x1)].
  List<MapEntry<GiftItem, int>> get kinds {
    final byName = <String, MapEntry<GiftItem, int>>{};
    for (final g in gifts) {
      final key = g.giftId.isNotEmpty ? g.giftId : g.giftName;
      final cur = byName[key];
      byName[key] = MapEntry(cur?.key ?? g, (cur?.value ?? 0) + 1);
    }
    final list = byName.values.toList()..sort((a, b) => b.value.compareTo(a.value));
    return list;
  }
}
