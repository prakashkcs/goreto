import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:package_info_plus/package_info_plus.dart';

/// What this phone is, sent with every API request (X-Device-Name,
/// X-Platform, X-App-Version) so Settings → Active Sessions can say
/// "Samsung Galaxy S23 · Android 15" instead of "Unknown device".
class DeviceIdentity {
  DeviceIdentity._();

  static Map<String, String> headers = const {};
  static Future<void>? _loading;

  static Future<void> load() => _loading ??= _load();

  static Future<void> _load() async {
    var name = '';
    var platform = '';
    try {
      final info = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final a = await info.androidInfo;
        final brand = _cap(a.manufacturer.isNotEmpty ? a.manufacturer : a.brand);
        name = a.model.toLowerCase().startsWith(brand.toLowerCase()) ? a.model : '$brand ${a.model}';
        platform = 'Android ${a.version.release}';
      } else if (Platform.isIOS) {
        final i = await info.iosInfo;
        name = i.modelName.isNotEmpty ? i.modelName : i.model;
        platform = 'iOS ${i.systemVersion}';
      }
    } catch (_) {}
    if (platform.isEmpty) {
      platform = Platform.isIOS ? 'iOS' : (Platform.isAndroid ? 'Android' : Platform.operatingSystem);
    }
    var version = '';
    try {
      final p = await PackageInfo.fromPlatform();
      version = p.buildNumber.isNotEmpty ? '${p.version}+${p.buildNumber}' : p.version;
    } catch (_) {}
    headers = {
      if (name.isNotEmpty) 'X-Device-Name': _ascii(name, 100),
      'X-Platform': _ascii(platform, 20),
      if (version.isNotEmpty) 'X-App-Version': _ascii(version, 30),
    };
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  // HTTP headers must be plain ASCII.
  static String _ascii(String s, int max) {
    final t = s.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return t.length > max ? t.substring(0, max) : t;
  }
}
