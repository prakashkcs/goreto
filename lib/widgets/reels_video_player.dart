import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:love_vibe_pro/services/thumbnail_cache.dart';
import 'package:love_vibe_pro/services/reel_video_cache.dart';
import 'package:love_vibe_pro/services/sound_service.dart';

bool _isImageUrl(String url) {
  final lower = url.toLowerCase().split('?').first;
  return lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.png') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.gif');
}

class ReelsVideoPlayer extends StatefulWidget {
  final String videoUrl;
  final String? thumbnailUrl;
  final bool isActive;
  /// When true and isActive is false: initialize the controller in the background
  /// so swipe-to-next feels instant. Does not play.
  final bool preload;
  final VoidCallback? onDoubleTapLike;
  final ValueChanged<VideoPlayerController>? onControllerReady;
  final ValueChanged<VideoPlayerController>? onControllerDisposed;

  const ReelsVideoPlayer({
    super.key,
    required this.videoUrl,
    this.thumbnailUrl,
    this.isActive = true,
    this.preload = false,
    this.onDoubleTapLike,
    this.onControllerReady,
    this.onControllerDisposed,
  });

  @override
  State<ReelsVideoPlayer> createState() => _ReelsVideoPlayerState();
}

class _ReelsVideoPlayerState extends State<ReelsVideoPlayer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  VideoPlayerController? _videoPlayerController;

  // Sound must stop when the reel can't be seen: the app went to the
  // background, or another page was pushed on top (an opaque route turns
  // TickerMode off for the pages under it).
  bool _appInBackground = false;
  bool _coveredByRoute = false;
  bool get _mayPlay => !_appInBackground && !_coveredByRoute;
  bool _isInitializing = false;
  bool _isPausedByUser = false;
  bool _isVideoPlaying = false;
  bool _showPauseOverlay = false;
  bool _showHeartOverlay = false;

  Uint8List? _cachedThumb;
  bool _thumbRequested = false;

  late final AnimationController _heartController;
  late final Animation<double> _heartScale;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _heartController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
    );
    _heartScale = CurvedAnimation(
      parent: _heartController,
      curve: Curves.elasticOut,
    );

    if (widget.isActive) {
      _initializePlayer();
    } else if (widget.preload) {
      _initializePreload();
    }

    if (!_hasNetworkThumb) {
      _cachedThumb = ThumbnailCache.instance.get(widget.videoUrl);
      if (_cachedThumb == null) _fetchThumb();
    }
  }

  bool get _hasNetworkThumb {
    final t = widget.thumbnailUrl?.trim() ?? '';
    return t.isNotEmpty && t.startsWith('http') && _isImageUrl(t);
  }

  Future<void> _fetchThumb() async {
    if (_thumbRequested || widget.videoUrl.isEmpty) return;
    _thumbRequested = true;
    final bytes = await ThumbnailCache.instance.fetch(widget.videoUrl);
    if (mounted && bytes != null) setState(() => _cachedThumb = bytes);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !TickerMode.of(context);
    if (covered == _coveredByRoute) return;
    _coveredByRoute = covered;
    covered ? _pauseForVisibility() : _resumeIfAllowed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bg = state != AppLifecycleState.resumed;
    if (bg == _appInBackground) return;
    _appInBackground = bg;
    bg ? _pauseForVisibility() : _resumeIfAllowed();
  }

  void _pauseForVisibility() {
    final c = _videoPlayerController;
    if (c == null) return;
    try {
      if (c.value.isPlaying) c.pause();
    } catch (_) {}
    if (mounted && _isVideoPlaying) setState(() => _isVideoPlaying = false);
  }

  void _resumeIfAllowed() {
    final c = _videoPlayerController;
    if (!widget.isActive || _isPausedByUser || !_mayPlay || c == null) return;
    try {
      if (c.value.isInitialized && !c.value.isPlaying) {
        c.play();
        if (mounted) setState(() => _isVideoPlaying = true);
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant ReelsVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.videoUrl != widget.videoUrl) {
      _cachedThumb = null;
      _thumbRequested = false;
      _disposeControllers();
      _isPausedByUser = false;
      _isVideoPlaying = false;
      _showPauseOverlay = false;
      if (widget.isActive) {
        _initializePlayer();
      } else if (widget.preload) {
        _initializePreload();
      }
      if (!_hasNetworkThumb) {
        _cachedThumb = ThumbnailCache.instance.get(widget.videoUrl);
        if (_cachedThumb == null) _fetchThumb();
      }
      return;
    }

    if (widget.isActive) {
      if (_videoPlayerController == null ||
          !_videoPlayerController!.value.isInitialized) {
        _initializePlayer();
      } else {
        // Controller was preloaded — play immediately.
        if (!_isPausedByUser && _mayPlay) {
          final c = _videoPlayerController!;
          c.play();
          if (mounted) setState(() => _isVideoPlaying = true);
          widget.onControllerReady?.call(c);
        }
      }
    } else if (widget.preload) {
      if (_videoPlayerController == null) {
        _initializePreload();
      }
    } else {
      _disposeControllers();
      _isPausedByUser = false;
      _isVideoPlaying = false;
      _showPauseOverlay = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _initializePlayer() async {
    if (_isInitializing || widget.videoUrl.isEmpty || !widget.isActive) return;
    _isInitializing = true;
    _disposeControllers();
    try {
      final controller = await _makeController();
      if (!mounted) {
        controller.dispose();
        return;
      }
      _videoPlayerController = controller;

      final thumbUrl = widget.thumbnailUrl?.trim() ?? '';

      // Start the video as soon as it is ready. The thumbnail is fetched
      // alongside but no longer waited for (extracting a frame could hold
      // the video back by a second or more).
      if (_isImageUrl(thumbUrl) && mounted) {
        precacheImage(NetworkImage(thumbUrl), context).catchError((_) {});
      } else if (widget.videoUrl.isNotEmpty && _cachedThumb == null) {
        ThumbnailCache.instance.fetch(widget.videoUrl).then((bytes) {
          if (mounted && bytes != null) setState(() => _cachedThumb = bytes);
        }).catchError((_) {});
      }
      await controller.initialize();

      await Future.wait([controller.setLooping(true), controller.setVolume(1)]);
      if (!widget.isActive || _videoPlayerController != controller || !mounted) return;

      setState(() => _isInitializing = false);

      if (!_isPausedByUser && _mayPlay) {
        await controller.play();
        _isVideoPlaying = true;
      }
      widget.onControllerReady?.call(controller);
      if (mounted) setState(() {});
    } catch (_) {
      _disposeControllers();
    } finally {
      _isInitializing = false;
    }
  }

  /// Plays from the disk cache when the reel was already downloaded
  /// (prefetched while watching the previous one), otherwise streams it.
  Future<VideoPlayerController> _makeController() async {
    final file = await ReelVideoCache.cached(widget.videoUrl);
    if (file != null) return VideoPlayerController.file(file);
    return VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl));
  }

  /// Initialize controller in the background without playing — for the next reel.
  Future<void> _initializePreload() async {
    if (_isInitializing || widget.videoUrl.isEmpty) return;
    _isInitializing = true;
    _disposeControllers();
    try {
      final controller = await _makeController();
      if (!mounted) {
        controller.dispose();
        return;
      }
      _videoPlayerController = controller;
      await controller.initialize();
      await controller.setLooping(true);
      await controller.setVolume(1);
      await controller.pause();

      // Also extract thumbnail while preloading so it's ready when this reel activates.
      final thumbUrl = widget.thumbnailUrl?.trim() ?? '';
      if (_isImageUrl(thumbUrl) && mounted) {
        precacheImage(NetworkImage(thumbUrl), context).catchError((_) {});
      } else if (widget.videoUrl.isNotEmpty) {
        ThumbnailCache.instance.fetch(widget.videoUrl).then((bytes) {
          if (mounted && bytes != null) setState(() => _cachedThumb = bytes);
        }).catchError((_) {});
      }

      if (mounted) setState(() {});
    } catch (_) {
      _disposeControllers();
    } finally {
      _isInitializing = false;
    }
  }

  void _disposeControllers() {
    final c = _videoPlayerController;
    if (c != null) {
      try { c.pause(); } catch (_) {}
      widget.onControllerDisposed?.call(c);
      try { c.dispose(); } catch (_) {}
    }
    _videoPlayerController = null;
    _isVideoPlaying = false;
  }

  Future<void> _togglePlayback() async {
    final c = _videoPlayerController;
    if (c == null || !c.value.isInitialized) return;
    if (c.value.isPlaying) {
      await c.pause();
      _isPausedByUser = true;
      if (mounted) setState(() { _showPauseOverlay = true; _isVideoPlaying = false; });
    } else {
      await c.play();
      _isPausedByUser = false;
      if (mounted) setState(() { _showPauseOverlay = false; _isVideoPlaying = true; });
    }
  }

  Future<void> _handleDoubleTap() async {
    widget.onDoubleTapLike?.call();
    await SoundService().playReact();
    if (!mounted) return;
    setState(() => _showHeartOverlay = true);
    _heartController.forward(from: 0);
    Future.delayed(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _showHeartOverlay = false);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _disposeControllers();
    _heartController.dispose();
    super.dispose();
  }

  bool get _canRenderVideo {
    try {
      return _videoPlayerController != null &&
          _videoPlayerController!.value.isInitialized;
    } catch (_) {
      return false;
    }
  }

  static const _kGradientDecoration = BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xFF0D0D1A), Color(0xFF110820), Color(0xFF000000)],
    ),
  );

  Widget _buildThumbnailLayer() {
    final thumbUrl = widget.thumbnailUrl?.trim() ?? '';
    if (thumbUrl.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: thumbUrl,
        fit: BoxFit.cover,
        fadeInDuration: Duration.zero,
        placeholderFadeInDuration: Duration.zero,
        placeholder: (_, __) => Container(
          decoration: _kGradientDecoration,
          child: const Center(
            child: CircularProgressIndicator(
              color: Color(0xFFD946EF),
              strokeWidth: 2,
            ),
          ),
        ),
        errorWidget: (_, __, ___) => Container(
          decoration: _kGradientDecoration,
          child: const Center(
            child: Icon(Icons.play_circle_outline_rounded,
                color: Colors.white24, size: 56),
          ),
        ),
      );
    }
    if (_cachedThumb != null) {
      return Image.memory(_cachedThumb!, fit: BoxFit.cover, gaplessPlayback: true);
    }
    return Container(
      decoration: _kGradientDecoration,
      child: Center(
        child: _isInitializing
            ? const CircularProgressIndicator(
                color: Color(0xFFD946EF), strokeWidth: 2)
            : const Icon(Icons.play_circle_outline_rounded,
                color: Colors.white24, size: 56),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _togglePlayback,
      onDoubleTap: _handleDoubleTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Layer 1 — black background
          Container(color: Colors.black),

          // Layer 2 — video (behind thumbnail)
          if (_canRenderVideo)
            SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: _videoPlayerController!.value.size.width,
                  height: _videoPlayerController!.value.size.height,
                  child: VideoPlayer(_videoPlayerController!),
                ),
              ),
            ),

          // Layer 3 — thumbnail on TOP of video, hidden only after video plays
          if (!_isVideoPlaying)
            SizedBox.expand(child: _buildThumbnailLayer()),

          // Pause overlay
          if (_showPauseOverlay)
            IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.pause_rounded,
                      color: Colors.white, size: 46),
                ),
              ),
            ),

          // Heart overlay
          if (_showHeartOverlay)
            IgnorePointer(
              child: Center(
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.25, end: 1.3)
                      .animate(_heartScale),
                  child: const Icon(Icons.favorite,
                      color: Color(0xFFFF295C), size: 120),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
