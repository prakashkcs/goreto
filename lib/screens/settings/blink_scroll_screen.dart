import 'dart:async';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:love_vibe_pro/services/eye_blink_service.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';

/// Settings > Blink to scroll. Everything is optional and off by default.
class BlinkScrollScreen extends StatefulWidget {
  const BlinkScrollScreen({super.key});

  @override
  State<BlinkScrollScreen> createState() => _BlinkScrollScreenState();
}

class _BlinkScrollScreenState extends State<BlinkScrollScreen> {
  static const _bg = Color(0xFF0D0B14);
  static const _card = Color(0xFF17131F);
  static const _pink = Color(0xFFFF007F);
  static const _violet = Color(0xFFD946EF);
  static const _cyan = Color(0xFF00E5FF);

  BlinkPrefs? _prefs;
  bool _testing = false;
  String _testMsg = 'Look at the screen, then close your eyes for a moment.';
  int _testCount = 0;
  Timer? _msgTimer;

  @override
  void initState() {
    super.initState();
    BlinkPrefs.load().then((p) {
      if (mounted) setState(() => _prefs = p);
    });
    EyeBlinkService.instance.lastGesture.addListener(_onGesture);
  }

  @override
  void dispose() {
    EyeBlinkService.instance.lastGesture.removeListener(_onGesture);
    _msgTimer?.cancel();
    if (_testing) EyeBlinkService.instance.stop(owner: this);
    super.dispose();
  }

  Future<void> _update(void Function(BlinkPrefs p) change) async {
    final p = _prefs;
    if (p == null) return;
    setState(() => change(p));
    FeedbackFx.play(Fx.toggle);
    await p.save();
    // A running test picks up the new gesture / sensitivity choices at once.
    if (_testing) EyeBlinkService.instance.applyPrefs(p);
  }

  Future<bool> _ensureCamera() async {
    var st = await Permission.camera.status;
    if (!st.isGranted) st = await Permission.camera.request();
    if (st.isGranted) return true;
    if (!mounted) return false;
    NeonToast.error(
      context,
      st.isPermanentlyDenied
          ? 'Camera is blocked for Goreto. Allow it in your phone settings to use Blink to scroll.'
          : 'Blink to scroll needs the front camera.',
    );
    if (st.isPermanentlyDenied) openAppSettings();
    return false;
  }

  Future<void> _setEnabled(bool on) async {
    if (on && !await _ensureCamera()) return;
    await _update((p) => p.enabled = on);
    if (!on && _testing) _stopTest();
  }

  // ── Live test ─────────────────────────────────────────────────────────────

  Future<void> _startTest() async {
    final p = _prefs;
    if (p == null || !await _ensureCamera()) return;
    final ok = await EyeBlinkService.instance.start(
      onNext: () {},
      onPrev: () {},
      prefs: p,
      owner: this,
    );
    if (!mounted) return;
    if (!ok) {
      NeonToast.error(context, 'Could not start the front camera.');
      return;
    }
    setState(() {
      _testing = true;
      _testCount = 0;
      _testMsg = 'Hold still for a second while it learns your eyes...';
    });
  }

  void _stopTest() {
    EyeBlinkService.instance.stop(owner: this);
    if (mounted) setState(() => _testing = false);
  }

  void _onGesture() {
    final g = EyeBlinkService.instance.lastGesture.value;
    if (g == null || !_testing || !mounted) return;
    FeedbackFx.play(Fx.pop);
    final text = switch (g) {
      BlinkGesture.longBlink => 'Blink: next post',
      BlinkGesture.doubleBlink => 'Double blink: go back',
      BlinkGesture.winkRight => 'Right wink: next post',
      BlinkGesture.winkLeft => 'Left wink: go back',
    };
    setState(() {
      _testCount++;
      _testMsg = text;
    });
    _msgTimer?.cancel();
    _msgTimer = Timer(const Duration(seconds: 2), () {
      if (mounted && _testing) {
        setState(() => _testMsg = 'Nice. Try again, or try another gesture.');
      }
    });
  }

  // ── UI ────────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final p = _prefs;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Blink to scroll',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: p == null
          ? const Center(child: CircularProgressIndicator(color: _pink))
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
              children: [
                _hero(p),
                const SizedBox(height: 18),
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  opacity: p.enabled ? 1 : 0.4,
                  child: IgnorePointer(
                    ignoring: !p.enabled,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _title('Where'),
                        _card2([
                          _switch(
                            Icons.home_rounded,
                            'Home feed',
                            'Move to the next post',
                            p.home,
                            _cyan,
                            (v) => _update((p) => p.home = v),
                          ),
                          _switch(
                            Icons.play_circle_fill_rounded,
                            'Reels',
                            'Move to the next reel',
                            p.reels,
                            _pink,
                            (v) => _update((p) => p.reels = v),
                          ),
                        ]),
                        _title('Gestures'),
                        _card2([
                          _info(
                            Icons.visibility_off_rounded,
                            'Blink',
                            'Close both eyes for a moment, a little longer than a normal blink: next',
                          ),
                          _switch(
                            Icons.replay_rounded,
                            'Double blink to go back',
                            'Two blinks in a row: previous post',
                            p.doubleBack,
                            _violet,
                            (v) => _update((p) => p.doubleBack = v),
                          ),
                          _switch(
                            Icons.face_retouching_natural_rounded,
                            'Wink controls',
                            'Right wink: next. Left wink: back',
                            p.winks,
                            _cyan,
                            (v) => _update((p) => p.winks = v),
                          ),
                        ]),
                        _title('Sensitivity'),
                        _sensitivity(p),
                        _title('Smart'),
                        _card2([
                          _switch(
                            Icons.pause_circle_filled_rounded,
                            'Pause when you look away',
                            'Reels pause when no face is in front of the phone and play when you look back',
                            p.pauseOnLookAway,
                            _pink,
                            (v) => _update((p) => p.pauseOnLookAway = v),
                          ),
                        ]),
                        _title('Try it'),
                        _testPanel(),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                _privacyNote(),
              ],
            ),
    );
  }

  Widget _hero(BlinkPrefs p) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          colors: [
            _violet.withValues(alpha: 0.28),
            _pink.withValues(alpha: 0.14),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border.all(color: _violet.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [_pink, _violet]),
            ),
            child: const Icon(
              Icons.remove_red_eye_rounded,
              color: Colors.white,
            ),
          ),
          const SizedBox(width: 14),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Hands-free scrolling',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Blink to move on, no touching needed. Great while eating or cooking.',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12.5,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          Switch(
            value: p.enabled,
            onChanged: _setEnabled,
            activeThumbColor: Colors.white,
            activeTrackColor: _pink,
          ),
        ],
      ),
    );
  }

  Widget _title(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 18, 6, 8),
    child: Text(
      t.toUpperCase(),
      style: const TextStyle(
        color: Colors.white54,
        fontSize: 11.5,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.1,
      ),
    ),
  );

  Widget _card2(List<Widget> rows) {
    final items = <Widget>[];
    for (var i = 0; i < rows.length; i++) {
      if (i > 0) {
        items.add(
          Container(
            margin: const EdgeInsets.only(left: 58),
            height: 1,
            color: Colors.white.withValues(alpha: 0.05),
          ),
        );
      }
      items.add(rows[i]);
    }
    return Container(
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(children: items),
    );
  }

  Widget _icon(IconData i, Color c) => Container(
    width: 34,
    height: 34,
    decoration: BoxDecoration(
      color: c.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Icon(i, color: c, size: 18),
  );

  Widget _texts(String t, String s) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        t,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 2),
      Text(
        s,
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 12,
          height: 1.3,
        ),
      ),
    ],
  );

  Widget _switch(
    IconData i,
    String t,
    String s,
    bool v,
    Color c,
    ValueChanged<bool> onChanged,
  ) {
    return InkWell(
      onTap: () => onChanged(!v),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
        child: Row(
          children: [
            _icon(i, c),
            const SizedBox(width: 12),
            Expanded(child: _texts(t, s)),
            Transform.scale(
              scale: 0.85,
              child: Switch(
                value: v,
                onChanged: onChanged,
                activeThumbColor: Colors.white,
                activeTrackColor: c,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _info(IconData i, String t, String s) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
    child: Row(
      children: [
        _icon(i, _violet),
        const SizedBox(width: 12),
        Expanded(child: _texts(t, s)),
      ],
    ),
  );

  Widget _sensitivity(BlinkPrefs p) {
    const labels = ['Relaxed', 'Normal', 'Quick'];
    const hints = [
      'Needs a longer, clear blink. Fewest accidental scrolls.',
      'Works for most people.',
      'A short deliberate blink is enough.',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < 3; i++)
                Expanded(
                  child: GestureDetector(
                    onTap: () => _update((p) => p.sensitivity = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      margin: EdgeInsets.only(right: i < 2 ? 8 : 0),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        gradient: p.sensitivity == i
                            ? const LinearGradient(colors: [_pink, _violet])
                            : null,
                        color: p.sensitivity == i
                            ? null
                            : Colors.white.withValues(alpha: 0.05),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        labels[i],
                        style: TextStyle(
                          color: p.sensitivity == i
                              ? Colors.white
                              : Colors.white70,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            hints[p.sensitivity],
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _testPanel() {
    final svc = EyeBlinkService.instance;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: _testing
              ? _cyan.withValues(alpha: 0.5)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_testing) ...[
            ValueListenableBuilder<double?>(
              valueListenable: svc.eyeLevel,
              builder: (_, level, __) {
                return ValueListenableBuilder<bool>(
                  valueListenable: svc.calibrated,
                  builder: (_, ready, __) {
                    final status = level == null
                        ? 'No face found. Hold the phone in front of you.'
                        : (ready ? 'Ready' : 'Learning your eyes...');
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              level == null
                                  ? Icons.face_retouching_off_rounded
                                  : Icons.face_rounded,
                              color: level == null ? Colors.white38 : _cyan,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                status,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            Text(
                              '$_testCount',
                              style: const TextStyle(
                                color: _pink,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Eyes open',
                          style: TextStyle(color: Colors.white38, fontSize: 11),
                        ),
                        const SizedBox(height: 4),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: level ?? 0,
                            minHeight: 8,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.06,
                            ),
                            valueColor: AlwaysStoppedAnimation(
                              (level ?? 1) < 0.45 ? _pink : _cyan,
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
            const SizedBox(height: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 200),
              child: Text(
                _testMsg,
                key: ValueKey(_testMsg),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ] else
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Check it works for you before using it. Nothing scrolls during the test.',
                style: TextStyle(
                  color: Colors.white60,
                  fontSize: 12.5,
                  height: 1.35,
                ),
              ),
            ),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _testing ? _stopTest : _startTest,
              icon: Icon(
                _testing ? Icons.stop_rounded : Icons.play_arrow_rounded,
              ),
              label: Text(_testing ? 'Stop test' : 'Start test'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _cyan,
                side: const BorderSide(color: _cyan),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _privacyNote() => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Icon(Icons.lock_rounded, color: Colors.white38, size: 16),
      const SizedBox(width: 8),
      Expanded(
        child: Text(
          'Uses the front camera only while Home or Reels is open, and only when this is on. '
          'Your eyes are checked on your phone; no image is saved or sent anywhere. '
          'The camera turns off when you leave the screen or the app.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.45),
            fontSize: 11.5,
            height: 1.4,
          ),
        ),
      ),
    ],
  );
}
