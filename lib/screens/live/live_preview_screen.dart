import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:love_vibe_pro/screens/live/live_room_screen.dart';
import 'package:love_vibe_pro/services/beauty_settings.dart';
import 'package:love_vibe_pro/widgets/beauty_sheet.dart';

class LivePreviewScreen extends StatefulWidget {
  final String userId;
  final String? userName;
  final String? userAvatar;

  const LivePreviewScreen({
    super.key,
    required this.userId,
    this.userName,
    this.userAvatar,
  });

  @override
  State<LivePreviewScreen> createState() => _LivePreviewScreenState();
}

class _LivePreviewScreenState extends State<LivePreviewScreen>
    with TickerProviderStateMixin {
  CameraController? _cameraController;
  bool _isCameraReady = false;
  bool _isGoingLive = false;
  bool _isFrontCamera = true;
  // Real beauty (Zego, applied to the stream when the live starts).
  BeautyValues _beauty = BeautyValues.off;

  late AnimationController _pulseController;
  late Animation<double> _pulseAnim;

  @override
  void initState() {
    super.initState();
    _initCamera();
    BeautySettings.load().then((v) {
      if (mounted) setState(() => _beauty = v);
    });
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 1.0, end: 1.12).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
  }

  Future<void> _initCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return;
      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      _cameraController = CameraController(
        front,
        ResolutionPreset.high,
        enableAudio: false,
      );
      await _cameraController!.initialize();
      if (mounted) setState(() => _isCameraReady = true);
    } catch (e) {
      debugPrint('Camera init error: $e');
    }
  }

  Future<void> _flipCamera() async {
    HapticFeedback.lightImpact();
    try {
      final cameras = await availableCameras();
      if (cameras.length < 2) return;
      final target = _isFrontCamera
          ? cameras.firstWhere(
              (c) => c.lensDirection == CameraLensDirection.back,
              orElse: () => cameras.first)
          : cameras.firstWhere(
              (c) => c.lensDirection == CameraLensDirection.front,
              orElse: () => cameras.first);
      await _cameraController?.dispose();
      _cameraController = CameraController(target, ResolutionPreset.high, enableAudio: false);
      await _cameraController!.initialize();
      if (mounted) setState(() => _isFrontCamera = !_isFrontCamera);
    } catch (e) {
      debugPrint('Flip camera error: $e');
    }
  }

  Future<void> _goLive() async {
    if (_isGoingLive) return;
    setState(() => _isGoingLive = true);
    HapticFeedback.heavyImpact();
    _cameraController?.dispose();
    _cameraController = null;
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => LiveRoomScreen(
          userId: widget.userId,
          userName: widget.userName,
          userAvatar: widget.userAvatar,
          viewerCount: 0,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // ── Camera preview (fill screen, maintain aspect ratio) ──
          if (_isCameraReady && _cameraController != null)
            Positioned.fill(
              child: ClipRect(
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    // Swap previewSize dimensions: sensor reports landscape,
                    // we want portrait fill
                    width:  _cameraController!.value.previewSize?.height ?? 1920,
                    height: _cameraController!.value.previewSize?.width  ?? 1080,
                    child: CameraPreview(_cameraController!),
                  ),
                ),
              ),
            )
          else
            Positioned.fill(
              child: Container(
                color: const Color(0xFF0D0D0D),
                child: const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: Color(0xFFFF007F)),
                      SizedBox(height: 16),
                      Text('Opening camera…', style: TextStyle(color: Colors.white54)),
                    ],
                  ),
                ),
              ),
            ),

          // ── Top / bottom gradient overlay ──
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.50),
                      Colors.transparent,
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.85),
                    ],
                    stops: const [0.0, 0.18, 0.55, 1.0],
                  ),
                ),
              ),
            ),
          ),

          // ── Top bar ──
          Positioned(
            top: topPad + 10,
            left: 16,
            right: 16,
            child: Row(
              children: [
                _iconBtn(Icons.arrow_back, () => Navigator.pop(context)),
                const Spacer(),
                const Text(
                  'Go Live',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                _iconBtn(Icons.flip_camera_android, _flipCamera),
              ],
            ),
          ),

          // ── Beauty (real, applied to the stream when you go live) ──
          Positioned(
            bottom: 170,
            left: 0,
            right: 0,
            child: Center(
              child: GestureDetector(
                onTap: () async {
                  HapticFeedback.selectionClick();
                  await BeautySheet.show(context, live: false);
                  final v = await BeautySettings.load();
                  if (mounted) setState(() => _beauty = v);
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(
                      color: _beauty.isOff
                          ? Colors.white24
                          : const Color(0xFFD946EF).withValues(alpha: 0.8),
                    ),
                    boxShadow: _beauty.isOff
                        ? null
                        : [BoxShadow(color: const Color(0xFFD946EF).withValues(alpha: 0.35), blurRadius: 14)],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.face_retouching_natural,
                          color: _beauty.isOff ? Colors.white70 : const Color(0xFFD946EF), size: 18),
                      const SizedBox(width: 8),
                      Text('Beauty: ${_beauty.label}',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
                      const SizedBox(width: 4),
                      const Icon(Icons.chevron_right_rounded, color: Colors.white54, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // ── GO LIVE button ──
          Positioned(
            bottom: 50,
            left: 0,
            right: 0,
            child: Center(
              child: AnimatedBuilder(
                animation: _pulseController,
                builder: (context, child) => Transform.scale(
                  scale: _isGoingLive ? 0.9 : _pulseAnim.value,
                  child: child,
                ),
                child: GestureDetector(
                  onTap: _isCameraReady ? _goLive : null,
                  child: Container(
                    width: 90,
                    height: 90,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: _isCameraReady
                          ? const LinearGradient(
                              colors: [Color(0xFFFF007F), Color(0xFFD946EF)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            )
                          : null,
                      color: _isCameraReady ? null : Colors.grey,
                      boxShadow: _isCameraReady
                          ? [
                              BoxShadow(color: const Color(0xFFFF007F).withValues(alpha: 0.5), blurRadius: 25, spreadRadius: 5),
                              BoxShadow(color: const Color(0xFFD946EF).withValues(alpha: 0.3), blurRadius: 40, spreadRadius: 8),
                            ]
                          : null,
                      border: Border.all(color: Colors.white, width: 4),
                    ),
                    child: Center(
                      child: _isGoingLive
                          ? const SizedBox(
                              width: 30, height: 30,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 3),
                            )
                          : const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.wifi_tethering, color: Colors.white, size: 28),
                                SizedBox(height: 2),
                                Text('LIVE',
                                  style: TextStyle(
                                    color: Colors.white, fontSize: 12,
                                    fontWeight: FontWeight.w900, letterSpacing: 1,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _iconBtn(IconData icon, VoidCallback onTap) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 40, height: 40,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, color: Colors.white, size: 22),
    ),
  );
}
