import 'dart:io' show Platform;
import 'package:permission_handler/permission_handler.dart';

class PermissionService {
  static final PermissionService instance = PermissionService._();
  PermissionService._();


  /// Check if the essential permissions for the app are granted.
  /// (Location, Notifications, Camera, Microphone)
  Future<bool> hasEssentialPermissions() async {
    final status = await Future.wait([
      Permission.location.status,
      Permission.notification.status,
      Permission.camera.status,
      Permission.microphone.status,
      Permission.nearbyWifiDevices.status,
      Permission.bluetoothScan.status,
      Permission.bluetoothConnect.status,
    ]);

    return status.every((s) => s.isGranted);
  }

  /// Request the permissions asked for on first open.
  /// Location is only ever "while using the app" (no background location).
  /// iOS asks for camera, microphone and Bluetooth the first time a feature
  /// uses them (App Review 5.1.1), so only location and notifications here.
  Future<Map<Permission, PermissionStatus>>
  requestEssentialPermissions() async {
    try {
      return await (Platform.isIOS
              ? [Permission.locationWhenInUse, Permission.notification]
              : [
                  Permission.location,
                  Permission.notification,
                  Permission.camera,
                  Permission.microphone,
                  Permission.nearbyWifiDevices,
                  Permission.bluetoothScan,
                  Permission.bluetoothConnect,
                ])
          .request();
    } catch (e) {
      return {};
    }
  }

  /// Check specific permission status
  Future<PermissionStatus> getStatus(Permission permission) async {
    return await permission.status;
  }

  /// Open app settings
  Future<bool> openSettings() async {
    return await openAppSettings();
  }

  /// Essential for nearby notifications: Location and Notifications
  Future<bool> hasNearbyPermissions() async {
    final loc = await Permission.location.status;
    final notif = await Permission.notification.status;
    return loc.isGranted && notif.isGranted;
  }
}
