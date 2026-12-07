import 'package:flutter/material.dart';

/// The app's logo + name, the same on every tab header (Home, Match, ...).
class GoretoBrand extends StatelessWidget {
  const GoretoBrand({super.key});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Image.asset(
          'assets/images/goreto.png',
          width: 28,
          height: 28,
          cacheWidth: 96,
          filterQuality: FilterQuality.medium,
        ),
        const SizedBox(width: 7),
        const Text(
          'Goreto',
          style: TextStyle(
            color: Color(0xFFF2078F),
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.2,
            height: 1.0,
          ),
        ),
      ],
    );
  }
}
