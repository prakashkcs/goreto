import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:love_vibe_pro/services/api_service.dart';

/// On/off switches set in the admin panel (app_flags.php).
///
/// [kycOpen]: KYC submissions are open. While false the app shows
/// "Coming soon" instead of the KYC form (the server refuses submissions too).
///
/// [randomCallIos]: random video calls are allowed on iPhone. Normally ON;
/// it is only an emergency kill switch for a safety incident, and the server
/// enforces it as well. Android always has random calls. Cached on the phone
/// so screens built at start-up already know the last value.
class AppFlags {
  AppFlags._();

  static final ValueNotifier<bool> kycOpen = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> randomCallIos = ValueNotifier<bool>(true);
  static DateTime? _loadedAt;
  static const _kRandomIos = 'app_flag_random_call_ios';

  /// Random video calls can be used on this phone.
  static bool get randomCallAvailable => !Platform.isIOS || randomCallIos.value;

  /// Reads the cached flags, then refreshes them from the server. Call once
  /// at start-up.
  static Future<void> warmUp() async {
    try {
      final p = await SharedPreferences.getInstance();
      randomCallIos.value = p.getBool(_kRandomIos) ?? true;
    } catch (_) {}
    await load(force: true);
  }

  /// Fetches the flags (at most once a minute unless [force]).
  static Future<void> load({bool force = false}) async {
    final last = _loadedAt;
    if (!force && last != null && DateTime.now().difference(last) < const Duration(minutes: 1)) return;
    try {
      final dio = await ApiService().getDioClient();
      final res = await dio.get('app_flags.php');
      dynamic data = res.data;
      if (data is String) data = jsonDecode(data);
      final flags = data is Map ? data['flags'] : null;
      if (flags is Map) {
        kycOpen.value = flags['kyc_open'] == true || flags['kyc_open'] == 1 || flags['kyc_open'] == '1';
        final r = flags['random_call_ios'];
        randomCallIos.value = r == null || r == true || r == 1 || r == '1';
        _loadedAt = DateTime.now();
        try {
          final p = await SharedPreferences.getInstance();
          await p.setBool(_kRandomIos, randomCallIos.value);
        } catch (_) {}
      }
    } catch (_) {}
  }
}
