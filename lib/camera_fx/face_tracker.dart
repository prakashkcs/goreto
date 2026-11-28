import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:camera/camera.dart';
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

/// Runs ML Kit face detection on the live camera stream (~15 fps) and on
/// still photos.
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

  bool get running => _running;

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
