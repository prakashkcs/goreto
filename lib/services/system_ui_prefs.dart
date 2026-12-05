import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android system-UI choices (Settings > General).
///
/// [hideNavBar]: hide the Back / Home / Recents bar while the app is open
/// (a swipe up from the bottom edge still shows it for a moment). On by
/// default. MainActivity stores the value and applies it, so it also holds
/// from the very first frame of the next launch.
class SystemUiPrefs {
  SystemUiPrefs._();

  static const _channel = MethodChannel('com.nex.ekloapp/system_ui');

  static final ValueNotifier<bool> hideNavBar = ValueNotifier<bool>(true);

  static bool get supported => Platform.isAndroid;

  static Future<void> load() async {
    if (!supported) return;
    try {
      final v = await _channel.invokeMethod<bool>('getHideNavBar');
      hideNavBar.value = v ?? true;
    } catch (_) {}
  }

  static Future<void> setHideNavBar(bool hide) async {
    hideNavBar.value = hide;
    if (!supported) return;
    try {
      await _channel.invokeMethod('setHideNavBar', hide);
    } catch (_) {}
  }
}
