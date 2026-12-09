import 'package:wakelock_plus/wakelock_plus.dart';

/// Keeps the screen on while a call or live is open, so the phone's screen
/// timeout doesn't turn it off mid-call.
///
/// Counted: screens can overlap (live preview -> live room), and the screen
/// stays on until the last one that asked lets go.
class ScreenAwake {
  ScreenAwake._();

  static int _holders = 0;

  static void hold() {
    _holders++;
    if (_holders == 1) WakelockPlus.enable().catchError((_) {});
  }

  static void release() {
    if (_holders == 0) return;
    _holders--;
    if (_holders == 0) WakelockPlus.disable().catchError((_) {});
  }
}
