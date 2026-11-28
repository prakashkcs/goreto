import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart' show Colors, CustomPainter;
import 'package:path_provider/path_provider.dart';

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
  // glasses
  FaceSticker('heart_glasses', 'Hearts'),
  FaceSticker('star_glasses', 'Stars'),
  FaceSticker('aviators', 'Shades'),
  FaceSticker('thug', 'Thug'),
  FaceSticker('retro', 'Retro'),
  // animals
  FaceSticker('dog', 'Puppy'),
  FaceSticker('cat', 'Kitty'),
  FaceSticker('bunny', 'Bunny'),
  FaceSticker('bear', 'Bear'),
  FaceSticker('panda', 'Panda'),
  FaceSticker('fox', 'Fox'),
  // on the head
  FaceSticker('unicorn', 'Unicorn'),
  FaceSticker('devil', 'Devil'),
  FaceSticker('angel', 'Angel'),
  FaceSticker('crown', 'Crown'),
  FaceSticker('tiara', 'Tiara'),
  FaceSticker('flowers', 'Flowers'),
  FaceSticker('butterflies', 'Butterfly'),
  // face
  FaceSticker('blush', 'Blush'),
  FaceSticker('mustache', 'Mustache'),
  FaceSticker('clown', 'Clown'),
  FaceSticker('sparkles', 'Sparkle'),
];

/// Measured positions (face units) a sticker can use.
class _F {
  final double noseY, mouthY, top;
  final Offset cheekA, cheekB;
  const _F(this.noseY, this.mouthY, this.top, this.cheekA, this.cheekB);
}

/// Draws sticker [id] on [canvas] for the face [g].
void paintFaceSticker(Canvas canvas, String id, FaceGeom g) {
  final noseY = g.local(g.nose).dy.clamp(0.35, 1.1);
  final mouthY = math.max(noseY + 0.25, g.local(g.mouth).dy.clamp(0.6, 1.8));
  final top = math.min(-0.85, g.local(Offset(g.box.center.dx, g.box.top)).dy);
  final f = _F(noseY, mouthY, top, g.local(g.cheekA), g.local(g.cheekB));

  canvas.save();
  canvas.translate(g.eyeCenter.dx, g.eyeCenter.dy);
  canvas.rotate(g.angle);
  canvas.scale(g.eyeDist);
  switch (id) {
    case 'heart_glasses':
      _heartGlasses(canvas);
    case 'star_glasses':
      _starGlasses(canvas);
    case 'aviators':
      _aviators(canvas);
    case 'thug':
      _thug(canvas);
    case 'retro':
      _retro(canvas);
    case 'dog':
      _dog(canvas, f);
    case 'cat':
      _cat(canvas, f);
    case 'bunny':
      _bunny(canvas, f);
    case 'bear':
      _bear(canvas, f);
    case 'panda':
      _panda(canvas, f);
    case 'fox':
      _fox(canvas, f);
    case 'unicorn':
      _unicorn(canvas, f);
    case 'devil':
      _devil(canvas, f);
    case 'angel':
      _angel(canvas, f);
    case 'crown':
      _crown(canvas, f.top);
    case 'tiara':
      _tiara(canvas, f.top);
    case 'flowers':
      _flowers(canvas, f.top);
    case 'butterflies':
      _butterflies(canvas, f.top);
    case 'blush':
      _blush(canvas, f);
    case 'mustache':
      _mustache(canvas, (f.noseY + f.mouthY) / 2);
    case 'clown':
      _clown(canvas, f);
    case 'sparkles':
      _sparkles(canvas, f.top);
  }
  canvas.restore();
}

/// The sticker drawn once into a fixed face frame (PNG) for the server, which
/// tracks the face in every frame of the reel and places this image by the
/// eyes (backend/fx/sticker_bake.py). Returns the file and the eye positions.
Future<(String path, String metaJson)> renderStickerSprite(String id, FaceProfile p) async {
  const w = 1200.0, h = 1800.0, cx = 600.0, cy = 1000.0, d = 300.0;
  Offset at(double x, double y) => Offset(cx + x * d, cy + y * d);
  final g = FaceGeom(
    eyeA: at(-0.5, 0),
    eyeB: at(0.5, 0),
    nose: at(0, p.noseY),
    mouth: at(0, p.mouthY),
    cheekA: at(p.cheekA.dx, p.cheekA.dy),
    cheekB: at(p.cheekB.dx, p.cheekB.dy),
    box: Rect.fromLTRB(cx - d, cy + p.top * d, cx + d, cy + 1.7 * d),
  );
  final rec = PictureRecorder();
  paintFaceSticker(Canvas(rec, const Rect.fromLTWH(0, 0, w, h)), id, g);
  final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
  final png = await img.toByteData(format: ImageByteFormat.png);
  img.dispose();
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}/sticker_${id}_${DateTime.now().millisecondsSinceEpoch}.png');
  await f.writeAsBytes(png!.buffer.asUint8List(), flush: true);
  final meta = jsonEncode({'ax': g.eyeA.dx, 'ay': g.eyeA.dy, 'bx': g.eyeB.dx, 'by': g.eyeB.dy});
  return (f.path, meta);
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

/// Sticker chip preview: the sticker on a simple face.
class StickerChipPainter extends CustomPainter {
  final String id;
  const StickerChipPainter(this.id);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final face = Rect.fromCenter(center: Offset(w / 2, h * 0.6), width: w * 0.46, height: h * 0.56);
    canvas.drawOval(
        face,
        Paint()
          ..shader = Gradient.radial(face.center - Offset(w * 0.05, h * 0.06), face.width * 0.7,
              [const Color(0xFFF2C6A8), const Color(0xFFC98E70)]));
    final g = FaceGeom(
      eyeA: Offset(w * 0.42, h * 0.55),
      eyeB: Offset(w * 0.58, h * 0.55),
      nose: Offset(w * 0.5, h * 0.65),
      mouth: Offset(w * 0.5, h * 0.74),
      cheekA: Offset(w * 0.38, h * 0.66),
      cheekB: Offset(w * 0.62, h * 0.66),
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

// More than two colors need explicit stops; space them evenly.
List<double>? _stops(List<Color> c) =>
    c.length <= 2 ? null : List.generate(c.length, (i) => i / (c.length - 1));

Paint _grad(Offset a, Offset b, List<Color> colors) => Paint()
  ..shader = Gradient.linear(a, b, colors, _stops(colors))
  ..isAntiAlias = true;

Paint _radial(Offset c, double r, List<Color> colors) => Paint()
  ..shader = Gradient.radial(c, r, colors, _stops(colors))
  ..isAntiAlias = true;

Paint _stroke(Color c, double w) => Paint()
  ..color = c
  ..style = PaintingStyle.stroke
  ..strokeWidth = w
  ..strokeCap = StrokeCap.round
  ..strokeJoin = StrokeJoin.round
  ..isAntiAlias = true;

/// Soft drop shadow under a shape, for depth.
void _shadow(Canvas c, Path p, {double blur = 0.06, Offset off = const Offset(0, 0.04), double a = 0.35}) {
  c.drawPath(
      p.shift(off),
      Paint()
        ..color = Colors.black.withValues(alpha: a)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur));
}

/// Glossy highlight streak.
void _gloss(Canvas c, Offset a, Offset b, double w) =>
    c.drawLine(a, b, _stroke(Colors.white.withValues(alpha: 0.75), w));

Path _heart(Offset c, double s) {
  final p = Path();
  p.moveTo(c.dx, c.dy + s * 0.42);
  p.cubicTo(c.dx - s * 0.62, c.dy - s * 0.02, c.dx - s * 0.42, c.dy - s * 0.58, c.dx, c.dy - s * 0.24);
  p.cubicTo(c.dx + s * 0.42, c.dy - s * 0.58, c.dx + s * 0.62, c.dy - s * 0.02, c.dx, c.dy + s * 0.42);
  return p..close();
}

Path _star(Offset c, double r, {int points = 5, double inner = 0.45, double rot = -math.pi / 2}) {
  final p = Path();
  for (var i = 0; i < points * 2; i++) {
    final a = rot + i * math.pi / points;
    final rr = i.isEven ? r : r * inner;
    final o = c + Offset(math.cos(a) * rr, math.sin(a) * rr);
    i == 0 ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
  }
  return p..close();
}

Path _oval(Offset c, double w, double h) => Path()..addOval(Rect.fromCenter(center: c, width: w, height: h));

/// An ear shape (rotated oval) at [at], tilted by [tilt].
void _ear(Canvas c, Offset at, double tilt, double w, double h, Paint outer, Paint inner, {double inset = 0.13}) {
  c.save();
  c.translate(at.dx, at.dy);
  c.rotate(tilt);
  final o = Rect.fromCenter(center: Offset.zero, width: w, height: h);
  _shadow(c, Path()..addOval(o), blur: 0.05, a: 0.25);
  c.drawOval(o, outer);
  c.drawOval(Rect.fromCenter(center: Offset(0, h * 0.06), width: w - inset * 2, height: h - inset * 2.2), inner);
  c.restore();
}

void _temples(Canvas c, Color col, double y) {
  c.drawLine(Offset(-0.85, y), Offset(-1.08, y - 0.05), _stroke(col, 0.06));
  c.drawLine(Offset(0.85, y), Offset(1.08, y - 0.05), _stroke(col, 0.06));
}

// ── glasses ───────────────────────────────────────────────────────────────

void _heartGlasses(Canvas c) {
  for (final x in [-0.5, 0.5]) {
    final h = _heart(Offset(x, 0.04), 0.7);
    _shadow(c, h);
    c.drawPath(h, _grad(Offset(x, -0.3), Offset(x, 0.35), [const Color(0xF2FF5EAE), const Color(0xF2E0006E)]));
    c.drawPath(h, _stroke(const Color(0xFF9E0050), 0.05));
    _gloss(c, Offset(x - 0.2, -0.1), Offset(x - 0.08, -0.17), 0.05);
  }
  c.drawLine(const Offset(-0.2, -0.05), const Offset(0.2, -0.05), _stroke(const Color(0xFF9E0050), 0.07));
  _temples(c, const Color(0xFF9E0050), -0.05);
}

void _starGlasses(Canvas c) {
  for (final x in [-0.5, 0.5]) {
    final s = _star(Offset(x, 0.02), 0.42, inner: 0.52);
    _shadow(c, s);
    c.drawPath(s, _grad(Offset(x, -0.4), Offset(x, 0.4), [const Color(0xF2FFE66B), const Color(0xF2FF9F1C)]));
    c.drawPath(s, _stroke(const Color(0xFFB86A00), 0.045));
    _gloss(c, Offset(x - 0.12, -0.12), Offset(x - 0.02, -0.2), 0.045);
  }
  c.drawLine(const Offset(-0.15, -0.03), const Offset(0.15, -0.03), _stroke(const Color(0xFFB86A00), 0.06));
  _temples(c, const Color(0xFFB86A00), -0.04);
}

void _aviators(Canvas c) {
  for (final x in [-0.5, 0.5]) {
    final s = x < 0 ? -1.0 : 1.0;
    final p = Path()
      ..moveTo(x - 0.34 * s, -0.17)
      ..quadraticBezierTo(x, -0.26, x + 0.35 * s, -0.15)
      ..quadraticBezierTo(x + 0.38 * s, 0.24, x + 0.05 * s, 0.32)
      ..quadraticBezierTo(x - 0.32 * s, 0.34, x - 0.34 * s, -0.17)
      ..close();
    _shadow(c, p);
    c.drawPath(p, _grad(Offset(x, -0.2), Offset(x, 0.32), [const Color(0xEE0F0B1A), const Color(0xEE6D2E9E)]));
    c.drawPath(p, _stroke(const Color(0xFFE8B84A), 0.05));
    _gloss(c, Offset(x - 0.2 * s, -0.08), Offset(x - 0.02 * s, -0.13), 0.04);
  }
  c.drawLine(const Offset(-0.17, -0.16), const Offset(0.17, -0.16), _stroke(const Color(0xFFE8B84A), 0.05));
  c.drawLine(const Offset(-0.15, -0.06), const Offset(0.15, -0.06), _stroke(const Color(0xFFE8B84A), 0.04));
  _temples(c, const Color(0xFFE8B84A), -0.15);
}

void _thug(Canvas c) {
  // Pixel "deal with it" glasses.
  const px = 0.1;
  final black = _fill(const Color(0xFF0A0A0A));
  final shine = _fill(Colors.white);
  const bar = Rect.fromLTWH(-1.05, -0.2, 2.1, px);
  _shadow(c, Path()..addRect(bar.inflate(0.02)), a: 0.3);
  c.drawRect(bar, black);
  for (final x0 in [-0.9, 0.1]) {
    for (var row = 0; row < 3; row++) {
      final inset = row * px;
      c.drawRect(Rect.fromLTWH(x0 + inset, -0.1 + row * px, 0.8 - inset * 2, px), black);
    }
    c.drawRect(Rect.fromLTWH(x0 + px, -0.1, px, px), shine);
    c.drawRect(Rect.fromLTWH(x0 + px * 2, 0.0, px, px), shine);
  }
}

void _retro(Canvas c) {
  for (final x in [-0.5, 0.5]) {
    final o = _oval(Offset(x, 0.02), 0.62, 0.62);
    c.drawPath(o, _radial(Offset(x - 0.1, -0.1), 0.45, [const Color(0x66FFC2E2), const Color(0x99B05CFF)]));
    c.drawPath(o, _stroke(const Color(0xFFD4A33B), 0.05));
    _gloss(c, Offset(x - 0.17, -0.1), Offset(x - 0.07, -0.18), 0.04);
  }
  final bridge = Path()
    ..moveTo(-0.19, -0.04)
    ..quadraticBezierTo(0, -0.16, 0.19, -0.04);
  c.drawPath(bridge, _stroke(const Color(0xFFD4A33B), 0.05));
  _temples(c, const Color(0xFFD4A33B), -0.02);
}

// ── animals ───────────────────────────────────────────────────────────────

void _nose(Canvas c, double y, {double w = 0.46, Color col = const Color(0xFF1A1414)}) {
  final n = Path()
    ..moveTo(-w / 2, y - 0.1)
    ..quadraticBezierTo(0, y - 0.2, w / 2, y - 0.1)
    ..quadraticBezierTo(w / 2 - 0.03, y + 0.12, 0, y + 0.15)
    ..quadraticBezierTo(-w / 2 + 0.03, y + 0.12, -w / 2, y - 0.1)
    ..close();
  _shadow(c, n, blur: 0.04, a: 0.3);
  c.drawPath(n, _grad(Offset(0, y - 0.18), Offset(0, y + 0.15), [col.withValues(alpha: 1), Color.lerp(col, Colors.black, 0.4)!]));
  c.drawOval(Rect.fromCenter(center: Offset(-w * 0.18, y - 0.08), width: w * 0.28, height: 0.06),
      _fill(Colors.white.withValues(alpha: 0.65)));
}

void _whiskers(Canvas c, double y, Color col) {
  for (final s in [-1.0, 1.0]) {
    for (var i = -1; i <= 1; i++) {
      final p = Path()
        ..moveTo(0.3 * s, y + 0.1 + i * 0.07)
        ..quadraticBezierTo(0.65 * s, y + 0.05 + i * 0.1, 1.0 * s, y + 0.02 + i * 0.17);
      c.drawPath(p, _stroke(col, 0.025));
    }
  }
}

void _dog(Canvas c, _F f) {
  final brown = _grad(const Offset(0, -0.5), const Offset(0, 0.6), [const Color(0xFFA9703A), const Color(0xFF6E4220)]);
  final inner = _fill(const Color(0xFF4E2E15));
  for (final s in [-1.0, 1.0]) {
    _ear(c, Offset(1.0 * s, f.top + 0.55), 0.38 * s, 0.62, 1.1, brown, inner);
  }
  _nose(c, f.noseY);
  // Tongue
  final ty = f.mouthY + 0.05;
  final t = Path()
    ..moveTo(-0.17, ty)
    ..lineTo(0.17, ty)
    ..quadraticBezierTo(0.2, ty + 0.38, 0, ty + 0.42)
    ..quadraticBezierTo(-0.2, ty + 0.38, -0.17, ty)
    ..close();
  _shadow(c, t, blur: 0.03, a: 0.25);
  c.drawPath(t, _grad(Offset(0, ty), Offset(0, ty + 0.42), [const Color(0xFFFF6F91), const Color(0xFFE23E6B)]));
  c.drawLine(Offset(0, ty + 0.04), Offset(0, ty + 0.25), _stroke(const Color(0xFFC22D57), 0.025));
}

void _cat(Canvas c, _F f) {
  for (final s in [-1.0, 1.0]) {
    final outer = Path()
      ..moveTo(0.32 * s, f.top + 0.05)
      ..quadraticBezierTo(0.7 * s, f.top - 0.75, 0.88 * s, f.top - 0.62)
      ..quadraticBezierTo(1.08 * s, f.top - 0.1, 1.05 * s, f.top + 0.28)
      ..close();
    _shadow(c, outer);
    c.drawPath(outer, _grad(Offset(0, f.top - 0.7), Offset(0, f.top + 0.3), [const Color(0xFF3A3A44), const Color(0xFF1C1C22)]));
    final inner = Path()
      ..moveTo(0.5 * s, f.top + 0.03)
      ..quadraticBezierTo(0.75 * s, f.top - 0.5, 0.86 * s, f.top - 0.42)
      ..quadraticBezierTo(0.98 * s, f.top - 0.05, 0.95 * s, f.top + 0.16)
      ..close();
    c.drawPath(inner, _grad(Offset(0, f.top - 0.5), Offset(0, f.top + 0.15), [const Color(0xFFFFB3D6), const Color(0xFFFF7FB8)]));
  }
  _whiskers(c, f.noseY, Colors.white.withValues(alpha: 0.95));
  final n = Path()
    ..moveTo(-0.13, f.noseY - 0.06)
    ..quadraticBezierTo(0, f.noseY - 0.1, 0.13, f.noseY - 0.06)
    ..lineTo(0, f.noseY + 0.08)
    ..close();
  c.drawPath(n, _fill(const Color(0xFFFF6FAE)));
}

void _bunny(Canvas c, _F f) {
  final white = _grad(const Offset(0, -2), const Offset(0, 0), [const Color(0xFFFFFFFF), const Color(0xFFE9E1E6)]);
  final pink = _grad(const Offset(0, -2), const Offset(0, 0), [const Color(0xFFFFC2DA), const Color(0xFFFF8FBC)]);
  _ear(c, Offset(-0.42, f.top - 0.7), -0.16, 0.44, 1.4, white, pink, inset: 0.1);
  _ear(c, Offset(0.42, f.top - 0.7), 0.16, 0.44, 1.4, white, pink, inset: 0.1);
  c.drawOval(Rect.fromCenter(center: Offset(0, f.noseY), width: 0.22, height: 0.15), _fill(const Color(0xFFFF7FB5)));
  // Teeth
  final ty = f.mouthY - 0.02;
  for (final x in [-0.075, 0.075]) {
    final r = RRect.fromRectAndCorners(Rect.fromCenter(center: Offset(x, ty + 0.11), width: 0.14, height: 0.22),
        bottomLeft: const Radius.circular(0.05), bottomRight: const Radius.circular(0.05));
    c.drawRRect(r, _fill(Colors.white));
    c.drawRRect(r, _stroke(const Color(0xFFCCCCCC), 0.015));
  }
}

void _roundEars(Canvas c, _F f, Paint outer, Paint inner, {double spread = 0.85, double size = 0.6}) {
  for (final s in [-1.0, 1.0]) {
    final ctr = Offset(spread * s, f.top + 0.05);
    final o = _oval(ctr, size, size);
    _shadow(c, o);
    c.drawPath(o, outer);
    c.drawPath(_oval(ctr + const Offset(0, 0.03), size * 0.55, size * 0.55), inner);
  }
}

void _bear(Canvas c, _F f) {
  _roundEars(
      c,
      f,
      _radial(Offset(0, f.top), 1.2, [const Color(0xFFA5703F), const Color(0xFF6B4423)]),
      _fill(const Color(0xFFE3B98C)));
  final snout = _oval(Offset(0, f.noseY + 0.08), 0.62, 0.42);
  c.drawPath(snout, _fill(const Color(0xCCE3B98C)));
  _nose(c, f.noseY, w: 0.32, col: const Color(0xFF3A2414));
}

void _panda(Canvas c, _F f) {
  _roundEars(c, f, _fill(const Color(0xFF121212)), _fill(const Color(0xFF2A2A2A)), spread: 0.88, size: 0.58);
  for (final s in [-1.0, 1.0]) {
    c.save();
    c.translate(0.5 * s, 0.05);
    c.rotate(-0.5 * s);
    c.drawOval(Rect.fromCenter(center: Offset.zero, width: 0.62, height: 0.46), _fill(const Color(0xB3121212)));
    c.restore();
  }
  _nose(c, f.noseY, w: 0.3);
}

void _fox(Canvas c, _F f) {
  for (final s in [-1.0, 1.0]) {
    final outer = Path()
      ..moveTo(0.3 * s, f.top + 0.08)
      ..lineTo(0.78 * s, f.top - 0.72)
      ..lineTo(1.08 * s, f.top + 0.3)
      ..close();
    _shadow(c, outer);
    c.drawPath(outer, _grad(Offset(0, f.top - 0.7), Offset(0, f.top + 0.3), [const Color(0xFFFF8A2A), const Color(0xFFD9530B)]));
    final tip = Path()
      ..moveTo(0.62 * s, f.top - 0.4)
      ..lineTo(0.78 * s, f.top - 0.72)
      ..lineTo(0.9 * s, f.top - 0.36)
      ..close();
    c.drawPath(tip, _fill(const Color(0xFF2A1A12)));
    final inner = Path()
      ..moveTo(0.48 * s, f.top + 0.05)
      ..lineTo(0.77 * s, f.top - 0.36)
      ..lineTo(0.96 * s, f.top + 0.18)
      ..close();
    c.drawPath(inner, _fill(const Color(0xFFFFE3C9)));
  }
  _whiskers(c, f.noseY, const Color(0xCC2A1A12));
  _nose(c, f.noseY, w: 0.3);
}

// ── on the head ───────────────────────────────────────────────────────────

void _unicorn(Canvas c, _F f) {
  final base = f.top - 0.05;
  final horn = Path()
    ..moveTo(-0.2, base)
    ..lineTo(0, base - 1.0)
    ..lineTo(0.2, base)
    ..close();
  _shadow(c, horn);
  c.drawPath(horn, _grad(Offset(0, base - 1.0), Offset(0, base),
      [const Color(0xFFFFF3B0), const Color(0xFFFFB3E6), const Color(0xFFB4A2FF)]));
  for (var i = 1; i <= 4; i++) {
    final y = base - i * 0.2;
    final hw = 0.2 * (1 - i * 0.2);
    c.drawLine(Offset(-hw, y + 0.06), Offset(hw, y - 0.04), _stroke(Colors.white.withValues(alpha: 0.8), 0.03));
  }
  final pink = _fill(const Color(0xFFFFC2DA));
  for (final s in [-1.0, 1.0]) {
    _ear(c, Offset(0.62 * s, base - 0.08), 0.5 * s, 0.32, 0.55, _fill(Colors.white), pink, inset: 0.07);
  }
  for (final p in [(-0.45, 0.06, 0xFFFF7EB6), (0.42, 0.05, 0xFF8BD3FF), (0.0, 0.12, 0xFFFFE066)]) {
    c.drawCircle(Offset(p.$1, base + p.$2), 0.1, _fill(Color(p.$3)));
  }
}

void _devil(Canvas c, _F f) {
  for (final s in [-1.0, 1.0]) {
    final h = Path()
      ..moveTo(0.4 * s, f.top + 0.05)
      ..quadraticBezierTo(0.45 * s, f.top - 0.5, 0.82 * s, f.top - 0.62)
      ..quadraticBezierTo(0.62 * s, f.top - 0.3, 0.7 * s, f.top + 0.05)
      ..close();
    _shadow(c, h);
    c.drawPath(h, _grad(Offset(0, f.top - 0.6), Offset(0, f.top + 0.05), [const Color(0xFFFF3B3B), const Color(0xFF9E0000)]));
    _gloss(c, Offset(0.48 * s, f.top - 0.1), Offset(0.55 * s, f.top - 0.35), 0.03);
  }
}

void _angel(Canvas c, _F f) {
  final ctr = Offset(0, f.top - 0.45);
  final r = Rect.fromCenter(center: ctr, width: 1.3, height: 0.34);
  c.drawOval(r, _stroke(const Color(0xAAFFE58A), 0.16)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.08));
  c.drawOval(r, _stroke(const Color(0xFFFFD54A), 0.09));
  c.drawOval(r, _stroke(const Color(0xFFFFF6C8), 0.03));
}

void _crown(Canvas c, double top) {
  final y = top - 0.15;
  final p = Path()
    ..moveTo(-0.82, y + 0.22)
    ..lineTo(-0.88, y - 0.44)
    ..lineTo(-0.44, y - 0.1)
    ..lineTo(0, y - 0.66)
    ..lineTo(0.44, y - 0.1)
    ..lineTo(0.88, y - 0.44)
    ..lineTo(0.82, y + 0.22)
    ..close();
  _shadow(c, p);
  c.drawPath(p, _grad(Offset(0, y - 0.66), Offset(0, y + 0.22), [const Color(0xFFFFF1A8), const Color(0xFFF2B51C), const Color(0xFFC98A0B)]));
  c.drawPath(p, _stroke(const Color(0xFF9C6A06), 0.04));
  c.drawRect(Rect.fromLTRB(-0.82, y + 0.08, 0.82, y + 0.22), _fill(const Color(0xFFD69A10)));
  for (final g in [(-0.88, -0.44, 0xFFFF007F), (0.0, -0.66, 0xFF06B6D4), (0.88, -0.44, 0xFFD946EF)]) {
    c.drawCircle(Offset(g.$1, y + g.$2), 0.085, _fill(Color(g.$3)));
    c.drawCircle(Offset(g.$1 - 0.025, y + g.$2 - 0.025), 0.025, _fill(Colors.white));
  }
  for (final x in [-0.5, 0.0, 0.5]) {
    c.drawCircle(Offset(x, y + 0.15), 0.06, _fill(const Color(0xFFFF007F)));
  }
  _gloss(c, Offset(-0.6, y - 0.05), Offset(-0.45, y - 0.15), 0.035);
}

void _tiara(Canvas c, double top) {
  final y = top + 0.02;
  final band = Path()
    ..moveTo(-0.9, y + 0.12)
    ..quadraticBezierTo(0, y - 0.18, 0.9, y + 0.12);
  c.drawPath(band, _stroke(const Color(0xFFD9DEE8), 0.07));
  for (var i = -3; i <= 3; i++) {
    final x = i * 0.25;
    final h = 0.22 + (3 - i.abs()) * 0.12;
    final by = y + 0.12 - (0.9 - x.abs()) * 0.33 + 0.02;
    final spike = Path()
      ..moveTo(x - 0.07, by)
      ..lineTo(x, by - h)
      ..lineTo(x + 0.07, by)
      ..close();
    c.drawPath(spike, _grad(Offset(x, by - h), Offset(x, by), [Colors.white, const Color(0xFFB9C2D6)]));
    c.drawCircle(Offset(x, by - h), 0.045, _fill(i == 0 ? const Color(0xFFFF4FA3) : const Color(0xFF9BE7FF)));
  }
}

void _flowers(Canvas c, double top) {
  const colors = [0xFFFF7EB6, 0xFFFFD166, 0xFFC084FC, 0xFFFF9EAA, 0xFF7DD3FC, 0xFFFFD166, 0xFFFF7EB6];
  for (var i = 0; i < 7; i++) {
    final t = i / 6;
    final x = -1.05 + 2.1 * t;
    final y = top + 0.1 - math.sin(t * math.pi) * 0.22;
    if (i < 6) {
      c.drawOval(Rect.fromCenter(center: Offset(x + 0.17, y + 0.07), width: 0.18, height: 0.08), _fill(const Color(0xFF34C46A)));
    }
    for (var k = 0; k < 5; k++) {
      final a = k * 2 * math.pi / 5;
      final pc = Offset(x + math.cos(a) * 0.1, y + math.sin(a) * 0.1);
      c.drawCircle(pc, 0.095, _radial(pc, 0.1, [Colors.white, Color(colors[i])]));
    }
    c.drawCircle(Offset(x, y), 0.065, _radial(Offset(x, y), 0.07, [const Color(0xFFFFF7C2), const Color(0xFFFFB300)]));
  }
}

void _butterfly(Canvas c, Offset at, double s, double rot, Color a, Color b) {
  c.save();
  c.translate(at.dx, at.dy);
  c.rotate(rot);
  c.scale(s);
  for (final side in [-1.0, 1.0]) {
    final up = _oval(Offset(0.28 * side, -0.14), 0.5, 0.42);
    final dn = _oval(Offset(0.2 * side, 0.18), 0.32, 0.28);
    c.drawPath(up, _grad(const Offset(0, -0.4), const Offset(0, 0.2), [a, b]));
    c.drawPath(dn, _grad(const Offset(0, 0), const Offset(0, 0.4), [b, a]));
    c.drawCircle(Offset(0.32 * side, -0.16), 0.06, _fill(Colors.white.withValues(alpha: 0.8)));
  }
  c.drawLine(const Offset(0, -0.25), const Offset(0, 0.3), _stroke(const Color(0xFF2A1A3A), 0.07));
  c.restore();
}

void _butterflies(Canvas c, double top) {
  _butterfly(c, Offset(-0.7, top - 0.1), 0.55, -0.4, const Color(0xFF7DD3FC), const Color(0xFFC084FC));
  _butterfly(c, Offset(0.05, top - 0.35), 0.7, 0.1, const Color(0xFFFF9EC7), const Color(0xFFFF4F9A));
  _butterfly(c, Offset(0.78, top - 0.05), 0.5, 0.45, const Color(0xFFFFE066), const Color(0xFFFF9F1C));
}

// ── face ──────────────────────────────────────────────────────────────────

void _blush(Canvas c, _F f) {
  for (final o in [f.cheekA, f.cheekB]) {
    final ctr = Offset(o.dx, math.max(o.dy, f.noseY - 0.05));
    c.drawOval(Rect.fromCenter(center: ctr, width: 0.55, height: 0.3),
        _radial(ctr, 0.3, [const Color(0x99FF4F8B), const Color(0x00FF4F8B)]));
    final h = _heart(ctr + const Offset(0.14, -0.22), 0.16);
    c.drawPath(h, _fill(const Color(0xFFFF4F8B)));
    for (var i = 0; i < 3; i++) {
      c.drawCircle(ctr + Offset(-0.08 + i * 0.08, 0.02 + (i.isEven ? 0 : 0.05)), 0.018, _fill(const Color(0x99A0522D)));
    }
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
  _shadow(c, p, blur: 0.03, a: 0.3);
  c.drawPath(p, _grad(Offset(0, y - 0.15), Offset(0, y + 0.18), [const Color(0xFF4A2E1E), const Color(0xFF1E120A)]));
}

void _clown(Canvas c, _F f) {
  final ctr = Offset(0, f.noseY - 0.02);
  c.drawCircle(ctr + const Offset(0, 0.03), 0.22, Paint()..color = Colors.black26..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.04));
  c.drawCircle(ctr, 0.22, _radial(ctr - const Offset(0.07, 0.07), 0.3, [const Color(0xFFFF6B6B), const Color(0xFFC40000)]));
  c.drawCircle(ctr - const Offset(0.08, 0.08), 0.05, _fill(Colors.white.withValues(alpha: 0.85)));
  for (final o in [f.cheekA, f.cheekB]) {
    final cc = Offset(o.dx, math.max(o.dy, f.noseY));
    c.drawPath(_star(cc, 0.12, points: 4, inner: 0.4, rot: 0), _fill(const Color(0xCC3B82F6)));
  }
}

void _sparkles(Canvas c, double top) {
  c.drawOval(Rect.fromCenter(center: Offset(0, top - 0.3), width: 1.3, height: 0.32),
      _stroke(const Color(0xFFFFE58A), 0.07)..maskFilter = const MaskFilter.blur(BlurStyle.solid, 0.04));
  const spots = [(-1.15, -0.5, 0.2), (1.2, -0.3, 0.16), (-0.95, 0.75, 0.13), (1.05, 0.95, 0.18), (0.75, -1.2, 0.12), (-0.6, -1.25, 0.1)];
  for (final s in spots) {
    final pos = Offset(s.$1, top * 0.5 + s.$2);
    c.drawPath(_star(pos, s.$3, points: 4, inner: 0.35), _fill(const Color(0xFFFFF7CC)));
    c.drawPath(_star(pos, s.$3 * 0.55, points: 4, inner: 0.35), _fill(Colors.white));
  }
}
