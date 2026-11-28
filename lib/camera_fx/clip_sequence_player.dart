import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

/// Plays recorded reel clips back to back, looping, like one video.
/// [onLoop] fires each time playback starts again from the first clip.
class ClipSequencePlayer extends StatefulWidget {
  final List<String> paths;
  final bool muted;
  final VoidCallback? onLoop;
  final Widget Function(BuildContext context, Widget video, double aspect) builder;

  const ClipSequencePlayer({
    super.key,
    required this.paths,
    required this.builder,
    this.muted = false,
    this.onLoop,
  });

  @override
  State<ClipSequencePlayer> createState() => _ClipSequencePlayerState();
}

class _ClipSequencePlayerState extends State<ClipSequencePlayer> with WidgetsBindingObserver {
  final List<VideoPlayerController> _ctrls = [];
  int _index = 0;
  bool _ready = false;
  bool _advancing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_ready || _ctrls.isEmpty) return;
    final c = _ctrls[_index];
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      c.pause();
    } else if (state == AppLifecycleState.resumed) {
      c.play();
    }
  }

  Future<void> _init() async {
    for (final p in widget.paths) {
      final c = VideoPlayerController.file(File(p));
      try {
        await c.initialize();
        await c.setVolume(widget.muted ? 0 : 1);
        c.addListener(() => _onTick(c));
        _ctrls.add(c);
      } catch (_) {
        await c.dispose();
      }
    }
    if (!mounted || _ctrls.isEmpty) return;
    setState(() => _ready = true);
    widget.onLoop?.call();
    await _ctrls.first.play();
  }

  void _onTick(VideoPlayerController c) {
    if (_advancing || !_ready || _ctrls.indexOf(c) != _index) return;
    final v = c.value;
    if (v.isInitialized && v.duration > Duration.zero &&
        v.position >= v.duration - const Duration(milliseconds: 60) && !v.isPlaying) {
      _advance();
    }
  }

  Future<void> _advance() async {
    _advancing = true;
    final next = (_index + 1) % _ctrls.length;
    try {
      await _ctrls[next].seekTo(Duration.zero);
      if (!mounted) return;
      setState(() => _index = next);
      if (next == 0) widget.onLoop?.call();
      await _ctrls[next].play();
    } finally {
      _advancing = false;
    }
  }

  @override
  void didUpdateWidget(covariant ClipSequencePlayer old) {
    super.didUpdateWidget(old);
    if (old.muted != widget.muted) {
      for (final c in _ctrls) {
        c.setVolume(widget.muted ? 0 : 1);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    for (final c in _ctrls) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFFFF007F)));
    }
    final c = _ctrls[_index];
    final aspect = c.value.aspectRatio > 0 ? c.value.aspectRatio : 9 / 16;
    return widget.builder(context, VideoPlayer(c), aspect);
  }
}
