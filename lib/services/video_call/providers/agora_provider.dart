import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import '../beauty_filter.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'video_call_provider.dart';
import '../video_call_manager.dart';

class AgoraProvider implements VideoCallProvider {
  @override
  String get name => 'agora';

  String _appId = '';
  String _appCertificate = '';  // stored in server_secret column
  String _baseUrl = '';
  String _authToken = '';
  String _currentUserId = '';

  /// Agora needs a numeric uid, and the *same* value must be used when minting
  /// the token and when joining -- a mismatch is rejected as an invalid token.
  /// The account id is that value; 0 ("let Agora assign one") can't be used
  /// because the token has to be bound to a concrete uid.
  int get _agoraUid => int.tryParse(_currentUserId) ?? 0;
  String _channelId = '';
  String _serviceType = 'call';
  bool _isInitialized = false;

  // Bridges to the currently-mounted _AgoraCallViewState's real engine calls --
  // registered by the view in initState() and cleared in dispose(), since this
  // provider object outlives any single view instance across rebuilds.
  void Function(bool isMuted)? _micHandler;
  void Function(bool isVideoOff)? _videoHandler;
  VoidCallback? _switchCameraHandler;
  Future<bool> Function()? _startCoHostHandler;
  Future<void> Function()? _stopCoHostHandler;
  bool _coHosting = false;

  /// True while this viewer is on camera as a guest in someone's live.
  bool get isCoHosting => _coHosting;

  /// Live viewer -> guest: turn on camera + mic and appear next to the host.
  Future<bool> startCoHost() async =>
      await (_startCoHostHandler?.call() ?? Future<bool>.value(false));

  /// Guest -> viewer again.
  Future<void> stopCoHost() async => _stopCoHostHandler?.call();

  @override
  Future<void> initialize({
    required Map<String, dynamic> config,
    required String currentUserId,
    required String currentUserName,
  }) async {
    _appId          = config['app_id']?.toString() ?? '';
    _appCertificate = config['server_secret']?.toString() ?? '';
    _currentUserId  = currentUserId;
    _serviceType    = config['service_type']?.toString() ?? 'call';

    final prefs = await SharedPreferences.getInstance();
    _baseUrl    = prefs.getString('api_base_url') ?? 'https://goreto.org/ekloadmin/api/v1/';
    if (!_baseUrl.endsWith('/')) _baseUrl = '$_baseUrl/';
    _authToken  = prefs.getString('app_token') ?? prefs.getString('auth_token') ?? '';

    _isInitialized = _appId.isNotEmpty;
  }

  @override
  Future<void> joinCall(String callId) async {
    _channelId = callId;
  }

  @override
  Future<void> leaveCall() async {}

  @override
  void switchCamera() => _switchCameraHandler?.call();

  @override
  void toggleMic(bool isMuted) => _micHandler?.call(isMuted);

  @override
  void toggleVideo(bool isVideoOff) => _videoHandler?.call(isVideoOff);

  /// Fetch a short-lived RTC token from the PHP backend.
  /// Falls back to empty string (trial / no-certificate mode) on any error.
  Future<String> _fetchToken(String channelName, int uid) async {
    // If no App Certificate configured, Agora runs in trial mode (no token needed)
    if (_appCertificate.isEmpty) return '';
    try {
      final uri = Uri.parse('${_baseUrl}agora_token.php');
      final resp = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $_authToken',
        },
        body: jsonEncode({'channel': channelName, 'uid': uid, 'expire': 86400, 'service_type': _serviceType}),
      ).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data['status'] == 'success') return data['token']?.toString() ?? '';
      }
    } catch (_) {}
    return '';
  }

  @override
  Widget buildCallView({
    required String remoteUserId,
    required String remoteUserName,
    bool isVideoCall = true,
    VoidCallback? onCallEnded,
    void Function(String errorMessage)? onProviderError,
  }) {
    if (!_isInitialized || _appId.isEmpty) {
      return _notConfiguredWidget('Agora not configured.\nCheck Admin → Video Providers.');
    }
    return _AgoraCallView(
      owner: this,
      appId: _appId,
      channelId: _channelId,
      isVideoCall: isVideoCall,
      isAudience: false,
      uid: _agoraUid,
      tokenFetcher: _fetchToken,
      onCallEnded: onCallEnded,
      onProviderError: onProviderError,
    );
  }

  @override
  Widget buildVideoView({
    bool isVideoCall = true,
    VoidCallback? onLeaveCall,
    VoidCallback? onLiveStarted,
    VoidCallback? onProviderError,
    Widget? foreground,
  }) {
    if (!_isInitialized || _appId.isEmpty) {
      return _notConfiguredWidget(
          'Live streaming not configured.\nGo to Admin → Video Providers and enter your Agora App ID.');
    }

    // Determine role: if the channel is live_<userId> and userId == currentUserId → host
    final isHost = _channelId == 'live_$_currentUserId';

    return _AgoraCallView(
      owner: this,
      appId: _appId,
      channelId: _channelId,
      isVideoCall: isVideoCall,
      isAudience: !isHost,
      uid: _agoraUid,
      tokenFetcher: _fetchToken,
      onCallEnded: onLeaveCall,
      // Keep the SDK's own text — the live callback takes no argument, so
      // without this the real reason never reaches the server.
      onProviderError: onProviderError != null
          ? (msg) {
              VideoCallManager().lastProviderError = 'Agora: $msg';
              onProviderError();
            }
          : null,
      onLiveStarted: onLiveStarted,
      foreground: foreground,
      isLiveMode: true,
    );
  }

  Widget _notConfiguredWidget(String msg) {
    return Container(
      color: Colors.black,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off, color: Colors.white38, size: 56),
              const SizedBox(height: 16),
              Text(
                msg,
                style: const TextStyle(color: Colors.white70, fontSize: 16),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Agora call/live view widget ───────────────────────────────────────────────

class _AgoraCallView extends StatefulWidget {
  final AgoraProvider owner;
  final String appId;
  final String channelId;
  final bool isVideoCall;
  final bool isAudience;  // false = broadcaster (host/caller), true = viewer
  final int uid;          // numeric Agora uid; must match the token's uid
  final Future<String> Function(String channel, int uid) tokenFetcher;
  final VoidCallback? onCallEnded;
  final VoidCallback? onLiveStarted;
  final void Function(String)? onProviderError;
  final Widget? foreground;
  // true when rendered via buildVideoView() for the live-room screen, which
  // has its own outer mic/camera/flip bar and a separate close button --
  // this view's internal call-style control bar is only needed for 1:1 calls
  // (buildCallView(), webrtc_call_screen.dart) which have no controls of
  // their own.
  final bool isLiveMode;

  const _AgoraCallView({
    required this.owner,
    required this.appId,
    required this.channelId,
    required this.isVideoCall,
    required this.isAudience,
    required this.uid,
    required this.tokenFetcher,
    this.onCallEnded,
    this.onLiveStarted,
    this.onProviderError,
    this.foreground,
    this.isLiveMode = false,
  });

  @override
  State<_AgoraCallView> createState() => _AgoraCallViewState();
}

class _AgoraCallViewState extends State<_AgoraCallView> {
  RtcEngine? _engine;
  int? _remoteUid;
  bool _localJoined = false;
  bool _micMuted = false;
  bool _videoOff = false;
  bool _switchedCamera = false;
  // Live only: everyone on camera in the room (host and/or guest).
  final List<int> _liveRemotes = [];
  bool _coHosting = false;

  /// The host's uid: the live channel is 'live_<host id>'.
  int? get _hostUid => widget.channelId.startsWith('live_')
      ? int.tryParse(widget.channelId.substring(5))
      : null;

  @override
  void initState() {
    super.initState();
    _initAgora();
    // Let the owning AgoraProvider forward VideoCallProvider interface calls
    // (from the live-room screen's own control buttons) to this view's real
    // engine actions.
    widget.owner._micHandler = _setMic;
    widget.owner._videoHandler = _setVideo;
    widget.owner._switchCameraHandler = _switchCamera;
    widget.owner._startCoHostHandler = _startCoHost;
    widget.owner._stopCoHostHandler = _stopCoHost;
  }

  Future<void> _initAgora() async {
    try {
      final engine = createAgoraRtcEngine();
      _engine = engine;
      await engine.initialize(RtcEngineContext(appId: widget.appId));

      engine.registerEventHandler(RtcEngineEventHandler(
        onJoinChannelSuccess: (_, __) {
          if (!mounted) return;
          setState(() => _localJoined = true);
          widget.onLiveStarted?.call();
        },
        onUserJoined: (_, int uid, __) {
          if (!mounted) return;
          if (widget.isLiveMode) {
            if (!_liveRemotes.contains(uid)) setState(() => _liveRemotes.add(uid));
            return;
          }
          _dropTimer?.cancel(); // they came back
          setState(() => _remoteUid = uid);
        },
        onUserOffline: (_, int uid, UserOfflineReasonType reason) {
          if (!mounted) return;
          if (widget.isLiveMode) {
            setState(() => _liveRemotes.remove(uid));
            // A guest leaving ends nothing. Only the host closing the live
            // sends viewers (and the guest) out of the room.
            if (widget.isAudience &&
                uid == _hostUid &&
                reason == UserOfflineReasonType.userOfflineQuit) {
              widget.onCallEnded?.call();
            }
            return;
          }
          setState(() => _remoteUid = null);
          if (reason != UserOfflineReasonType.userOfflineDropped) {
            widget.onCallEnded?.call();
          } else if (!widget.isLiveMode) {
            // Dropped (app killed, network gone): the call kept "running"
            // forever on this side. Give them a few seconds to come back,
            // then end it.
            _dropTimer?.cancel();
            _dropTimer = Timer(const Duration(seconds: 8), () {
              if (mounted && _remoteUid == null) widget.onCallEnded?.call();
            });
          }
        },
        onError: (ErrorCodeType code, String msg) {
          if (!mounted) return;
          if (code == ErrorCodeType.errInvalidToken ||
              code == ErrorCodeType.errTokenExpired ||
              code == ErrorCodeType.errInvalidAppId) {
            // Agora usually sends an empty msg here, so the code itself is the
            // only thing that says which of the three went wrong — keep it.
            widget.onProviderError?.call(
                'Agora auth error: ${code.name}${msg.isEmpty ? '' : ' — $msg'}');
          }
        },
        onLeaveChannel: (_, __) {
          if (!mounted) return;
          setState(() {
            _localJoined = false;
            _remoteUid = null;
          });
        },
      ));

      final role = widget.isAudience
          ? ClientRoleType.clientRoleAudience
          : ClientRoleType.clientRoleBroadcaster;

      await engine.setClientRole(role: role);

      if (widget.isVideoCall) {
        await engine.enableVideo();
        if (!widget.isAudience) {
          // Beauty filter (Settings: on/off + levels), before the preview.
          await BeautyFilter.load();
          if (!mounted || _engine == null) return;
          await BeautyFilter.applyAgora(engine);
          BeautyFilter.changes.addListener(_onBeautyToggled);
          await engine.startPreview();
        }
      } else {
        await engine.enableAudio();
      }

      // The token is minted for this exact uid, and joinChannel must use the
      // same one -- otherwise Agora rejects it as an invalid token.
      final rtcToken = await widget.tokenFetcher(widget.channelId, widget.uid);

      await engine.joinChannel(
        token: rtcToken,
        channelId: widget.channelId,
        uid: widget.uid,
        options: ChannelMediaOptions(
          clientRoleType: role,
          channelProfile: ChannelProfileType.channelProfileLiveBroadcasting,
          publishCameraTrack: !widget.isAudience && widget.isVideoCall,
          publishMicrophoneTrack: !widget.isAudience,
          autoSubscribeAudio: true,
          autoSubscribeVideo: widget.isVideoCall,
        ),
      );
    } catch (e, st) {
      widget.onProviderError?.call('Agora init error: $e');
    }
  }

  Timer? _dropTimer;

  void _onBeautyToggled() {
    final e = _engine;
    if (mounted && e != null) BeautyFilter.applyAgora(e);
  }

  @override
  void dispose() {
    _dropTimer?.cancel();
    // Detach before release() so a toggle can never reach a released engine.
    BeautyFilter.changes.removeListener(_onBeautyToggled);
    // Unregister so the provider never calls back into a disposed State.
    if (identical(widget.owner._micHandler, _setMic)) widget.owner._micHandler = null;
    if (identical(widget.owner._videoHandler, _setVideo)) widget.owner._videoHandler = null;
    if (identical(widget.owner._switchCameraHandler, _switchCamera)) {
      widget.owner._switchCameraHandler = null;
    }
    if (identical(widget.owner._startCoHostHandler, _startCoHost)) {
      widget.owner._startCoHostHandler = null;
      widget.owner._stopCoHostHandler = null;
      widget.owner._coHosting = false;
    }
    final engine = _engine;
    _engine = null;
    engine?.leaveChannel();
    engine?.release();
    super.dispose();
  }

  void _toggleMic() => _setMic(!_micMuted);
  void _toggleVideo() => _setVideo(!_videoOff);

  void _setMic(bool isMuted) {
    if (!mounted) return;
    setState(() => _micMuted = isMuted);
    _engine?.muteLocalAudioStream(isMuted);
  }

  void _setVideo(bool isOff) {
    if (!mounted) return;
    setState(() => _videoOff = isOff);
    _engine?.muteLocalVideoStream(isOff);
  }

  /// Own camera view. With a Flutter texture the plugin mirrors the local
  /// view unless told otherwise, so the back camera came out flipped (left
  /// and right swapped). Mirror only the front camera, like a mirror.
  VideoCanvas _localCanvas() => VideoCanvas(
        uid: 0,
        mirrorMode: _switchedCamera
            ? VideoMirrorModeType.videoMirrorModeDisabled
            : VideoMirrorModeType.videoMirrorModeEnabled,
      );

  void _switchCamera() {
    if (!mounted) return;
    setState(() => _switchedCamera = !_switchedCamera);
    _engine?.switchCamera();
  }

  /// Viewer -> guest: become a broadcaster and publish camera + mic.
  /// The live token already allows publishing, so no new token is needed.
  Future<bool> _startCoHost() async {
    final e = _engine;
    if (e == null || !_localJoined || !widget.isAudience) return false;
    if (_coHosting) return true;
    try {
      await e.setClientRole(role: ClientRoleType.clientRoleBroadcaster);
      await BeautyFilter.load();
      if (_engine == null) return false;
      await BeautyFilter.applyAgora(e);
      BeautyFilter.changes.removeListener(_onBeautyToggled);
      BeautyFilter.changes.addListener(_onBeautyToggled);
      await e.startPreview();
      await e.muteLocalAudioStream(false);
      await e.muteLocalVideoStream(false);
      await e.updateChannelMediaOptions(const ChannelMediaOptions(
        clientRoleType: ClientRoleType.clientRoleBroadcaster,
        publishCameraTrack: true,
        publishMicrophoneTrack: true,
      ));
      if (!mounted) return false;
      setState(() {
        _coHosting = true;
        _micMuted = false;
        _videoOff = false;
      });
      widget.owner._coHosting = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Guest -> viewer: stop publishing and go back to watching.
  Future<void> _stopCoHost() async {
    final e = _engine;
    if (e == null || !_coHosting) return;
    try {
      await e.updateChannelMediaOptions(const ChannelMediaOptions(
        clientRoleType: ClientRoleType.clientRoleAudience,
        publishCameraTrack: false,
        publishMicrophoneTrack: false,
      ));
      await e.setClientRole(role: ClientRoleType.clientRoleAudience);
      await e.stopPreview();
    } catch (_) {}
    BeautyFilter.changes.removeListener(_onBeautyToggled);
    widget.owner._coHosting = false;
    if (mounted) setState(() => _coHosting = false);
  }

  Widget _localTile() {
    final e = _engine;
    if (e == null || !_localJoined) return Container(color: Colors.black);
    if (_videoOff) {
      return Container(
        color: Colors.black,
        child: const Center(
          child: Icon(Icons.videocam_off, color: Colors.white38, size: 44),
        ),
      );
    }
    return AgoraVideoView(
      controller: VideoViewController(
        rtcEngine: e,
        canvas: _localCanvas(),
        useFlutterTexture: true,
      ),
    );
  }

  Widget _remoteTile(int uid) {
    final e = _engine;
    if (e == null) return Container(color: Colors.black);
    return AgoraVideoView(
      key: ValueKey('remote_$uid'),
      controller: VideoViewController.remote(
        rtcEngine: e,
        canvas: VideoCanvas(uid: uid),
        connection: RtcConnection(channelId: widget.channelId),
        useFlutterTexture: true,
      ),
    );
  }

  Widget _waitingForHost() => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Colors.white38),
            SizedBox(height: 14),
            Text('Waiting for host...', style: TextStyle(color: Colors.white54)),
          ],
        ),
      );

  /// Live room: the host full screen; once a guest is on, host and guest
  /// side by side near the top, so the chat below never covers a face.
  Widget _buildLive(BuildContext context) {
    final hostUid = _hostUid;
    Widget main;
    Widget? guest;
    if (!widget.isAudience) {
      main = _localTile();
      if (_liveRemotes.isNotEmpty) guest = _remoteTile(_liveRemotes.first);
    } else {
      final hostOn = hostUid != null && _liveRemotes.contains(hostUid);
      main = hostOn ? _remoteTile(hostUid) : _waitingForHost();
      if (_coHosting) {
        guest = _localTile();
      } else {
        final others = _liveRemotes.where((u) => u != hostUid);
        if (others.isNotEmpty) guest = _remoteTile(others.first);
      }
    }

    if (guest == null) {
      return Stack(fit: StackFit.expand, children: [
        Container(color: Colors.black),
        main,
        if (widget.foreground != null) widget.foreground!,
      ]);
    }

    final top = MediaQuery.paddingOf(context).top + 64;
    return LayoutBuilder(builder: (context, c) {
      final tileW = (c.maxWidth - 3) / 2;
      final tileH = tileW * 4 / 3;
      return Stack(fit: StackFit.expand, children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1A0530), Color(0xFF0D0B14), Colors.black],
            ),
          ),
        ),
        Positioned(
          top: top,
          left: 0,
          right: 0,
          height: tileH,
          child: Row(children: [
            Expanded(child: _tileFrame(main, 'HOST', const Color(0xFFFF2D55))),
            const SizedBox(width: 3),
            Expanded(child: _tileFrame(guest!, 'GUEST', const Color(0xFFBF5AF2))),
          ]),
        ),
        if (widget.foreground != null) widget.foreground!,
      ]);
    });
  }

  Widget _tileFrame(Widget video, String label, Color color) {
    return ClipRect(
      child: Stack(fit: StackFit.expand, children: [
        Container(color: Colors.black),
        video,
        Positioned(
          left: 8,
          bottom: 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(8),
              boxShadow: [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8)],
            ),
            child: Text(label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6)),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLiveMode) return _buildLive(context);
    // Live streaming, not a 1:1 call: the host IS the broadcast, so their own
    // camera is the full-screen main content -- never a tiny corner preview.
    // A remote feed only exists once a co-host actually joins, at which point
    // it takes the main spot and the host's own camera becomes the small
    // preview instead (same convention as Zego's prebuilt live UI).
    final hasCoHost = _remoteUid != null && widget.isVideoCall;
    final showLocalFullScreen =
        !widget.isAudience && widget.isVideoCall && !hasCoHost;

    return Stack(
      fit: StackFit.expand,
      children: [
        // Main content: co-host's feed once one joins, otherwise the host's
        // own camera (broadcaster) or a waiting message (audience).
        if (hasCoHost)
          AgoraVideoView(
            controller: VideoViewController.remote(
              rtcEngine: _engine!,
              canvas: VideoCanvas(uid: _remoteUid),
              connection: RtcConnection(channelId: widget.channelId),
              // Flutter texture, not a native view: a native video surface
              // was drawn over the call buttons once the other person joined.
              useFlutterTexture: true,
            ),
          )
        else if (showLocalFullScreen)
          _localJoined
              ? (_videoOff
                  // muteLocalVideoStream() only stops what's SENT to remote
                  // viewers -- the local capture keeps running, so without this
                  // the host's own full-screen preview would look unchanged
                  // when they tap "Camera off", making the button look broken.
                  ? Container(
                      color: Colors.black,
                      child: const Center(
                        child: Icon(Icons.videocam_off,
                            color: Colors.white38, size: 56),
                      ),
                    )
                  : AgoraVideoView(
                      controller: VideoViewController(
                        rtcEngine: _engine!,
                        canvas: _localCanvas(),
                        useFlutterTexture: true,
                      ),
                    ))
              : Container(color: Colors.black)
        else if (widget.isAudience)
          const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: Colors.white38),
                SizedBox(height: 14),
                Text('Waiting for host...', style: TextStyle(color: Colors.white54)),
              ],
            ),
          )
        else
          Container(color: Colors.black),

        // Host's own camera as a small corner preview -- only needed once a
        // co-host is on screen and occupying the main area instead.
        if (!widget.isAudience && widget.isVideoCall && hasCoHost && _engine != null)
          Positioned(
            top: 60,
            left: 16,
            width: 110,
            height: 150,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: _localJoined
                  ? (_videoOff
                      ? Container(
                          color: Colors.black54,
                          child: const Center(
                            child: Icon(Icons.videocam_off,
                                color: Colors.white38, size: 28),
                          ),
                        )
                      : AgoraVideoView(
                          controller: VideoViewController(
                            rtcEngine: _engine!,
                            canvas: _localCanvas(),
                            useFlutterTexture: true,
                          ),
                        ))
                  : Container(
                      color: Colors.black54,
                      child: const Center(
                        child: CircularProgressIndicator(
                          color: Colors.white38, strokeWidth: 2),
                      ),
                    ),
            ),
          ),

        // Foreground overlay (chat, gifts, etc.)
        if (widget.foreground != null) widget.foreground!,

        // Controls bar (broadcaster only, and only for 1:1 calls -- the
        // live-room screen renders its own outer mic/camera/flip bar plus a
        // separate close button, so this would just be a redundant, call-
        // styled duplicate there).
        if (!widget.isAudience && !widget.isLiveMode)
          Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _ControlBtn(
                  icon: _micMuted ? Icons.mic_off : Icons.mic,
                  color: _micMuted ? Colors.red : Colors.white24,
                  onTap: _toggleMic,
                ),
                const SizedBox(width: 20),
                _ControlBtn(
                  icon: Icons.call_end,
                  color: Colors.red,
                  onTap: () => widget.onCallEnded?.call(),
                  size: 64,
                ),
                if (widget.isVideoCall) ...[
                  const SizedBox(width: 20),
                  _ControlBtn(
                    icon: _videoOff ? Icons.videocam_off : Icons.videocam,
                    color: _videoOff ? Colors.red : Colors.white24,
                    onTap: _toggleVideo,
                  ),
                  const SizedBox(width: 20),
                  _ControlBtn(
                    icon: Icons.flip_camera_ios,
                    color: Colors.white24,
                    onTap: _switchCamera,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _ControlBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double size;

  const _ControlBtn({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 52,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, color: Colors.white, size: size * 0.45),
      ),
    );
  }
}
