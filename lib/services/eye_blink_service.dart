import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// What the user did with their eyes.
enum BlinkGesture { longBlink, doubleBlink, winkLeft, winkRight }

/// Blink-to-scroll preferences (Settings > Blink to scroll). Stored on the
/// phone, not per account. Everything is off until the user turns it on.
class BlinkPrefs {
  BlinkPrefs({
    this.enabled = false,
    this.home = true,
    this.reels = true,
    this.doubleBack = true,
    this.winks = false,
    this.pauseOnLookAway = false,
    this.sensitivity = 1,
  });

  /// Master switch (key kept from the first version of the feature).
  bool enabled;

  /// Where it works.
  bool home;
  bool reels;

  /// Double blink goes back one post / reel.
  bool doubleBack;

  /// Right wink = next, left wink = previous.
  bool winks;

  /// Reels: pause the video while no face is in front of the phone.
  bool pauseOnLookAway;

  /// 0 = relaxed (needs a longer, clearer blink), 1 = normal, 2 = quick.
  int sensitivity;

  static const _kEnabled = 'eye_blink_scroll_enabled';
  static const _kHome = 'blink_home';
  static const _kReels = 'blink_reels';
  static const _kDoubleBack = 'blink_double_back';
  static const _kWinks = 'blink_winks';
  static const _kLookAway = 'blink_pause_look_away';
  static const _kSensitivity = 'blink_sensitivity';

  static Future<BlinkPrefs> load() async {
    final p = await SharedPreferences.getInstance();
    return BlinkPrefs(
      enabled: p.getBool(_kEnabled) ?? false,
      home: p.getBool(_kHome) ?? true,
      reels: p.getBool(_kReels) ?? true,
      doubleBack: p.getBool(_kDoubleBack) ?? true,
      winks: p.getBool(_kWinks) ?? false,
      pauseOnLookAway: p.getBool(_kLookAway) ?? false,
      sensitivity: (p.getInt(_kSensitivity) ?? 1).clamp(0, 2),
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(_kEnabled, enabled);
    await p.setBool(_kHome, home);
    await p.setBool(_kReels, reels);
    await p.setBool(_kDoubleBack, doubleBack);
    await p.setBool(_kWinks, winks);
    await p.setBool(_kLookAway, pauseOnLookAway);
    await p.setInt(_kSensitivity, sensitivity);
  }
}

/// Hands-free scrolling with the front camera and on-device ML Kit face
/// detection. Camera frames never leave the phone and are not stored.
///
/// * Long blink (eyes held shut a moment longer than a natural blink)
///   -> [onNext]
/// * Two long blinks close together -> [onPrev] (when enabled)
/// * Right / left wink -> [onNext] / [onPrev] (when enabled)
/// * Face gone for a while / back -> [onFaceLost] / [onFaceBack]
///
/// Self-calibrating: it learns how "open" this person's eyes normally read
/// (glasses, lighting and eye shape all change it) and measures blinks
/// against that, so it works without manual threshold tuning. Natural
/// blinks (about 100-150 ms) are ignored.
///
/// Pauses the camera when the app goes to the background and resumes it on
/// return.
class EyeBlinkService with WidgetsBindingObserver {
  EyeBlinkService._();
  static final EyeBlinkService instance = EyeBlinkService._();

  // ── Live state (for the indicator and the test panel) ────────────────────
  /// Eye openness 0..1 relative to this person's normal open eyes; null when
  /// no face is seen.
  final ValueNotifier<double?> eyeLevel = ValueNotifier<double?>(null);

  /// True once the open-eye baseline has been learned.
  final ValueNotifier<bool> calibrated = ValueNotifier<bool>(false);

  /// Last gesture recognised (for a short visual pulse).
  final ValueNotifier<BlinkGesture?> lastGesture = ValueNotifier<BlinkGesture?>(
    null,
  );

  // ── Callbacks ─────────────────────────────────────────────────────────────
  VoidCallback? onNext;
  VoidCallback? onPrev;
  VoidCallback? onFaceLost;
  VoidCallback? onFaceBack;

  // ── Tuning (set from [BlinkPrefs.sensitivity]) ───────────────────────────
  double _closedRatio = 0.45; // closed when level < this
  double _openRatio = 0.75; // open again when level > this
  int _minHoldMs = 230; // shorter closures are natural blinks
  int _maxHoldMs = 1500; // longer = eyes rested / looking down, not a command
  bool _doubleBack = true;
  bool _winks = false;
  static const int _cooldownMs = 650;
  static const int _doubleWindowMs = 900;
  static const int _faceLostMs = 1600;

  // ── Internal ──────────────────────────────────────────────────────────────
  CameraController? _camera;
  CameraDescription? _cameraDesc;
  FaceDetector? _detector;

  bool _isRunning = false;
  bool _suspended = false;
  bool _processing = false;
  int _frameCount = 0;
  // Every 3rd frame: ~8-10 checks a second, enough to tell a deliberate
  // blink from a natural one without heating the phone.
  static const int _kSkip = 3;

  // Calibration: running average of open-eye readings.
  double _baseline = 0.9;
  int _baselineSamples = 0;

  // Both-eyes blink.
  bool _closed = false;
  DateTime? _closedAt;
  // Winks.
  String? _winkSide; // 'L' / 'R'
  DateTime? _winkAt;

  DateTime? _lastTriggerAt;
  DateTime? _pendingSingleAt;
  DateTime? _lastFaceAt;
  bool _faceLostFired = false;

  bool get isRunning => _isRunning;

  // Whoever started the camera last. A screen that is closing must not stop
  // the camera another screen has just taken over (e.g. Reels closing after
  // Home already restarted it).
  Object? _owner;

  void applyPrefs(BlinkPrefs p) {
    switch (p.sensitivity) {
      case 0: // relaxed: needs a clear, longer blink
        _closedRatio = 0.38;
        _openRatio = 0.72;
        _minHoldMs = 320;
        break;
      case 2: // quick
        _closedRatio = 0.52;
        _openRatio = 0.78;
        _minHoldMs = 170;
        break;
      default:
        _closedRatio = 0.45;
        _openRatio = 0.75;
        _minHoldMs = 230;
    }
    _doubleBack = p.doubleBack;
    _winks = p.winks;
  }

  // ── Public API ────────────────────────────────────────────────────────────

  /// Starts the front camera and the detector. Returns false if the camera or
  /// its permission is not available.
  Future<bool> start({
    required VoidCallback onNext,
    VoidCallback? onPrev,
    VoidCallback? onFaceLost,
    VoidCallback? onFaceBack,
    BlinkPrefs? prefs,
    Object? owner,
  }) async {
    _owner = owner;
    this.onNext = onNext;
    this.onPrev = onPrev;
    this.onFaceLost = onFaceLost;
    this.onFaceBack = onFaceBack;
    if (prefs != null) applyPrefs(prefs);
    if (_isRunning) return true;

    final ok = await _openCamera();
    if (!ok) return false;
    _isRunning = true;
    WidgetsBinding.instance.addObserver(this);
    return true;
  }

  /// Stops the camera. With [owner], only if that owner started it last.
  void stop({Object? owner}) {
    if (!_isRunning) return;
    if (owner != null && !identical(owner, _owner)) return;
    _owner = null;
    _isRunning = false;
    _suspended = false;
    WidgetsBinding.instance.removeObserver(this);
    _cleanup();
    onNext = onPrev = onFaceLost = onFaceBack = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_isRunning) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      if (!_suspended) {
        _suspended = true;
        _cleanup(keepBaseline: true);
      }
    } else if (state == AppLifecycleState.resumed && _suspended) {
      _suspended = false;
      _openCamera();
    }
  }

  // ── Camera ────────────────────────────────────────────────────────────────

  Future<bool> _openCamera() async {
    try {
      _detector = FaceDetector(
        options: FaceDetectorOptions(
          enableClassification: true, // eye-open probabilities
          performanceMode: FaceDetectorMode.fast,
          minFaceSize: 0.2,
        ),
      );
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        _cleanup();
        return false;
      }
      _cameraDesc = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _camera = CameraController(
        _cameraDesc!,
        ResolutionPreset.low, // enough for eyes, light on battery
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await _camera!.initialize();
      _resetGestureState();
      await _camera!.startImageStream(_onFrame);
      return true;
    } catch (_) {
      _cleanup();
      return false;
    }
  }

  // ── Frame pipeline ────────────────────────────────────────────────────────

  void _onFrame(CameraImage image) {
    _frameCount++;
    if (_frameCount % _kSkip != 0) return;
    if (_processing || !_isRunning || _suspended) return;
    _processing = true;
    _analyse(image).whenComplete(() => _processing = false);
  }

  Future<void> _analyse(CameraImage image) async {
    try {
      final input = _toInputImage(image);
      if (input == null || _detector == null) return;
      final faces = await _detector!.processImage(input);
      final now = DateTime.now();

      if (faces.isEmpty) {
        _noFace(now);
        return;
      }
      _lastFaceAt = now;
      if (_faceLostFired) {
        _faceLostFired = false;
        onFaceBack?.call();
      }

      // Largest face = the person holding the phone.
      faces.sort(
        (a, b) => (b.boundingBox.width * b.boundingBox.height).compareTo(
          a.boundingBox.width * a.boundingBox.height,
        ),
      );
      final face = faces.first;
      final l = face.leftEyeOpenProbability;
      final r = face.rightEyeOpenProbability;
      if (l == null || r == null) return;

      // Learn this person's normal open-eye reading from clearly-open frames.
      final avgRaw = (l + r) / 2;
      if (avgRaw > 0.55 && !_closed) {
        final a = _baselineSamples < 20 ? 0.2 : 0.03;
        _baseline = _baseline * (1 - a) + avgRaw * a;
        _baselineSamples++;
        if (_baselineSamples == 12) calibrated.value = true;
      }
      final base = _baseline.clamp(0.5, 1.0);
      final ln = (l / base).clamp(0.0, 1.0);
      final rn = (r / base).clamp(0.0, 1.0);
      final level = (ln + rn) / 2;
      eyeLevel.value = level;

      if (!calibrated.value) return;

      _trackBlink(level, now);
      if (_winks) _trackWink(ln, rn, now);
    } catch (_) {}
  }

  void _noFace(DateTime now) {
    eyeLevel.value = null;
    _closed = false;
    _closedAt = null;
    _winkSide = null;
    if (!_faceLostFired &&
        _lastFaceAt != null &&
        now.difference(_lastFaceAt!).inMilliseconds > _faceLostMs) {
      _faceLostFired = true;
      onFaceLost?.call();
    }
  }

  void _trackBlink(double level, DateTime now) {
    if (!_closed) {
      if (level < _closedRatio) {
        _closed = true;
        _closedAt = now;
      }
      return;
    }
    if (level > _openRatio) {
      final held = now.difference(_closedAt ?? now).inMilliseconds;
      _closed = false;
      _closedAt = null;
      if (held >= _minHoldMs && held <= _maxHoldMs) _onLongBlink(now);
    }
  }

  void _trackWink(double ln, double rn, DateTime now) {
    // One eye clearly shut while the other stays clearly open.
    String? side;
    if (ln < _closedRatio && rn > _openRatio) side = 'L';
    if (rn < _closedRatio && ln > _openRatio) side = 'R';
    if (side != null) {
      if (_winkSide != side) {
        _winkSide = side;
        _winkAt = now;
      }
      return;
    }
    if (_winkSide != null && _winkAt != null) {
      final held = now.difference(_winkAt!).inMilliseconds;
      final s = _winkSide;
      _winkSide = null;
      _winkAt = null;
      if (held >= 120 && held <= _maxHoldMs && _cooledDown(now)) {
        _lastTriggerAt = now;
        _pendingSingleAt = null;
        // ML Kit names the eyes from the person's own point of view, which
        // is also how the user thinks of the eye they closed.
        if (s == 'L') {
          _fire(BlinkGesture.winkLeft, onPrev);
        } else {
          _fire(BlinkGesture.winkRight, onNext);
        }
      }
    }
  }

  bool _cooledDown(DateTime now) =>
      _lastTriggerAt == null ||
      now.difference(_lastTriggerAt!).inMilliseconds >= _cooldownMs;

  void _onLongBlink(DateTime now) {
    final canDouble = _doubleBack && onPrev != null;
    if (canDouble &&
        _pendingSingleAt != null &&
        now.difference(_pendingSingleAt!).inMilliseconds < _doubleWindowMs) {
      _pendingSingleAt = null;
      _lastTriggerAt = now;
      _fire(BlinkGesture.doubleBlink, onPrev);
      return;
    }
    if (!_cooledDown(now)) return;
    if (!canDouble) {
      _lastTriggerAt = now;
      _fire(BlinkGesture.longBlink, onNext);
      return;
    }
    // Wait briefly so a second blink can still turn this into "back".
    _pendingSingleAt = now;
    final mark = now;
    Future.delayed(const Duration(milliseconds: _doubleWindowMs ~/ 2 + 50), () {
      if (_pendingSingleAt == mark && _isRunning) {
        _pendingSingleAt = null;
        _lastTriggerAt = DateTime.now();
        _fire(BlinkGesture.longBlink, onNext);
      }
    });
  }

  void _fire(BlinkGesture g, VoidCallback? cb) {
    lastGesture.value = null;
    lastGesture.value = g;
    cb?.call();
  }

  // ── CameraImage -> InputImage ──────────────────────────────────────────────

  InputImage? _toInputImage(CameraImage image) {
    if (_cameraDesc == null) return null;
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;
    return InputImage.fromBytes(
      bytes: _concatPlanes(image.planes),
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: _rotation(),
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }

  InputImageRotation _rotation() {
    switch (_cameraDesc?.sensorOrientation ?? 0) {
      case 90:
        return InputImageRotation.rotation90deg;
      case 180:
        return InputImageRotation.rotation180deg;
      case 270:
        return InputImageRotation.rotation270deg;
      default:
        return InputImageRotation.rotation0deg;
    }
  }

  Uint8List _concatPlanes(List<Plane> planes) {
    final size = planes.fold<int>(0, (s, p) => s + p.bytes.length);
    final out = Uint8List(size);
    var offset = 0;
    for (final p in planes) {
      out.setRange(offset, offset + p.bytes.length, p.bytes);
      offset += p.bytes.length;
    }
    return out;
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  void _resetGestureState() {
    _closed = false;
    _closedAt = null;
    _winkSide = null;
    _winkAt = null;
    _lastTriggerAt = null;
    _pendingSingleAt = null;
    _lastFaceAt = DateTime.now();
    _faceLostFired = false;
    _frameCount = 0;
  }

  void _cleanup({bool keepBaseline = false}) {
    final cam = _camera;
    _camera = null;
    if (cam != null) {
      cam
          .stopImageStream()
          .catchError((_) {})
          .whenComplete(() => cam.dispose());
    }
    _detector?.close();
    _detector = null;
    _cameraDesc = null;
    _resetGestureState();
    eyeLevel.value = null;
    if (!keepBaseline) {
      _baseline = 0.9;
      _baselineSamples = 0;
      calibrated.value = false;
    }
  }
}
