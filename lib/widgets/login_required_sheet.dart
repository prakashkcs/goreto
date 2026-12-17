import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:love_vibe_pro/providers/auth_provider.dart';
import 'package:love_vibe_pro/screens/auth/login_screen.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';

/// Sheet shown when a guest tries something that needs an account.
/// Floating dark-neon card, same look as the Create Post / Create Reel sheets.
class LoginRequiredSheet extends StatelessWidget {
  final String? message;
  final String? feature;

  const LoginRequiredSheet({super.key, this.message, this.feature});

  static Future<void> show(BuildContext context, {String? feature}) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.6),
      isScrollControlled: true,
      builder: (context) => LoginRequiredSheet(feature: feature),
    );
  }

  static const _pink = Color(0xFFFF2FB2);
  static const _violet = Color(0xFFD946EF);
  static const _purple = Color(0xFF8B5CF6);
  static const _cyan = Color(0xFF22D3EE);

  void _go(BuildContext context, Widget screen) {
    FeedbackFx.play(Fx.tap);
    final nav = Navigator.of(context);
    nav.pop();
    nav.push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final text = message ??
        'Sign up free to ${feature ?? "match, chat, like and post"}.';

    return Padding(
      padding: EdgeInsets.fromLTRB(10, 0, 10, 10 + bottom),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.8,
        ),
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(28),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              _pink.withValues(alpha: 0.7),
              _purple.withValues(alpha: 0.25),
              _cyan.withValues(alpha: 0.6),
            ],
          ),
          boxShadow: [
            BoxShadow(
              color: _violet.withValues(alpha: 0.28),
              blurRadius: 40,
              spreadRadius: -8,
              offset: const Offset(0, 10),
            ),
          ],
        ),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(27),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1A1226), Color(0xFF0E0B15)],
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Handle + close
                SizedBox(
                  height: 30,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 40,
                        height: 4.5,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                      Positioned(
                        right: -6,
                        child: IconButton(
                          tooltip: 'Close',
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.pop(context),
                          icon: Icon(Icons.close_rounded,
                              size: 20,
                              color: Colors.white.withValues(alpha: 0.55)),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                _hero(),
                const SizedBox(height: 18),
                ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    colors: [Colors.white, Color(0xFFF5D0FE)],
                  ).createShader(r),
                  child: const Text(
                    'Join Goreto to continue',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 14.5,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    _perk(Icons.favorite_rounded, 'Match',
                        const [_pink, _violet]),
                    const SizedBox(width: 8),
                    _perk(Icons.chat_bubble_rounded, 'Chat & call',
                        const [Color(0xFF22C55E), Color(0xFF06B6D4)]),
                    const SizedBox(width: 8),
                    _perk(Icons.play_circle_fill_rounded, 'Post reels',
                        const [Color(0xFF3B82F6), _cyan]),
                  ],
                ),
                const SizedBox(height: 22),
                _primaryButton(
                  label: 'Create free account',
                  onTap: () => _go(context, const SignupScreen()),
                ),
                const SizedBox(height: 10),
                _secondaryButton(
                  onTap: () => _go(context, const LoginScreen()),
                ),
                const SizedBox(height: 6),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white.withValues(alpha: 0.5),
                  ),
                  child: const Text(
                    'Not now, keep browsing',
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hero() {
    return SizedBox(
      width: 96,
      height: 96,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  _pink.withValues(alpha: 0.28),
                  _purple.withValues(alpha: 0.0),
                ],
              ),
            ),
          ),
          Container(
            width: 70,
            height: 70,
            padding: const EdgeInsets.all(2),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: SweepGradient(
                colors: [_pink, _violet, _cyan, _pink],
              ),
            ),
            child: Container(
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF160F22),
              ),
              child: ShaderMask(
                shaderCallback: (r) => const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [_pink, _violet],
                ).createShader(r),
                child: const Icon(Icons.favorite_rounded,
                    size: 32, color: Colors.white),
              ),
            ),
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(colors: [_purple, _cyan]),
                border: Border.all(color: const Color(0xFF160F22), width: 2.5),
              ),
              child: const Icon(Icons.lock_rounded,
                  size: 12.5, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _perk(IconData icon, String label, List<Color> colors) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
        ),
        child: Column(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(colors: colors),
                boxShadow: [
                  BoxShadow(
                    color: colors.first.withValues(alpha: 0.35),
                    blurRadius: 12,
                    spreadRadius: -3,
                  ),
                ],
              ),
              child: Icon(icon, size: 16, color: Colors.white),
            ),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _primaryButton({required String label, required VoidCallback onTap}) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: const LinearGradient(colors: [_pink, _violet, _purple]),
          boxShadow: [
            BoxShadow(
              color: _pink.withValues(alpha: 0.4),
              blurRadius: 22,
              spreadRadius: -6,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Center(
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _secondaryButton({required VoidCallback onTap}) {
    return SizedBox(
      width: double.infinity,
      height: 50,
      child: Material(
        color: Colors.white.withValues(alpha: 0.05),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Center(
            child: Text.rich(
              TextSpan(
                text: 'Already have an account? ',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
                children: const [
                  TextSpan(
                    text: 'Log in',
                    style: TextStyle(
                      color: Color(0xFFF9A8D4),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Helper function to check auth and show sheet if needed
/// Returns true if authenticated, false if guest (shows sheet)
bool requireAuth(BuildContext context, {String? feature}) {
  try {
    final authProvider = context.read<AuthProvider>();

    if (authProvider.isAuthenticated) {
      return true;
    }

    // Show login required sheet
    LoginRequiredSheet.show(context, feature: feature);
    return false;
  } catch (e) {
    // If AuthProvider is not available, return true to avoid blocking
    return true;
  }
}
