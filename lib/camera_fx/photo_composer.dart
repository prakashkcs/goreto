import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import 'face_tracker.dart';
import 'lut_filters.dart';
import 'stickers.dart';

/// Turns a raw camera photo into the final image: mirrored like the selfie
/// preview, color look + smoothing through shaders/camera_fx.frag, and the
/// face sticker on top. Drawn on a Canvas, so it works with Skia and Impeller.
class PhotoComposer {
  static const int _maxSide = 1920;

  static Future<String> compose({
    required String inputPath,
    required FxSettings fx,
    required bool mirror,
    String? stickerId,
    FaceTracker? tracker,
  }) async {
    final bytes = await File(inputPath).readAsBytes();
    final codec = await ui.instantiateImageCodec(bytes); // applies EXIF rotation
    final src = (await codec.getNextFrame()).image;
    final uw = src.width, uh = src.height;

    FaceAnchors? face;
    if (stickerId != null && tracker != null) {
      face = await tracker.detectFile(inputPath, ui.Size(uw.toDouble(), uh.toDouble()), mirror: mirror);
    }

    final scale = math.min(1.0, _maxSide / math.max(uw, uh));
    final w = (uw * scale).round(), h = (uh * scale).round();
    final size = ui.Size(w.toDouble(), h.toDouble());
    final full = ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());

    // Pass 1: scale (+ mirror) into the base image.
    var rec = ui.PictureRecorder();
    var canvas = ui.Canvas(rec, full);
    if (mirror) {
      canvas.translate(w.toDouble(), 0);
      canvas.scale(-1, 1);
    }
    canvas.drawImageRect(src, ui.Rect.fromLTWH(0, 0, uw.toDouble(), uh.toDouble()), full,
        ui.Paint()..filterQuality = ui.FilterQuality.high);
    final base = await rec.endRecording().toImage(w, h);
    src.dispose();

    // Pass 2: look + smoothing, then the sticker.
    rec = ui.PictureRecorder();
    canvas = ui.Canvas(rec, full);
    ui.FragmentShader? shader;
    if (!fx.isIdentity) {
      try {
        final program = await CameraFx.program();
        final lut = await (fx.hasLut ? CameraFx.lut(fx.lutId!) : CameraFx.anyLut());
        shader = program.fragmentShader();
        shader.setImageSampler(0, base, filterQuality: ui.FilterQuality.low);
        CameraFx.setUniforms(shader, fx, lut, isFilter: false, size: size);
        canvas.drawRect(full, ui.Paint()..shader = shader);
      } catch (_) {
        shader = null;
        canvas.drawImage(base, ui.Offset.zero, ui.Paint());
      }
    } else {
      canvas.drawImage(base, ui.Offset.zero, ui.Paint());
    }
    if (face != null && stickerId != null) {
      paintFaceSticker(canvas, stickerId, face.inSize(size));
    }
    final out = await rec.endRecording().toImage(w, h);
    shader?.dispose();
    base.dispose();

    final raw = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
    out.dispose();
    if (raw == null) throw Exception('Could not render the photo');
    final jpg = await compute(_encodeJpg, _Raw(raw.buffer.asUint8List(), w, h));
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/goreto_photo_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await file.writeAsBytes(jpg, flush: true);
    return file.path;
  }
}

class _Raw {
  final Uint8List rgba;
  final int w, h;
  const _Raw(this.rgba, this.w, this.h);
}

Uint8List _encodeJpg(_Raw r) {
  final image = img.Image.fromBytes(
    width: r.w,
    height: r.h,
    bytes: r.rgba.buffer,
    numChannels: 4,
    order: img.ChannelOrder.rgba,
  );
  return Uint8List.fromList(img.encodeJpg(image, quality: 90));
}
