import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart' show GlobalKey;
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// Face points used to place stickers, normalized to 0..1 in the upright
/// image as the user sees it (front camera mirrored like the preview).
class FaceAnchors {
  final Offset eyeA; // eye on the left of the screen
  final Offset eyeB; // eye on the right of the screen
  final Offset nose;
  final Offset mouth;
  final Offset cheekA;
  final Offset cheekB;
  final Rect box;

  const FaceAnchors({
    required this.eyeA,
    required this.eyeB,
    required this.nose,
    required this.mouth,
    required this.cheekA,
    required this.cheekB,
    required this.box,
  });

  /// Smooth movement between frames (t = weight of the new frame).
  FaceAnchors lerpTo(FaceAnchors n, double t) => FaceAnchors(
        eyeA: Offset.lerp(eyeA, n.eyeA, t)!,
        eyeB: Offset.lerp(eyeB, n.eyeB, t)!,
        nose: Offset.lerp(nose, n.nose, t)!,
        mouth: Offset.lerp(mouth, n.mouth, t)!,
        cheekA: Offset.lerp(cheekA, n.cheekA, t)!,
        cheekB: Offset.lerp(cheekB, n.cheekB, t)!,
        box: Rect.lerp(box, n.box, t)!,
      );

  /// Pixel geometry for a canvas of [size].
  FaceGeom inSize(Size size) {
    Offset p(Offset o) => Offset(o.dx * size.width, o.dy * size.height);
    return FaceGeom(
      eyeA: p(eyeA),
      eyeB: p(eyeB),
      nose: p(nose),
      mouth: p(mouth),
      cheekA: p(cheekA),
      cheekB: p(cheekB),
      box: Rect.fromLTRB(box.left * size.width, box.top * size.height,
          box.right * size.width, box.bottom * size.height),
    );
  }

  /// Builds anchors from an ML Kit face found in an upright image of
  /// [imageSize]. Missing landmarks are estimated from the face box.
  static FaceAnchors fromFace(Face f, Size imageSize, {required bool mirror}) {
    final b = f.boundingBox;
    Offset lm(FaceLandmarkType t, double fx, double fy) {
      final p = f.landmarks[t]?.position;
      return p != null
          ? Offset(p.x.toDouble(), p.y.toDouble())
          : Offset(b.left + b.width * fx, b.top + b.height * fy);
    }

    // ML Kit's "left" is the subject's left (screen right when unmirrored).
    var l = lm(FaceLandmarkType.leftEye, 0.68, 0.4);
    var r = lm(FaceLandmarkType.rightEye, 0.32, 0.4);
    final nose = lm(FaceLandmarkType.noseBase, 0.5, 0.6);
    final ml = f.landmarks[FaceLandmarkType.leftMouth]?.position;
    final mr = f.landmarks[FaceLandmarkType.rightMouth]?.position;
    final mb = f.landmarks[FaceLandmarkType.bottomMouth]?.position;
    final mouth = (ml != null && mr != null)
        ? Offset((ml.x + mr.x) / 2, (ml.y + mr.y) / 2 + (mb != null ? (mb.y - (ml.y + mr.y) / 2) * 0.3 : 0))
        : Offset(b.left + b.width * 0.5, b.top + b.height * 0.8);
    var cl = lm(FaceLandmarkType.leftCheek, 0.75, 0.65);
    var cr = lm(FaceLandmarkType.rightCheek, 0.25, 0.65);

    final w = imageSize.width, h = imageSize.height;
    Offset n(Offset o) => Offset((mirror ? w - o.dx : o.dx) / w, o.dy / h);
    final nl = n(l), nr = n(r), ncl = n(cl), ncr = n(cr);
    final left = mirror ? (b.right) : b.left;
    final right = mirror ? (b.left) : b.right;
    final box = Rect.fromLTRB(
      (mirror ? w - left : left) / w,
      b.top / h,
      (mirror ? w - right : right) / w,
      b.bottom / h,
    );
    final aLeft = nl.dx <= nr.dx;
    return FaceAnchors(
      eyeA: aLeft ? nl : nr,
      eyeB: aLeft ? nr : nl,
      nose: n(nose),
      mouth: n(mouth),
      cheekA: (ncl.dx <= ncr.dx) ? ncl : ncr,
      cheekB: (ncl.dx <= ncr.dx) ? ncr : ncl,
      box: box,
    );
  }
}

/// [FaceAnchors] in pixels, with the frame stickers are drawn in.
class FaceGeom {
  final Offset eyeA, eyeB, nose, mouth, cheekA, cheekB;
  final Rect box;

  const FaceGeom({
    required this.eyeA,
    required this.eyeB,
    required this.nose,
    required this.mouth,
    required this.cheekA,
    required this.cheekB,
    required this.box,
  });

  Offset get eyeCenter => Offset.lerp(eyeA, eyeB, 0.5)!;
  double get eyeDist => math.max(1, (eyeB - eyeA).distance);
  double get angle => math.atan2(eyeB.dy - eyeA.dy, eyeB.dx - eyeA.dx);

  /// A point in face units (origin between the eyes, 1 unit = eye distance,
  /// x along the eye line, y down the face) converted to pixels.
  Offset at(double x, double y) {
    final c = math.cos(angle), s = math.sin(angle);
    final d = eyeDist;
    return eyeCenter + Offset((x * c - y * s) * d, (x * s + y * c) * d);
  }

  /// Where a pixel point sits in face units (inverse of [at]).
  Offset local(Offset p) {
    final v = p - eyeCenter;
    final c = math.cos(-angle), s = math.sin(-angle);
    return Offset(v.dx * c - v.dy * s, v.dx * s + v.dy * c) / eyeDist;
  }
}

/// The user's face proportions (face units, see [FaceGeom.local]), averaged
/// while tracking. Used to draw the sticker sprite the server bakes into a
/// reel, so ears/nose/mouth items sit where they did on screen.
class FaceProfile {
  double noseY = 0.62, mouthY = 1.08, top = -1.0;
  Offset cheekA = const Offset(-0.62, 0.62), cheekB = const Offset(0.62, 0.62);
  int _n = 0;

  void add(FaceAnchors a, double aspect) {
    final g = a.inSize(Size(1000, 1000 * aspect));
    final k = 1 / (++_n).clamp(1, 30);
    double mix(double o, double v) => o + (v - o) * k;
    noseY = mix(noseY, g.local(g.nose).dy);
    mouthY = mix(mouthY, g.local(g.mouth).dy);
    top = mix(top, g.local(Offset(g.box.center.dx, g.box.top)).dy);
    cheekA = Offset.lerp(cheekA, g.local(g.cheekA), k)!;
    cheekB = Offset.lerp(cheekB, g.local(g.cheekB), k)!;
  }
}

/// Runs ML Kit face detection on the live camera stream (~15 fps), on
/// snapshots of a widget (during recording, when the camera can't stream)
/// and on still photos.
class FaceTracker {
  final FaceDetector _detector = FaceDetector(
    options: FaceDetectorOptions(
      enableLandmarks: true,
      performanceMode: FaceDetectorMode.fast,
      minFaceSize: 0.15,
    ),
  );

  CameraController? _ctrl;
  CameraDescription? _desc;
  bool _busy = false;
  bool _running = false;
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  FaceAnchors? _smoothed;
  int _misses = 0;

  void Function(FaceAnchors?)? onFace;

  /// Proportions of the tracked face (height / width of the preview box).
  final FaceProfile profile = FaceProfile();
  double boxAspect = 16 / 9;

  bool get running => _running;

  // ── snapshot tracking ─────────────────────────────────────────────────
  // Most Android cameras (anything below hardware level 3) can't stream
  // frames while recording, so during a clip the face is found on small
  // snapshots of the on-screen preview instead (~6 per second).
  Timer? _snapTimer;
  bool _snapBusy = false;

  bool get snapshotting => _snapTimer != null;

  void startSnapshots(GlobalKey key, void Function(FaceAnchors?) cb) {
    stopSnapshots();
    onFace = cb;
    _snapTimer = Timer.periodic(const Duration(milliseconds: 160), (_) => _snap(key));
  }

  void stopSnapshots() {
    _snapTimer?.cancel();
    _snapTimer = null;
  }

  Future<void> _snap(GlobalKey key) async {
    if (_snapBusy) return;
    final ro = key.currentContext?.findRenderObject();
    if (ro is! RenderRepaintBoundary || !ro.attached || ro.size.width <= 0) return;
    _snapBusy = true;
    try {
      final img = await ro.toImage(pixelRatio: 240 / ro.size.width);
      final w = img.width & ~1, h = img.height & ~1;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final srcW = img.width;
      img.dispose();
      if (data == null || _snapTimer == null) return;
      final input = _fromRgba(data.buffer.asUint8List(), srcW, w, h);
      final faces = await _detector.processImage(input);
      if (_snapTimer == null) return;
      if (faces.isEmpty) {
        if (++_misses > 4) {
          _smoothed = null;
          onFace?.call(null);
        }
        return;
      }
      _misses = 0;
      final face = faces.reduce((a, b) =>
          a.boundingBox.width * a.boundingBox.height >= b.boundingBox.width * b.boundingBox.height ? a : b);
      // The snapshot is already as displayed (mirrored for selfies).
      final a = FaceAnchors.fromFace(face, Size(w.toDouble(), h.toDouble()), mirror: false);
      _smoothed = _smoothed == null ? a : _smoothed!.lerpTo(a, 0.6);
      onFace?.call(_smoothed);
    } catch (_) {
    } finally {
      _snapBusy = false;
    }
  }

  /// RGBA snapshot -> ML Kit input (NV21 on Android, BGRA on iOS).
  InputImage _fromRgba(Uint8List rgba, int stride, int w, int h) {
    if (Platform.isIOS) {
      final bgra = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final s = (y * stride + x) * 4, d = (y * w + x) * 4;
          bgra[d] = rgba[s + 2];
          bgra[d + 1] = rgba[s + 1];
          bgra[d + 2] = rgba[s];
          bgra[d + 3] = 255;
        }
      }
      return InputImage.fromBytes(
        bytes: bgra,
        metadata: InputImageMetadata(
            size: Size(w.toDouble(), h.toDouble()),
            rotation: InputImageRotation.rotation0deg,
            format: InputImageFormat.bgra8888,
            bytesPerRow: w * 4),
      );
    }
    final nv = Uint8List(w * h * 3 ~/ 2);
    var uv = w * h;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final s = (y * stride + x) * 4;
        final r = rgba[s], g = rgba[s + 1], b = rgba[s + 2];
        nv[y * w + x] = ((66 * r + 129 * g + 25 * b + 128) >> 8) + 16;
        if (y.isEven && x.isEven) {
          nv[uv++] = (((112 * r - 94 * g - 18 * b + 128) >> 8) + 128).clamp(0, 255); // V
          nv[uv++] = (((-38 * r - 74 * g + 112 * b + 128) >> 8) + 128).clamp(0, 255); // U
        }
      }
    }
    return InputImage.fromBytes(
      bytes: nv,
      metadata: InputImageMetadata(
          size: Size(w.toDouble(), h.toDouble()),
          rotation: InputImageRotation.rotation0deg,
          format: InputImageFormat.nv21,
          bytesPerRow: w),
    );
  }

  Future<void> start(CameraController ctrl, void Function(FaceAnchors?) cb) async {
    if (_running) return;
    _ctrl = ctrl;
    _desc = ctrl.description;
    onFace = cb;
    _smoothed = null;
    try {
      await ctrl.startImageStream(_onFrame);
      _running = true;
    } catch (_) {
      _running = false;
    }
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    try {
      await _ctrl?.stopImageStream();
    } catch (_) {}
    _smoothed = null;
  }

  void close() {
    _running = false;
    stopSnapshots();
    _detector.close();
  }

  void _onFrame(CameraImage image) {
    if (_busy || !_running) return;
    final now = DateTime.now();
    if (now.difference(_last).inMilliseconds < 66) return; // ~15 fps
    _last = now;
    _busy = true;
    _process(image).whenComplete(() => _busy = false);
  }

  Future<void> _process(CameraImage image) async {
    final input = _toInputImage(image);
    if (input == null) return;
    try {
      final faces = await _detector.processImage(input);
      if (!_running) return;
      if (faces.isEmpty) {
        // Keep the sticker a moment through brief misses, then drop it.
        if (++_misses > 4) {
          _smoothed = null;
          onFace?.call(null);
        }
        return;
      }
      _misses = 0;
      final face = faces.reduce((a, b) =>
          a.boundingBox.width * a.boundingBox.height >= b.boundingBox.width * b.boundingBox.height ? a : b);
      final rot = _desc?.sensorOrientation ?? 0;
      final upright = (rot == 90 || rot == 270)
          ? Size(image.height.toDouble(), image.width.toDouble())
          : Size(image.width.toDouble(), image.height.toDouble());
      final mirror = _desc?.lensDirection == CameraLensDirection.front;
      final a = FaceAnchors.fromFace(face, upright, mirror: mirror);
      profile.add(a, upright.height / upright.width);
      _smoothed = _smoothed == null ? a : _smoothed!.lerpTo(a, 0.55);
      onFace?.call(_smoothed);
    } catch (_) {}
  }

  /// Exact points on a saved photo (EXIF-upright), for the final composite.
  Future<FaceAnchors?> detectFile(String path, Size uprightSize, {required bool mirror}) async {
    try {
      final faces = await _detector.processImage(InputImage.fromFilePath(path));
      if (faces.isEmpty) return null;
      final face = faces.reduce((a, b) =>
          a.boundingBox.width * a.boundingBox.height >= b.boundingBox.width * b.boundingBox.height ? a : b);
      return FaceAnchors.fromFace(face, uprightSize, mirror: mirror);
    } catch (_) {
      return null;
    }
  }

  // Same conversion as EyeBlinkService (NV21 on Android, BGRA on iOS).
  InputImage? _toInputImage(CameraImage image) {
    final format = InputImageFormatValue.fromRawValue(image.format.raw);
    if (format == null) return null;
    final InputImageRotation rotation;
    switch (_desc?.sensorOrientation ?? 0) {
      case 90:
        rotation = InputImageRotation.rotation90deg;
      case 180:
        rotation = InputImageRotation.rotation180deg;
      case 270:
        rotation = InputImageRotation.rotation270deg;
      default:
        rotation = InputImageRotation.rotation0deg;
    }
    final size = image.planes.fold<int>(0, (s, p) => s + p.bytes.length);
    final bytes = Uint8List(size);
    var off = 0;
    for (final p in image.planes) {
      bytes.setRange(off, off + p.bytes.length, p.bytes);
      off += p.bytes.length;
    }
    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes.first.bytesPerRow,
      ),
    );
  }
}
