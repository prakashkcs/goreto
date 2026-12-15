import 'package:love_vibe_pro/widgets/report_user_dialog.dart';
import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/call_controls.dart';
import 'package:love_vibe_pro/services/screen_awake.dart';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/models/call_session.dart';
import 'package:love_vibe_pro/services/signaling_service.dart';
import 'package:love_vibe_pro/services/video_call/video_call_manager.dart';
import 'package:love_vibe_pro/services/fcm_service.dart';
import 'package:love_vibe_pro/screens/chat/call/post_call_screen.dart';
import 'package:love_vibe_pro/services/user_prefs_cache.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:uuid/uuid.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/services/sound_service.dart';
import 'package:love_vibe_pro/services/socket_service.dart';
import 'package:love_vibe_pro/services/call_recorder.dart';
import 'package:love_vibe_pro/main.dart' show navigatorKey;
import 'package:love_vibe_pro/services/video_call/providers/agora_provider.dart';

class WebRTCCallScreen extends StatefulWidget {
  final CallSession callSession;
  final bool isOutgoing;
  final int? serverCallId;
  final bool autoAcceptCall;
  final bool isTargetOnline;

  const WebRTCCallScreen({
    super.key,
    required this.callSession,
    this.isOutgoing = true,
    this.serverCallId,
    this.autoAcceptCall = false,
    this.isTargetOnline = false,
  });

  @override
  State<WebRTCCallScreen> createState() => _WebRTCCallScreenState();
}

/// Recording state in a random call. Recording only starts after the other
/// person allows it, and both sides see the REC badge while it runs.
enum _Rec { idle, asking, recording, otherRecording }

class _WebRTCCallScreenState extends State<WebRTCCallScreen> {
  final SignalingService _signaling = SignalingService.instance;
  final VideoCallManager _videoManager = VideoCallManager();
  final SocketService _socket = SocketService.instance;

  CallState _callState = CallState.idle;
  int? _serverCallId;
  String _callUuid = '';

  String _currentUserId = '';
  String _currentUserName = '';
  bool _endedByOther = false;
  bool _callEnded = false;
  bool _hideCallerName = false;
  Widget? _cachedCallView;

  Timer? _callDurationTimer;
  int _callDurationSeconds = 0;

  // ── Recording (random calls) ──
  _Rec _rec = _Rec.idle;
  StreamSubscription<String>? _sigSub;
  Timer? _askTimer;
  Timer? _recTimer;
  int _recSeconds = 0;
  bool _consentOpen = false;

  // ── Safety scan (random video calls) ──
  // Every few seconds a frame of the other person's video is checked on our
  // server for nudity and deleted right away. Clear nudity ends the call.
  Timer? _safetyTimer;
  bool _safetyBusy = false;
  bool _safetyEnded = false;
  int _safetyN = 0;

  AgoraProvider? get _agora {
    final p = _videoManager.activeProvider;
    return p is AgoraProvider ? p : null;
  }

  String get _otherShortName {
    final n = widget.isOutgoing
        ? widget.callSession.receiverName
        : widget.callSession.callerName;
    if (_hideCallerName || n.trim().isEmpty) return 'Stranger';
    return n.trim().split(' ').first;
  }

  void _ensureSignals() {
    if (_sigSub != null || !widget.callSession.isRandomCall) return;
    final a = _agora;
    if (a == null) return;
    _sigSub = a.callSignals.listen(_onSignal);
  }

  void _onSignal(String msg) {
    if (!mounted || _callEnded) return;
    switch (msg) {
      case 'REC_ASK':
        _showConsentDialog();
      case 'REC_YES':
        if (_rec == _Rec.asking) _beginRecording();
      case 'REC_NO':
        if (_rec == _Rec.asking) {
          _askTimer?.cancel();
          setState(() => _rec = _Rec.idle);
          NeonToast.info(context, "$_otherShortName didn't allow recording");
        }
      case 'REC_ON':
        _recSeconds = 0;
        _recTimer?.cancel();
        _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() => _recSeconds++);
        });
        setState(() => _rec = _Rec.otherRecording);
        HapticFeedback.mediumImpact();
      case 'REC_OFF':
        if (_rec == _Rec.otherRecording) {
          _recTimer?.cancel();
          setState(() => _rec = _Rec.idle);
        }
      case 'REC_STOP':
        if (_rec == _Rec.recording) {
          NeonToast.info(context, '$_otherShortName stopped the recording');
          _stopRecording();
        }
      case 'SAFETY_END':
        // The other phone's safety check found nudity on our camera.
        _safetyEnded = true;
        _safetyTimer?.cancel();
        _endCall();
        final ctx = navigatorKey.currentContext;
        if (ctx != null) {
          NeonToast.error(ctx,
              'Call ended by our safety check. Nudity is not allowed in random calls.');
        }
    }
  }

  void _startSafetyScan() {
    if (_safetyTimer != null ||
        !widget.callSession.isRandomCall ||
        widget.callSession.type != CallType.video) {
      return;
    }
    // First check soon after connecting, then every 8 seconds.
    Future.delayed(const Duration(seconds: 3), _safetyTick);
    _safetyTimer =
        Timer.periodic(const Duration(seconds: 8), (_) => _safetyTick());
  }

  Future<void> _safetyTick() async {
    if (!mounted || _callEnded || _safetyBusy || _callUuid.isEmpty) return;
    final agora = _agora;
    if (agora == null) return;
    _safetyBusy = true;
    File? frame;
    try {
      final dir = await getTemporaryDirectory();
      frame = File('${dir.path}/rc_safety_${_safetyN++ % 2}.jpg');
      if (await frame.exists()) await frame.delete();
      if (!await agora.snapshotRemote(frame.path)) return;
      if (!await frame.exists() || _callEnded) return;
      final verdict = await ApiService()
          .scanCallFrame(callUuid: _callUuid, framePath: frame.path);
      if (verdict == 'rejected' && mounted && !_callEnded) _onSafetyViolation();
    } catch (_) {
      // A failed check never interrupts the call.
    } finally {
      _safetyBusy = false;
      try {
        if (frame != null && await frame.exists()) await frame.delete();
      } catch (_) {}
    }
  }

  Future<void> _onSafetyViolation() async {
    _safetyEnded = true;
    _safetyTimer?.cancel();
    await _agora?.sendCallSignal('SAFETY_END');
    _endCall();
    final ctx = navigatorKey.currentContext;
    if (ctx != null) {
      NeonToast.error(ctx,
          'Call ended for your safety. Nudity was detected on the other camera. They have been reported and suspended from random calls.');
    }
  }

  Future<void> _blockOther() async {
    final otherId = widget.isOutgoing
        ? widget.callSession.receiverId
        : widget.callSession.callerId;
    if (otherId.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF151022),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text('Block $_otherShortName?',
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
        content: Text(
            'The call ends now. You will never be matched with $_otherShortName again, and they cannot call or message you.',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Block',
                  style: TextStyle(color: Color(0xFFFF3B5C), fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final blocked = await ApiService().blockUser(blockedId: otherId);
    _safetyEnded = true; // no "connect again" screen after a block
    _endCall();
    final ctx = navigatorKey.currentContext;
    if (ctx != null) {
      blocked
          ? NeonToast.success(ctx, '$_otherShortName is blocked')
          : NeonToast.error(ctx, 'Could not block. Try again from their profile.');
    }
  }

  Future<void> _askToRecord() async {
    if (_rec != _Rec.idle) return;
    final sent = await _agora?.sendCallSignal('REC_ASK') ?? false;
    if (!mounted) return;
    if (!sent) {
      NeonToast.error(context, "Couldn't ask right now. Try again.");
      return;
    }
    setState(() => _rec = _Rec.asking);
    _askTimer?.cancel();
    _askTimer = Timer(const Duration(seconds: 25), () {
      if (mounted && _rec == _Rec.asking) {
        setState(() => _rec = _Rec.idle);
        NeonToast.info(context, '$_otherShortName didn\'t answer');
      }
    });
  }

  Future<void> _showConsentDialog() async {
    if (_consentOpen) return;
    _consentOpen = true;
    HapticFeedback.mediumImpact();
    bool answered = false;
    final auto = Timer(const Duration(seconds: 20), () {
      if (!answered && mounted) Navigator.of(context, rootNavigator: true).maybePop(false);
    });
    final allow = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1626),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        title: const Row(children: [
          Icon(Icons.fiber_manual_record_rounded, color: Color(0xFFFF3B5C), size: 20),
          SizedBox(width: 8),
          Expanded(
            child: Text('Allow recording?',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
          ),
        ]),
        content: Text(
          '$_otherShortName wants to record this video call (video and voice). '
          'You will see REC while it records, and you can stop it any time.',
          style: TextStyle(color: Colors.white.withValues(alpha: 0.75), height: 1.35),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("Don't allow", style: TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Allow',
                style: TextStyle(color: Color(0xFFFF3B5C), fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    answered = true;
    auto.cancel();
    _consentOpen = false;
    if (_callEnded) return;
    await _agora?.sendCallSignal(allow == true ? 'REC_YES' : 'REC_NO');
  }

  Future<void> _beginRecording() async {
    _askTimer?.cancel();
    final ok = await CallRecorder.start(_agora);
    if (!mounted) return;
    if (!ok || _callEnded) {
      setState(() => _rec = _Rec.idle);
      if (!ok) NeonToast.info(context, 'Recording was not started');
      return;
    }
    await _agora?.sendCallSignal('REC_ON');
    _recSeconds = 0;
    _recTimer?.cancel();
    _recTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _recSeconds++);
    });
    setState(() => _rec = _Rec.recording);
  }

  /// Stops my recording, tells the other side, and saves to the gallery.
  Future<void> _stopRecording({bool notify = true}) async {
    if (_rec != _Rec.recording) return;
    _recTimer?.cancel();
    if (mounted) setState(() => _rec = _Rec.idle);
    if (notify) _agora?.sendCallSignal('REC_OFF');
    final saved = await CallRecorder.stopAndSave();
    final ctx = mounted ? context : null;
    if (ctx != null && ctx.mounted) {
      saved
          ? NeonToast.success(ctx, 'Recording saved to your gallery')
          : NeonToast.error(ctx, "Couldn't save the recording");
    }
  }

  String _fmt(int s) =>
      '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}';

  /// Small "Goreto · Nepali Dating App" mark, shown in random calls (and so in
  /// screenshots and recordings that people share).
  Widget _buildWatermark() {
    return IgnorePointer(
      child: Opacity(
        opacity: 0.9,
        child: Container(
          padding: const EdgeInsets.fromLTRB(5, 5, 10, 5),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Image.asset('assets/images/goreto.png',
                  width: 22, height: 22, cacheWidth: 72),
              const SizedBox(width: 6),
              const Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Goreto',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w900,
                          height: 1.0,
                          shadows: [Shadow(color: Colors.black54, blurRadius: 6)])),
                  SizedBox(height: 2),
                  Text('Nepali Dating App',
                      style: TextStyle(
                          color: Colors.white70,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                          height: 1.0,
                          shadows: [Shadow(color: Colors.black54, blurRadius: 6)])),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Random calls are with strangers: reporting must be one tap away.
  Widget _buildReportChip() {
    return GestureDetector(
      onTap: () {
        final otherId = widget.isOutgoing
            ? widget.callSession.receiverId
            : widget.callSession.callerId;
        ReportUserDialog.show(
          context,
          userId: otherId,
          userName: _otherShortName,
          where: 'Random video call',
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFFF9F43).withValues(alpha: 0.6)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.flag_rounded, color: Color(0xFFFF9F43), size: 15),
            SizedBox(width: 5),
            Text('Report',
                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _buildBlockChip() {
    return GestureDetector(
      onTap: _blockOther,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFFF3B5C).withValues(alpha: 0.6)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.block_rounded, color: Color(0xFFFF3B5C), size: 15),
            SizedBox(width: 5),
            Text('Block',
                style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  Widget _buildRecordChip() {
    const red = Color(0xFFFF3B5C);
    late final String label;
    late final VoidCallback? onTap;
    var live = false;
    switch (_rec) {
      case _Rec.idle:
        label = 'Record';
        onTap = _askToRecord;
      case _Rec.asking:
        label = 'Asking $_otherShortName…';
        onTap = null;
      case _Rec.recording:
        label = 'REC ${_fmt(_recSeconds)}  ·  Stop';
        onTap = () => _stopRecording();
        live = true;
      case _Rec.otherRecording:
        label = '$_otherShortName is recording  ·  Stop';
        onTap = () {
          _agora?.sendCallSignal('REC_STOP');
          NeonToast.info(context, 'Asked to stop recording');
        };
        live = true;
    }
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: live ? red.withValues(alpha: 0.9) : Colors.black.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
              color: live ? Colors.white24 : Colors.white.withValues(alpha: 0.18)),
          boxShadow: live
              ? [BoxShadow(color: red.withValues(alpha: 0.45), blurRadius: 14)]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.fiber_manual_record_rounded,
              size: 13,
              color: live ? Colors.white : red,
            ),
            const SizedBox(width: 6),
            Text(label,
                style: const TextStyle(
                    color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }
  Timer? _incomingStatusTimer;
  StreamSubscription<dynamic>? _statusSub;
  bool _targetOnline = false;

  void _startDurationTimer() {
    if (_callDurationTimer != null) return;
    _startSafetyScan();
    _callDurationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _callDurationSeconds++);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    ScreenAwake.hold(); // screen stays on for the whole call
    _serverCallId = widget.serverCallId;
    _callUuid = widget.callSession.id; // Use the call UUID from session
    _callState =
        widget.isOutgoing ? CallState.outgoing : widget.callSession.state;
    _targetOnline = widget.isOutgoing ? widget.isTargetOnline : true;
    final otherId = widget.isOutgoing
        ? widget.callSession.receiverId
        : widget.callSession.callerId;
    _socket.subscribeStatus(otherId);
    _statusSub = _socket.onOnlineStatus.listen((data) {
      final uid = data['user_id']?.toString();
      if (uid != otherId || !mounted) return;
      setState(() => _targetOnline = data['is_online'] == true);
    });
    _socket.getOnlineStatuses([otherId]).then((statuses) {
      if (!mounted) return;
      setState(() => _targetOnline = statuses[otherId] ?? _targetOnline);
    });
    _initVideoManagerAndCall();
  }

  /// Answered from the notification / lock screen: tell the server right
  /// away, in parallel with starting the video SDK, instead of after it.
  Future<bool>? _earlyAccept;

  Future<void> _initVideoManagerAndCall() async {
    if (!widget.isOutgoing && widget.autoAcceptCall && _serverCallId != null) {
      SoundService().stopIncomingCallRing();
      FCMService.dismissCallNotification();
      _earlyAccept = _signaling.acceptCall(_serverCallId!);
      if (mounted) setState(() => _callState = CallState.connecting);
    }
    // userId: sync from cache
    _currentUserId = UserPrefsCache.instance.userId ??
        (widget.isOutgoing
            ? widget.callSession.callerId
            : widget.callSession.receiverId);

    // userName: try cached profile first, fall back to session data
    final profileName =
        ProfileService.instance.currentProfileNotifier.value?.name;
    _currentUserName = (profileName != null && profileName.isNotEmpty)
        ? profileName
        : (widget.isOutgoing
            ? widget.callSession.callerName
            : widget.callSession.receiverName);

    // Random calls: the server already sends "Random User" when the OTHER
    // person hides their name (privacy_show_name_random_call). This screen
    // used to hide the caller's name based on the viewer's OWN setting.

    // Initialize the manager which hits the backend to find active provider (Zego, Agora, etc)
    final success = await _videoManager.initialize(
      currentUserId: _currentUserId,
      currentUserName: _currentUserName,
    );

    if (mounted) {
      if (!success) {
        setState(() => _callState = CallState.failed);
        _endCall();
        return;
      }

      if (widget.isOutgoing) {
        _startOutgoingCall();
      } else if (widget.autoAcceptCall) {
        _acceptCall();
      } else {
        _startIncomingCall();
      }
    }
  }

  @override
  void dispose() {
    _safetyTimer?.cancel();
    _sigSub?.cancel();
    _askTimer?.cancel();
    _recTimer?.cancel();
    if (_rec == _Rec.recording) CallRecorder.stopAndSave();
    ScreenAwake.release();
    _statusSub?.cancel();
    _socket.unsubscribeStatus(widget.isOutgoing
        ? widget.callSession.receiverId
        : widget.callSession.callerId);
    _callDurationTimer?.cancel();
    _incomingStatusTimer?.cancel();
    _signaling.onCallAccepted = null;
    _signaling.onCallDeclined = null;
    _signaling.onCallEnded = null;
    // If the screen was popped without going through _endCall (e.g. system back),
    // clean up the server-side call record so it doesn't stay ringing.
    if (!_callEnded && _serverCallId != null) {
      _signaling.endCall(_serverCallId!);
    }
    super.dispose();
  }

  void _hapticFeedback() {
    HapticFeedback.mediumImpact();
  }

  // â”€â”€ OUTGOING CALL â”€â”€
  Future<void> _startOutgoingCall() async {
    final isRandom = widget.callSession.isRandomCall;

    setState(() => _callState = CallState.outgoing);
    if (!isRandom) {
      await SoundService().startOutgoingCallRingLoop();
    }

    try {
      if (_serverCallId == null) {
        _callUuid = const Uuid().v4();

        final result = await _signaling.initiateCall(
          receiverId: widget.callSession.receiverId,
          type: widget.callSession.type == CallType.video ? 'video' : 'audio',
          callUuid: _callUuid,
        );

        if (result != null) {
          _serverCallId = result['call_id'];
        } else {}
      }

      if (_serverCallId != null) {
        _setupSignalCallbacks();
        _signaling.startSignalPolling(_serverCallId!);
      }

      // Join the Zego room and render inline (don't navigate away)
      if (mounted && _videoManager.activeProvider != null) {
        await _videoManager.activeProvider!.joinCall(_callUuid);
        // Random calls: both sides already accepted via the handshake dialog,
        // and acceptCall() was sent before navigation, so transition to the
        // connected (video) view immediately instead of waiting for the poll.
        if (isRandom && mounted) {
          setState(() {
            _callState = CallState.connected;
            _startDurationTimer();
          });
        }
      } else {}
    } catch (e) {
      _endCall();
    }
  }

  // â”€â”€ INCOMING CALL â”€â”€
  Future<void> _startIncomingCall() async {
    setState(() => _callState = CallState.incoming);
    SoundService().startIncomingCallRingLoop();
    // Poll every 2 s — auto-dismiss if the caller cancels before user answers
    final id = _serverCallId;
    if (id == null) return;
    _incomingStatusTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final status = await _signaling.checkCallStatus(id);
      if (!mounted) {
        _incomingStatusTimer?.cancel();
        return;
      }
      if (status != null && status != 'ringing' && status != 'accepted') {
        _incomingStatusTimer?.cancel();
        FCMService.dismissCallNotification();
        _endCall();
      }
    });
  }

  // â”€â”€ ACCEPT INCOMING â”€â”€
  Future<void> _acceptCall() async {
    _hapticFeedback();
    SoundService().stopIncomingCallRing();
    // Remove the sticky incoming-call notification immediately on accept —
    // otherwise it lingers over the connected call (it's an ongoing notif).
    FCMService.dismissCallNotification();
    setState(() => _callState = CallState.connecting);

    try {
      if (_serverCallId != null) {
        _setupSignalCallbacks();
        final success = await (_earlyAccept ?? _signaling.acceptCall(_serverCallId!));
        _earlyAccept = null;
        if (!success) {
          if (mounted) {
            NeonToast.error(context, 'Call no longer available');
            _endCall();
          }
          return;
        }
        _signaling.startSignalPolling(_serverCallId!);
      }

      // Use the call_uuid from the session (passed from server via incoming call polling)
      _callUuid = widget.callSession.id;

      if (mounted) {
        if (_videoManager.activeProvider != null) {
          await _videoManager.activeProvider!.joinCall(_callUuid);
          if (mounted) {
            setState(() {
              _callState = CallState.connected;
              _startDurationTimer();
            });
          }
        } else {
          // Provider unavailable — call cannot connect
          NeonToast.error(context, 'Call service unavailable');
          _endCall();
        }
      }
    } catch (e) {
      if (mounted) _endCall();
    }
  }

  Future<void> _declineCall() async {
    _hapticFeedback();
    SoundService().stopIncomingCallRing();
    if (_serverCallId != null) {
      await _signaling.declineCall(_serverCallId!);
    }
    FCMService.dismissCallNotification();
    _endCall();
  }

  void _setupSignalCallbacks() {
    _signaling.onCallAccepted = () {
      SoundService().stopOutgoingCallRing();
      if (mounted) {
        setState(() {
          _callState = CallState.connected;
          _startDurationTimer();
        });
      }
    };

    _signaling.onCallDeclined = () {
      SoundService().stopOutgoingCallRing();
      if (mounted) {
        setState(() => _callState = CallState.declined);
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) _endCall();
        });
      }
    };

    _signaling.onCallEnded = () {
      if (mounted) _endCallByOther();
    };
  }

  void _endCallByOther() {
    _endedByOther = true;
    _endCall(showEnded: true);
  }

  void _endCall({bool showEnded = false}) {
    // Finish and save a running recording before the engine goes away.
    if (_rec == _Rec.recording) {
      _rec = _Rec.idle;
      _recTimer?.cancel();
      CallRecorder.stopAndSave().then((saved) {
        final ctx = navigatorKey.currentContext;
        if (saved && ctx != null) {
          NeonToast.success(ctx, 'Recording saved to your gallery');
        }
      });
    }
    _callEnded = true;
    _safetyTimer?.cancel();
    SoundService().stopOutgoingCallRing();
    SoundService().stopIncomingCallRing();
    _hapticFeedback();
    _cachedCallView = null;
    _callDurationTimer?.cancel();
    if (_serverCallId != null) {
      _signaling.endCall(_serverCallId!);
    }
    _videoManager.activeProvider?.leaveCall();

    // Dismiss the call tray notification so it doesn't persist
    FCMService.dismissCallNotification();

    if (!mounted) return;

    if (showEnded) {
      setState(() => _callState = CallState.ended);
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) _navigateAfterCall();
      });
      return;
    }

    _navigateAfterCall();
  }

  void _navigateAfterCall() {
    if (!mounted) return;
    // For random calls that actually connected, show the post-call profile screen
    if (widget.callSession.isRandomCall &&
        _callDurationSeconds > 0 &&
        !_safetyEnded) {
      final otherUserId = widget.isOutgoing
          ? widget.callSession.receiverId
          : widget.callSession.callerId;
      final otherName = widget.isOutgoing
          ? widget.callSession.receiverName
          : widget.callSession.callerName;
      final otherAvatar = widget.isOutgoing
          ? widget.callSession.receiverAvatar
          : widget.callSession.callerAvatar;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PostCallScreen(
            myUserId: _currentUserId,
            myName: _currentUserName,
            otherUserId: otherUserId,
            otherName: otherName,
            otherAvatar: otherAvatar,
            callDurationSeconds: _callDurationSeconds,
          ),
        ),
      );
    } else {
      Navigator.pop(context, _callDurationSeconds);
    }
  }

  Widget _buildCachedCallView() {
    return _cachedCallView ??= _videoManager.activeProvider!.buildCallView(
      remoteUserId: widget.isOutgoing
          ? widget.callSession.receiverId
          : widget.callSession.callerId,
      remoteUserName: widget.isOutgoing
          ? widget.callSession.receiverName
          : widget.callSession.callerName,
      isVideoCall: widget.callSession.type == CallType.video,
      onCallEnded: () {
        if (mounted) _endCall();
      },
      onProviderError: (errorMsg) {
        _videoManager.reportProviderError(error: errorMsg);
        if (mounted) {
          // Show Zego error code so it's diagnosable, with a friendly prefix.
          final msg = errorMsg.contains('code:')
              ? 'Call failed ($errorMsg). Retry or check your connection.'
              : 'Call connection failed. Please try again.';
          NeonToast.error(context, msg);
          _endCall();
        }
      },
    );
  }

  Widget _buildEndedOverlay(String otherName) {
    final who = _endedByOther ? '$otherName ended the call' : 'Call ended';
    return Container(
      color: const Color(0xFF0A0A0A),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.call_end, color: Colors.red, size: 64),
            const SizedBox(height: 20),
            Text(
              who,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final String otherName = widget.isOutgoing
        ? widget.callSession.receiverName
        : (_hideCallerName && _callState != CallState.connected
            ? 'Stranger'
            : widget.callSession.callerName);
    final String? otherAvatar = widget.isOutgoing
        ? widget.callSession.receiverAvatar
        : (_hideCallerName && _callState != CallState.connected
            ? null
            : widget.callSession.callerAvatar);

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Render the provider's call UI once connected.
          // All providers implement buildCallView() on the interface —
          // no type-checking needed.
          if (_callState == CallState.ended)
            _buildEndedOverlay(otherName)
          else if (_callState == CallState.connected &&
              _videoManager.activeProvider != null)
            // Keep the SDK's button bar above the Android nav bar / iOS home
            // indicator instead of underneath it.
            ColoredBox(
              color: Colors.black,
              child: SafeArea(top: false, child: _buildCachedCallView()),
            )
          else ...[
            // Background Profile Image blurred
            if (otherAvatar != null && otherAvatar.isNotEmpty) ...[
              Opacity(
                opacity: 0.4,
                child: CachedNetworkImage(
                  imageUrl: otherAvatar,
                  fit: BoxFit.cover,
                  errorWidget: (context, url, error) => const SizedBox(),
                ),
              ),
              BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                child: Container(color: Colors.transparent),
              ),
            ] else ...[
              // Subtle gradient if no avatar
              Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0xFF2C0B3E), Color(0xFF0A0A0A)],
                  ),
                ),
              ),
            ],

            SafeArea(
              child: Column(
                children: [
                  const Spacer(flex: 2),

                  // Avatar Circle
                  Container(
                    width: 140,
                    height: 140,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white24, width: 4),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.3),
                          blurRadius: 20,
                          spreadRadius: 5,
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: (otherAvatar != null && otherAvatar.isNotEmpty)
                          ? CachedNetworkImage(
                              imageUrl: otherAvatar,
                              fit: BoxFit.cover,
                              placeholder: (context, url) =>
                                  Container(color: Colors.grey[900]),
                              errorWidget: (context, url, error) => Container(
                                color: Colors.grey[800],
                                child: const Icon(
                                  Icons.person,
                                  size: 70,
                                  color: Colors.white54,
                                ),
                              ),
                            )
                          : Container(
                              color: Colors.grey[800],
                              child: const Icon(
                                Icons.person,
                                size: 70,
                                color: Colors.white54,
                              ),
                            ),
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Name
                  Text(
                    otherName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      shadows: [Shadow(color: Colors.black54, blurRadius: 10)],
                    ),
                  ),

                  const SizedBox(height: 8),

                  // Online indicator. No "Offline" label: someone with the
                  // app closed still gets the call by push and can answer.
                  if (_targetOnline) Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: _targetOnline
                              ? const Color(0xFF22C55E)
                              : Colors.white38,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _targetOnline ? 'Online' : 'Offline',
                        style: TextStyle(
                          color: _targetOnline
                              ? const Color(0xFF22C55E)
                              : Colors.white38,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 10),

                  // Random calls: badge so it is clearly not a friend calling.
                  if (widget.callSession.isRandomCall) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 6),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(colors: [
                          Color(0xFFFF007F),
                          Color(0xFFD946EF),
                          Color(0xFF06B6D4),
                        ]),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: const Text(
                        '🎲  RANDOM VIDEO CALL',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],

                  // Status text
                  Text(
                    _callState == CallState.incoming
                        ? (widget.callSession.isRandomCall
                            ? 'Someone new wants to video chat'
                            : 'Incoming ${widget.callSession.type == CallType.video ? 'video' : 'voice'} call')
                        : _callState == CallState.connecting
                            ? 'Connecting...'
                            : _callState == CallState.declined
                                ? 'Call declined'
                                : (widget.isOutgoing && _targetOnline)
                                    ? 'Ringing...'
                                    : 'Calling...',
                    style: const TextStyle(
                      color: Color(0xCCFFFFFF),
                      fontSize: 18,
                      letterSpacing: 1.2,
                    ),
                  ),

                  const Spacer(flex: 3),

                  if (_callState == CallState.incoming)
                    _buildIncomingCallButtons()
                  else
                    _buildOutgoingCallButtons(),

                  const SizedBox(height: 60),
                ],
              ),
            ),
          ], // End of else ...[

          // Random call: Goreto watermark + record (with the other's consent).
          if (_callState == CallState.connected &&
              widget.callSession.isRandomCall) ...[
            Positioned(
              top: MediaQuery.paddingOf(context).top + 10,
              right: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  _buildWatermark(),
                  if (widget.callSession.type == CallType.video &&
                      _agora != null) ...[
                    const SizedBox(height: 10),
                    Builder(builder: (_) {
                      _ensureSignals();
                      return _buildRecordChip();
                    }),
                  ],
                  const SizedBox(height: 10),
                  _buildReportChip(),
                  const SizedBox(height: 10),
                  _buildBlockChip(),
                ],
              ),
            ),
          ],
        ], // End of Stack children
      ),
    );
  }

  Widget _buildIncomingCallButtons() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        CallRingButton(
          icon: Icons.call_end_rounded,
          label: 'Decline',
          color: const Color(0xFFFF3B30),
          onTap: _declineCall,
        ),
        const SizedBox(width: 64),
        CallRingButton(
          icon: widget.callSession.type == CallType.video
              ? Icons.videocam_rounded
              : Icons.call_rounded,
          label: 'Accept',
          color: const Color(0xFF22C55E),
          onTap: _acceptCall,
        ),
      ],
    );
  }

  Widget _buildOutgoingCallButtons() {
    return CallRingButton(
      icon: Icons.call_end_rounded,
      label: 'End',
      color: const Color(0xFFFF3B30),
      onTap: _endCall,
    );
  }
}
