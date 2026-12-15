import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:uuid/uuid.dart';

/// What this phone is, sent with every API request (X-Device-Name,
/// X-Platform, X-App-Version) so Settings → Active Sessions can say
/// "Samsung Galaxy S23 · Android 15" instead of "Unknown device".
///
/// X-Device-Id is a stable id for this phone (Android: ANDROID_ID, which
/// survives reinstalling the app; iOS: a random id kept in the Keychain,
/// which also survives reinstalls). The server stores only a hash of it and
/// uses it for device bans and sign-up limits.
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
    final deviceId = await _deviceId();
    var version = '';
    try {
      final p = await PackageInfo.fromPlatform();
      version = p.buildNumber.isNotEmpty ? '${p.version}+${p.buildNumber}' : p.version;
    } catch (_) {}
    headers = {
      if (deviceId.isNotEmpty) 'X-Device-Id': _ascii(deviceId, 100),
      if (name.isNotEmpty) 'X-Device-Name': _ascii(name, 100),
      'X-Platform': _ascii(platform, 20),
      if (version.isNotEmpty) 'X-App-Version': _ascii(version, 30),
    };
  }

  static const _channel = MethodChannel('com.nex.ekloapp/device');
  static const _keychainKey = 'goreto_device_id_v1';

  static Future<String> _deviceId() async {
    if (Platform.isAndroid) {
      try {
        final id = await _channel.invokeMethod<String>('androidId');
        // 9774d56d682e549c is a known bogus value on some old emulators.
        if (id != null && id.length >= 8 && id != '9774d56d682e549c') {
          return 'a:$id';
        }
      } catch (_) {}
    }
    // iOS, or Android without ANDROID_ID: a random id kept in secure storage.
    try {
      const storage = FlutterSecureStorage(
        aOptions: AndroidOptions(encryptedSharedPreferences: true),
        iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
      );
      var id = await storage.read(key: _keychainKey);
      if (id == null || id.length < 8) {
        id = const Uuid().v4();
        await storage.write(key: _keychainKey, value: id);
      }
      return '${Platform.isIOS ? 'i' : 'k'}:$id';
    } catch (_) {
      return '';
    }
  }

  static String _cap(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  // HTTP headers must be plain ASCII.
  static String _ascii(String s, int max) {
    final t = s.replaceAll(RegExp(r'[^\x20-\x7E]'), '').trim();
    return t.length > max ? t.substring(0, max) : t;
  }
}
