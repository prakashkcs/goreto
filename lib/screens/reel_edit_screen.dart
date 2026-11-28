import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'package:love_vibe_pro/camera_fx/clip_sequence_player.dart';
import 'package:love_vibe_pro/camera_fx/face_tracker.dart';
import 'package:love_vibe_pro/camera_fx/stickers.dart';
import 'package:love_vibe_pro/camera_fx/fx_view.dart';
import 'package:love_vibe_pro/camera_fx/lut_filters.dart';
import 'package:love_vibe_pro/screens/publish_post_screen.dart';
import 'package:love_vibe_pro/services/fast_audio_source.dart';

/// One recorded reel clip. [musicFromMs] = where in the chosen song this clip
/// starts (negative when the music began after the clip did).
class ReelClip {
  final String path;
  final int durMs;
  final int musicFromMs;
  final int cursorBeforeMs; // song position before this clip (for undo)
  const ReelClip(this.path, this.durMs, this.musicFromMs, this.cursorBeforeMs);
}

/// After recording: add text and emoji stickers on top of the reel, then go
/// to the post screen. Layers are rendered to one transparent PNG that the
/// server places over the video.
class ReelEditScreen extends StatefulWidget {
  final List<ReelClip> clips;
  final FxSettings? fx;
  final String? soundName;
  final int? soundId;
  final String? soundUrl;
  final String? stickerId; // face sticker, baked in by the server
  final FaceProfile? faceProfile;

  const ReelEditScreen({
    super.key,
    required this.clips,
    this.fx,
    this.soundName,
    this.soundId,
    this.soundUrl,
    this.stickerId,
    this.faceProfile,
  });

  @override
  State<ReelEditScreen> createState() => _ReelEditScreenState();
}

class _Layer {
  String text;
  final bool emoji;
  int style; // text: 0 plain, 1 box, 2 neon, 3 outline
  Color color;
  Offset pos = const Offset(0.5, 0.42); // centre, 0..1 of the video box
  double scale;
  double rotation = 0;

  _Layer({
    required this.text,
    this.emoji = false,
    this.style = 0,
    this.color = Colors.white,
    this.scale = 1,
  });
}

class _ReelEditScreenState extends State<ReelEditScreen> with WidgetsBindingObserver {
  static const _pink = Color(0xFFFF007F);
  static const _purple = Color(0xFFD946EF);
  static const _cyan = Color(0xFF06B6D4);

  static const _palette = [
    Colors.white, Colors.black, Color(0xFFFF007F), Color(0xFFD946EF), Color(0xFF06B6D4),
    Color(0xFFFFD60A), Color(0xFFFF6B35), Color(0xFF22C55E), Color(0xFF3B82F6), Color(0xFFFF3B30),
  ];
  static const _emojis = [
    '😂', '😍', '🥰', '😎', '🤩', '😘', '🥺', '😭', '🔥', '💯', '✨', '💖',
    '❤️', '💔', '💕', '👑', '🌸', '🌈', '⭐', '🎉', '🎶', '💃', '🕺', '👀',
    '😜', '🤪', '😇', '😈', '🤯', '🥳', '😴', '🤔', '👍', '🙏', '👏', '💪',
    '🍕', '🍔', '☕', '🍿', '🎂', '🌙', '☀️', '⚡', '💥', '💫', '🦋', '🐶',
  ];

  final GlobalKey _layerKey = GlobalKey();
  final GlobalKey _videoKey = GlobalKey();
  final FaceTracker _tracker = FaceTracker();
  FaceAnchors? _face;
  final List<_Layer> _layers = [];
  final AudioPlayer _music = AudioPlayer();

  // gesture state
  _Layer? _active;
  double _baseScale = 1, _baseRot = 0;
  bool _overTrash = false;
  bool _exporting = false;

  // text editor
  _Layer? _editing;
  bool _editingIsNew = false;
  final TextEditingController _textCtrl = TextEditingController();

  bool get _hasSound => widget.soundUrl != null && widget.soundUrl!.startsWith('http');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.stickerId != null) {
      // Follow the face in the playback so the effect shows here too.
      _tracker.startSnapshots(_videoKey, (f) {
        if (mounted) setState(() => _face = f);
      });
    }
    if (_hasSound) {
      FastAudio.source(widget.soundUrl!).then((src) async {
        try {
          await _music.setReleaseMode(ReleaseMode.stop);
          await _music.setSource(src).timeout(const Duration(seconds: 8));
          _restartMusic();
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tracker.close();
    _music.dispose();
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Nearby alert / call / app switch: the song must not keep playing.
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _music.pause();
    }
  }

  /// Preview the song in sync with the clips (each loop starts clip 1).
  Future<void> _restartMusic() async {
    if (!_hasSound) return;
    final from = widget.clips.first.musicFromMs;
    try {
      // Bounded: audioplayers can wait 30 s for a seek some phones never confirm.
      await _music.seek(Duration(milliseconds: math.max(0, from))).timeout(const Duration(milliseconds: 700));
    } catch (_) {}
    try {
      if (from < 0) await Future.delayed(Duration(milliseconds: -from));
      if (!mounted || WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      await _music.resume().timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  // ── layers ───────────────────────────────────────────────────────────────

  void _addText() {
    final l = _Layer(text: '', style: 1, color: Colors.white);
    _textCtrl.text = '';
    setState(() {
      _editing = l;
      _editingIsNew = true;
    });
  }

  void _editText(_Layer l) {
    _textCtrl.text = l.text;
    setState(() {
      _editing = l;
      _editingIsNew = false;
    });
  }

  void _finishText() {
    final l = _editing;
    if (l == null) return;
    final t = _textCtrl.text.trim();
    setState(() {
      if (t.isEmpty) {
        _layers.remove(l);
      } else {
        l.text = t;
        if (_editingIsNew) _layers.add(l);
      }
      _editing = null;
    });
  }

  Future<void> _addEmoji() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xF2120C1C),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 8),
          child: GridView.count(
            shrinkWrap: true,
            crossAxisCount: 8,
            children: [
              for (final e in _emojis)
                GestureDetector(
                  onTap: () => Navigator.pop(ctx, e),
                  child: Center(child: Text(e, style: const TextStyle(fontSize: 30))),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    HapticFeedback.selectionClick();
    setState(() => _layers.add(_Layer(text: picked, emoji: true, scale: 1.6)));
  }

  Widget _renderLayer(_Layer l) {
    if (l.emoji) {
      return Text(l.text, style: const TextStyle(fontSize: 56));
    }
    const base = TextStyle(fontSize: 30, fontWeight: FontWeight.w800, height: 1.15);
    switch (l.style) {
      case 1: // box
        final dark = l.color.computeLuminance() > 0.6;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(color: l.color, borderRadius: BorderRadius.circular(10)),
          child: Text(l.text,
              textAlign: TextAlign.center,
              style: base.copyWith(color: dark ? Colors.black : Colors.white)),
        );
      case 2: // neon
        return Text(l.text,
            textAlign: TextAlign.center,
            style: base.copyWith(color: Colors.white, shadows: [
              Shadow(color: l.color, blurRadius: 6),
              Shadow(color: l.color, blurRadius: 16),
              Shadow(color: l.color, blurRadius: 32),
            ]));
      case 3: // outline
        return Stack(children: [
          Text(l.text,
              textAlign: TextAlign.center,
              style: base.copyWith(
                  foreground: Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = 6
                    ..color = Colors.black)),
          Text(l.text, textAlign: TextAlign.center, style: base.copyWith(color: l.color)),
        ]);
      default: // plain
        return Text(l.text,
            textAlign: TextAlign.center,
            style: base.copyWith(
                color: l.color, shadows: const [Shadow(color: Colors.black54, blurRadius: 8)]));
    }
  }

  // ── export ───────────────────────────────────────────────────────────────

  Future<void> _next() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _active = null;
    });
    String? overlayPath;
    try {
      if (_layers.isNotEmpty) {
        await Future.delayed(const Duration(milliseconds: 30)); // let the frame settle
        final boundary = _layerKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
        if (boundary != null) {
          final ratio = 1080 / boundary.size.width;
          final img = await boundary.toImage(pixelRatio: ratio);
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          if (png != null) {
            final dir = await getTemporaryDirectory();
            final f = File('${dir.path}/reel_overlay_${DateTime.now().millisecondsSinceEpoch}.png');
            await f.writeAsBytes(png.buffer.asUint8List(), flush: true);
            overlayPath = f.path;
          }
        }
      }
    } catch (_) {}
    String? stickerPath, stickerMeta;
    if (widget.stickerId != null) {
      try {
        final r = await renderStickerSprite(widget.stickerId!, widget.faceProfile ?? FaceProfile());
        stickerPath = r.$1;
        stickerMeta = r.$2;
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() => _exporting = false);
    await _music.pause();
    final clips = widget.clips;
    final meta = jsonEncode([for (final c in clips) {'from': c.musicFromMs, 'dur': c.durMs}]);
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PublishPostScreen(
          mediaType: 'reel',
          mediaPath: clips.first.path,
          extraClips: [for (final c in clips.skip(1)) c.path],
          clipsMeta: meta,
          overlayPath: overlayPath,
          stickerPath: stickerPath,
          stickerMeta: stickerMeta,
          soundName: widget.soundName,
          soundId: widget.soundId,
          fx: widget.fx,
          soundOffsetMs: widget.soundId != null ? math.max(0, -clips.first.musicFromMs) : null,
        ),
      ),
    );
    if (mounted) _restartMusic();
  }

  // ── UI ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).padding;
    return Scaffold(
      backgroundColor: Colors.black,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          Positioned.fill(
            child: ClipSequencePlayer(
              paths: [for (final c in widget.clips) c.path],
              muted: _hasSound,
              onLoop: _restartMusic,
              builder: (ctx, video, aspect) => Center(
                child: AspectRatio(
                  aspectRatio: aspect,
                  child: LayoutBuilder(builder: (ctx, box) {
                    final size = Size(box.maxWidth, box.maxHeight);
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        RepaintBoundary(
                          key: _videoKey,
                          child: FxView(fx: widget.fx ?? FxSettings.none, child: video),
                        ),
                        if (widget.stickerId != null)
                          IgnorePointer(child: CustomPaint(painter: FaceStickerPainter(widget.stickerId, _face))),
                        // Only the layers go into the exported PNG.
                        RepaintBoundary(
                          key: _layerKey,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [for (final l in _layers) _positioned(l, size)],
                          ),
                        ),
                      ],
                    );
                  }),
                ),
              ),
            ),
          ),

          // Top bar
          Positioned(
            top: pad.top + 8,
            left: 12,
            right: 12,
            child: Row(
              children: [
                _circleBtn(Icons.arrow_back_ios_new_rounded, () => Navigator.pop(context)),
                const Spacer(),
                if (widget.soundName != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                        color: Colors.black54, borderRadius: BorderRadius.circular(16)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.music_note_rounded, color: _pink, size: 15),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: Text(widget.soundName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Colors.white, fontSize: 12)),
                      ),
                    ]),
                  ),
                const Spacer(),
                const SizedBox(width: 40),
              ],
            ),
          ),

          // Right tools
          Positioned(
            right: 12,
            top: pad.top + 70,
            child: Column(
              children: [
                _tool(Icons.text_fields_rounded, 'Text', _addText),
                const SizedBox(height: 16),
                _tool(Icons.emoji_emotions_rounded, 'Stickers', _addEmoji),
              ],
            ),
          ),

          // Trash while dragging
          if (_active != null)
            Positioned(
              bottom: pad.bottom + 40,
              left: 0,
              right: 0,
              child: Center(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: _overTrash ? 72 : 58,
                  height: _overTrash ? 72 : 58,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _overTrash ? const Color(0xFFFF3B30) : Colors.black54,
                    border: Border.all(color: Colors.white54),
                  ),
                  child: const Icon(Icons.delete_rounded, color: Colors.white, size: 28),
                ),
              ),
            ),

          // Next
          if (_active == null && _editing == null)
            Positioned(
              right: 16,
              bottom: pad.bottom + 20,
              child: GestureDetector(
                onTap: _next,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 13),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [_pink, _purple]),
                    borderRadius: BorderRadius.circular(26),
                    boxShadow: [BoxShadow(color: _pink.withValues(alpha: 0.45), blurRadius: 16)],
                  ),
                  child: _exporting
                      ? const SizedBox(
                          width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
                      : const Row(mainAxisSize: MainAxisSize.min, children: [
                          Text('Next', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
                          SizedBox(width: 6),
                          Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 18),
                        ]),
                ),
              ),
            ),

          if (_editing != null) _buildTextEditor(pad),
        ],
      ),
    );
  }

  Widget _positioned(_Layer l, Size box) {
    return Positioned(
      left: l.pos.dx * box.width,
      top: l.pos.dy * box.height,
      child: FractionalTranslation(
        translation: const Offset(-0.5, -0.5),
        child: GestureDetector(
          onTap: l.emoji ? null : () => _editText(l),
          onScaleStart: (_) {
            setState(() => _active = l);
            _baseScale = l.scale;
            _baseRot = l.rotation;
            // bring to front
            _layers.remove(l);
            _layers.add(l);
          },
          onScaleUpdate: (d) {
            final screenH = MediaQuery.of(context).size.height;
            setState(() {
              l.pos = Offset(
                (l.pos.dx + d.focalPointDelta.dx / box.width).clamp(0.0, 1.0),
                (l.pos.dy + d.focalPointDelta.dy / box.height).clamp(0.0, 1.0),
              );
              l.scale = (_baseScale * d.scale).clamp(0.4, 6.0);
              l.rotation = _baseRot + d.rotation;
              _overTrash = d.focalPoint.dy > screenH - MediaQuery.of(context).padding.bottom - 120;
            });
          },
          onScaleEnd: (_) {
            setState(() {
              if (_overTrash) {
                _layers.remove(l);
                HapticFeedback.mediumImpact();
              }
              _overTrash = false;
              _active = null;
            });
          },
          child: Transform.rotate(
            angle: l.rotation,
            child: Transform.scale(scale: l.scale, child: _renderLayer(l)),
          ),
        ),
      ),
    );
  }

  Widget _buildTextEditor(EdgeInsets pad) {
    final l = _editing!;
    const styles = [('Aa', 0), ('Box', 1), ('Neon', 2), ('Outline', 3)];
    return Positioned.fill(
      child: GestureDetector(
        onTap: _finishText,
        child: Container(
          color: Colors.black.withValues(alpha: 0.6),
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Row(
                    children: [
                      for (final s in styles)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => setState(() => l.style = s.$2),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(16),
                                gradient: l.style == s.$2 ? const LinearGradient(colors: [_pink, _purple]) : null,
                                color: l.style == s.$2 ? null : Colors.white12,
                              ),
                              child: Text(s.$1,
                                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                            ),
                          ),
                        ),
                      const Spacer(),
                      TextButton(
                        onPressed: _finishText,
                        child: const Text('Done',
                            style: TextStyle(color: _cyan, fontWeight: FontWeight.w900, fontSize: 15)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: GestureDetector(
                        onTap: () {}, // keep taps on the field from closing
                        child: IntrinsicWidth(
                          child: TextField(
                            controller: _textCtrl,
                            autofocus: true,
                            maxLines: null,
                            textAlign: TextAlign.center,
                            cursorColor: _pink,
                            onChanged: (v) => setState(() => l.text = v),
                            style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              hintText: 'Type something',
                              hintStyle: TextStyle(color: Colors.white38),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: 44,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      for (final c in _palette)
                        GestureDetector(
                          onTap: () => setState(() => l.color = c),
                          child: Container(
                            width: 32,
                            height: 32,
                            margin: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                            decoration: BoxDecoration(
                              color: c,
                              shape: BoxShape.circle,
                              border: Border.all(color: l.color == c ? Colors.white : Colors.white38, width: l.color == c ? 3 : 1.5),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                SizedBox(height: MediaQuery.of(context).viewInsets.bottom + 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tool(IconData icon, String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Column(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: Colors.black45,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24),
          ),
          child: Icon(icon, color: Colors.white, size: 24),
        ),
        const SizedBox(height: 4),
        Text(label,
            style: const TextStyle(
                color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700,
                shadows: [Shadow(color: Colors.black87, blurRadius: 6)])),
      ]),
    );
  }

  Widget _circleBtn(IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 40,
          height: 40,
          decoration: const BoxDecoration(color: Colors.black45, shape: BoxShape.circle),
          child: Icon(icon, color: Colors.white, size: 18),
        ),
      );
}
