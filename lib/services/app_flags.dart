import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:love_vibe_pro/services/api_service.dart';

/// On/off switches set in the admin panel (app_flags.php).
///
/// [kycOpen]: KYC submissions are open. While false the app shows
/// "Coming soon" instead of the KYC form (the server refuses submissions too).
class AppFlags {
  AppFlags._();

  static final ValueNotifier<bool> kycOpen = ValueNotifier<bool>(false);
  static DateTime? _loadedAt;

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
        _loadedAt = DateTime.now();
      }
    } catch (_) {}
  }
}
