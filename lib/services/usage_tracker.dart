import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:love_vibe_pro/services/api_service.dart';

/// App usage analytics: how long people use the app and where they spend it.
///
/// * A session starts when the app comes to the foreground; coming back
///   within 30 minutes continues the same session.
/// * Foreground time is attributed to the current screen (the top route, or
///   the selected home tab) and sent every 60 s to `usage.php` as a
///   heartbeat, plus once more when the app goes to the background.
///   Heartbeats (not a single "end" call) keep the numbers right when the app
///   is killed or crashes.
/// * Only time and screen names are sent, never message or post content.
class UsageTracker with WidgetsBindingObserver {
  UsageTracker._();
  static final UsageTracker instance = UsageTracker._();

  /// Add to MaterialApp.navigatorObservers.
  final NavigatorObserver observer = _UsageRouteObserver();

  static const _interval = Duration(seconds: 60);
  static const _sessionGap = Duration(minutes: 30);
  static const _maxBacklogSec = 900; // matches the server cap per heartbeat

  bool _started = false;
  bool _foreground = true;
  bool _sending = false;
  String _sessionId = _newId();
  final String _platform = Platform.isIOS ? 'ios' : (Platform.isAndroid ? 'android' : 'other');
  String _version = '';
  DateTime? _backgroundAt;

  final List<String> _routes = []; // names of pushed page routes, top last
  String _homeTab = 'Home feed';
  String _screen = 'Launch';
  DateTime _segmentStart = DateTime.now();

  final Map<String, int> _seconds = {};
  final Map<String, int> _views = {};
  Timer? _timer;

  void init() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    PackageInfo.fromPlatform().then((p) {
      _version = '${p.version}+${p.buildNumber}';
    }).catchError((_) {});
    _segmentStart = DateTime.now();
    _timer = Timer.periodic(_interval, (_) => _flush());
  }

  /// The home screen calls this when the bottom tab changes.
  void setHomeTab(String tab) {
    if (tab == _homeTab) return;
    _homeTab = tab;
    _refreshScreen();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_started) return;
    if (state == AppLifecycleState.resumed) {
      if (_foreground) return;
      _foreground = true;
      final away = _backgroundAt == null
          ? Duration.zero
          : DateTime.now().difference(_backgroundAt!);
      if (away > _sessionGap) _sessionId = _newId();
      _segmentStart = DateTime.now();
      _timer?.cancel();
      _timer = Timer.periodic(_interval, (_) => _flush());
      _flush(); // marks the session live again right away
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      if (!_foreground) return;
      _closeSegment();
      _foreground = false;
      _backgroundAt = DateTime.now();
      _timer?.cancel();
      _flush(isFinal: true);
    }
  }

  // ── screen bookkeeping ─────────────────────────────────────────────────

  void _onRoutes() => _refreshScreen();

  String get _currentScreen {
    final top = _routes.isEmpty ? 'HomeScreen' : _routes.last;
    // The home shell hosts the tabs; report the tab instead of "HomeScreen".
    if (top == 'HomeScreen') return 'Home: $_homeTab';
    return top;
  }

  void _refreshScreen() {
    final next = _currentScreen;
    if (next == _screen) return;
    _closeSegment();
    _screen = next;
    _views[next] = (_views[next] ?? 0) + 1;
  }

  /// Adds the time since the last switch to the current screen.
  void _closeSegment() {
    final now = DateTime.now();
    if (_foreground) {
      final sec = now.difference(_segmentStart).inSeconds;
      if (sec > 0) {
        final total = _seconds.values.fold<int>(0, (a, b) => a + b);
        final room = _maxBacklogSec - total;
        if (room > 0) _seconds[_screen] = (_seconds[_screen] ?? 0) + min(sec, room);
      }
    }
    _segmentStart = now;
  }

  // ── sending ────────────────────────────────────────────────────────────

  Future<void> _flush({bool isFinal = false}) async {
    if (_sending) return;
    if (_foreground) _closeSegment();
    final secs = Map<String, int>.from(_seconds);
    final views = Map<String, int>.from(_views);
    _seconds.clear();
    _views.clear();
    _sending = true;
    try {
      final ok = await ApiService().sendUsageHeartbeat({
        'action': 'heartbeat',
        'session_id': _sessionId,
        'platform': _platform,
        'app_version': _version,
        'final': isFinal ? 1 : 0,
        'screens': secs,
        'views': views,
      });
      if (!ok) _restore(secs, views); // offline: try again next tick
    } catch (_) {
      _restore(secs, views);
    } finally {
      _sending = false;
    }
  }

  void _restore(Map<String, int> secs, Map<String, int> views) {
    secs.forEach((k, v) => _seconds[k] = (_seconds[k] ?? 0) + v);
    views.forEach((k, v) => _views[k] = (_views[k] ?? 0) + v);
    final total = _seconds.values.fold<int>(0, (a, b) => a + b);
    if (total > _maxBacklogSec) {
      // Long offline stretch: keep the proportions, drop the excess.
      final f = _maxBacklogSec / total;
      _seconds.updateAll((_, v) => (v * f).floor());
    }
  }

  static String _newId() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
  }
}

/// Keeps UsageTracker's route stack in sync. Dialogs and bottom sheets
/// (popup routes) don't count as screens: their time stays with the page
/// underneath.
class _UsageRouteObserver extends NavigatorObserver {
  UsageTracker get _t => UsageTracker.instance;
  final Expando<String> _names = Expando<String>();

  String? _name(Route<dynamic>? route) {
    if (route == null || route is PopupRoute) return null;
    return _names[route] ??= _resolve(route);
  }

  String _resolve(Route<dynamic> route) {
    final n = route.settings.name;
    if (n != null && n.isNotEmpty && n != '/') {
      return n.replaceAll(RegExp(r'[^A-Za-z0-9 :_\-]'), '');
    }
    // Most routes are unnamed MaterialPageRoutes: use the page widget's type
    // (e.g. ChatScreen). Building the widget object has no side effects in
    // this app's routes; anything unexpected falls back to the route type.
    try {
      final ctx = navigator?.context;
      if (ctx != null && route is MaterialPageRoute) {
        return route.builder(ctx).runtimeType.toString();
      }
      if (ctx != null && route is PageRouteBuilder) {
        return route
            .pageBuilder(ctx, kAlwaysCompleteAnimation, kAlwaysCompleteAnimation)
            .runtimeType
            .toString();
      }
    } catch (_) {}
    return route.runtimeType.toString().split('<').first;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final n = _name(route);
    if (n != null) {
      _t._routes.add(n);
      _t._onRoutes();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    final n = _name(route);
    if (n != null) {
      final i = _t._routes.lastIndexOf(n);
      if (i >= 0) _t._routes.removeAt(i);
      _t._onRoutes();
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      didPop(route, previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final o = _name(oldRoute);
    if (o != null) {
      final i = _t._routes.lastIndexOf(o);
      if (i >= 0) _t._routes.removeAt(i);
    }
    final n = _name(newRoute);
    if (n != null) _t._routes.add(n);
    _t._onRoutes();
  }
}
