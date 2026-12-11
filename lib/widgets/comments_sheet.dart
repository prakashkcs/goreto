import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/services/user_prefs_cache.dart';
import 'package:love_vibe_pro/utils/date_util.dart';
import 'package:love_vibe_pro/widgets/gifter_badge.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';

/// One comments sheet for photo posts, video posts and reels.
class CommentsSheet extends StatefulWidget {
  final dynamic postId;
  final ApiService api;

  /// Author of the post: their comments get a "Creator" badge.
  final String? postOwnerId;
  final VoidCallback? onCommentAdded;

  const CommentsSheet({
    super.key,
    required this.postId,
    required this.api,
    this.postOwnerId,
    this.onCommentAdded,
  });

  static Future<void> show(
    BuildContext context, {
    required dynamic postId,
    required ApiService api,
    String? postOwnerId,
    VoidCallback? onCommentAdded,
  }) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CommentsSheet(
        postId: postId,
        api: api,
        postOwnerId: postOwnerId,
        onCommentAdded: onCommentAdded,
      ),
    );
  }

  @override
  State<CommentsSheet> createState() => _CommentsSheetState();
}

// ── Model ────────────────────────────────────────────────────────────────────

String _clean(dynamic v) {
  final t = v?.toString().trim() ?? '';
  return (t.isEmpty || t.toLowerCase() == 'null') ? '' : t;
}

String _first(Iterable<dynamic> values) {
  for (final v in values) {
    final c = _clean(v);
    if (c.isNotEmpty) return c;
  }
  return '';
}

class _Comment {
  final String id;
  final String userId;
  final String name;
  final String avatar;
  String text;
  final DateTime createdAt;
  final String? parentId;
  final int gifterLevel;
  final List<_Comment> replies = [];
  bool pending;

  _Comment({
    required this.id,
    required this.userId,
    required this.name,
    required this.avatar,
    required this.text,
    required this.createdAt,
    this.parentId,
    this.gifterLevel = 0,
    this.pending = false,
  });

  factory _Comment.fromJson(Map json) {
    final user = json['user'] is Map ? json['user'] as Map : const {};
    final coins = int.tryParse('${json['total_coins_sent'] ?? 0}') ?? 0;
    var level = int.tryParse('${json['gifter_level'] ?? 0}') ?? 0;
    if (level == 0 && coins > 0) {
      if (coins >= 5000000) {
        level = 6;
      } else if (coins >= 1500000) {
        level = 5;
      } else if (coins >= 500000) {
        level = 4;
      } else if (coins >= 200000) {
        level = 3;
      } else if (coins >= 50000) {
        level = 2;
      } else if (coins >= 10000) {
        level = 1;
      }
    }
    final name = _first([
      json['author_name'], json['name'], json['user_name'], json['username'],
      json['author_username'], user['author_name'], user['name'],
      user['user_name'], user['username'],
    ]);
    final parent = _clean(json['parent_id']);
    return _Comment(
      id: _first([json['id'], json['comment_id']]),
      userId: _first([json['user_id'], json['uid'], user['user_id'], user['uid'], user['id']]),
      name: name.isEmpty ? 'User' : name,
      avatar: _first([
        json['author_avatar'], json['avatar'], json['profile_pic'],
        user['author_avatar'], user['avatar'], user['profile_pic'],
      ]),
      text: _clean(json['comment'] ?? json['text']),
      createdAt: DateUtil.parseServerTime((json['created_at'] ?? json['createdAt'])?.toString()),
      parentId: (parent.isEmpty || parent == '0') ? null : parent,
      gifterLevel: level,
    );
  }
}

// ── Sheet ────────────────────────────────────────────────────────────────────

class _CommentsSheetState extends State<CommentsSheet> {
  static const _pink = Color(0xFFFF2E93);
  static const _purple = Color(0xFFB04DFF);
  static const _cyan = Color(0xFF00E5FF);
  static const _bg = Color(0xFF0E0A18);
  static const _bar = Color(0xFF151022);
  static const _quickEmojis = ['❤️', '🔥', '😂', '😍', '👏', '😮', '🙌', '💯'];

  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  final Set<String> _expanded = {};

  List<_Comment> _comments = [];
  bool _loading = true;
  bool _posting = false;
  _Comment? _replyRoot; // top-level comment a reply is filed under
  String? _replyToName;

  String get _me => UserPrefsCache.instance.userId ?? '';

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  int get _total => _comments.fold(0, (n, c) => n + 1 + c.replies.length);

  Future<void> _load() async {
    List<dynamic> raw = const [];
    try {
      raw = await widget.api.listComments(widget.postId);
    } catch (_) {}
    final all = <String, _Comment>{};
    for (final j in raw) {
      if (j is Map) {
        final c = _Comment.fromJson(j);
        if (c.id.isNotEmpty) all[c.id] = c;
      }
    }
    final roots = <_Comment>[];
    for (final c in all.values) {
      var root = c;
      final seen = <String>{};
      while (root.parentId != null && all.containsKey(root.parentId) && seen.add(root.id)) {
        root = all[root.parentId]!;
      }
      if (identical(root, c)) {
        roots.add(c);
      } else {
        root.replies.add(c);
      }
    }
    roots.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    for (final r in roots) {
      r.replies.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    }
    if (mounted) {
      setState(() {
        _comments = roots;
        _loading = false;
      });
    }
  }

  // ── Actions ────────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    final text = _ctrl.text.trim();
    if (text.isEmpty || _posting) return;
    final me = ProfileService.instance.currentProfileNotifier.value;
    final root = _replyRoot;
    final temp = _Comment(
      id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
      userId: _me,
      name: (me?.name.isNotEmpty ?? false) ? me!.name : 'You',
      avatar: me?.profilePicUrl ?? '',
      text: text,
      createdAt: DateTime.now(),
      parentId: root?.id,
      pending: true,
    );
    setState(() {
      _posting = true;
      if (root != null) {
        root.replies.add(temp);
        _expanded.add(root.id);
      } else {
        _comments.add(temp);
      }
      _replyRoot = null;
      _replyToName = null;
    });
    _ctrl.clear();
    FeedbackFx.play(Fx.send);

    final saved = await widget.api.postComment(widget.postId, text, parentId: temp.parentId);
    if (!mounted) return;
    setState(() {
      _posting = false;
      final list = root?.replies ?? _comments;
      final i = list.indexWhere((c) => c.id == temp.id);
      if (saved != null) {
        final real = _Comment.fromJson(saved);
        if (i != -1) {
          list[i] = real.id.isEmpty ? (temp..pending = false) : real;
        }
      } else if (i != -1) {
        list.removeAt(i);
      }
    });
    if (saved != null) {
      widget.onCommentAdded?.call();
    } else {
      NeonToast.error(context, 'Could not post comment');
    }
  }

  void _startReply(_Comment c) {
    final root = _comments.firstWhere(
      (r) => r.id == c.id || r.replies.any((x) => x.id == c.id),
      orElse: () => c,
    );
    setState(() {
      _replyRoot = root;
      _replyToName = c.name;
    });
    if (!identical(root, c)) {
      final tag = '@${c.name} ';
      if (!_ctrl.text.startsWith(tag)) {
        _ctrl.text = tag + _ctrl.text;
        _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
      }
    }
    _focus.requestFocus();
  }

  void _cancelReply() => setState(() {
        _replyRoot = null;
        _replyToName = null;
      });

  void _openProfile(String userId) {
    if (userId.isEmpty) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => ProfileScreen(userId: userId)));
  }

  Future<void> _showActions(_Comment c) async {
    if (c.pending) return;
    HapticFeedback.selectionClick();
    final own = c.userId.isNotEmpty && c.userId == _me;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        margin: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _bar,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                child: Text(
                  c.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 13),
                ),
              ),
              _actionTile(ctx, Icons.reply_rounded, 'Reply', 'reply'),
              _actionTile(ctx, Icons.copy_rounded, 'Copy text', 'copy'),
              if (own) _actionTile(ctx, Icons.edit_rounded, 'Edit', 'edit'),
              if (own) _actionTile(ctx, Icons.delete_outline_rounded, 'Delete', 'delete', color: const Color(0xFFFF4D6D)),
              if (!own) _actionTile(ctx, Icons.flag_outlined, 'Report', 'report', color: const Color(0xFFFF9F43)),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'reply':
        _startReply(c);
      case 'copy':
        await Clipboard.setData(ClipboardData(text: c.text));
        if (mounted) NeonToast.show(context, 'Copied');
      case 'edit':
        _edit(c);
      case 'delete':
        _delete(c);
      case 'report':
        _report(c);
    }
  }

  Widget _actionTile(BuildContext ctx, IconData icon, String label, String value, {Color color = Colors.white}) {
    return ListTile(
      dense: true,
      leading: Icon(icon, color: color, size: 22),
      title: Text(label, style: TextStyle(color: color, fontSize: 15, fontWeight: FontWeight.w600)),
      onTap: () => Navigator.pop(ctx, value),
    );
  }

  Future<void> _edit(_Comment c) async {
    final ctrl = TextEditingController(text: c.text);
    final newText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _bar,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Edit comment', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 4,
          minLines: 1,
          cursorColor: _pink,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.06),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Save', style: TextStyle(color: _pink, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (newText == null || newText.isEmpty || newText == c.text) return;
    final old = c.text;
    setState(() => c.text = newText);
    final ok = await widget.api.editComment(c.id, newText);
    if (!ok && mounted) {
      setState(() => c.text = old);
      NeonToast.error(context, 'Could not edit comment');
    }
  }

  Future<void> _delete(_Comment c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _bar,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Delete comment?', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
        content: Text(
          c.replies.isNotEmpty ? 'Its replies will be removed too.' : 'This can\'t be undone.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Color(0xFFFF4D6D), fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final ok = await widget.api.deleteComment(c.id);
    if (!mounted) return;
    if (!ok) {
      NeonToast.error(context, 'Could not delete comment');
      return;
    }
    setState(() {
      _comments.remove(c);
      for (final r in _comments) {
        r.replies.remove(c);
      }
    });
  }

  Future<void> _report(_Comment c) async {
    if (c.userId.isEmpty) return;
    try {
      await widget.api.reportUser(
        targetUserId: c.userId,
        reason: 'inappropriate_comment',
        details: 'Comment ${c.id} on post ${widget.postId}: ${c.text}',
      );
      if (mounted) NeonToast.show(context, 'Thanks, we will review it');
    } catch (_) {
      if (mounted) NeonToast.error(context, 'Could not send report');
    }
  }

  // ── UI ─────────────────────────────────────────────────────────────────────

  String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'now';
    if (d.inMinutes < 60) return '${d.inMinutes}m';
    if (d.inHours < 24) return '${d.inHours}h';
    if (d.inDays < 7) return '${d.inDays}d';
    return '${d.inDays ~/ 7}w';
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.45,
        maxChildSize: 0.95,
        builder: (_, scroll) => ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
          child: Container(
            color: _bg,
            child: Column(
              children: [
                // Thin neon line along the top edge.
                Container(
                  height: 1.5,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(colors: [_pink, _purple, _cyan]),
                  ),
                ),
                _header(),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.06)),
                Expanded(child: _body(scroll)),
                _inputBar(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 8, 10),
      child: Column(
        children: [
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Text('Comments',
                  style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              if (!_loading && _total > 0)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [_pink, _purple]),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text('$_total',
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w800)),
                ),
              const Spacer(),
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: Icon(Icons.close_rounded, color: Colors.white.withValues(alpha: 0.7)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_loading) {
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.only(top: 12),
        children: List.generate(5, (_) => _skeletonRow()),
      );
    }
    if (_comments.isEmpty) {
      return ListView(
        controller: scroll,
        children: [
          const SizedBox(height: 60),
          Center(
            child: Container(
              width: 74,
              height: 74,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: [
                  _pink.withValues(alpha: 0.25),
                  _purple.withValues(alpha: 0.25),
                ]),
              ),
              child: const Icon(Icons.chat_bubble_outline_rounded, color: Colors.white, size: 32),
            ),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text('No comments yet',
                style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
          ),
          const SizedBox(height: 6),
          Center(
            child: Text('Start the conversation.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13)),
          ),
        ],
      );
    }
    return ListView.builder(
      controller: scroll,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(top: 6, bottom: 12),
      itemCount: _comments.length,
      itemBuilder: (_, i) => _thread(_comments[i]),
    );
  }

  Widget _skeletonRow() {
    Widget bar(double w) => Container(
          width: w,
          height: 10,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(5),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 18, backgroundColor: Colors.white.withValues(alpha: 0.07)),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [bar(90), const SizedBox(height: 8), bar(200), const SizedBox(height: 6), bar(140)],
          ),
        ],
      ),
    );
  }

  Widget _thread(_Comment c) {
    final open = _expanded.contains(c.id);
    final n = c.replies.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _row(c, isReply: false),
        if (n > 0)
          Padding(
            padding: const EdgeInsets.only(left: 66, bottom: 4),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => open ? _expanded.remove(c.id) : _expanded.add(c.id)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 24, height: 1, color: Colors.white.withValues(alpha: 0.25)),
                    const SizedBox(width: 10),
                    Text(
                      open ? 'Hide replies' : 'View $n ${n == 1 ? 'reply' : 'replies'}',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (open)
          for (final r in c.replies)
            Padding(
              padding: const EdgeInsets.only(left: 50),
              child: _row(r, isReply: true),
            ),
      ],
    );
  }

  Widget _row(_Comment c, {required bool isReply}) {
    final own = c.userId.isNotEmpty && c.userId == _me;
    final creator = widget.postOwnerId != null &&
        widget.postOwnerId!.isNotEmpty &&
        c.userId == widget.postOwnerId;
    final size = isReply ? 28.0 : 36.0;
    return Opacity(
      opacity: c.pending ? 0.55 : 1,
      child: InkWell(
        onLongPress: () => _showActions(c),
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, isReply ? 8 : 12, 6, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTap: () => _openProfile(c.userId),
                child: _avatar(c, size, ring: own || creator),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: GestureDetector(
                            onTap: () => _openProfile(c.userId),
                            child: Text(
                              c.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        if (creator) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(
                              color: _pink.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text('Creator',
                                style: TextStyle(color: _pink, fontSize: 10, fontWeight: FontWeight.w800)),
                          ),
                        ],
                        if (c.gifterLevel > 0) ...[
                          const SizedBox(width: 5),
                          GifterBadge(level: c.gifterLevel),
                        ],
                        const SizedBox(width: 6),
                        Text(
                          c.pending ? 'Posting…' : _ago(c.createdAt),
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 12),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      c.text,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.92),
                        fontSize: isReply ? 13.5 : 14.5,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (!c.pending)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _startReply(c),
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 2),
                          child: Text(
                            'Reply',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.5),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (!c.pending)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _showActions(c),
                  icon: Icon(Icons.more_horiz_rounded, color: Colors.white.withValues(alpha: 0.35), size: 20),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _avatar(_Comment c, double size, {bool ring = false}) {
    final img = c.avatar.startsWith('http')
        ? CircleAvatar(
            radius: size / 2,
            backgroundColor: Colors.white10,
            backgroundImage: CachedNetworkImageProvider(c.avatar),
          )
        : CircleAvatar(
            radius: size / 2,
            backgroundColor: _purple.withValues(alpha: 0.25),
            child: Text(
              c.name.isNotEmpty ? c.name.characters.first.toUpperCase() : '?',
              style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: size * 0.4),
            ),
          );
    if (!ring) return img;
    return Container(
      padding: const EdgeInsets.all(1.8),
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(colors: [_pink, _purple]),
      ),
      child: Container(
        padding: const EdgeInsets.all(1.5),
        decoration: const BoxDecoration(shape: BoxShape.circle, color: _bg),
        child: img,
      ),
    );
  }

  Widget _inputBar() {
    final me = ProfileService.instance.currentProfileNotifier.value;
    final myPic = me?.profilePicUrl ?? '';
    final canSend = _ctrl.text.trim().isNotEmpty && !_posting;
    return Container(
      decoration: BoxDecoration(
        color: _bar,
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.06))),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_replyRoot != null)
              Container(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
                child: Row(
                  children: [
                    Icon(Icons.reply_rounded, size: 16, color: Colors.white.withValues(alpha: 0.5)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text.rich(
                        TextSpan(children: [
                          TextSpan(
                            text: 'Replying to ',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
                          ),
                          TextSpan(
                            text: _replyToName ?? _replyRoot!.name,
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                          ),
                        ]),
                        style: const TextStyle(fontSize: 12.5),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    GestureDetector(
                      onTap: _cancelReply,
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: Icon(Icons.close_rounded, size: 18, color: Colors.white.withValues(alpha: 0.6)),
                      ),
                    ),
                  ],
                ),
              ),
            // Quick emojis
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  for (final e in _quickEmojis)
                    GestureDetector(
                      onTap: () {
                        final t = _ctrl.text;
                        _ctrl.text = t + e;
                        _ctrl.selection = TextSelection.collapsed(offset: _ctrl.text.length);
                        HapticFeedback.selectionClick();
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Center(child: Text(e, style: const TextStyle(fontSize: 22))),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: _purple.withValues(alpha: 0.25),
                    backgroundImage: myPic.startsWith('http') ? CachedNetworkImageProvider(myPic) : null,
                    child: myPic.startsWith('http')
                        ? null
                        : const Icon(Icons.person_rounded, color: Colors.white70, size: 18),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      focusNode: _focus,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 500,
                      textCapitalization: TextCapitalization.sentences,
                      cursorColor: _pink,
                      style: const TextStyle(color: Colors.white, fontSize: 14.5),
                      decoration: InputDecoration(
                        counterText: '',
                        isDense: true,
                        hintText: _replyRoot != null
                            ? 'Reply to ${_replyToName ?? _replyRoot!.name}…'
                            : 'Add a comment…',
                        hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4)),
                        filled: true,
                        fillColor: Colors.white.withValues(alpha: 0.07),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide(color: _pink.withValues(alpha: 0.6), width: 1.2),
                        ),
                      ),
                      onSubmitted: (_) => _submit(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: canSend ? _submit : null,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: canSend ? const LinearGradient(colors: [_pink, _purple]) : null,
                        color: canSend ? null : Colors.white.withValues(alpha: 0.08),
                        boxShadow: canSend
                            ? [BoxShadow(color: _pink.withValues(alpha: 0.45), blurRadius: 12)]
                            : null,
                      ),
                      child: _posting
                          ? const Padding(
                              padding: EdgeInsets.all(11),
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : Icon(
                              Icons.arrow_upward_rounded,
                              color: canSend ? Colors.white : Colors.white38,
                              size: 21,
                            ),
                    ),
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
