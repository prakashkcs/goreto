import 'package:flutter/material.dart';
import 'package:love_vibe_pro/models/group_chat.dart';
import 'package:love_vibe_pro/models/message.dart';
import 'package:love_vibe_pro/screens/chat/group_ui.dart';
import 'package:love_vibe_pro/services/chat_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/services/group_chat_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';

/// Pick groups and people to forward a group message to. The copies arrive
/// with a "Forwarded" label.
class GroupForwardSheet extends StatefulWidget {
  final GroupMessage message;
  final int currentGroupId;

  const GroupForwardSheet(
      {super.key, required this.message, required this.currentGroupId});

  static Future<void> show(BuildContext context,
      {required GroupMessage message, required int currentGroupId}) {
    return showGSheet<void>(
      context,
      builder: (_) => SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: GroupForwardSheet(
            message: message, currentGroupId: currentGroupId),
      ),
    );
  }

  @override
  State<GroupForwardSheet> createState() => _GroupForwardSheetState();
}

class _GroupForwardSheetState extends State<GroupForwardSheet> {
  final _service = GroupChatService();
  List<ChatGroup> _groups = [];
  List<Conversation> _people = [];
  final Set<int> _pickedGroups = {};
  final Set<String> _pickedPeople = {};
  String _query = '';
  bool _loading = true;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = await _service.getCachedGroups();
    if (mounted && cached.isNotEmpty) {
      setState(() {
        _groups = cached;
        _loading = false;
      });
    }
    final results = await Future.wait([
      _service.getMyGroups(),
      ChatService.instance.getConversations(),
    ]);
    if (!mounted) return;
    setState(() {
      final g = results[0] as List<ChatGroup>;
      if (g.isNotEmpty) _groups = g;
      _people = (results[1] as List<Conversation>)
          .where((c) => c.canSendMessage && !c.isPendingReceived)
          .toList();
      _loading = false;
    });
  }

  int get _count => _pickedGroups.length + _pickedPeople.length;

  Future<void> _send() async {
    if (_count == 0 || _sending) return;
    setState(() => _sending = true);
    final r = await _service.forwardMessage(
      widget.message.id,
      groupIds: _pickedGroups.toList(),
      userIds: _pickedPeople.toList(),
    );
    if (!mounted) return;
    setState(() => _sending = false);
    if (r.success) {
      FeedbackFx.play(Fx.send);
      Navigator.pop(context);
      NeonToast.success(context, r.message.isNotEmpty ? r.message : 'Forwarded');
    } else {
      NeonToast.error(context, r.message);
    }
  }

  void _toggle(bool on, VoidCallback change) {
    if (!on && _count >= 20) {
      NeonToast.info(context, 'You can forward to 20 chats at once');
      return;
    }
    FeedbackFx.play(Fx.tick);
    setState(change);
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final groups = _groups
        .where((g) => q.isEmpty || g.name.toLowerCase().contains(q))
        .toList();
    final people = _people
        .where((c) => q.isEmpty || c.otherUserName.toLowerCase().contains(q))
        .toList();

    return Column(
      children: [
        const GSheetHeader(
            title: 'Forward to',
            subtitle: 'They will see it marked as forwarded.'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: TextField(
            style: const TextStyle(color: Colors.white, fontSize: 14),
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Search groups and people',
              hintStyle: const TextStyle(color: Colors.white38),
              prefixIcon:
                  const Icon(Icons.search, color: Colors.white38, size: 20),
              isDense: true,
              filled: true,
              fillColor: GUI.surface2,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none),
            ),
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(
                  child: CircularProgressIndicator(
                      color: GUI.accent, strokeWidth: 2))
              : (groups.isEmpty && people.isEmpty)
                  ? Center(
                      child: Text(q.isEmpty ? 'No chats yet' : 'No matches',
                          style: const TextStyle(color: GUI.textLo)))
                  : ListView(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      children: [
                        if (groups.isNotEmpty) _section('Groups'),
                        for (final g in groups)
                          _tile(
                            leading: GroupAvatar.of(g, size: 42),
                            title: g.id == widget.currentGroupId
                                ? '${g.name} (this group)'
                                : g.name,
                            subtitle: formatMemberCount(g.memberCount),
                            picked: _pickedGroups.contains(g.id),
                            onTap: () {
                              final on = _pickedGroups.contains(g.id);
                              _toggle(on, () => on
                                  ? _pickedGroups.remove(g.id)
                                  : _pickedGroups.add(g.id));
                            },
                          ),
                        if (people.isNotEmpty) _section('People'),
                        for (final c in people)
                          _tile(
                            leading: UserAvatar(
                                url: c.otherUserAvatar,
                                name: c.otherUserName,
                                seed: int.tryParse(c.otherUserId) ?? 0,
                                size: 42),
                            title: c.otherUserName,
                            subtitle: c.isFriend ? 'Friend' : null,
                            picked: _pickedPeople.contains(c.otherUserId),
                            onTap: () {
                              final on = _pickedPeople.contains(c.otherUserId);
                              _toggle(on, () => on
                                  ? _pickedPeople.remove(c.otherUserId)
                                  : _pickedPeople.add(c.otherUserId));
                            },
                          ),
                        const SizedBox(height: 12),
                      ],
                    ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: GestureDetector(
            onTap: _count == 0 ? null : _send,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 150),
              opacity: _count == 0 ? 0.4 : 1,
              child: Container(
                height: 50,
                decoration: BoxDecoration(
                  gradient: GUI.gradient,
                  borderRadius: BorderRadius.circular(25),
                ),
                alignment: Alignment.center,
                child: _sending
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.shortcut_rounded,
                              color: Colors.white, size: 20),
                          const SizedBox(width: 8),
                          Text(
                            _count == 0
                                ? 'Pick chats'
                                : 'Forward to $_count',
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 15),
                          ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _section(String label) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
        child: Text(label.toUpperCase(),
            style: const TextStyle(
                color: GUI.textLo,
                fontSize: 11.5,
                letterSpacing: 1.1,
                fontWeight: FontWeight.w700)),
      );

  Widget _tile({
    required Widget leading,
    required String title,
    String? subtitle,
    required bool picked,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: GUI.textHi,
                          fontSize: 15,
                          fontWeight: FontWeight.w600)),
                  if (subtitle != null)
                    Text(subtitle,
                        style:
                            const TextStyle(color: GUI.textLo, fontSize: 12.5)),
                ],
              ),
            ),
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: picked ? GUI.gradient : null,
                border: picked
                    ? null
                    : Border.all(color: Colors.white30, width: 1.5),
              ),
              child: picked
                  ? const Icon(Icons.check_rounded,
                      color: Colors.white, size: 16)
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
