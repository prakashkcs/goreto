import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:love_vibe_pro/providers/auth_provider.dart';
import 'package:love_vibe_pro/screens/auth/login_screen.dart';
import 'package:love_vibe_pro/widgets/neon_ui.dart';

/// True only for a signed-in account (not guest, not signed out).
bool isSignedIn(BuildContext context) =>
    Provider.of<AuthProvider>(context, listen: false).isRealUser;

/// Full-screen "sign in first" page shown instead of screens that need an
/// account (profiles, chats) when a guest opens them from anywhere — feed
/// avatars, reels, search, notifications, the bottom tabs.
class GuestGate extends StatelessWidget {
  /// e.g. "view profiles", "chat".
  final String feature;
  final IconData icon;

  const GuestGate({super.key, required this.feature, this.icon = Icons.lock_outline_rounded});

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      extendBodyBehindAppBar: true,
      appBar: canPop
          ? AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
            )
          : null,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              LiquidLoveTokens.accentPink.withValues(alpha: 0.14),
              const Color(0xFF0A0A0A),
              LiquidLoveTokens.accentCyan.withValues(alpha: 0.07),
            ],
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: LiquidLoveTokens.accentPink.withValues(alpha: 0.12),
                      border: Border.all(color: LiquidLoveTokens.accentPink.withValues(alpha: 0.55), width: 2),
                      boxShadow: [
                        BoxShadow(color: LiquidLoveTokens.accentPink.withValues(alpha: 0.35), blurRadius: 30),
                      ],
                    ),
                    child: Icon(icon, size: 38, color: LiquidLoveTokens.accentPink),
                  ),
                  const SizedBox(height: 22),
                  const Text(
                    'Sign in to continue',
                    style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Create a free account or log in to $feature.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 15, height: 1.45),
                  ),
                  const SizedBox(height: 28),
                  NeonButtonPrimary(
                    text: 'Login',
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const LoginScreen()),
                    ),
                  ),
                  const SizedBox(height: 12),
                  GlassButton(
                    text: 'Sign up',
                    isOutlined: true,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SignupScreen()),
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
