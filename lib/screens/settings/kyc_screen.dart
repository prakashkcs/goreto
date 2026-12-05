import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';
import 'package:love_vibe_pro/services/settings_store.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/creator_ui.dart';
import 'package:love_vibe_pro/services/app_flags.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';

class KycScreen extends StatefulWidget {
  const KycScreen({super.key});

  @override
  State<KycScreen> createState() => _KycScreenState();
}

class _KycScreenState extends State<KycScreen> {
  SettingsStore? _settingsStore;
  String _kycStatus = 'not_submitted';
  bool _isLoading = true;
  double? _uploadProgress; // 0..1 while submitting; null otherwise
  int _uploadTotalBytes = 0;

  File? _idFrontImage;
  File? _idBackImage;
  File? _selfieImage;
  File? _livenessVideo;

  final TextEditingController _firstNameController = TextEditingController();
  final TextEditingController _lastNameController = TextEditingController();

  final ImagePicker _picker = ImagePicker();

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  @override
  void dispose() {
    _firstNameController.dispose();
    _lastNameController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    AppFlags.load(force: true).then((_) {
      if (mounted) setState(() {});
    });
    _settingsStore = await SettingsStore.getInstance();

    // Show the saved status straight away (the page used to sit behind a
    // full-screen spinner until the server answered), then refresh it.
    try {
      final cached = await _settingsStore!.getKycStatus();
      if (mounted) {
        setState(() {
          _kycStatus = cached;
          _isLoading = false;
        });
      }
    } catch (_) {}

    try {
      final remoteKyc = await ApiService().getKycStatusRemote();
      final freshStatus = remoteKyc.basicStatus;
      
      // Accept any status from server including 'none' (no submission yet)
      final resolvedStatus = (freshStatus == 'none' || freshStatus.isEmpty)
          ? 'not_submitted'
          : (freshStatus == 'approved' ? 'verified' : freshStatus);

      await _settingsStore!.setKycStatus(resolvedStatus);
      if (mounted) {
        setState(() {
          _kycStatus = resolvedStatus;
          _isLoading = false;
        });
      }
    } catch (e) {
      // Fallback to local cache if network fails
      final cachedStatus = await _settingsStore!.getKycStatus();
      if (mounted) {
        setState(() {
          _kycStatus = cachedStatus;
          _isLoading = false;
        });
      }
    }
  }

  // Removed random action generator

  Future<void> _pickIdFront() async {
    final XFile? image = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 80,
      maxWidth: 1600,
      maxHeight: 1600,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (image != null) {
      HapticFeedback.mediumImpact();
      setState(() => _idFrontImage = File(image.path));
    }
  }

  Future<void> _pickIdBack() async {
    final XFile? image = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 80,
      maxWidth: 1600,
      maxHeight: 1600,
      preferredCameraDevice: CameraDevice.rear,
    );
    if (image != null) {
      HapticFeedback.mediumImpact();
      setState(() => _idBackImage = File(image.path));
    }
  }

  Future<void> _pickSelfie() async {
    final XFile? image = await _picker.pickImage(
      source: ImageSource.camera,
      imageQuality: 80,
      maxWidth: 1080,
      maxHeight: 1080,
      preferredCameraDevice: CameraDevice.front,
    );
    if (image != null) {
      HapticFeedback.mediumImpact();
      setState(() => _selfieImage = File(image.path));
    }
  }

  Future<void> _captureLivenessVideo() async {
    final bool shouldProceed = await confirmDialog(
      context,
      title: 'Record a short video',
      message: 'Look at the camera, shake your head 2 times and blink. Keep it under 8 seconds.',
      confirm: 'Record',
      color: CreatorColors.green,
    );

    if (!shouldProceed) return;

    final XFile? video = await _picker.pickVideo(
      source: ImageSource.camera,
      maxDuration: const Duration(seconds: 8),
      preferredCameraDevice: CameraDevice.front,
    );

    if (video != null) {
      // Many Android camera apps (Samsung included) ignore maxDuration, and
      // a long clip pushed the upload past the server limit, so the server
      // saw no video ("Video file required"). Check the real length.
      final file = File(video.path);
      Duration length = Duration.zero;
      final probe = VideoPlayerController.file(file);
      try {
        await probe.initialize();
        length = probe.value.duration;
      } catch (_) {
      } finally {
        await probe.dispose();
      }
      if (!mounted) return;
      if (length > const Duration(milliseconds: 8600)) {
        _showError(
            'Video is ${length.inSeconds}s long. Please record 8 seconds or less.');
        return;
      }
      HapticFeedback.mediumImpact();
      setState(() => _livenessVideo = file);
    }
  }

  Future<void> _submitKyc() async {
    if (_firstNameController.text.trim().isEmpty ||
        _lastNameController.text.trim().isEmpty) {
      _showError('Please enter your full name');
      return;
    }
    if (_idFrontImage == null || _idBackImage == null || _selfieImage == null) {
      _showError('Please upload both sides of your ID and a Selfie');
      return;
    }
    if (_livenessVideo == null) {
      _showError('Please record a liveness video');
      return;
    }

    setState(() {
      _isLoading = true;
      _uploadProgress = 0;
    });
    try {
      final success = await ApiService().submitKyc(
        firstName: _firstNameController.text.trim(),
        lastName: _lastNameController.text.trim(),
        idFront: _idFrontImage!,
        idBack: _idBackImage!,
        selfie: _selfieImage!,
        livenessVideo: _livenessVideo!,
        onProgress: (sent, total) {
          if (!mounted || total <= 0) return;
          final v = sent / total;
          // Throttle rebuilds to whole-percent steps.
          if ((v * 100).floor() != ((_uploadProgress ?? 0) * 100).floor()) {
            setState(() {
              _uploadProgress = v;
              _uploadTotalBytes = total;
            });
          }
        },
      );

      if (mounted) {
        setState(() {
          _isLoading = false;
          _uploadProgress = null;
        });
      }

      if (success) {
        // Save KYC status as pending locally
        await _settingsStore?.setKycStatus('pending');

        if (mounted) {
          setState(() => _kycStatus = 'pending');
          _showSuccessDialog();
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _uploadProgress = null;
        });
      }
      _showError(e.toString().replaceAll('Exception: ', ''));
    }
  }

  /// Upload screen with real progress (bytes sent / total).
  Widget _buildUploadProgress() {
    final p = (_uploadProgress ?? 0).clamp(0.0, 1.0);
    final mb = _uploadTotalBytes / (1024 * 1024);
    final done = p >= 0.999;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 120,
              height: 120,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  CircularProgressIndicator(
                    value: done ? null : p,
                    strokeWidth: 7,
                    backgroundColor: Colors.white12,
                    color: CreatorColors.pink,
                  ),
                  Center(
                    child: Text(
                      done ? '✓' : '${(p * 100).round()}%',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w900),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Text(
              done ? 'Finishing up…' : 'Uploading your documents…',
              style: const TextStyle(
                  color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              mb > 0
                  ? '${(mb * p).toStringAsFixed(1)} of ${mb.toStringAsFixed(1)} MB · keep the app open'
                  : 'Keep the app open',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  void _showError(String message) {
    NeonToast.error(context, message);
  }

  void _showSuccessDialog() {
    FeedbackFx.play(Fx.success);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          padding: const EdgeInsets.fromLTRB(22, 26, 22, 20),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF12301F), Color(0xFF0F0B18)],
            ),
            border: Border.all(color: CreatorColors.green.withValues(alpha: 0.45)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 700),
                curve: Curves.elasticOut,
                builder: (_, v, c) => Transform.scale(scale: v, child: c),
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: CreatorColors.green,
                    boxShadow: [BoxShadow(color: CreatorColors.green.withValues(alpha: 0.5), blurRadius: 22)],
                  ),
                  child: const Icon(Icons.check_rounded, color: Colors.white, size: 44),
                ),
              ),
              const SizedBox(height: 16),
              const Text('KYC sent!',
                  style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              Text(
                'We will review your documents and let you know once you are verified. This usually takes 1-3 business days.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 13.5, height: 1.4),
              ),
              const SizedBox(height: 20),
              GradientButton(
                label: 'Got it',
                onTap: () => Navigator.pop(ctx, true),
                colors: const [CreatorColors.green, Color(0xFF06B6D4)],
              ),
            ],
          ),
        ),
      ),
    ).then((_) {
      if (mounted) Navigator.pop(context, true);
    });
  }

  // ── UI ─────────────────────────────────────────────────────────────────
  bool get _nameDone =>
      _firstNameController.text.trim().isNotEmpty && _lastNameController.text.trim().isNotEmpty;

  int get _doneCount => [
        _nameDone,
        _idFrontImage != null,
        _idBackImage != null,
        _selfieImage != null,
        _livenessVideo != null,
      ].where((e) => e).length;

  bool get _canSend => _kycStatus != 'verified' && _kycStatus != 'pending';

  /// Admin closed new submissions: show "Coming soon" instead of the form.
  bool get _comingSoon => _canSend && !AppFlags.kycOpen.value;

  @override
  Widget build(BuildContext context) {
    if (_isLoading && _uploadProgress != null) {
      return Scaffold(backgroundColor: CreatorColors.bg, body: _buildUploadProgress());
    }
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: CreatorColors.bg,
        body: Center(child: CircularProgressIndicator(color: CreatorColors.pink)),
      );
    }
    return CreatorPage(
      title: 'Identity verification',
      subtitle: 'KYC · needed to earn on Goreto',
      glow: _statusColor,
      onRefresh: _loadSettings,
      children: [
        if (_comingSoon) ..._comingSoonView() else _statusHero(),
        if (_canSend && !_comingSoon) ...[
          const SizedBox(height: 16),
          _progressCard(),
          const CreatorLabel('1 · Your legal name', icon: Icons.badge_outlined, color: CreatorColors.pink),
          GlassCard(
            child: Column(
              children: [
                NeonField(
                  label: 'First name',
                  hint: 'As on your ID',
                  controller: _firstNameController,
                  icon: Icons.person_outline_rounded,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                NeonField(
                  label: 'Last name',
                  hint: 'As on your ID',
                  controller: _lastNameController,
                  icon: Icons.person_outline_rounded,
                  onChanged: (_) => setState(() {}),
                ),
              ],
            ),
          ),
          const CreatorLabel('2 · ID card photos', icon: Icons.credit_card_rounded, color: CreatorColors.cyan),
          Row(
            children: [
              Expanded(
                child: _captureTile(
                  label: 'Front side',
                  icon: Icons.credit_card_rounded,
                  file: _idFrontImage,
                  onTap: _pickIdFront,
                  color: CreatorColors.cyan,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _captureTile(
                  label: 'Back side',
                  icon: Icons.flip_rounded,
                  file: _idBackImage,
                  onTap: _pickIdBack,
                  color: CreatorColors.cyan,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('Citizenship, passport or driving licence. All corners visible, no glare.',
              style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11.5)),
          const CreatorLabel('3 · Selfie', icon: Icons.face_retouching_natural_rounded, color: CreatorColors.purple),
          _selfieTile(),
          const CreatorLabel('4 · Liveness video', icon: Icons.videocam_outlined, color: CreatorColors.green),
          _videoTile(),
          const CreatorLabel('Tips', icon: Icons.lightbulb_outline_rounded, color: CreatorColors.gold),
          const StepsCard(color: CreatorColors.gold, steps: [
            'Use good light and hold the phone steady.',
            'Your face must match the photo on your ID.',
            'The name you type must match your ID.',
          ]),
          const SizedBox(height: 18),
          GradientButton(
            label: _doneCount == 5 ? 'Submit for review' : 'Complete all steps ($_doneCount/5)',
            icon: Icons.send_rounded,
            onTap: _doneCount == 5 ? _submitKyc : null,
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.lock_outline_rounded, color: Colors.white.withValues(alpha: 0.4), size: 13),
              const SizedBox(width: 5),
              Text('Reviewed by the Goreto team for verification',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 11.5)),
            ],
          ),
        ],
      ],
    );
  }

  List<Widget> _comingSoonView() => [
        const CreatorHero(
          icon: Icons.rocket_launch_rounded,
          title: 'KYC is coming soon',
          subtitle: 'Identity verification opens shortly. Then you can sell subscription plans and paid chat.',
          colors: [Color(0xFF7C3AED), Color(0xFFD946EF), Color(0xFF1E1036)],
          pills: [
            HeroPill('Coming soon', icon: Icons.schedule_rounded),
          ],
        ),
        const CreatorLabel('What you can do now', icon: Icons.lightbulb_outline_rounded, color: CreatorColors.gold),
        const StepsCard(color: CreatorColors.gold, steps: [
          'Keep posting photos and reels to grow your followers.',
          'Get your ID (citizenship, passport or licence) ready.',
          'We will let you know as soon as verification opens.',
        ]),
      ];

  Color get _statusColor {
    switch (_kycStatus) {
      case 'verified':
      case 'approved':
        return CreatorColors.green;
      case 'pending':
        return const Color(0xFFF59E0B);
      case 'rejected':
        return CreatorColors.red;
      default:
        return CreatorColors.pink;
    }
  }

  Widget _statusHero() {
    final c = _statusColor;
    late final IconData icon;
    late final String title;
    late final String desc;
    switch (_kycStatus) {
      case 'verified':
      case 'approved':
        icon = Icons.verified_rounded;
        title = 'You are verified';
        desc = 'Your identity is confirmed. You can sell subscription plans and paid chat.';
        break;
      case 'pending':
        icon = Icons.hourglass_top_rounded;
        title = 'Under review';
        desc = 'We are checking your documents. This usually takes 1-3 business days.';
        break;
      case 'rejected':
        icon = Icons.error_outline_rounded;
        title = 'Not approved';
        desc = 'Your documents could not be verified. Please send clear photos and try again.';
        break;
      default:
        icon = Icons.shield_outlined;
        title = 'Verify to start earning';
        desc = 'A quick check (about 2 minutes) unlocks subscription plans and paid chat.';
    }
    return Column(
      children: [
        CreatorHero(
          icon: icon,
          title: title,
          subtitle: desc,
          colors: [c, Color.lerp(c, const Color(0xFF5B21B6), 0.55)!, const Color(0xFF1E1036)],
          pills: const [
            HeroPill('Subscription plans', icon: Icons.workspace_premium_rounded),
            HeroPill('Paid chat', icon: Icons.timer_rounded),
          ],
        ),
        if (_kycStatus == 'pending') ...[
          const SizedBox(height: 10),
          GestureDetector(
            onTap: _showCancelDialog,
            child: GlassCard(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.close_rounded, color: Colors.white.withValues(alpha: 0.7), size: 17),
                  const SizedBox(width: 6),
                  Text('Cancel request',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.8), fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _progressCard() {
    final p = _doneCount / 5;
    return GlassCard(
      child: Column(
        children: [
          Row(
            children: [
              Text('Your progress',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 13, fontWeight: FontWeight.w700)),
              const Spacer(),
              Text('$_doneCount of 5',
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: p),
              duration: const Duration(milliseconds: 500),
              curve: Curves.easeOutCubic,
              builder: (_, v, __) => Stack(
                children: [
                  Container(height: 8, color: Colors.white.withValues(alpha: 0.08)),
                  FractionallySizedBox(
                    widthFactor: v,
                    child: Container(
                      height: 8,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(colors: [CreatorColors.pink, CreatorColors.purple, CreatorColors.cyan]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _dot('Name', _nameDone),
              _dot('Front', _idFrontImage != null),
              _dot('Back', _idBackImage != null),
              _dot('Selfie', _selfieImage != null),
              _dot('Video', _livenessVideo != null),
            ],
          ),
        ],
      ),
    );
  }

  Widget _dot(String label, bool done) => Column(
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: done ? CreatorColors.green : Colors.white.withValues(alpha: 0.08),
            ),
            child: done ? const Icon(Icons.check_rounded, color: Colors.white, size: 12) : null,
          ),
          const SizedBox(height: 4),
          Text(label,
              style: TextStyle(
                  color: done ? Colors.white : Colors.white38, fontSize: 10, fontWeight: FontWeight.w700)),
        ],
      );

  Widget _doneBadge() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), color: CreatorColors.green),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, color: Colors.white, size: 12),
            SizedBox(width: 3),
            Text('Done', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w900)),
          ],
        ),
      );

  Widget _retakeChip() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(9), color: Colors.black.withValues(alpha: 0.55)),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.refresh_rounded, color: Colors.white, size: 12),
            SizedBox(width: 3),
            Text('Retake', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w800)),
          ],
        ),
      );

  Widget _captureTile({
    required String label,
    required IconData icon,
    required File? file,
    required VoidCallback onTap,
    required Color color,
  }) {
    final done = file != null;
    return GestureDetector(
      onTap: () {
        FeedbackFx.play(Fx.tap);
        onTap();
      },
      child: AspectRatio(
        aspectRatio: 1.4,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: CreatorColors.card,
            border: Border.all(
              color: done ? CreatorColors.green.withValues(alpha: 0.7) : color.withValues(alpha: 0.35),
              width: done ? 1.6 : 1,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(15),
            child: done
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.file(file, fit: BoxFit.cover, cacheWidth: 500),
                      Positioned(top: 6, left: 6, child: _doneBadge()),
                      Positioned(bottom: 6, right: 6, child: _retakeChip()),
                    ],
                  )
                : Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color.withValues(alpha: 0.15),
                        ),
                        child: Icon(icon, color: color, size: 21),
                      ),
                      const SizedBox(height: 8),
                      Text(label,
                          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text('Tap to take photo',
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 10.5)),
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  Widget _selfieTile() {
    final done = _selfieImage != null;
    return GestureDetector(
      onTap: () {
        FeedbackFx.play(Fx.tap);
        _pickSelfie();
      },
      child: GlassCard(
        borderColor: done ? CreatorColors.green.withValues(alpha: 0.6) : CreatorColors.purple.withValues(alpha: 0.35),
        child: Row(
          children: [
            Container(
              width: 74,
              height: 74,
              padding: const EdgeInsets.all(2.5),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: done
                      ? const [CreatorColors.green, CreatorColors.cyan]
                      : const [CreatorColors.pink, CreatorColors.purple],
                ),
              ),
              child: ClipOval(
                child: done
                    ? Image.file(_selfieImage!, fit: BoxFit.cover, cacheWidth: 300)
                    : Container(
                        color: CreatorColors.card,
                        child: const Icon(Icons.face_rounded, color: CreatorColors.purple, size: 34),
                      ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(done ? 'Selfie taken' : 'Take a selfie',
                          style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                      if (done) ...[const SizedBox(width: 8), _doneBadge()],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(done ? 'Tap to retake' : 'Face the camera in good light, no sunglasses or mask.',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
                ],
              ),
            ),
            Icon(done ? Icons.refresh_rounded : Icons.photo_camera_front_rounded,
                color: Colors.white.withValues(alpha: 0.5), size: 22),
          ],
        ),
      ),
    );
  }

  Widget _videoTile() {
    final done = _livenessVideo != null;
    return GestureDetector(
      onTap: () {
        FeedbackFx.play(Fx.tap);
        _captureLivenessVideo();
      },
      child: GlassCard(
        tint: done
            ? [CreatorColors.green.withValues(alpha: 0.16), CreatorColors.green.withValues(alpha: 0.04)]
            : null,
        borderColor: done ? CreatorColors.green.withValues(alpha: 0.6) : CreatorColors.green.withValues(alpha: 0.3),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: LinearGradient(
                  colors: done
                      ? const [CreatorColors.green, CreatorColors.cyan]
                      : [CreatorColors.green.withValues(alpha: 0.25), CreatorColors.green.withValues(alpha: 0.10)],
                ),
              ),
              child: Icon(done ? Icons.check_rounded : Icons.videocam_rounded,
                  color: done ? Colors.white : CreatorColors.green, size: 28),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(done ? 'Video recorded' : 'Record a short video',
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Text(done ? 'Tap to record again' : 'Shake your head twice and blink · up to 8 seconds',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
                ],
              ),
            ),
            Icon(done ? Icons.refresh_rounded : Icons.fiber_manual_record_rounded,
                color: done ? Colors.white54 : CreatorColors.red, size: 20),
          ],
        ),
      ),
    );
  }

  Future<void> _showCancelDialog() async {
    final confirmed = await confirmDialog(
      context,
      title: 'Cancel verification?',
      message: 'Your submitted documents will be removed and you will need to send them again.',
      confirm: 'Cancel request',
    );

    if (confirmed && mounted) {
      _cancelKycRequest();
    }
  }

  Future<void> _cancelKycRequest() async {
    setState(() => _isLoading = true);
    final success = await ApiService().cancelKyc();
    if (mounted) {
      setState(() => _isLoading = false);
    }

    if (success) {
      await _settingsStore?.setKycStatus('unverified');
      if (mounted) {
        setState(() => _kycStatus = 'unverified');
        NeonToast.success(context, 'KYC request cancelled successfully');
      }
    } else {
      if (mounted) {
        NeonToast.error(context, 'Failed to cancel KYC request');
      }
    }
  }
}
