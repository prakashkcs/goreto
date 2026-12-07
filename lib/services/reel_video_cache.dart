import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Disk cache for reel videos, so upcoming reels are downloaded while you
/// watch the current one and start instantly when you swipe to them (and
/// replays don't download again). Reels are small (about 0.5–5 MB, 720p).
class ReelVideoCache {
  ReelVideoCache._();

  static final CacheManager _cache = CacheManager(Config(
    'goreto_reels',
    stalePeriod: const Duration(days: 7),
    maxNrOfCacheObjects: 60,
  ));

  static final Set<String> _inFlight = {};
  static final Map<String, int> _failures = {};
  static int _running = 0;
  static final List<String> _queue = [];
  static const _maxParallel = 2;

  /// The cached file for [url], or null if it isn't fully downloaded yet.
  static Future<File?> cached(String url) async {
    if (!url.startsWith('http')) return null;
    try {
      final info = await _cache.getFileFromCache(url);
      final f = info?.file;
      if (f != null && await f.exists() && await f.length() > 0) return f;
    } catch (_) {}
    return null;
  }

  /// Download [urls] in the background (2 at a time, nearest first).
  static void prefetch(Iterable<String> urls) {
    for (final u in urls) {
      if (!u.startsWith('http') || _inFlight.contains(u) || _queue.contains(u)) continue;
      if ((_failures[u] ?? 0) >= 3) continue;
      _queue.add(u);
    }
    _pump();
  }

  static void _pump() {
    while (_running < _maxParallel && _queue.isNotEmpty) {
      final url = _queue.removeAt(0);
      _inFlight.add(url);
      _running++;
      () async {
        try {
          if (await cached(url) == null) await _cache.downloadFile(url);
        } catch (_) {
          _failures[url] = (_failures[url] ?? 0) + 1;
        } finally {
          _inFlight.remove(url);
          _running--;
          _pump();
        }
      }();
    }
  }
}
