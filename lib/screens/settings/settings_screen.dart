import 'dart:io';
import 'package:love_vibe_pro/screens/settings/blink_scroll_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:image_picker/image_picker.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/core/theme.dart';
import 'package:love_vibe_pro/services/settings_store.dart';
import 'package:love_vibe_pro/services/kyc_status_controller.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/screens/profile_screen.dart';
import 'package:love_vibe_pro/screens/home_screen.dart';
import 'package:love_vibe_pro/screens/settings/kyc_screen.dart';
import 'package:love_vibe_pro/screens/settings/wallet_screen.dart';
import 'package:love_vibe_pro/screens/settings/pay_per_minute_screen.dart';
import 'package:love_vibe_pro/screens/settings/manage_plans_screen.dart';
import 'package:love_vibe_pro/screens/settings/active_subscribers_screen.dart';

import 'package:love_vibe_pro/screens/settings/account_security_screen.dart';
import 'package:love_vibe_pro/screens/settings/username_screen.dart';
import 'package:love_vibe_pro/screens/settings/privacy_controls_screen.dart';
import 'package:love_vibe_pro/screens/settings/blocked_users_screen.dart';
import 'package:love_vibe_pro/screens/settings/nearby_blocked_screen.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/screens/settings/delete_account_screen.dart';
import 'package:love_vibe_pro/screens/settings/deactivate_account_screen.dart';
import 'package:love_vibe_pro/screens/settings/legal_screen.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/services/video_call/beauty_filter.dart';
import 'package:love_vibe_pro/screens/settings/beauty_filter_screen.dart';
import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/services/system_ui_prefs.dart';
import 'package:love_vibe_pro/widgets/default_avatar.dart';
import 'package:love_vibe_pro/services/app_flags.dart';
import 'package:love_vibe_pro/models/user_profile.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  SettingsStore? _settingsStore;
  bool _isLoading = true;

  // Settings values
  String _subscriptionStatus = 'inactive';
  bool _kycVerified = false;
  String _kycStatus = 'not_submitted';
  double _walletBalance = 0.0;
  String _referralCode = '';

  void _onKycStatusChanged() async {
    if (_settingsStore == null) return;
    final kycStatus = await _settingsStore!.getKycStatus();
    final kycVerified = await _settingsStore!.getKycVerified();
    final subscriptionStatus = await _settingsStore!.getSubscriptionStatus();

    if (mounted &&
        (_kycStatus != kycStatus ||
            _kycVerified != kycVerified ||
            _subscriptionStatus != subscriptionStatus)) {
      setState(() {
        _kycStatus = kycStatus;
        _kycVerified = kycVerified;
        _subscriptionStatus = subscriptionStatus;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    KycStatusController.instance.addListener(_onKycStatusChanged);
    _loadSettings();
  }

  @override
  void dispose() {
    KycStatusController.instance.removeListener(_onKycStatusChanged);
    super.dispose();
  }

  Future<void> _loadSettings() async {
    _settingsStore = await SettingsStore.getInstance();
    BeautyFilter.load();
    SystemUiPrefs.load();
    AppFlags.load().then((_) {
      if (mounted) setState(() {});
    });

    // Show screen immediately using locally-stored values — no network needed.
    final local = await Future.wait([
      _settingsStore!.getSubscriptionStatus(),
      _settingsStore!.getKycStatus(),
      _settingsStore!.getKycVerified(),
      _settingsStore!.getWalletBalance(),
      _settingsStore!.getReferralCode(),
    ]);
    if (mounted) {
      setState(() {
        _subscriptionStatus = local[0] as String;
        _kycStatus = local[1] as String;
        _kycVerified = local[2] as bool;
        _walletBalance = local[3] as double;
        _referralCode = local[4] as String;
        _isLoading = false;
      });
    }

    // Refresh from network in background — updates UI when done.
    _refreshSettingsFromNetwork();
  }

  Future<void> _refreshSettingsFromNetwork() async {
    try {
      await Future.wait([
        KycStatusController.instance.init(refresh: true),
        ProfileService().getMyProfile(forceRefresh: true),
      ]);
    } catch (_) {}
    if (_settingsStore == null || !mounted) return;

    // Fetch live wallet balance from the API and persist it so every screen
    // that reads from SettingsStore sees the latest value without having to
    // open the wallet page first.
    try {
      final walletInfo = await ApiService().getWalletBalanceRemote();
      final liveBalance = walletInfo.coins.toDouble();
      await _settingsStore!.setWalletBalance(liveBalance);
      if (mounted) setState(() => _walletBalance = liveBalance);
    } catch (_) {}

    try {
      final fresh = await Future.wait([
        _settingsStore!.getSubscriptionStatus(),
        _settingsStore!.getKycStatus(),
        _settingsStore!.getKycVerified(),
        _settingsStore!.getReferralCode(),
      ]);
      if (mounted) {
        setState(() {
          _subscriptionStatus = fresh[0] as String;
          _kycStatus = fresh[1] as String;
          _kycVerified = fresh[2] as bool;
          _referralCode = fresh[3] as String;
        });
      }
    } catch (_) {}
  }

  void _showComingSoon(String feature) {
    NeonToast.info(context, '$feature coming soon!');
  }

  void _hapticFeedback() {
    FeedbackFx.play(Fx.tap);
  }

  // Monetization (subscription plans, subscribers, chat packages) needs KYC
  // plus an active status. An admin "disabled" wins over everything, so the
  // user is told that instead of being sent to KYC.
  bool get _monetizationDisabled => _subscriptionStatus == 'disabled';
  bool get _monetizationOpen =>
      !_monetizationDisabled && _kycVerified && _subscriptionStatus == 'active';

  String _lockedSubtitle(String whenOpen) {
    if (_monetizationDisabled) return 'Turned off by admin';
    if (!_kycVerified) return 'KYC verification required';
    if (_subscriptionStatus != 'active') return 'Not activated yet';
    return whenOpen;
  }

  void _openMonetization(String feature, VoidCallback open) {
    if (_monetizationDisabled) {
      _showStatusInactiveDialog(feature);
    } else if (!_kycVerified) {
      _showKycRequiredDialog();
    } else if (_subscriptionStatus != 'active') {
      _showStatusInactiveDialog(feature);
    } else {
      open();
    }
  }

  void _showStatusInactiveDialog(String feature) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: Color(0xFFFF0055), width: 1.2),
        ),
        title: Text(
          _monetizationDisabled
              ? 'Monetization turned off'
              : 'Monetization Locked',
          style: const TextStyle(color: Colors.white),
        ),
        content: Text(
          _monetizationDisabled
              ? 'An admin has turned off monetization for your account, so $feature is not available. Contact support if you think this is a mistake.'
              : 'Monetization turns on automatically once your KYC is approved. If it still shows inactive, pull to refresh or contact support.',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK', style: TextStyle(color: Color(0xFFFF0055))),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0B0911),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: GalacticTheme.laserPink),
            )
          : Stack(
              children: [
                // Soft neon glow behind the header.
                Positioned(
                  top: -120,
                  left: -60,
                  right: -60,
                  height: 300,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          colors: [
                            const Color(0xFFD946EF).withValues(alpha: 0.18),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  bottom: false,
                  child: CustomScrollView(
                    physics: const BouncingScrollPhysics(),
                    slivers: [
                      SliverToBoxAdapter(child: _buildHeader()),
                      SliverToBoxAdapter(child: _buildProfileCard()),

                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'General',
                          icon: Icons.tune_rounded,
                          color: const Color(0xFF06B6D4),
                          children: [
                            if (SystemUiPrefs.supported)
                              _buildFxSwitch(
                                SystemUiPrefs.hideNavBar,
                                icon: Icons.fullscreen_rounded,
                                title: 'Hide navigation bar',
                                subtitle:
                                    'Hide Back / Home / Recents while using Goreto. Swipe up to show.',
                                color: const Color(0xFF8B5CF6),
                                onChanged: SystemUiPrefs.setHideNavBar,
                              ),
                            _buildFxSwitch(
                              FeedbackFx.soundOn,
                              icon: Icons.music_note_rounded,
                              title: 'Sound effects',
                              subtitle:
                                  'Soft sounds for likes, sends, gifts and taps',
                              color: const Color(0xFF06B6D4),
                            ),
                            _buildFxSwitch(
                              FeedbackFx.hapticsOn,
                              icon: Icons.vibration_rounded,
                              title: 'Vibration',
                              subtitle: 'Light vibration when you tap and like',
                              color: const Color(0xFFFF007F),
                            ),
                            _buildNavigationTile(
                              icon: Icons.remove_red_eye_rounded,
                              label: 'Blink to scroll',
                              subtitle:
                                  'Scroll the feed and reels hands-free with your eyes',
                              color: const Color(0xFFD946EF),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (_) => const BlinkScrollScreen()),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Account',
                          icon: Icons.person_outline_rounded,
                          color: const Color(0xFFD946EF),
                          children: [
                            _buildNavigationTile(
                              icon: Icons.person,
                              label: 'Profile Settings',
                              subtitle: 'Edit your profile information',
                              color: const Color(0xFFD946EF),
                              // Open the Profile TAB (with bottom nav) — the latest
                              // profile UI — instead of pushing a bare screen.
                              onTap: () {
                                if (HomeScreen.switchToProfileTab != null) {
                                  Navigator.popUntil(context, (r) => r.isFirst);
                                  HomeScreen.switchToProfileTab!();
                                } else {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) => const ProfileScreen(),
                                    ),
                                  );
                                }
                              },
                            ),
                            _buildNavigationTile(
                              icon: Icons.alternate_email,
                              label: 'Username',
                              subtitle: 'Set your unique @username',
                              color: const Color(0xFFD946EF),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const UsernameScreen(),
                                ),
                              ),
                            ),
                            _buildNavigationTile(
                              icon: Icons.security,
                              label: 'Account Security',
                              subtitle: 'Change email, password & sessions',
                              color: const Color(0xFF06B6D4),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const AccountSecurityScreen(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Privacy & Safety',
                          icon: Icons.shield_outlined,
                          color: const Color(0xFFF97316),
                          children: [
                            _buildNavigationTile(
                              icon: Icons.lock_outline,
                              label: 'Privacy Controls',
                              subtitle: 'Manage your privacy settings',
                              color: const Color(0xFFF97316),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const PrivacyControlsScreen(),
                                ),
                              ),
                            ),
                            _buildNavigationTile(
                              icon: Icons.block,
                              label: 'Blocked Users',
                              subtitle: 'Manage blocked accounts',
                              color: const Color(0xFFEF4444),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const BlockedUsersScreen(),
                                ),
                              ),
                            ),
                            _buildNavigationTile(
                              icon: Icons.location_off_rounded,
                              label: 'Blocked Nearby Users',
                              subtitle: 'Manage nearby alert blocks',
                              color: const Color(0xFFFF6B35),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const NearbyBlockedScreen(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Camera & Video',
                          icon: Icons.videocam_outlined,
                          color: const Color(0xFFD946EF),
                          children: [
                            _buildBeautyFilterTile(),
                          ],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Wallet',
                          icon: Icons.account_balance_wallet_outlined,
                          color: const Color(0xFFFFC83D),
                          children: [_buildWalletBalanceCard()],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Creator & Subscriptions',
                          icon: Icons.workspace_premium_outlined,
                          color: const Color(0xFFD946EF),
                          children: [
                            _buildCreatorStatusCard(),
                            _buildNavigationTile(
                              icon: Icons.manage_accounts,
                              label: 'Manage Subscription Plans',
                              subtitle: _lockedSubtitle(
                                  'Create plans for subscriber-only content'),
                              color: const Color(0xFFD946EF),
                              isLocked: !_monetizationOpen,
                              onTap: () => _openMonetization(
                                'Subscription Plans',
                                () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const ManagePlansScreen(),
                                  ),
                                ),
                              ),
                            ),
                            _buildNavigationTile(
                              icon: Icons.star,
                              label: 'Active Subscriber',
                              subtitle: _lockedSubtitle(
                                  'View your current subscribers'),
                              color: const Color(0xFFFFD700),
                              isLocked: !_monetizationOpen,
                              onTap: () => _openMonetization(
                                'Active Subscriber',
                                () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const ActiveSubscribersScreen(),
                                  ),
                                ),
                              ),
                            ),
                            _buildNavigationTile(
                              icon:
                                  null, // Signals _buildNavigationTile to use CoinIcon or similar
                              label: 'Chat Time Packages',
                              subtitle:
                                  _lockedSubtitle('Manage your time packages'),
                              color: const Color(0xFF22C55E),
                              isLocked: !_monetizationOpen,
                              onTap: () => _openMonetization(
                                'Chat Time Packages',
                                () async {
                                  await Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          const PayPerMinuteScreen(),
                                    ),
                                  );
                                  _loadSettings();
                                },
                              ),
                            ),
                            _buildNavigationTile(
                              icon: Icons.upload_file,
                              label: 'Complete KYC',
                              subtitle: _getKycSubtitle(),
                              color: _getKycColor(),
                              onTap: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const KycScreen(),
                                  ),
                                );
                                _loadSettings();
                              },
                            ),
                          ],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Help & Legal',
                          icon: Icons.help_outline_rounded,
                          color: const Color(0xFF06B6D4),
                          children: [
                            _buildNavigationTile(
                              icon: Icons.flag_outlined,
                              label: 'Report a Problem',
                              subtitle: 'Report bugs, abuse or concerns',
                              color: const Color(0xFFFF007F),
                              onTap: () => _showSystemReportSheet(),
                            ),
                            _buildNavigationTile(
                              icon: Icons.mail_outline_rounded,
                              label: 'Contact Us',
                              subtitle: 'help@goreto.org',
                              color: const Color(0xFF22C55E),
                              onTap: () async {
                                final ok = await launchUrl(Uri.parse(
                                        'mailto:help@goreto.org?subject=Goreto%20support'))
                                    .catchError((_) => false);
                                if (!ok) {
                                  await Clipboard.setData(
                                      const ClipboardData(text: 'help@goreto.org'));
                                  if (context.mounted) {
                                    NeonToast.info(context, 'Email copied: help@goreto.org');
                                  }
                                }
                              },
                            ),
                            _buildNavigationTile(
                              icon: Icons.info_outline,
                              label: 'About',
                              subtitle: 'App version and info',
                              color: const Color(0xFF06B6D4),
                              onTap: () => _showAboutDialog(),
                            ),
                            _buildNavigationTile(
                              icon: Icons.description_outlined,
                              label: 'Terms of Service',
                              subtitle: 'Read our terms',
                              color: const Color(0xFFF97316),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const LegalScreen(type: 'terms'))),
                            ),
                            _buildNavigationTile(
                              icon: Icons.privacy_tip_outlined,
                              label: 'Privacy Policy',
                              subtitle: 'Read our privacy policy',
                              color: const Color(0xFF22C55E),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) =>
                                          const LegalScreen(type: 'privacy'))),
                            ),
                            _buildNavigationTile(
                              icon: Icons.gavel_outlined,
                              label: 'Community & Content Policy',
                              subtitle: 'What is and isn\'t allowed',
                              color: const Color(0xFF8B5CF6),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const LegalScreen(
                                          type: 'content_policy'))),
                            ),
                            _buildNavigationTile(
                              icon: Icons.child_care_outlined,
                              label: 'Child Safety Standards',
                              subtitle: 'Our zero-tolerance CSAE policy',
                              color: const Color(0xFF06B6D4),
                              onTap: () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                      builder: (_) => const LegalScreen(
                                          type: 'child_safety'))),
                            ),
                          ],
                        ),
                      ),
                      SliverToBoxAdapter(
                        child: _buildSection(
                          title: 'Danger zone',
                          icon: Icons.warning_amber_rounded,
                          color: const Color(0xFFFF0055),
                          children: [
                            _buildNavigationTile(
                              icon: Icons.pause_circle_outline,
                              label: 'Deactivate Account',
                              subtitle: 'Temporarily hide your account',
                              color: const Color(0xFFFF9500),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const DeactivateAccountScreen(),
                                ),
                              ),
                            ),
                            _buildNavigationTile(
                              icon: Icons.delete_forever,
                              label: 'Delete Account',
                              subtitle: 'Permanently delete your account',
                              color: const Color(0xFFFF0055),
                              isDestructive: true,
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const DeleteAccountScreen(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Version + bottom room
                      SliverToBoxAdapter(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(0, 6, 0, 40),
                          child: Center(
                            child: Text(
                              'Goreto',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.25),
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.5,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }

  void _openProfile() {
    FeedbackFx.play(Fx.tap);
    if (HomeScreen.switchToProfileTab != null) {
      Navigator.popUntil(context, (r) => r.isFirst);
      HomeScreen.switchToProfileTab!();
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const ProfileScreen()),
      );
    }
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      child: Row(
        children: [
          GestureDetector(
            onTap: () {
              FeedbackFx.play(Fx.close);
              Navigator.pop(context);
            },
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              ),
              child: const Icon(Icons.arrow_back_ios_new_rounded,
                  color: Colors.white, size: 17),
            ),
          ),
          const SizedBox(width: 14),
          const Text(
            'Settings',
            style: TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ),
    );
  }

  /// Who is signed in, with a way to their profile.
  Widget _buildProfileCard() {
    final ps = ProfileService.instance;
    return ValueListenableBuilder<UserProfile?>(
      valueListenable: ps.currentProfileNotifier,
      builder: (context, current, _) {
        return FutureBuilder<UserProfile?>(
          future: current == null ? ps.getCachedOrFetchCurrentUser() : null,
          builder: (context, snap) {
            final p = current ?? snap.data;
            final name =
                (p?.name ?? '').trim().isEmpty ? 'Your profile' : p!.name;
            final handle = (p?.username ?? '').trim();
            final photo = (p?.avatar.isNotEmpty == true)
                ? p!.avatar
                : (p?.profilePicUrl ?? '');
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
              child: GestureDetector(
                onTap: _openProfile,
                child: Container(
                  padding: const EdgeInsets.all(1),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    gradient: LinearGradient(colors: [
                      const Color(0xFFFF007F).withValues(alpha: 0.6),
                      const Color(0xFF06B6D4).withValues(alpha: 0.5),
                    ]),
                  ),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: const Color(0xFF15111F),
                      borderRadius: BorderRadius.circular(19),
                    ),
                    child: Row(
                      children: [
                        ProfileAvatar(url: photo, size: 52, gender: p?.gender),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 17,
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 3),
                              Text(
                                  handle.isNotEmpty
                                      ? '@$handle'
                                      : 'View and edit your profile',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.5),
                                      fontSize: 12.5)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            gradient: const LinearGradient(
                              colors: [Color(0xFFFF007F), Color(0xFFD946EF)],
                            ),
                          ),
                          child: const Text('Profile',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// A category: small coloured label, then one rounded card holding its
  /// rows with thin dividers between them.
  Widget _buildSection({
    required String title,
    required IconData icon,
    required List<Widget> children,
    Color color = const Color(0xFFD946EF),
  }) {
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0 &&
          children[i - 1] is _SettingsRow &&
          children[i] is _SettingsRow) {
        items.add(Padding(
          padding: const EdgeInsets.only(left: 62),
          child:
              Container(height: 1, color: Colors.white.withValues(alpha: 0.05)),
        ));
      }
      items.add(children[i]);
    }
    final danger = title.toLowerCase().contains('danger');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 0, 6, 8),
            child: Row(
              children: [
                Icon(icon, color: color, size: 15),
                const SizedBox(width: 7),
                Text(
                  title.toUpperCase(),
                  style: TextStyle(
                    color: color.withValues(alpha: 0.9),
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.3,
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF15111F),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: danger
                    ? const Color(0xFFFF0055).withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.06),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: items),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Rounded-square icon used at the start of every row.
  Widget _rowIcon(Widget icon, Color color) => Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              color.withValues(alpha: 0.30),
              color.withValues(alpha: 0.12)
            ],
          ),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        alignment: Alignment.center,
        child: icon,
      );

  Widget _rowTexts(String title, String subtitle,
          {Color titleColor = Colors.white, Color? subColor}) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: titleColor,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 2),
          Text(subtitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: subColor ?? Colors.white.withValues(alpha: 0.45),
                  fontSize: 12)),
        ],
      );

  Widget _buildFxSwitch(
    ValueNotifier<bool> value, {
    required IconData icon,
    required String title,
    required String subtitle,
    required Color color,
    ValueChanged<bool>? onChanged,
  }) {
    return _SettingsRow(
      child: ValueListenableBuilder<bool>(
        valueListenable: value,
        builder: (_, on, __) => InkWell(
          onTap: () {
            final v = !on;
            if (onChanged != null) {
              onChanged(v);
            } else {
              value.value = v;
            }
            FeedbackFx.play(Fx.toggle);
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            child: Row(
              children: [
                _rowIcon(Icon(icon, color: color, size: 18), color),
                const SizedBox(width: 14),
                Expanded(child: _rowTexts(title, subtitle)),
                Transform.scale(
                  scale: 0.85,
                  child: Switch(
                    value: on,
                    onChanged: (v) {
                      if (onChanged != null) {
                        onChanged(v);
                      } else {
                        value.value = v;
                      }
                      FeedbackFx.play(Fx.toggle);
                    },
                    activeThumbColor: Colors.white,
                    activeTrackColor: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Beauty filter: switch, plus a clear "Adjust" row that opens the live
  /// preview screen (camera, reels, photos, live streams and video calls).
  Widget _buildBeautyFilterTile() {
    const color = Color(0xFFD946EF);
    void openAdjust() {
      FeedbackFx.play(Fx.open);
      Navigator.push(context,
          MaterialPageRoute(builder: (_) => const BeautyFilterScreen()));
    }

    return _SettingsRow(
      child: ValueListenableBuilder<bool>(
        valueListenable: BeautyFilter.enabled,
        builder: (_, on, __) => Column(
          children: [
            InkWell(
              onTap: openAdjust,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 6),
                child: Row(
                  children: [
                    _rowIcon(
                        Icon(
                            on
                                ? Icons.face_retouching_natural
                                : Icons.face_retouching_off,
                            color: color,
                            size: 18),
                        color),
                    const SizedBox(width: 14),
                    Expanded(
                        child: _rowTexts('Beauty filter',
                            'Camera, reels, live and video calls')),
                    Transform.scale(
                      scale: 0.85,
                      child: Switch(
                        value: on,
                        onChanged: (_) {
                          FeedbackFx.play(Fx.toggle);
                          BeautyFilter.toggle();
                        },
                        activeThumbColor: Colors.white,
                        activeTrackColor: color,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: openAdjust,
              child: Container(
                margin: const EdgeInsets.fromLTRB(62, 0, 14, 12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(colors: [
                    const Color(0xFFFF007F).withValues(alpha: 0.18),
                    color.withValues(alpha: 0.10),
                  ]),
                  border: Border.all(color: color.withValues(alpha: 0.35)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.tune_rounded, color: color, size: 16),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text('Adjust filter  ·  live preview',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600)),
                    ),
                    Icon(Icons.chevron_right_rounded,
                        color: Colors.white70, size: 19),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNavigationTile({
    required IconData? icon,
    required String label,
    required String subtitle,
    required Color color,
    bool isDestructive = false,
    bool isLocked = false,
    required VoidCallback onTap,
  }) {
    final c = isLocked
        ? Colors.grey
        : (isDestructive ? const Color(0xFFFF3B5C) : color);
    final Widget glyph = isLocked
        ? const Icon(Icons.lock_rounded, color: Colors.grey, size: 17)
        : (icon == null
            ? CoinIcon(size: 18, color: c)
            : Icon(icon, color: c, size: 18));
    return _SettingsRow(
      child: InkWell(
        onTap: () {
          _hapticFeedback();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 11, 12, 11),
          child: Row(
            children: [
              _rowIcon(glyph, c),
              const SizedBox(width: 14),
              Expanded(
                child: _rowTexts(
                  label,
                  subtitle,
                  titleColor: isLocked
                      ? Colors.grey
                      : (isDestructive
                          ? const Color(0xFFFF3B5C)
                          : Colors.white),
                  subColor:
                      isLocked ? Colors.grey.withValues(alpha: 0.6) : null,
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  color: Colors.white.withValues(alpha: isLocked ? 0.15 : 0.3),
                  size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openWallet() async {
    FeedbackFx.play(Fx.open);
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const WalletScreen()));
    _loadSettings();
  }

  /// Wallet: balance in a golden glass card; tap to open the wallet.
  Widget _buildWalletBalanceCard() {
    const gold = Color(0xFFFFC83D);
    return Padding(
      padding: const EdgeInsets.all(10),
      child: GestureDetector(
        onTap: _openWallet,
        child: Container(
          height: 132,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3A2A06), Color(0xFF1A1208), Color(0xFF2A0F24)],
            ),
            border: Border.all(color: gold.withValues(alpha: 0.35)),
            boxShadow: [
              BoxShadow(color: gold.withValues(alpha: 0.15), blurRadius: 18, spreadRadius: -4),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: Stack(
              children: [
                // Big faint coin.
                Positioned(
                  right: -18,
                  top: -14,
                  child: Opacity(
                    opacity: 0.16,
                    child: CoinIcon(size: 130, color: gold),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('WALLET BALANCE',
                          style: TextStyle(
                              color: gold.withValues(alpha: 0.85),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.3)),
                      const Spacer(),
                      Row(
                        children: [
                          const CoinIcon(size: 26, color: gold),
                          const SizedBox(width: 7),
                          TweenAnimationBuilder<double>(
                            tween: Tween(begin: 0, end: _walletBalance),
                            duration: const Duration(milliseconds: 900),
                            curve: Curves.easeOutCubic,
                            builder: (_, v, __) => Text(
                              v == v.roundToDouble() && _walletBalance == _walletBalance.roundToDouble()
                                  ? v.round().toString()
                                  : v.toStringAsFixed(2),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 30,
                                  fontWeight: FontWeight.w900,
                                  height: 1.0),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text('coins',
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 12.5)),
                          ),
                        ],
                      ),
                      const Spacer(),
                      Row(
                        children: [
                          Text('Buy coins · Earnings · History',
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11.5)),
                          const Spacer(),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              gradient: const LinearGradient(colors: [Color(0xFFFFD873), gold]),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('Open wallet',
                                    style: TextStyle(
                                        color: Color(0xFF2A1A00),
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900)),
                                SizedBox(width: 2),
                                Icon(Icons.chevron_right_rounded, color: Color(0xFF2A1A00), size: 16),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Creator status: the three steps to earn (KYC sent → KYC approved →
  /// monetization on) with a progress line and a clear status.
  Widget _buildCreatorStatusCard() {
    final kyc = _kycStatus.toLowerCase();
    final kycSent = kyc == 'pending' || kyc == 'verified' || kyc == 'approved' || _kycVerified;
    final kycOk = _kycVerified || kyc == 'verified' || kyc == 'approved';
    final kycRejected = kyc == 'rejected';
    final monetOn = _monetizationOpen;

    final Color accent;
    final String headline;
    final String sub;
    if (_monetizationDisabled) {
      accent = const Color(0xFFFF3B5C);
      headline = 'Monetization turned off';
      sub = 'An admin turned it off for your account.';
    } else if (monetOn) {
      accent = const Color(0xFF22C55E);
      headline = 'You can earn';
      sub = 'Plans, subscribers and paid chat are on.';
    } else if (kycRejected) {
      accent = const Color(0xFFFF3B5C);
      headline = 'KYC was rejected';
      sub = 'Check the reason and send it again.';
    } else if (kycSent && !kycOk) {
      accent = const Color(0xFFF59E0B);
      headline = 'KYC under review';
      sub = 'Usually within 24 hours.';
    } else if (kycOk) {
      accent = const Color(0xFFF59E0B);
      headline = 'Almost there';
      sub = 'Monetization turns on shortly after approval.';
    } else if (!AppFlags.kycOpen.value) {
      accent = const Color(0xFF8B5CF6);
      headline = 'Earning opens soon';
      sub = 'KYC verification is coming soon.';
    } else {
      accent = const Color(0xFFD946EF);
      headline = 'Start earning on Goreto';
      sub = 'Verify your identity (KYC) to sell plans and paid chat.';
    }

    Widget step(String label, bool done, bool current, IconData icon) {
      final c = done ? const Color(0xFF22C55E) : (current ? accent : Colors.white24);
      return Expanded(
        child: Column(
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: done ? c : c.withValues(alpha: 0.12),
                border: Border.all(color: c, width: 1.5),
                boxShadow: done || current
                    ? [BoxShadow(color: c.withValues(alpha: 0.4), blurRadius: 8)]
                    : null,
              ),
              child: Icon(done ? Icons.check_rounded : icon,
                  color: done ? Colors.white : c, size: 16),
            ),
            const SizedBox(height: 5),
            Text(label,
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: done || current ? Colors.white : Colors.white38,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      );
    }

    Widget line(bool done) => Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 18),
            child: Container(
              height: 2,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(1),
                gradient: done
                    ? const LinearGradient(colors: [Color(0xFF22C55E), Color(0xFF22C55E)])
                    : LinearGradient(colors: [Colors.white12, Colors.white.withValues(alpha: 0.06)]),
              ),
            ),
          ),
        );

    return Padding(
      padding: const EdgeInsets.all(10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [accent.withValues(alpha: 0.20), accent.withValues(alpha: 0.05)],
          ),
          border: Border.all(color: accent.withValues(alpha: 0.35)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    color: accent.withValues(alpha: 0.2),
                  ),
                  child: Icon(
                    monetOn ? Icons.workspace_premium_rounded : Icons.rocket_launch_rounded,
                    color: accent,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(headline,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(sub,
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: accent.withValues(alpha: 0.18),
                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                  ),
                  child: Text(
                    _monetizationDisabled ? 'Off' : (monetOn ? 'Active' : 'Inactive'),
                    style: TextStyle(color: accent, fontSize: 11, fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                step('Send KYC', kycSent, !kycSent || kycRejected, Icons.badge_outlined),
                line(kycSent && !kycRejected),
                step('Approved', kycOk, kycSent && !kycOk && !kycRejected, Icons.verified_outlined),
                line(kycOk),
                step('Earning', monetOn, kycOk && !monetOn, Icons.payments_outlined),
              ],
            ),
          ],
        ),
      ),
    );
  }


  String _getKycSubtitle() {
    switch (_kycStatus) {
      case 'verified':
        return 'Your identity is verified';
      case 'pending':
        return 'Under review...';
      case 'rejected':
        return AppFlags.kycOpen.value ? 'Rejected. Please try again.' : 'Coming soon';
      default:
        return AppFlags.kycOpen.value ? 'Required for subscription' : 'Coming soon';
    }
  }

  Color _getKycColor() {
    switch (_kycStatus) {
      case 'verified':
        return const Color(0xFF22C55E);
      case 'pending':
        return const Color(0xFFF97316);
      case 'rejected':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFFFF007F);
    }
  }

  void _showKycRequiredDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1A1A1A),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: Color(0xFFFFD700), width: 1.5),
        ),
        title: const Row(
          children: [
            Icon(Icons.warning_amber, color: Color(0xFFFFD700)),
            SizedBox(width: 8),
            Text('KYC Required', style: TextStyle(color: Colors.white)),
          ],
        ),
        content: const Text(
          'You need to complete KYC verification before subscribing.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text(
              'Cancel',
              style: TextStyle(color: Colors.white54),
            ),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const KycScreen()),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFFD700),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              'Verify Now',
              style: TextStyle(color: Colors.black),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSystemReportSheet() async {
    final reasonCtrl = TextEditingController();
    final detailsCtrl = TextEditingController();
    String selectedReason = 'Bug / App crash';
    File? attachedImage;
    bool submitting = false;
    bool submitted = false;

    final reasons = [
      'Bug / App crash',
      'Inappropriate content',
      'Spam or scam',
      'Harassment or bullying',
      'Other',
    ];

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final kb = MediaQuery.of(ctx).viewInsets.bottom;
          final nb = MediaQuery.of(ctx).padding.bottom;
          return Container(
            padding: EdgeInsets.fromLTRB(20, 24, 20, kb + nb + 24),
            decoration: const BoxDecoration(
              color: Color(0xFF111118),
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: submitted
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.check_circle_rounded,
                          color: Color(0xFF34D399), size: 56),
                      SizedBox(height: 14),
                      Text('Report submitted',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold)),
                      SizedBox(height: 8),
                      Text('Our team will review it shortly. Thank you!',
                          style: TextStyle(color: Colors.white54, fontSize: 13),
                          textAlign: TextAlign.center),
                      SizedBox(height: 24),
                    ],
                  )
                : SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(children: [
                          const Icon(Icons.flag_rounded,
                              color: Color(0xFFFF007F), size: 22),
                          const SizedBox(width: 10),
                          const Text('Report a Problem',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800)),
                          const Spacer(),
                          GestureDetector(
                              onTap: () => Navigator.pop(ctx),
                              child: const Icon(Icons.close,
                                  color: Colors.white54)),
                        ]),
                        const SizedBox(height: 18),
                        // Reason chips
                        Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: reasons.map((r) {
                              final sel = r == selectedReason;
                              return GestureDetector(
                                onTap: () => setState(() => selectedReason = r),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: sel
                                        ? const Color(0xFFFF007F)
                                            .withValues(alpha: 0.2)
                                        : Colors.white.withValues(alpha: 0.06),
                                    borderRadius: BorderRadius.circular(20),
                                    border: Border.all(
                                        color: sel
                                            ? const Color(0xFFFF007F)
                                            : Colors.white24),
                                  ),
                                  child: Text(r,
                                      style: TextStyle(
                                          color: sel
                                              ? const Color(0xFFFF007F)
                                              : Colors.white70,
                                          fontSize: 13,
                                          fontWeight: sel
                                              ? FontWeight.w600
                                              : FontWeight.normal)),
                                ),
                              );
                            }).toList()),
                        const SizedBox(height: 16),
                        // Details field
                        TextField(
                          controller: detailsCtrl,
                          maxLines: 4,
                          maxLength: 500,
                          style: const TextStyle(
                              color: Colors.white, fontSize: 14),
                          decoration: InputDecoration(
                            hintText: 'Describe the problem in detail...',
                            hintStyle: const TextStyle(color: Colors.white38),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.05),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                                borderSide: BorderSide.none),
                            counterStyle: const TextStyle(
                                color: Colors.white38, fontSize: 11),
                            contentPadding: const EdgeInsets.all(14),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Attach screenshot
                        GestureDetector(
                          onTap: () async {
                            final picker = ImagePicker();
                            final picked = await picker.pickImage(
                                source: ImageSource.gallery, imageQuality: 70);
                            if (picked != null)
                              setState(() => attachedImage = File(picked.path));
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: attachedImage != null
                                      ? const Color(0xFFFF007F)
                                      : Colors.white24),
                            ),
                            child: Row(children: [
                              Icon(
                                  attachedImage != null
                                      ? Icons.image_rounded
                                      : Icons.attach_file_rounded,
                                  color: attachedImage != null
                                      ? const Color(0xFFFF007F)
                                      : Colors.white54,
                                  size: 18),
                              const SizedBox(width: 10),
                              Expanded(
                                  child: Text(
                                attachedImage != null
                                    ? attachedImage!.path.split('/').last
                                    : 'Attach screenshot (optional)',
                                style: TextStyle(
                                    color: attachedImage != null
                                        ? const Color(0xFFFF007F)
                                        : Colors.white54,
                                    fontSize: 13),
                                overflow: TextOverflow.ellipsis,
                              )),
                              if (attachedImage != null)
                                GestureDetector(
                                    onTap: () =>
                                        setState(() => attachedImage = null),
                                    child: const Icon(Icons.close,
                                        color: Colors.white38, size: 16)),
                            ]),
                          ),
                        ),
                        const SizedBox(height: 20),
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFFF007F),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 15),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14)),
                            ),
                            onPressed: submitting
                                ? null
                                : () async {
                                    if (detailsCtrl.text.trim().isEmpty) {
                                      if (ctx.mounted)
                                        ScaffoldMessenger.of(ctx).showSnackBar(
                                            const SnackBar(
                                                content: Text(
                                                    'Please describe the problem')));
                                      return;
                                    }
                                    setState(() => submitting = true);
                                    try {
                                      await ApiService().reportSystem(
                                        reason: selectedReason,
                                        details: detailsCtrl.text.trim(),
                                        imagePath: attachedImage?.path,
                                      );
                                      if (!ctx.mounted) return;
                                      setState(() {
                                        submitted = true;
                                        submitting = false;
                                      });
                                      await Future.delayed(
                                          const Duration(seconds: 2));
                                      if (ctx.mounted) Navigator.pop(ctx);
                                    } catch (e) {
                                      if (!ctx.mounted) return;
                                      setState(() => submitting = false);
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                          SnackBar(
                                              content: Text('Failed: $e')));
                                    }
                                  },
                            child: submitting
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: Colors.white))
                                : const Text('Submit Report',
                                    style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16)),
                          ),
                        ),
                      ],
                    ),
                  ),
          );
        },
      ),
    );

    reasonCtrl.dispose();
    detailsCtrl.dispose();
  }

  void _showAboutDialog() {
    showAboutDialog(
      context: context,
      applicationName: 'Goreto',
      applicationVersion: '1.0.0',
      applicationIcon: Container(
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFFD946EF), Color(0xFF06B6D4)],
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Icon(Icons.favorite, color: Colors.white, size: 32),
      ),
      children: [
        const Text(
          'A social media app for connecting people.',
          style: TextStyle(color: Colors.white70),
        ),
      ],
    );
  }

  String _getLanguageName(String code) {
    switch (code) {
      case 'en':
        return 'English';
      case 'es':
        return 'EspaÃ±ol';
      case 'fr':
        return 'FranÃ§ais';
      case 'de':
        return 'Deutsch';
      case 'zh':
        return 'ä¸­æ–‡';
      case 'ja':
        return 'æ—¥æœ¬èªž';
      default:
        return 'English';
    }
  }
}

/// Marks a normal settings row so its section draws a divider between rows
/// (and not around status / wallet cards).
class _SettingsRow extends StatelessWidget {
  final Widget child;
  const _SettingsRow({required this.child});

  @override
  Widget build(BuildContext context) =>
      Material(type: MaterialType.transparency, child: child);
}
