import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Chat nicknames. A nickname is private: it is saved on this phone only and
/// shown instead of the person's name in the chat list and chat screen.
class NicknameStore {
  NicknameStore._();

  static const _prefix = 'nick_';
  static final Map<String, String> _names = {};
  static bool _loaded = false;

  /// Bumps whenever a nickname changes, so open screens rebuild.
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final p = await SharedPreferences.getInstance();
      for (final k in p.getKeys()) {
        if (k.startsWith(_prefix)) {
          final v = p.getString(k);
          if (v != null && v.isNotEmpty) _names[k.substring(_prefix.length)] = v;
        }
      }
      changes.value++;
    } catch (_) {}
  }

  static String? of(String userId) => _names[userId];

  /// The nickname if one is set, otherwise [name].
  static String display(String userId, String name) {
    final n = _names[userId];
    return (n != null && n.isNotEmpty) ? n : name;
  }

  static Future<void> set(String userId, String? nickname) async {
    final v = (nickname ?? '').trim();
    final p = await SharedPreferences.getInstance();
    if (v.isEmpty) {
      _names.remove(userId);
      await p.remove('$_prefix$userId');
    } else {
      _names[userId] = v;
      await p.setString('$_prefix$userId', v);
    }
    changes.value++;
  }

  /// Dialog to set or remove the nickname for [userId].
  static Future<void> edit(BuildContext context, String userId, String realName) async {
    await load();
    if (!context.mounted) return;
    final ctrl = TextEditingController(text: of(userId) ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1626),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Nickname',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Only you see it. $realName won\'t be told.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 13)),
            const SizedBox(height: 14),
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 30,
              textCapitalization: TextCapitalization.words,
              cursorColor: const Color(0xFFB04DFF),
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: realName,
                hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                counterStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35)),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          if (of(userId) != null)
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child: const Text('Remove', style: TextStyle(color: Color(0xFFFF6B6B))),
            ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('Save',
                style: TextStyle(color: Color(0xFFB04DFF), fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (result != null) await set(userId, result);
  }
}
