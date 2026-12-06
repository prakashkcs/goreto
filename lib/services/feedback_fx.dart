import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Small UI sounds + light vibrations.
enum Fx { tap, tick, like, toggle, send, success, open, close, error, pop }

/// Plays a short sound and a light vibration for UI actions (taps, likes,
/// sends, gifts...). Sounds: Kenney "Interface Sounds" (CC0, assets/sfx).
///
/// Both can be turned off in Settings > Sounds & vibration. Sounds are quiet,
/// never take audio focus (videos and music keep playing) and are skipped
/// while one of the same kind is still fresh, so fast taps don't pile up.
class FeedbackFx {
  FeedbackFx._();

  static const _soundKey = 'fx_sound_enabled';
  static const _hapticKey = 'fx_haptic_enabled';

  static final ValueNotifier<bool> soundOn = ValueNotifier<bool>(true);
  static final ValueNotifier<bool> hapticsOn = ValueNotifier<bool>(true);

  static const Map<Fx, double> _volume = {
    Fx.tap: 0.25,
    Fx.tick: 0.25,
    Fx.like: 0.45,
    Fx.toggle: 0.35,
    Fx.send: 0.4,
    Fx.success: 0.4,
    Fx.open: 0.2,
    Fx.close: 0.18,
    Fx.error: 0.35,
    Fx.pop: 0.4,
  };

  static final Map<Fx, AudioPlayer> _players = {};
  static final Map<Fx, int> _lastAt = {};
  static bool _ready = false;

  static String _asset(Fx fx) => 'sfx/${fx.name}.wav';

  /// Loads the saved choices and warms the sounds. Call once at start-up.
  static Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      final p = await SharedPreferences.getInstance();
      soundOn.value = p.getBool(_soundKey) ?? true;
      hapticsOn.value = p.getBool(_hapticKey) ?? true;
    } catch (_) {}
    soundOn.addListener(() => _save(_soundKey, soundOn.value));
    hapticsOn.addListener(() => _save(_hapticKey, hapticsOn.value));
    try {
      await AudioCache.instance.loadAll(Fx.values.map(_asset).toList());
    } catch (_) {}
  }

  static void _save(String key, bool v) {
    SharedPreferences.getInstance().then((p) => p.setBool(key, v)).catchError((_) => false);
  }

  static Future<AudioPlayer> _player(Fx fx) async {
    final existing = _players[fx];
    if (existing != null) return existing;
    final p = AudioPlayer(playerId: 'fx_${fx.name}');
    _players[fx] = p;
    await p.setReleaseMode(ReleaseMode.stop);
    if (Platform.isAndroid) {
      // UI-sound channel, no audio focus: a playing video or song is not
      // paused or ducked by a tap sound.
      await p.setAudioContext(AudioContext(
        android: const AudioContextAndroid(
          isSpeakerphoneOn: false,
          stayAwake: false,
          contentType: AndroidContentType.sonification,
          usageType: AndroidUsageType.assistanceSonification,
          audioFocus: AndroidAudioFocus.none,
        ),
      ));
    }
    await p.setPlayerMode(PlayerMode.lowLatency);
    return p;
  }

  /// Sound + vibration for [fx]. [sound] / [haptic] can skip either one.
  static void play(Fx fx, {bool sound = true, bool haptic = true}) {
    if (haptic && hapticsOn.value) _vibrate(fx);
    if (!sound || !soundOn.value) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (_lastAt[fx] ?? 0) < 60) return;
    _lastAt[fx] = now;
    _playSound(fx);
  }

  /// Vibration only (for places that should stay silent).
  static void haptic(Fx fx) {
    if (hapticsOn.value) _vibrate(fx);
  }

  static Future<void> _playSound(Fx fx) async {
    try {
      final p = await _player(fx);
      await p.stop();
      await p.play(AssetSource(_asset(fx)), volume: _volume[fx] ?? 0.3);
    } catch (_) {}
  }

  static const MethodChannel _haptics = MethodChannel('com.nex.ekloapp/haptics');

  static void _vibrate(Fx fx) {
    if (Platform.isAndroid) {
      // Native predefined effects: light and crisp, like iOS.
      final kind = switch (fx) {
        Fx.tap || Fx.tick || Fx.open || Fx.close => 'tick',
        Fx.like || Fx.toggle || Fx.send || Fx.pop => 'click',
        Fx.success => 'double',
        Fx.error => 'heavy',
      };
      _haptics.invokeMethod('play', kind).catchError((_) {});
      return;
    }
    switch (fx) {
      case Fx.tap:
      case Fx.tick:
      case Fx.open:
      case Fx.close:
        HapticFeedback.selectionClick();
        break;
      case Fx.like:
      case Fx.toggle:
      case Fx.send:
      case Fx.pop:
        HapticFeedback.lightImpact();
        break;
      case Fx.success:
        HapticFeedback.mediumImpact();
        break;
      case Fx.error:
        HapticFeedback.heavyImpact();
        break;
    }
  }
}
