import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/discovery_strip.dart';

/// Users the current user blocked from Nearby (lists + nearby alerts).
///
/// Stored on the server (blocks.php nearby_*), so the server stops matching
/// the pair — it used to live only on this phone, which hid the alert here
/// but kept the person in every Nearby list. The local copy is a cache for
/// instant checks when a push arrives.
class NearbyBlockService {
  static final NearbyBlockService instance = NearbyBlockService._();
  NearbyBlockService._();

  static const _key = 'nearby_blocked_users_v1';
  static const _syncedKey = 'nearby_blocked_synced_v1';

  Future<List<Map<String, String>>> _local() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_key) ?? [];
    return raw
        .map((s) {
          try {
            return Map<String, String>.from(
              (jsonDecode(s) as Map)
                  .map((k, v) => MapEntry(k.toString(), v.toString())),
            );
          } catch (_) {
            return <String, String>{};
          }
        })
        .where((m) => m.containsKey('id') && (m['id'] ?? '').isNotEmpty)
        .toList();
  }

  Future<void> _saveLocal(List<Map<String, String>> list) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, list.map(jsonEncode).toList());
  }

  Future<bool> _post(String action, String userId) async {
    try {
      final dio = await ApiService().getDioClient();
      final r = await dio.post('/blocks.php',
          queryParameters: {'action': action},
          data: {'user_id': userId},
          options: Options(responseType: ResponseType.plain, validateStatus: (_) => true));
      final d = r.data is String ? jsonDecode(r.data as String) : r.data;
      return d is Map && (d['status'] == true || d['status'] == 'success');
    } catch (_) {
      return false;
    }
  }

  /// Server list (with block dates), merged with anything only on this
  /// phone (blocked before this sync existed — uploaded once).
  Future<List<Map<String, String>>> getBlockedList() async {
    final local = await _local();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_syncedKey) != true) {
        for (final m in local) {
          await _post('nearby_block', m['id']!);
        }
        await prefs.setBool(_syncedKey, true);
      }
      final dio = await ApiService().getDioClient();
      final r = await dio.get('/blocks.php',
          queryParameters: {'action': 'nearby_list'},
          options: Options(responseType: ResponseType.plain));
      final d = r.data is String ? jsonDecode(r.data as String) : r.data;
      final rows = (d is Map ? d['blocked_users'] : null);
      if (rows is List) {
        final list = rows.whereType<Map>().map((e) => <String, String>{
              'id': (e['user_id'] ?? '').toString(),
              'name': (e['name'] ?? '').toString(),
              'avatar': (e['profile_pic'] ?? '').toString(),
              'blocked_at': (e['blocked_at'] ?? '').toString(),
            }).where((m) => m['id']!.isNotEmpty).toList();
        await _saveLocal(list);
        return list;
      }
    } catch (_) {}
    return local;
  }

  Future<bool> isBlocked(String userId) async {
    if (userId.isEmpty) return false;
    final list = await _local();
    return list.any((m) => m['id'] == userId);
  }

  Future<void> block(
    String userId, {
    String name = '',
    String avatar = '',
  }) async {
    if (userId.isEmpty) return;
    final list = await _local();
    if (!list.any((m) => m['id'] == userId)) {
      list.add({
        'id': userId,
        'name': name,
        'avatar': avatar,
        'blocked_at': DateTime.now().toUtc().toIso8601String(),
      });
      await _saveLocal(list);
    }
    await _post('nearby_block', userId);
    DiscoveryStrip.reload.value++;
  }

  Future<void> unblock(String userId) async {
    if (userId.isEmpty) return;
    final list = await _local();
    list.removeWhere((m) => m['id'] == userId);
    await _saveLocal(list);
    await _post('nearby_unblock', userId);
    DiscoveryStrip.reload.value++;
  }
}
