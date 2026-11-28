import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart' show Colors, CustomPainter;

import 'face_tracker.dart';

/// Face stickers, drawn in code so the live overlay and the saved photo use
/// exactly the same drawing. Each is drawn in face units: origin between the
/// eyes, 1 unit = eye distance, x along the eye line, y down the face.
class FaceSticker {
  final String id;
  final String name;
  const FaceSticker(this.id, this.name);
}

const List<FaceSticker> kFaceStickers = [
  FaceSticker('heart_glasses', 'Hearts'),
  FaceSticker('aviators', 'Shades'),
  FaceSticker('dog', 'Puppy'),
  FaceSticker('cat', 'Kitty'),
  FaceSticker('bunny', 'Bunny'),
  FaceSticker('crown', 'Crown'),
  FaceSticker('flowers', 'Flowers'),
  FaceSticker('blush', 'Blush'),
  FaceSticker('mustache', 'Mustache'),
  FaceSticker('sparkles', 'Sparkle'),
];

/// Draws sticker [id] on [canvas] for the face [g].
void paintFaceSticker(Canvas canvas, String id, FaceGeom g) {
  final noseY = g.local(g.nose).dy.clamp(0.35, 1.1);
  final mouthY = math.max(noseY + 0.25, g.local(g.mouth).dy.clamp(0.6, 1.8));
  final top = math.min(-0.85, g.local(Offset(g.box.center.dx, g.box.top)).dy);
  final cheekA = g.local(g.cheekA), cheekB = g.local(g.cheekB);

  canvas.save();
  canvas.translate(g.eyeCenter.dx, g.eyeCenter.dy);
  canvas.rotate(g.angle);
  canvas.scale(g.eyeDist);
  switch (id) {
    case 'heart_glasses':
      _heartGlasses(canvas);
    case 'aviators':
      _aviators(canvas);
    case 'dog':
      _dog(canvas, top, noseY);
    case 'cat':
      _cat(canvas, top, noseY);
    case 'bunny':
      _bunny(canvas, top, noseY);
    case 'crown':
      _crown(canvas, top);
    case 'flowers':
      _flowers(canvas, top);
    case 'blush':
      _blush(canvas, cheekA, cheekB, noseY);
    case 'mustache':
      _mustache(canvas, (noseY + mouthY) / 2);
    case 'sparkles':
      _sparkles(canvas, top);
  }
  canvas.restore();
}

/// Live overlay on the camera preview.
class FaceStickerPainter extends CustomPainter {
  final String? stickerId;
  final FaceAnchors? face;
  const FaceStickerPainter(this.stickerId, this.face);

  @override
  void paint(Canvas canvas, Size size) {
    final id = stickerId, f = face;
    if (id == null || f == null) return;
    paintFaceSticker(canvas, id, f.inSize(size));
  }

  @override
  bool shouldRepaint(covariant FaceStickerPainter old) =>
      old.stickerId != stickerId || old.face != face;
}

/// Sticker chip preview: the sticker on a simple face silhouette.
class StickerChipPainter extends CustomPainter {
  final String id;
  const StickerChipPainter(this.id);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final face = Rect.fromCenter(center: Offset(w / 2, h * 0.56), width: w * 0.5, height: h * 0.62);
    canvas.drawOval(face, Paint()..color = const Color(0xFF3A2A44));
    final g = FaceGeom(
      eyeA: Offset(w * 0.41, h * 0.5),
      eyeB: Offset(w * 0.59, h * 0.5),
      nose: Offset(w * 0.5, h * 0.61),
      mouth: Offset(w * 0.5, h * 0.71),
      cheekA: Offset(w * 0.37, h * 0.62),
      cheekB: Offset(w * 0.63, h * 0.62),
      box: face,
    );
    paintFaceSticker(canvas, id, g);
  }

  @override
  bool shouldRepaint(covariant StickerChipPainter old) => old.id != id;
}

// ── drawing helpers (face units) ──────────────────────────────────────────

Paint _fill(Color c) => Paint()
  ..color = c
  ..isAntiAlias = true;

Paint _stroke(Color c, double w) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..isAntiAlias = true;

Path _heart(Offset c, double s) {
  final p = Path();
  p.moveTo(c.dx, c.dy + s * 0.42);
  p.cubicTo(c.dx - s * 0.62, c.dy - s * 0.02, c.dx - s * 0.42, c.dy - s * 0.58, c.dx, c.dy - s * 0.24);
  p.cubicTo(c.dx + s * 0.42, c.dy - s * 0.58, c.dx + s * 0.62, c.dy - s * 0.02, c.dx, c.dy + s * 0.42);
  p.close();
  return p;
}

Path _star(Offset c, double r, {int points = 4, double inner = 0.38}) {
  final p = Path();
  for (var i = 0; i < points * 2; i++) {
    final a = -math.pi / 2 + i * math.pi / points;
    final rr = i.isEven ? r : r * inner;
    final o = c + Offset(math.cos(a) * rr, math.sin(a) * rr);
    i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
  }
  return p..close();
}

void _heartGlasses(Canvas c) {
  for (final x in [-0.5, 0.5]) {
    final h = _heart(Offset(x, 0.04), 0.66);
    c.drawPath(
        h,
        Paint()
          ..shader = Gradient.linear(Offset(x, -0.3), Offset(x, 0.35),
              [const Color(0xEEFF4FA3), const Color(0xEEFF007F)]));
    c.drawPath(h, _stroke(const Color(0xFFB0005A), 0.05));
    c.drawCircle(Offset(x - 0.13, -0.08), 0.06, _fill(Colors.white.withValues(alpha: 0.8)));
  }
  c.drawLine(const Offset(-0.2, -0.04), const Offset(0.2, -0.04), _stroke(const Color(0xFFB0005A), 0.06));
  c.drawLine(const Offset(-0.83, -0.05), const Offset(-1.05, -0.1), _stroke(const Color(0xFFB0005A), 0.06));
  c.drawLine(const Offset(0.83, -0.05), const Offset(1.05, -0.1), _stroke(const Color(0xFFB0005A), 0.06));
}

void _aviators(Canvas c) {
  for (final x in [-0.5, 0.5]) {
    final s = x < 0 ? -1.0 : 1.0;
    final p = Path()
      ..moveTo(x - 0.33 * s, -0.16)
      ..quadraticBezierTo(x, -0.24, x + 0.33 * s, -0.14)
      ..quadraticBezierTo(x + 0.36 * s, 0.22, x + 0.05 * s, 0.3)
      ..quadraticBezierTo(x - 0.3 * s, 0.32, x - 0.33 * s, -0.16)
      ..close();
    c.drawPath(
        p,
        Paint()
          ..shader = Gradient.linear(Offset(x, -0.2), Offset(x, 0.3),
              [const Color(0xE6151020), const Color(0xE65B2A86)]));
    c.drawPath(p, _stroke(const Color(0xFFE8B84A), 0.045));
    c.drawLine(Offset(x - 0.18 * s, -0.08), Offset(x - 0.02 * s, -0.12),
        _stroke(Colors.white.withValues(alpha: 0.55), 0.035));
  }
  c.drawLine(const Offset(-0.17, -0.15), const Offset(0.17, -0.15), _stroke(const Color(0xFFE8B84A), 0.045));
  c.drawLine(const Offset(-0.15, -0.05), const Offset(0.15, -0.05), _stroke(const Color(0xFFE8B84A), 0.035));
}

void _dog(Canvas c, double top, double noseY) {
  const brown = Color(0xFF8B5A2B), dark = Color(0xFF5C3A1A);
  for (final s in [-1.0, 1.0]) {
    c.save();
    c.translate(0.95 * s, top + 0.35);
    c.rotate(0.35 * s);
    final ear = Rect.fromCenter(center: const Offset(0, 0.25), width: 0.62, height: 1.05);
    c.drawOval(ear, _fill(brown));
    c.drawOval(ear.deflate(0.12), _fill(dark));
    c.restore();
  }
  final n = Path()
    ..moveTo(-0.25, noseY - 0.1)
    ..quadraticBezierTo(0, noseY - 0.2, 0.25, noseY - 0.1)
    ..quadraticBezierTo(0.22, noseY + 0.12, 0, noseY + 0.14)
    ..quadraticBezierTo(-0.22, noseY + 0.12, -0.25, noseY - 0.1)
    ..close();
  c.drawPath(n, _fill(const Color(0xFF1A1414)));
  c.drawOval(Rect.fromCenter(center: Offset(-0.08, noseY - 0.08), width: 0.12, height: 0.06),
      _fill(Colors.white.withValues(alpha: 0.6)));
}

void _cat(Canvas c, double top, double noseY) {
  for (final s in [-1.0, 1.0]) {
    final outer = Path()
      ..moveTo(0.35 * s, top + 0.05)
      ..lineTo(0.85 * s, top - 0.6)
      ..lineTo(1.05 * s, top + 0.25)
      ..close();
    c.drawPath(outer, _fill(const Color(0xFF2B2B33)));
    final inner = Path()
      ..moveTo(0.5 * s, top + 0.03)
      ..lineTo(0.84 * s, top - 0.4)
      ..lineTo(0.95 * s, top + 0.15)
      ..close();
    c.drawPath(inner, _fill(const Color(0xFFFF8FC4)));
    for (var i = -1; i <= 1; i++) {
      c.drawLine(Offset(0.28 * s, noseY + 0.12 + i * 0.07),
          Offset(0.95 * s, noseY + 0.05 + i * 0.16), _stroke(Colors.white.withValues(alpha: 0.9), 0.025));
    }
  }
  final n = Path()
    ..moveTo(-0.12, noseY - 0.05)
    ..lineTo(0.12, noseY - 0.05)
    ..lineTo(0, noseY + 0.08)
    ..close();
  c.drawPath(n, _fill(const Color(0xFFFF6FAE)));
}

void _bunny(Canvas c, double top, double noseY) {
  for (final s in [-1.0, 1.0]) {
    c.save();
    c.translate(0.38 * s, top - 0.15);
    c.rotate(0.18 * s);
    final ear = Rect.fromCenter(center: const Offset(0, -0.6), width: 0.42, height: 1.35);
    c.drawOval(ear, _fill(const Color(0xFFF7F3F5)));
    c.drawOval(ear.deflate(0.09), _fill(const Color(0xFFFFB3D1)));
    c.restore();
  }
  c.drawOval(Rect.fromCenter(center: Offset(0, noseY), width: 0.2, height: 0.13), _fill(const Color(0xFFFF7FB5)));
}

void _crown(Canvas c, double top) {
  final y = top - 0.15;
  final p = Path()
    ..moveTo(-0.8, y + 0.2)
    ..lineTo(-0.85, y - 0.42)
    ..lineTo(-0.42, y - 0.1)
    ..lineTo(0, y - 0.62)
    ..lineTo(0.42, y - 0.1)
    ..lineTo(0.85, y - 0.42)
    ..lineTo(0.8, y + 0.2)
    ..close();
  c.drawPath(
      p,
      Paint()
        ..shader = Gradient.linear(Offset(0, y - 0.6), Offset(0, y + 0.2),
            [const Color(0xFFFFE58A), const Color(0xFFE0A419)]));
  c.drawPath(p, _stroke(const Color(0xFFB07A0E), 0.04));
  c.drawRect(Rect.fromLTRB(-0.8, y + 0.08, 0.8, y + 0.2), _fill(const Color(0xFFC98E12)));
  for (final g in [(-0.85, -0.42, 0xFFFF007F), (0.0, -0.62, 0xFF06B6D4), (0.85, -0.42, 0xFFD946EF)]) {
    c.drawCircle(Offset(g.$1, y + g.$2), 0.08, _fill(Color(g.$3)));
  }
  c.drawCircle(Offset(0, y + 0.0), 0.09, _fill(const Color(0xFFFF007F)));
}

void _flowers(Canvas c, double top) {
  const colors = [0xFFFF7EB6, 0xFFFFD166, 0xFFC084FC, 0xFFFF9EAA, 0xFF7DD3FC, 0xFFFFD166, 0xFFFF7EB6];
  for (var i = 0; i < 7; i++) {
    final t = i / 6;
    final x = -1.05 + 2.1 * t;
    final y = top + 0.1 - math.sin(t * math.pi) * 0.22;
    for (var k = 0; k < 5; k++) {
      final a = k * 2 * math.pi / 5;
      c.drawCircle(Offset(x + math.cos(a) * 0.1, y + math.sin(a) * 0.1), 0.09, _fill(Color(colors[i])));
    }
    c.drawCircle(Offset(x, y), 0.065, _fill(const Color(0xFFFFF3B0)));
    if (i < 6) {
      c.drawOval(Rect.fromCenter(center: Offset(x + 0.17, y + 0.06), width: 0.16, height: 0.08),
          _fill(const Color(0xFF4ADE80)));
    }
  }
}

void _blush(Canvas c, Offset ca, Offset cb, double noseY) {
  for (final o in [ca, cb]) {
    final ctr = Offset(o.dx, math.max(o.dy, noseY - 0.05));
    c.drawOval(
        Rect.fromCenter(center: ctr, width: 0.5, height: 0.28),
        Paint()
          ..shader = Gradient.radial(ctr, 0.27,
              [const Color(0x99FF4F8B), const Color(0x00FF4F8B)]));
    c.drawPath(_heart(ctr + const Offset(0.12, -0.2), 0.14), _fill(const Color(0xFFFF4F8B)));
  }
}

void _mustache(Canvas c, double y) {
  final p = Path()
    ..moveTo(0, y - 0.05)
    ..cubicTo(0.18, y - 0.18, 0.42, y - 0.12, 0.5, y + 0.02)
    ..cubicTo(0.58, y + 0.12, 0.66, y, 0.62, y - 0.08)
    ..cubicTo(0.7, y + 0.16, 0.42, y + 0.2, 0.25, y + 0.08)
    ..cubicTo(0.15, y + 0.03, 0.05, y + 0.04, 0, y + 0.06)
    ..cubicTo(-0.05, y + 0.04, -0.15, y + 0.03, -0.25, y + 0.08)
    ..cubicTo(-0.42, y + 0.2, -0.7, y + 0.16, -0.62, y - 0.08)
    ..cubicTo(-0.66, y, -0.58, y + 0.12, -0.5, y + 0.02)
    ..cubicTo(-0.42, y - 0.12, -0.18, y - 0.18, 0, y - 0.05)
    ..close();
  c.drawPath(p, _fill(const Color(0xFF2A1A12)));
}

void _sparkles(Canvas c, double top) {
  c.drawOval(
      Rect.fromCenter(center: Offset(0, top - 0.3), width: 1.3, height: 0.32),
      _stroke(const Color(0xFFFFE58A), 0.07)
        ..maskFilter = const MaskFilter.blur(BlurStyle.solid, 0.04));
  const spots = [(-1.15, -0.5, 0.2), (1.2, -0.3, 0.16), (-0.95, 0.75, 0.13), (1.05, 0.95, 0.18), (0.75, -1.2, 0.12), (-0.6, -1.25, 0.1)];
  for (final s in spots) {
    final pos = Offset(s.$1, top * 0.5 + s.$2);
    c.drawPath(_star(pos, s.$3), _fill(const Color(0xFFFFF7CC)));
    c.drawPath(_star(pos, s.$3 * 0.55), _fill(const Color(0xFFFFFFFF)));
  }
}
