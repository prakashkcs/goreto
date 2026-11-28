import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
// zego_uikit, re-exported by the live-streaming package (a direct dependency).
import 'package:zego_uikit_prebuilt_live_streaming/zego_uikit_prebuilt_live_streaming.dart';

import 'face_tracker.dart';
import 'stickers.dart';

/// Face stickers inside live streams and video calls.
///
/// Zego hands every camera frame to native code before encoding
/// (android/.../fx/GoretoVideoFx.kt), which tracks the face and draws the
/// sticker, so viewers and the other caller see it. This class switches that
/// on before a session and tells the native side which sticker to draw.
class LiveFx {
  LiveFx._();

  static const _channel = MethodChannel('com.nex.ekloapp/fx');

  /// Native processing exists on Android for now.
  static bool get supported => Platform.isAndroid;

  static String? _current;
  static String? get current => _current;

  /// Must run before the call / live widget starts the camera: creates the
  /// engine if needed and enables custom video processing (Zego only accepts
  /// that while the engine is idle).
  static Future<void> prepare({required int appID, required String appSign}) async {
    if (!supported || appID == 0 || appSign.isEmpty) return;
    try {
      await ZegoUIKit().init(appID: appID, appSign: appSign);
      await ZegoUIKit().enableCustomVideoProcessing(true);
      // Re-send the current sticker (native side may have been reset).
      if (_current != null) await setSticker(_current);
    } catch (_) {}
  }

  /// Shows [stickerId] on the outgoing video, or removes it (null).
  static Future<void> setSticker(String? stickerId, {FaceProfile? profile}) async {
    _current = stickerId;
    if (!supported) return;
    try {
      if (stickerId == null) {
        await _channel.invokeMethod('clearSticker');
        return;
      }
      final (path, metaJson) = await renderStickerSprite(stickerId, profile ?? FaceProfile());
      final m = jsonDecode(metaJson) as Map<String, dynamic>;
      await _channel.invokeMethod('setSticker', {
        'path': path,
        'ax': (m['ax'] as num).toDouble(),
        'ay': (m['ay'] as num).toDouble(),
        'bx': (m['bx'] as num).toDouble(),
        'by': (m['by'] as num).toDouble(),
      });
    } catch (_) {}
  }
}
