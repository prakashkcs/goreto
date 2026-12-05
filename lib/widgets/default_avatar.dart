import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// Which default face to draw.
enum AvatarGender { male, female, unknown }

AvatarGender avatarGenderOf(dynamic g) {
  final s = (g ?? '').toString().trim().toLowerCase();
  if (s == 'male' || s == 'm' || s == 'man' || s == 'boy') return AvatarGender.male;
  if (s == 'female' || s == 'f' || s == 'woman' || s == 'girl') return AvatarGender.female;
  return AvatarGender.unknown;
}

/// Default profile picture when a user has none: a soft gradient circle
/// with a white head-and-shoulders figure. Man = cyan/blue with short hair,
/// woman = pink/purple with long hair, unknown = purple.
class DefaultAvatar extends StatelessWidget {
  /// Diameter; null fills the parent.
  final double? size;
  final AvatarGender gender;

  const DefaultAvatar({super.key, this.size, this.gender = AvatarGender.unknown});

  DefaultAvatar.of({super.key, this.size, dynamic gender})
      : gender = avatarGenderOf(gender);

  static const _male = [Color(0xFF06B6D4), Color(0xFF3B82F6)];
  static const _female = [Color(0xFFFF4FA3), Color(0xFFD946EF)];
  static const _unknown = [Color(0xFF8B5CF6), Color(0xFFD946EF)];

  @override
  Widget build(BuildContext context) {
    final colors = switch (gender) {
      AvatarGender.male => _male,
      AvatarGender.female => _female,
      AvatarGender.unknown => _unknown,
    };
    final box = size == null ? const SizedBox.expand() : SizedBox(width: size, height: size);
    return SizedBox(
      width: box.width,
      height: box.height,
      child: ClipOval(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
          ),
          child: CustomPaint(painter: _FigurePainter(gender)),
        ),
      ),
    );
  }
}

class _FigurePainter extends CustomPainter {
  final AvatarGender gender;
  _FigurePainter(this.gender);

  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width;
    final body = Paint()..color = Colors.white.withValues(alpha: 0.95);
    // Hair in a deep shade of the background so it reads as hair.
    final hair = Paint()
      ..color = switch (gender) {
        AvatarGender.male => const Color(0xFF0E3A6B),
        AvatarGender.female => const Color(0xFF7A1260),
        AvatarGender.unknown => const Color(0xFF4C1D95),
      };

    final headC = Offset(w * 0.5, w * 0.40);
    final headR = w * 0.165;

    if (gender == AvatarGender.female) {
      // Long hair behind the head, falling to the shoulders.
      final p = Path()
        ..moveTo(w * 0.29, w * 0.42)
        ..quadraticBezierTo(w * 0.27, w * 0.18, w * 0.5, w * 0.185)
        ..quadraticBezierTo(w * 0.73, w * 0.18, w * 0.71, w * 0.42)
        ..quadraticBezierTo(w * 0.72, w * 0.62, w * 0.76, w * 0.70)
        ..lineTo(w * 0.24, w * 0.70)
        ..quadraticBezierTo(w * 0.28, w * 0.62, w * 0.29, w * 0.42)
        ..close();
      canvas.drawPath(p, hair);
    }

    // Shoulders.
    final shoulders = Path()
      ..moveTo(w * 0.14, w * 1.02)
      ..quadraticBezierTo(w * 0.16, w * 0.66, w * 0.5, w * 0.64)
      ..quadraticBezierTo(w * 0.84, w * 0.66, w * 0.86, w * 1.02)
      ..close();
    canvas.drawPath(shoulders, body);

    // Head.
    canvas.drawCircle(headC, headR, body);

    if (gender == AvatarGender.male) {
      // Short hair cap.
      final cap = Path()
        ..addArc(Rect.fromCircle(center: headC.translate(0, -headR * 0.04), radius: headR * 1.05),
            3.55, 2.32)
        ..close();
      canvas.drawPath(cap, hair);
    } else if (gender == AvatarGender.female) {
      // Fringe over the top of the head.
      final fringe = Path()
        ..addArc(Rect.fromCircle(center: headC.translate(0, -headR * 0.03), radius: headR * 1.04),
            3.5, 2.42)
        ..close();
      canvas.drawPath(fringe, hair);
    }
  }

  @override
  bool shouldRepaint(covariant _FigurePainter old) => old.gender != gender;
}

/// A round profile photo that falls back to [DefaultAvatar] when the URL is
/// empty or fails to load.
class ProfileAvatar extends StatelessWidget {
  final String? url;
  final double size;
  final dynamic gender;

  const ProfileAvatar({super.key, required this.url, required this.size, this.gender});

  @override
  Widget build(BuildContext context) {
    final u = (url ?? '').trim();
    final fallback = DefaultAvatar.of(size: size, gender: gender);
    if (!u.startsWith('http')) return fallback;
    final px = (size * MediaQuery.devicePixelRatioOf(context)).round();
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: u,
        width: size,
        height: size,
        fit: BoxFit.cover,
        memCacheWidth: px,
        placeholder: (_, __) => fallback,
        errorWidget: (_, __, ___) => fallback,
      ),
    );
  }
}
