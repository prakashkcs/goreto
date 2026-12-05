import 'package:love_vibe_pro/services/api_service.dart';

/// The gift list (gifts.php?action=list), loaded once and kept, so a gift
/// can be looked up by name (e.g. to show its picture in a thank-you
/// message in chat).
class GiftCatalog {
  GiftCatalog._();

  static List<Map<String, dynamic>>? _gifts;
  static Future<List<Map<String, dynamic>>>? _loading;

  static Future<List<Map<String, dynamic>>> load() {
    final g = _gifts;
    if (g != null) return Future.value(g);
    return _loading ??= ApiService().getGifts().then((list) {
      _gifts = list;
      return list;
    }).catchError((_) {
      _loading = null;
      return <Map<String, dynamic>>[];
    });
  }

  static Map<String, dynamic>? byNameSync(String name) {
    final n = name.trim().toLowerCase();
    for (final g in _gifts ?? const <Map<String, dynamic>>[]) {
      if ((g['name'] ?? '').toString().trim().toLowerCase() == n) return g;
    }
    return null;
  }

  static String imageOf(Map<String, dynamic>? g) {
    if (g == null) return '';
    final u = (g['gif_url'] ?? g['thumb_image'] ?? g['image'] ?? '').toString().trim();
    if (u.isEmpty || u.toLowerCase() == 'null') return '';
    if (u.startsWith('http')) return u;
    return 'https://goreto.org/ekloadmin/${u.replaceFirst(RegExp(r'^/+'), '')}';
  }
}
