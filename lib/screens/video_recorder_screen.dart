import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:camera/camera.dart' hide ImageFormat;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/screens/publish_post_screen.dart';
import 'package:love_vibe_pro/screens/reel_edit_screen.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/services/fast_audio_source.dart';
import 'package:love_vibe_pro/camera_fx/face_tracker.dart';
import 'package:love_vibe_pro/camera_fx/fx_view.dart';
import 'package:love_vibe_pro/camera_fx/lut_filters.dart';
import 'package:love_vibe_pro/camera_fx/photo_composer.dart';
import 'package:love_vibe_pro/camera_fx/stickers.dart';

/// Camera for reels (video) and photo posts: color looks, skin smoothing,
/// face stickers (photo mode) and sound selection.
class VideoRecorderScreen extends StatefulWidget {
  /// Sound name pre-selected (e.g. from "Use This Sound" flow).
  final String? initialSoundName;
  /// Direct audio URL for the pre-selected sound — avoids a lookup.
  final String? initialSoundUrl;
  final int? initialSoundId;

  const VideoRecorderScreen({
    super.key,
    this.initialSoundName,
    this.initialSoundUrl,
    this.initialSoundId,
  });

  @override
  State<VideoRecorderScreen> createState() => _VideoRecorderScreenState();
}

class _VideoRecorderScreenState extends State<VideoRecorderScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  bool _cameraReady = false;
  bool _isRecording = false;
  bool _frontCamera = false;
  // Clips: each tap/hold records one clip into its own file. The song pauses
  // between clips; _musicCursorMs is where it continues for the next clip.
  final List<ReelClip> _clips = [];
  int _musicCursorMs = 0;
  DateTime? _clipStart;
  int _clipElapsedMs = 0;
  bool _holdRecording = false;
  bool _busy = false; // start/stop in flight
  Timer? _recordingTimer;
  String? _selectedSoundName;
  // ── Camera FX (lib/camera_fx) ──────────────────────────────────────────
  // Look + smoothing are previewed with the shader and baked in for real:
  // by the server for videos, by PhotoComposer for photos.
  FxSettings _fx = FxSettings.none;
  bool _showAdjust = false; // smooth / strength sliders
  bool _photoMode = false; // Video | Photo
  String? _stickerId; // photo mode only
  final FaceTracker _faceTracker = FaceTracker();
  final GlobalKey _previewKey = GlobalKey(); // snapshot source while recording
  FaceAnchors? _face;
  bool _capturing = false;
  String? _flashName; // look name shown briefly after a change
  Timer? _flashTimer;

  // ── Trending sounds (loaded from reels) ───────────────────────────────────
  List<Map<String, String>> _soundItems = []; // {name, url}
  List<String> _sounds = [];
  bool _loadingSounds = false;
  bool _showSoundPicker = false;

  // ── Audio players ─────────────────────────────────────────────────────────
  final AudioPlayer _bgSoundPlayer      = AudioPlayer(); // plays selected sound
  final AudioPlayer _tickPlayer         = AudioPlayer(); // countdown tick
  final AudioPlayer _previewPlayer      = AudioPlayer(); // preview in picker
  String? _selectedSoundUrl;                             // URL to stream during rec
  int? _selectedSoundId;
  // Lip-sync: the sound is loaded into _bgSoundPlayer as soon as it is
  // picked, so it starts the instant recording does. _soundOffsetMs (when the
  // music started after the video) goes to the server, which swaps the mic
  // audio for the original track at exactly that point.
  String? _preparedUrl;
  int _soundLengthMs = 0;
  int? _soundOffsetMs;
  Future<void>? _preparing;
  String? _previewingName;                               // which sound is previewing

  // ── Countdown timer ───────────────────────────────────────────────────────
  int _timerSeconds = 0; // 0 = off, 3 = 3s, 10 = 10s
  bool _isCountingDown = false;
  int _countdownRemaining = 0;
  Timer? _countdownTimer;

  // ── Max recording duration ────────────────────────────────────────────────
  static const int _maxSeconds = 60;

  /// Recording stops at the end of the chosen song (TikTok-style).
  int get _maxRec {
    if (_selectedSoundUrl == null || _soundLengthMs <= 0) return _maxSeconds;
    return (_soundLengthMs / 1000).ceil().clamp(3, _maxSeconds);
  }

  int get _doneMs => _clips.fold<int>(0, (a, c) => a + c.durMs);
  int get _totalMs => _doneMs + (_isRecording ? _clipElapsedMs : 0);

  /// audioplayers waits up to 30 s for Android to confirm a seek, and some
  /// phones never confirm a seek on a freshly loaded/stopped track — that was
  /// the "hang" when recording with a sound. Never wait more than a moment.
  Future<void> _seekSound(int ms) async {
    try {
      await _bgSoundPlayer.seek(Duration(milliseconds: ms)).timeout(const Duration(milliseconds: 700));
    } catch (_) {}
  }

  /// Loads the chosen sound so playback starts with no delay.
  Future<void> _prepareSound() {
    final url = _selectedSoundUrl;
    if (url == null || !url.startsWith('http')) {
      _preparedUrl = null;
      _soundLengthMs = 0;
      return Future.value();
    }
    if (_preparedUrl == url) return _preparing ?? Future.value();
    final job = () async {
      try {
        await _bgSoundPlayer.stop().timeout(const Duration(seconds: 2));
        await _bgSoundPlayer.setReleaseMode(ReleaseMode.stop);
        await _bgSoundPlayer
            .setSource(await FastAudio.source(url))
            .timeout(const Duration(seconds: 8));
        final d = await _bgSoundPlayer.getDuration().timeout(const Duration(seconds: 2));
        if (_selectedSoundUrl != url) return;
        _preparedUrl = url;
        _soundLengthMs = d?.inMilliseconds ?? 0;
        if (mounted) setState(() {});
      } catch (_) {
        _preparedUrl = null;
      }
    }();
    _preparing = job;
    return job;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedSoundName = widget.initialSoundName;
    // Pre-populate URL if provided directly (avoids async lookup)
    _selectedSoundUrl = widget.initialSoundUrl;
    _selectedSoundId = widget.initialSoundId;
    // Start with front (selfie) camera for reels creation
    _initCamera(cameraIndex: 1);
    _loadTrendingSounds();
    _prepareSound();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordingTimer?.cancel();
    _countdownTimer?.cancel();
    _faceTracker.close();
    _flashTimer?.cancel();
    _controller?.dispose();
    _bgSoundPlayer.dispose();
    _tickPlayer.dispose();
    _previewPlayer.dispose();
    super.dispose();
  }

  bool _suspending = false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _suspend();
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null && !_suspending) {
        _initCamera(cameraIndex: _frontCamera ? 1 : 0);
      }
    }
  }

  /// Something covered the camera (nearby alert, incoming call, app switch):
  /// keep the clip recorded so far, stop the song, then release the camera.
  Future<void> _suspend() async {
    if (_suspending) return;
    _suspending = true;
    try {
      if (_isCountingDown) _cancelCountdown();
      if (_isRecording) await _stopRecording();
      try { await _bgSoundPlayer.pause().timeout(const Duration(seconds: 2)); } catch (_) {}
      try { await _previewPlayer.stop().timeout(const Duration(seconds: 2)); } catch (_) {}
      if (mounted && _previewingName != null) setState(() => _previewingName = null);
      // Null out _controller BEFORE disposing so _initCamera won't try to
      // dispose it a second time on resume.
      final ctrl = _controller;
      if (ctrl != null) {
        await _faceTracker.stop();
        if (mounted) {
          setState(() {
            _controller = null;
            _cameraReady = false;
            _face = null;
          });
        }
        await ctrl.dispose();
      }
    } finally {
      _suspending = false;
    }
    // Came back while we were still shutting down.
    if (mounted && WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed && _controller == null) {
      _initCamera(cameraIndex: _frontCamera ? 1 : 0);
    }
  }

  Future<void> _initCamera({int cameraIndex = 0}) async {
    setState(() => _cameraReady = false);
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) return;

      // For selfie (front) camera, find the actual front-facing camera
      // instead of blindly using index 1 (which may not exist or may be wrong)
      int idx;
      if (cameraIndex == 1) {
        // Find front camera by lens direction
        final frontIdx = _cameras.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.front,
        );
        idx = frontIdx >= 0 ? frontIdx : 0;
      } else {
        // Find back camera by lens direction
        final backIdx = _cameras.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
        );
        idx = backIdx >= 0 ? backIdx : 0;
      }

      // Dispose old controller BEFORE creating new one to avoid resource conflicts
      await _faceTracker.stop();
      final old = _controller;
      _controller = null;
      await old?.dispose();

      final ctrl = CameraController(
        _cameras[idx],
        ResolutionPreset.veryHigh,
        enableAudio: true,
        // Use nv21 for better compatibility with front-facing cameras on Android
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.nv21
            : ImageFormatGroup.bgra8888,
      );
      await ctrl.initialize();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() {
        _controller = ctrl;
        _cameraReady = true;
        _frontCamera = _cameras[idx].lensDirection == CameraLensDirection.front;
      });
      _syncTracking();
    } catch (e) {
      // If front camera fails, try back camera as fallback
      if (cameraIndex == 1 && _cameras.isNotEmpty) {
        final backIdx = _cameras.indexWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
        );
        if (backIdx >= 0) {
          try {
            final ctrl = CameraController(
              _cameras[backIdx],
              ResolutionPreset.high,
              enableAudio: true,
              imageFormatGroup: Platform.isAndroid
                  ? ImageFormatGroup.nv21
                  : ImageFormatGroup.bgra8888,
            );
            await ctrl.initialize();
            if (mounted) {
              setState(() {
                _controller = ctrl;
                _cameraReady = true;
                _frontCamera = false;
              });
              return;
            }
            await ctrl.dispose();
          } catch (_) {}
        }
      }
      if (mounted) setState(() => _cameraReady = false);
    }
  }

  Future<void> _flipCamera() async {
    HapticFeedback.lightImpact();
    final nextIndex = _frontCamera ? 0 : 1;
    await _initCamera(cameraIndex: nextIndex);
  }

  Future<void> _toggleRecording() async {
    final ctrl = _controller;
    if (ctrl == null || !_cameraReady) return;

    if (_isCountingDown) {
      _cancelCountdown();
      return;
    }
    if (_isRecording) {
      await _stopRecording();
    } else if (_timerSeconds > 0) {
      _startCountdown();
    } else {
      await _startRecording();
    }
  }

  void _startCountdown() {
    HapticFeedback.lightImpact();
    // First tick immediately
    _tickPlayer.play(AssetSource('notify.mp3'), volume: 0.5);
    setState(() {
      _isCountingDown = true;
      _countdownRemaining = _timerSeconds;
    });
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_countdownRemaining <= 1) {
        t.cancel();
        setState(() {
          _isCountingDown = false;
          _countdownRemaining = 0;
        });
        _startRecording();
      } else {
        HapticFeedback.selectionClick();
        // Tick sound on each countdown second
        _tickPlayer.play(AssetSource('notify.mp3'), volume: 0.5);
        setState(() => _countdownRemaining--);
      }
    });
  }

  void _cancelCountdown() {
    _countdownTimer?.cancel();
    setState(() {
      _isCountingDown = false;
      _countdownRemaining = 0;
    });
  }

  Future<void> _startRecording() async {
    final ctrl = _controller;
    if (ctrl == null || _busy || _isRecording) return;
    if (_doneMs >= _maxRec * 1000 - 300) return; // already full
    _busy = true;
    HapticFeedback.mediumImpact();
    try {
      final hasSound = _selectedSoundUrl != null && _selectedSoundUrl!.startsWith('http');
      if (hasSound) {
        try {
          await _prepareSound().timeout(const Duration(seconds: 8)); // normally already done
        } catch (_) {}
        // A freshly loaded track is already at 0; only move it for later clips.
        if (_musicCursorMs > 0) await _seekSound(_musicCursorMs);
      }
      _soundOffsetMs = null;
      if (_faceTracker.running) await _faceTracker.stop();
      await ctrl.startVideoRecording();
      final videoStart = DateTime.now();
      if (_stickerId != null) {
        _faceTracker.startSnapshots(_previewKey, (f) {
          if (mounted) setState(() => _face = f);
        });
      }
      if (hasSound) {
        try {
          await _bgSoundPlayer.resume().timeout(const Duration(seconds: 2));
          // + ~audio output latency; the server lays the song from here.
          _soundOffsetMs = DateTime.now().difference(videoStart).inMilliseconds + 60;
        } catch (_) {}
      }
      _clipStart = videoStart;
      _clipElapsedMs = 0;
      setState(() => _isRecording = true);
      _recordingTimer = Timer.periodic(const Duration(milliseconds: 100), (t) {
        if (!mounted || _clipStart == null) {
          t.cancel();
          return;
        }
        setState(() {
          _clipElapsedMs = DateTime.now().difference(_clipStart!).inMilliseconds;
        });
        if (_totalMs >= _maxRec * 1000) _stopRecording(goNext: true);
      });
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  /// Ends the current clip (the song pauses with it).
  Future<void> _stopRecording({bool goNext = false}) async {
    final ctrl = _controller;
    if (ctrl == null || !_isRecording || _busy) return;
    _busy = true;
    _recordingTimer?.cancel();
    _faceTracker.stopSnapshots();
    try { await _bgSoundPlayer.pause().timeout(const Duration(seconds: 2)); } catch (_) {}
    HapticFeedback.mediumImpact();
    try {
      final file = await ctrl.stopVideoRecording();
      final dur = DateTime.now().difference(_clipStart ?? DateTime.now()).inMilliseconds;
      final offset = _soundOffsetMs ?? 0;
      final heard = (dur - offset).clamp(0, 600000);
      _clips.add(ReelClip(file.path, dur, _musicCursorMs - offset, _musicCursorMs));
      _musicCursorMs += heard;
    } catch (_) {}
    _clipStart = null;
    _busy = false;
    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _clipElapsedMs = 0;
    });
    if (goNext || _doneMs >= _maxRec * 1000 - 300) {
      _openEditor();
    } else {
      _syncTracking(); // back to live tracking between clips
    }
  }

  /// Deletes the last clip and rewinds the song to where it started.
  void _undoClip() {
    if (_clips.isEmpty || _isRecording) return;
    HapticFeedback.mediumImpact();
    final c = _clips.removeLast();
    _musicCursorMs = c.cursorBeforeMs;
    try { File(c.path).deleteSync(); } catch (_) {}
    setState(() {});
  }

  Future<void> _openEditor() async {
    if (_clips.isEmpty || _isRecording) return;
    try { await _bgSoundPlayer.pause(); } catch (_) {}
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ReelEditScreen(
          clips: List.of(_clips),
          fx: _fx.isIdentity ? null : _fx,
          stickerId: _stickerId,
          faceProfile: _faceTracker.profile,
          soundName: _selectedSoundName,
          soundId: _selectedSoundId,
          soundUrl: _selectedSoundUrl,
        ),
      ),
    );
  }

  Future<bool> _confirmDiscard() async {
    if (_clips.isEmpty) return true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1025),
        title: const Text('Discard this video?', style: TextStyle(color: Colors.white)),
        content: const Text('Your recorded clips will be lost.', style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard', style: TextStyle(color: Color(0xFFFF3B30))),
          ),
        ],
      ),
    );
    if (ok == true) {
      for (final c in _clips) {
        try { File(c.path).deleteSync(); } catch (_) {}
      }
      _clips.clear();
      _musicCursorMs = 0;
    }
    return ok == true;
  }

  /// Extract audio from a video file and return the .m4a path.
  /// Called from the publish screen via a static helper.
  /// NOTE: Audio extraction is now handled server-side for reliability.
  /// This stub returns null so the upload proceeds with video only;
  /// the backend can extract audio if needed.
  static Future<String?> extractAudioFromVideo(String videoPath) async {
    // Server-side audio extraction is preferred.
    // Returning null lets the upload flow continue with the video file only.
    return null;
  }

  Future<void> _loadTrendingSounds() async {
    setState(() => _loadingSounds = true);
    try {
      // Use the dedicated sounds API instead of scraping reel metadata.
      // api_sounds.php auto-seeds 30 viral tracks on first run.
      final dio = await ApiService().getDioClient();
      final response = await dio.get(
        'api_sounds.php',
        queryParameters: {'action': 'trending', 'limit': '50'},
      );
      dynamic payload = response.data;
      if (payload is String) payload = jsonDecode(payload);
      final list = (payload is Map ? (payload['sounds'] as List? ?? []) : <dynamic>[]);
      final items = list
          .whereType<Map>()
          .map((s) => {
                'name': (s['title'] ?? s['name'] ?? '').toString(),
                'url':  (s['audio_url'] ?? s['url'] ?? '').toString(),
                'cat':  (s['category'] ?? '').toString(),
                'id':   (s['id'] ?? '').toString(),
              })
          .where((e) => e['name']!.isNotEmpty && e['url']!.startsWith('http'))
          .toList();

      if (mounted) {
        setState(() {
          _soundItems = items.cast<Map<String, String>>();
          _sounds = _soundItems.map((e) => e['name']!).toList();
          _loadingSounds = false;
        });
        // If a sound was pre-selected (from "Use This Sound"), wire its URL
        if (_selectedSoundName != null && _selectedSoundUrl == null) {
          final match = _soundItems
              .where((e) => e['name'] == _selectedSoundName)
              .firstOrNull;
          if (match != null) {
            _selectedSoundUrl = match['url'];
            _selectedSoundId ??= int.tryParse(match['id'] ?? '');
            _prepareSound();
          }
        }
      }
    } catch (_) {
      if (mounted) setState(() => _loadingSounds = false);
    }
  }

  /// Fills the screen like BoxFit.cover. A bare CameraPreview under
  /// StackFit.expand gets stretched to the screen's aspect ratio.
  Widget _buildCoverPreview(CameraController ctrl) {
    final size = ctrl.value.previewSize; // landscape: width > height
    Widget preview = RepaintBoundary(
      key: _previewKey,
      child: FxView(fx: _fx, child: CameraPreview(ctrl)),
    );
    if (_stickerId != null) {
      preview = Stack(fit: StackFit.expand, children: [
        preview,
        CustomPaint(painter: FaceStickerPainter(_stickerId, _face)),
      ]);
    }
    if (size == null) return preview;
    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: size.height,
            height: size.width,
            child: preview,
          ),
        ),
      ),
    );
  }

  String get _recordingProgress {
    return '${(_totalMs / 1000).toStringAsFixed(1)}s / ${_maxRec}s';
  }

  @override
  Widget build(BuildContext context) {
    // Back asks before throwing away recorded clips.
    return PopScope(
      canPop: _clips.isEmpty && !_isRecording,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || _isRecording) return;
        if (await _confirmDiscard() && context.mounted) Navigator.pop(context);
      },
      child: _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Camera preview with the selected look (swipe to change it)
          if (_cameraReady && _controller != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v.abs() > 250) _cycleLook(v < 0 ? 1 : -1);
              },
              child: _buildCoverPreview(_controller!),
            )
          else
            const Center(
                child: CircularProgressIndicator(color: Color(0xFFFF007F))),

          // Top controls
          Positioned(
            top: MediaQuery.of(context).padding.top + 10,
            left: 0,
            right: 0,
            child: _buildTopBar(),
          ),

          // Clip progress bar (white marks between clips)
          if (_isRecording || _clips.isNotEmpty)
            Positioned(
              top: MediaQuery.of(context).padding.top + 2,
              left: 10,
              right: 10,
              child: _buildClipBar(),
            ),

          // Countdown overlay
          if (_isCountingDown) _buildCountdownOverlay(),

          // Look name, shown briefly after a change
          if (_flashName != null)
            Positioned(
              top: MediaQuery.of(context).size.height * 0.36,
              left: 0,
              right: 0,
              child: IgnorePointer(
                child: Text(
                  _flashName!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1,
                    shadows: [Shadow(color: Colors.black54, blurRadius: 12)],
                  ),
                ),
              ),
            ),

          if (_capturing)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black54,
                child: Center(child: CircularProgressIndicator(color: Color(0xFFFF007F))),
              ),
            ),

          // Filter strip + record button at bottom — hidden when sound picker open
          if (!_showSoundPicker)
            Positioned(
              bottom: MediaQuery.of(context).padding.bottom + 20,
              left: 0,
              right: 0,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_showAdjust && !_isRecording) _buildAdjustPanel(),
                  if (!_isRecording) ...[
                    _buildStickerStrip(),
                    const SizedBox(height: 10),
                  ],
                  if (!_isRecording) _buildFilterStrip(),
                  const SizedBox(height: 18),
                  _buildRecordRow(),
                  if (!_isRecording && !_isCountingDown && _clips.isEmpty) ...[
                    const SizedBox(height: 14),
                    _buildModeSwitch(),
                  ],
                ],
              ),
            ),

          // Sound picker overlay — on top of everything including filters
          if (_showSoundPicker) Positioned.fill(child: _buildSoundPicker()),
        ],
      ),
    );
  }

  // ── Top bar ────────────────────────────────────────────────────────────────

  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          _iconBtn(Icons.close, onTap: () async {
            if (await _confirmDiscard() && mounted) Navigator.pop(context);
          }),
          const Spacer(),

          // Sound selector
          GestureDetector(
            onTap: () {
              if (_clips.isNotEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                    content: Text('Delete your clips to change the sound.')));
                return;
              }
              setState(() => _showSoundPicker = !_showSoundPicker);
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: _selectedSoundName != null
                      ? const Color(0xFFFF007F)
                      : Colors.white30,
                  width: 1.5,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.music_note,
                    color: _selectedSoundName != null
                        ? const Color(0xFFFF007F)
                        : Colors.white70,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 120),
                    child: Text(
                      _selectedSoundName ?? 'Add Sound',
                      style: TextStyle(
                        color: _selectedSoundName != null
                            ? const Color(0xFFFF007F)
                            : Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 12),
          _adjustBtn(),
          const SizedBox(width: 12),
          _timerBtn(),
          const SizedBox(width: 12),
          _iconBtn(Icons.flip_camera_ios, onTap: _flipCamera),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, {required VoidCallback onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Colors.black45,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white24),
        ),
        child: Icon(icon, color: Colors.white, size: 20),
      ),
    );
  }

  Widget _timerBtn() {
    final active = _timerSeconds > 0;
    final label = _timerSeconds == 0 ? 'Off' : '${_timerSeconds}s';
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          if (_timerSeconds == 0) {
            _timerSeconds = 3;
          } else if (_timerSeconds == 3) {
            _timerSeconds = 10;
          } else {
            _timerSeconds = 0;
          }
        });
      },
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: active ? const Color(0xFFFF007F).withValues(alpha: 0.25) : Colors.black45,
          shape: BoxShape.circle,
          border: Border.all(
            color: active ? const Color(0xFFFF007F) : Colors.white24,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.timer, color: active ? const Color(0xFFFF007F) : Colors.white, size: 16),
            Text(
              label,
              style: TextStyle(
                color: active ? const Color(0xFFFF007F) : Colors.white70,
                fontSize: 9,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCountdownOverlay() {
    return Positioned.fill(
      child: GestureDetector(
        onTap: _cancelCountdown,
        child: Container(
          color: Colors.black38,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                transitionBuilder: (child, anim) => ScaleTransition(
                  scale: Tween<double>(begin: 1.4, end: 1.0).animate(
                    CurvedAnimation(parent: anim, curve: Curves.easeOut),
                  ),
                  child: FadeTransition(opacity: anim, child: child),
                ),
                child: Text(
                  '$_countdownRemaining',
                  key: ValueKey(_countdownRemaining),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 120,
                    fontWeight: FontWeight.w900,
                    shadows: [
                      Shadow(color: Color(0xFFFF007F), blurRadius: 40),
                      Shadow(color: Color(0xFFFF007F), blurRadius: 80),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Tap anywhere to cancel',
                style: TextStyle(color: Colors.white60, fontSize: 14),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Camera FX: looks, adjust sliders, stickers, modes ─────────────────────

  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);
  static const _cyan = Color(0xFF06B6D4);

  /// Original + every look, in strip order.
  List<String?> get _lookIds => [null, ...CameraFx.presets.map((p) => p.id)];

  void _selectLook(String? id) {
    HapticFeedback.selectionClick();
    setState(() => _fx = _fx.copyWith(lutId: id, clearLut: id == null));
    _flash(id == null ? 'Original' : (CameraFx.byId(id)?.name ?? ''));
  }

  void _cycleLook(int dir) {
    final ids = _lookIds;
    final i = ids.indexOf(_fx.lutId);
    final next = (i + dir).clamp(0, ids.length - 1);
    if (next != i) _selectLook(ids[next]);
  }

  void _flash(String name) {
    _flashTimer?.cancel();
    setState(() => _flashName = name);
    _flashTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _flashName = null);
    });
  }

  /// Face tracking only runs in photo mode with a sticker picked.
  Future<void> _syncTracking() async {
    final ctrl = _controller;
    final want = _stickerId != null && ctrl != null && _cameraReady && !_isRecording && !_suspending;
    if (want && !_faceTracker.running) {
      await _faceTracker.start(ctrl, (f) {
        if (mounted) setState(() => _face = f);
      });
    } else if (!want && _faceTracker.running) {
      await _faceTracker.stop();
      if (mounted) setState(() => _face = null);
    }
  }

  void _setPhotoMode(bool photo) {
    if (photo == _photoMode || _isRecording) return;
    HapticFeedback.selectionClick();
    setState(() => _photoMode = photo);
    _syncTracking();
  }

  void _selectSticker(String? id) {
    HapticFeedback.selectionClick();
    setState(() => _stickerId = id);
    _syncTracking();
  }

  Future<void> _takePhoto() async {
    final ctrl = _controller;
    if (ctrl == null || !_cameraReady || _capturing) return;
    HapticFeedback.mediumImpact();
    setState(() => _capturing = true);
    try {
      await _faceTracker.stop(); // some devices can't stream and shoot at once
      final shot = await ctrl.takePicture();
      final out = await PhotoComposer.compose(
        inputPath: shot.path,
        fx: _fx,
        mirror: _frontCamera,
        stickerId: _stickerId,
        tracker: _faceTracker,
      );
      if (!mounted) return;
      setState(() => _capturing = false);
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PublishPostScreen(mediaType: 'photo', mediaPath: out),
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _capturing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not take the photo. Try again.')),
        );
      }
    } finally {
      if (mounted) _syncTracking();
    }
  }

  Widget _adjustBtn() {
    final active = _showAdjust || _fx.smooth > 0;
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _showAdjust = !_showAdjust);
      },
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: active ? _purple.withValues(alpha: 0.25) : Colors.black45,
          shape: BoxShape.circle,
          border: Border.all(color: active ? _purple : Colors.white24),
        ),
        child: Icon(Icons.face_retouching_natural,
            color: active ? _purple : Colors.white, size: 20),
      ),
    );
  }

  Widget _buildAdjustPanel() {
    Widget row(String label, IconData icon, double value, ValueChanged<double> onChanged, {bool enabled = true}) {
      return Row(
        children: [
          Icon(icon, color: enabled ? Colors.white : Colors.white30, size: 18),
          const SizedBox(width: 8),
          SizedBox(
            width: 64,
            child: Text(label,
                style: TextStyle(
                    color: enabled ? Colors.white : Colors.white30,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                activeTrackColor: _pink,
                inactiveTrackColor: Colors.white24,
                thumbColor: Colors.white,
                overlayColor: _pink.withValues(alpha: 0.2),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: Slider(value: value, onChanged: enabled ? onChanged : null),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text('${(value * 100).round()}',
                textAlign: TextAlign.right,
                style: TextStyle(color: enabled ? Colors.white70 : Colors.white24, fontSize: 12)),
          ),
        ],
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _purple.withValues(alpha: 0.4)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          row('Smooth', Icons.face_retouching_natural, _fx.smooth,
              (v) => setState(() => _fx = _fx.copyWith(smooth: v))),
          row('Strength', Icons.tune, _fx.intensity,
              (v) => setState(() => _fx = _fx.copyWith(intensity: v)),
              enabled: _fx.hasLut),
        ],
      ),
    );
  }

  Widget _buildFilterStrip() {
    final ids = _lookIds;
    return SizedBox(
      height: 92,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: ids.length,
        itemBuilder: (context, i) {
          final id = ids[i];
          final preset = CameraFx.byId(id);
          final selected = _fx.lutId == id;
          return GestureDetector(
            onTap: () => _selectLook(id),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: selected ? 64 : 58,
                    height: selected ? 64 : 58,
                    padding: EdgeInsets.all(selected ? 3 : 1.5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: selected
                          ? const SweepGradient(colors: [_pink, _purple, _cyan, _pink])
                          : null,
                      color: selected ? null : Colors.white24,
                      boxShadow: selected
                          ? [BoxShadow(color: _pink.withValues(alpha: 0.55), blurRadius: 14)]
                          : null,
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        preset?.thumb ?? 'assets/luts/thumbs/original.jpg',
                        fit: BoxFit.cover,
                        cacheWidth: 160,
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    preset?.name ?? 'Original',
                    style: TextStyle(
                      color: selected ? Colors.white : Colors.white70,
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                      shadows: const [Shadow(color: Colors.black87, blurRadius: 6)],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildStickerStrip() {
    final items = <FaceSticker?>[null, ...kFaceStickers];
    return SizedBox(
      height: 80,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: items.length,
        itemBuilder: (context, i) {
          final st = items[i];
          final selected = _stickerId == st?.id;
          return GestureDetector(
            onTap: () => _selectSticker(st?.id),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 56,
              height: 56,
              margin: const EdgeInsets.fromLTRB(4, 2, 4, 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: selected ? _cyan : Colors.white24,
                  width: selected ? 2 : 1,
                ),
                boxShadow: selected
                    ? [BoxShadow(color: _cyan.withValues(alpha: 0.5), blurRadius: 12)]
                    : null,
              ),
              child: st == null
                  ? const Icon(Icons.block, color: Colors.white54, size: 22)
                  : ClipRRect(
                      borderRadius: BorderRadius.circular(15),
                      child: CustomPaint(painter: StickerChipPainter(st.id)),
                    ),
            ),
            Text(
              st?.name ?? 'None',
              style: TextStyle(
                color: selected ? Colors.white : Colors.white70,
                fontSize: 10,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                shadows: const [Shadow(color: Colors.black87, blurRadius: 6)],
              ),
            ),
            ]),
          );
        },
      ),
    );
  }

  Widget _buildModeSwitch() {
    Widget tab(String label, bool photo) {
      final on = _photoMode == photo;
      return GestureDetector(
        onTap: () => _setPhotoMode(photo),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: on ? Colors.white : Colors.transparent,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: on ? Colors.black : Colors.white70,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [tab('VIDEO', false), tab('PHOTO', true)],
      ),
    );
  }

  // ── Record row ─────────────────────────────────────────────────────────────

  Widget _buildRecordRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        // Left: delete last clip (video) / nothing (photo)
        SizedBox(
          width: 86,
          child: Center(
            child: (!_photoMode && _clips.isNotEmpty && !_isRecording)
                ? _roundAction(Icons.backspace_rounded, 'Delete', _undoClip)
                : (_isRecording
                    ? Text(_recordingProgress,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700,
                            shadows: [Shadow(color: Colors.black87, blurRadius: 6)]))
                    : const SizedBox.shrink()),
          ),
        ),

        // Shutter in photo mode, record button in video mode
        if (_photoMode)
          GestureDetector(
            onTap: _capturing ? null : _takePhoto,
            child: Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 4),
              ),
              child: Center(
                child: Container(
                  width: 60,
                  height: 60,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(colors: [Colors.white, Color(0xFFF3E8FF)]),
                  ),
                ),
              ),
            ),
          )
        else
        GestureDetector(
          // Tap = start/stop a clip; hold = record while pressed.
          onTap: _toggleRecording,
          onLongPressStart: (_) {
            if (_isRecording || _isCountingDown) return;
            _holdRecording = true;
            _startRecording();
          },
          onLongPressEnd: (_) {
            if (!_holdRecording) return;
            _holdRecording = false;
            _stopRecording();
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: _isRecording ? 64 : 76,
            height: _isRecording ? 64 : 76,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white, width: 4),
            ),
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: _isRecording ? 26 : 58,
                height: _isRecording ? 26 : 58,
                decoration: BoxDecoration(
                  color: const Color(0xFFFF007F),
                  borderRadius: BorderRadius.circular(_isRecording ? 6 : 50),
                ),
              ),
            ),
          ),
        ),

        // Right: done -> edit screen
        SizedBox(
          width: 86,
          child: Center(
            child: (!_photoMode && _clips.isNotEmpty && !_isRecording)
                ? _roundAction(Icons.check_rounded, 'Next', _openEditor, primary: true)
                : const SizedBox.shrink(),
          ),
        ),
      ],
    );
  }

  Widget _roundAction(IconData icon, String label, VoidCallback onTap, {bool primary = false}) {
    return GestureDetector(
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: primary ? const LinearGradient(colors: [_pink, _purple]) : null,
            color: primary ? null : Colors.black54,
            border: Border.all(color: primary ? Colors.transparent : Colors.white38),
            boxShadow: primary ? [BoxShadow(color: _pink.withValues(alpha: 0.5), blurRadius: 12)] : null,
          ),
          child: Icon(icon, color: Colors.white, size: 22),
        ),
        const SizedBox(height: 3),
        Text(label,
            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700,
                shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
      ]),
    );
  }

  /// Progress across all clips, with a white mark where each clip ends.
  Widget _buildClipBar() {
    final maxMs = _maxRec * 1000.0;
    return SizedBox(
      height: 5,
      child: LayoutBuilder(builder: (ctx, box) {
        final w = box.maxWidth;
        final marks = <double>[];
        var acc = 0;
        for (final c in _clips) {
          acc += c.durMs;
          marks.add((acc / maxMs).clamp(0.0, 1.0) * w);
        }
        final fill = (_totalMs / maxMs).clamp(0.0, 1.0) * w;
        return ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Stack(children: [
            Container(color: Colors.white24),
            Container(
              width: fill,
              decoration: const BoxDecoration(gradient: LinearGradient(colors: [_pink, _purple])),
            ),
            for (final m in marks)
              Positioned(left: (m - 1.5).clamp(0.0, w - 3), top: 0, bottom: 0, child: Container(width: 3, color: Colors.white)),
          ]),
        );
      }),
    );
  }

  // ── Sound picker ───────────────────────────────────────────────────────────

  Future<void> _togglePreview(String name) async {
    if (_previewingName == name) {
      // Already previewing — stop
      await _previewPlayer.stop();
      if (mounted) setState(() => _previewingName = null);
      return;
    }
    final url = _soundItems.where((e) => e['name'] == name).map((e) => e['url']).firstOrNull;
    if (url == null || !url.startsWith('http')) return;
    await _previewPlayer.stop();
    if (mounted) setState(() => _previewingName = name);
    try {
      await _previewPlayer.play(await FastAudio.source(url));
      // Auto-stop preview after 15 s so it doesn't keep playing
      Future.delayed(const Duration(seconds: 15), () async {
        if (mounted && _previewingName == name) {
          await _previewPlayer.stop();
          if (mounted) setState(() => _previewingName = null);
        }
      });
    } catch (_) {
      if (mounted) setState(() => _previewingName = null);
    }
  }

  Widget _buildSoundPicker() {
    return GestureDetector(
      onTap: () async {
        await _previewPlayer.stop();
        setState(() { _showSoundPicker = false; _previewingName = null; });
      },
      child: Container(
        color: Colors.black54,
        child: GestureDetector(
          onTap: () {}, // absorb taps inside sheet
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              height: MediaQuery.of(context).size.height * 0.55,
              decoration: const BoxDecoration(
                color: Color(0xFF111111),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Header
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      children: [
                        const Icon(Icons.music_note,
                            color: Color(0xFFFF007F), size: 20),
                        const SizedBox(width: 8),
                        const Text(
                          'Trending Sounds',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16,
                          ),
                        ),
                        const Spacer(),
                        // Clear selection
                        if (_selectedSoundName != null)
                          GestureDetector(
                            onTap: () {
                              setState(() {
                                _selectedSoundName = null;
                                _selectedSoundUrl = null;
                                _selectedSoundId = null;
                                _showSoundPicker = false;
                              });
                              _prepareSound();
                            },
                            child: const Text(
                              'Clear',
                              style: TextStyle(
                                  color: Colors.white38, fontSize: 13),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Original audio option
                  _buildSoundItem('Original Audio', isOriginal: true),

                  const Divider(color: Colors.white10, height: 1),

                  // Trending list
                  Expanded(
                    child: _loadingSounds
                        ? const Center(
                            child: CircularProgressIndicator(
                                color: Color(0xFFFF007F)))
                        : _sounds.isEmpty
                            ? Center(
                                child: Text(
                                  'No sounds found',
                                  style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.35)),
                                ),
                              )
                            : ListView.builder(
                                padding: EdgeInsets.zero,
                                itemCount: _sounds.length,
                                itemBuilder: (context, index) =>
                                    _buildSoundItem(_sounds[index]),
                              ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSoundItem(String name, {bool isOriginal = false}) {
    final selected = _selectedSoundName == name ||
        (isOriginal && _selectedSoundName == null);
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() {
          final match = isOriginal
              ? null
              : _soundItems.where((e) => e['name'] == name).firstOrNull;
          _selectedSoundName = isOriginal ? null : name;
          _selectedSoundUrl = match?['url'];
          _selectedSoundId = int.tryParse(match?['id'] ?? '');
          _showSoundPicker = false;
        });
        _previewPlayer.stop();
        _prepareSound();
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFFFF007F).withValues(alpha: 0.1)
              : Colors.transparent,
          border: selected
              ? const Border(
                  left: BorderSide(color: Color(0xFFFF007F), width: 3),
                )
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOriginal
                    ? const Color(0xFF1A1A2E)
                    : const Color(0xFFFF007F).withValues(alpha: 0.15),
                border: Border.all(
                  color: selected ? const Color(0xFFFF007F) : Colors.white12,
                ),
              ),
              child: Icon(
                isOriginal ? Icons.person : Icons.music_note,
                color: selected ? const Color(0xFFFF007F) : Colors.white54,
                size: 20,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    style: TextStyle(
                      color: selected ? const Color(0xFFFF007F) : Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    isOriginal ? 'No background sound' : 'Trending',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.4),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            // Preview play/stop button — only for non-original sounds
            if (!isOriginal) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => _togglePreview(name),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _previewingName == name
                        ? const Color(0xFFFF007F).withValues(alpha: 0.2)
                        : Colors.white.withValues(alpha: 0.08),
                    border: Border.all(
                      color: _previewingName == name
                          ? const Color(0xFFFF007F).withValues(alpha: 0.6)
                          : Colors.white12,
                    ),
                  ),
                  child: Icon(
                    _previewingName == name ? Icons.stop : Icons.play_arrow,
                    color: _previewingName == name
                        ? const Color(0xFFFF007F)
                        : Colors.white54,
                    size: 18,
                  ),
                ),
              ),
            ],
            if (selected) ...[
              const SizedBox(width: 6),
              const Icon(Icons.check_circle, color: Color(0xFFFF007F), size: 20),
            ],
          ],
        ),
      ),
    );
  }
}
