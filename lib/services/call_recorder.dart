import 'dart:io';

import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:love_vibe_pro/services/video_call/providers/agora_provider.dart';

/// Records the call screen (both videos + the Goreto watermark) to a video.
///
/// Android: the screen via MediaProjection plus both voices from Agora's mixed
/// audio recording, joined into one mp4 natively.
/// iOS: ReplayKit records the app screen with its sound and the microphone.
///
/// Only started after the other person has allowed it (see the call screen).
class CallRecorder {
  CallRecorder._();

  static const _ch = MethodChannel('com.nex.ekloapp/recorder');

  static String? _audioPath;
  static AgoraProvider? _agora;
  static bool _active = false;

  static bool get isActive => _active;

  /// Starts recording. Shows the system's "start recording?" prompt.
  static Future<bool> start(AgoraProvider? agora) async {
    if (_active) return true;
    try {
      if (Platform.isAndroid) {
        final dir = await getTemporaryDirectory();
        final ts = DateTime.now().millisecondsSinceEpoch;
        _audioPath = '${dir.path}/call_audio_$ts.aac';
        _agora = agora;
        if (agora != null) await agora.startMixedAudioRecording(_audioPath!);
      }
      final ok = await _ch.invokeMethod<bool>('start') ?? false;
      if (!ok) {
        await _agora?.stopMixedAudioRecording();
        _agora = null;
        _audioPath = null;
        return false;
      }
      _active = true;
      return true;
    } catch (_) {
      await _agora?.stopMixedAudioRecording();
      _agora = null;
      return false;
    }
  }

  /// Stops recording and saves the video to the gallery (album "Goreto").
  /// Returns true when the video was saved.
  static Future<bool> stopAndSave() async {
    if (!_active) return false;
    _active = false;
    try {
      // Stop the audio first so it is flushed before the engine goes away.
      await _agora?.stopMixedAudioRecording();
      _agora = null;
      final video = await _ch.invokeMethod<String>('stop');
      if (video == null || video.isEmpty) return false;

      var out = video;
      final audio = _audioPath;
      _audioPath = null;
      if (Platform.isAndroid && audio != null && File(audio).existsSync()) {
        final dir = await getTemporaryDirectory();
        final target =
            '${dir.path}/Goreto_call_${DateTime.now().millisecondsSinceEpoch}.mp4';
        final muxed = await _ch.invokeMethod<String>(
            'mux', {'video': video, 'audio': audio, 'out': target});
        if (muxed != null && File(muxed).existsSync()) out = muxed;
      }

      if (!await Gal.hasAccess(toAlbum: true)) {
        if (!await Gal.requestAccess(toAlbum: true)) return false;
      }
      await Gal.putVideo(out, album: 'Goreto');
      return true;
    } catch (_) {
      return false;
    }
  }
}
