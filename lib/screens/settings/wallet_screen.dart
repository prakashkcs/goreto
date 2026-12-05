import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:love_vibe_pro/core/theme.dart';
import 'package:love_vibe_pro/models/wallet_models.dart';
import 'package:love_vibe_pro/screens/wallet/deposit_flow_screen.dart';
import 'package:love_vibe_pro/screens/wallet/subscription_screen.dart';
import 'package:love_vibe_pro/screens/wallet/wallet_history_screen.dart';
import 'package:love_vibe_pro/screens/wallet/withdraw_screen.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:love_vibe_pro/services/settings_store.dart';
import 'package:love_vibe_pro/services/store_billing_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/services/wallet_service.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/screens/wallet/wallet_gifts_tab.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:share_plus/share_plus.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key});

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  final WalletService _walletService = WalletService();

  SettingsStore? _settingsStore;
  bool _isLoading = true;

  int _walletCoins = 0;
  String _referralCode = '';
  int _referralEditCount = 0;

  // Referral program settings
  int _referralCoinsReward = 100;
  String _playstoreUrl = '';
  String _appstoreUrl = '';

  // Redeem code state
  final TextEditingController _redeemController = TextEditingController();
  bool _isRedeeming = false;
  // True once this account has already redeemed a friend's code — the redeem
  // box is replaced with a "Redeemed" confirmation.
  bool _referralUsed = false;

  // Cash-out gated OFF until an NRB license / licensed PSP partner is in place.
  bool _withdrawalsEnabled = false;

  final int _maxReferralEdits = 1;
  List<WalletTransaction> _recentTransactions = <WalletTransaction>[];
  int _selectedTabIndex = 0; // 0 = Overview, 1 = My Gifts

  @override
  void initState() {
    super.initState();
    _loadWalletData();
    _loadReferralSettings();
  }

  @override
  void dispose() {
    _redeemController.dispose();
    super.dispose();
  }

  Future<void> _loadWalletData() async {
    _settingsStore ??= await SettingsStore.getInstance();
    _withdrawalsEnabled = await _settingsStore?.getWithdrawalsEnabled() ?? false;
    if (mounted) setState(() => _isLoading = true);
    // Redeem (NTC / Ncell recharge) follows the admin panel switch
    // (Wallet Settings > withdraw_enabled), served by withdraw_methods.php.
    // Cached so the button does not flicker on the next open.
    ApiService().fetchWithdrawMethods().then((data) {
      final s = data['settings'];
      if (s is! Map || s['withdrawal_enabled'] == null) return;
      final on = s['withdrawal_enabled'] == true;
      _settingsStore?.setWithdrawalsEnabled(on);
      if (mounted && on != _withdrawalsEnabled) {
        setState(() => _withdrawalsEnabled = on);
      }
    });

    try {
      final results = await Future.wait<dynamic>([
        _walletService.getWalletBalance().then<dynamic>((v) => v).catchError((_) => null), // [0]
        ApiService().getUserProfile().catchError((_) => <String, dynamic>{}), // [1]
        _walletService.getReferralCode().catchError((_) => ''),               // [2]
        _walletService.applyPendingInstallReferralIfAny().catchError((_) => null), // [3]
        _walletService.getMergedTransactions(limit: 30).catchError((_) => <WalletTransaction>[]), // [4]
      ]);

      // [0] Wallet balance
      if (results[0] != null) {
        final info = results[0] as WalletInfo;
        _walletCoins = info.coins;
        await _settingsStore?.setWalletBalance(info.coins.toDouble());
      } else {
        _walletCoins = ((await _settingsStore?.getWalletBalance()) ?? 0).round();
      }

      // [1] Profile → referral code + edit count
      // Only write to SettingsStore when the profile returns a non-empty value —
      // never wipe a previously saved user-edited code with an empty string.
      final user = (results[1] as Map<String, dynamic>)['user'] ?? results[1];
      if (user is Map) {
        final profileCode = (user['referral_code'] ?? '').toString().trim();
        if (profileCode.isNotEmpty) {
          _referralCode = profileCode;
          await _settingsStore?.setReferralCode(profileCode);
        }
        // Only trust the count when the server sent it: a missing field used
        // to reset it to 0, so a code already changed showed "1 left" again.
        if (user.containsKey('referral_code_edited')) {
          final profileEdited =
              int.tryParse(user['referral_code_edited'].toString()) ?? 0;
          _referralEditCount = profileEdited;
          await _settingsStore?.setReferralEditCount(profileEdited);
        }
        _referralUsed =
            (int.tryParse((user['referral_used'] ?? '0').toString()) ?? 0) == 1;
      }

      // [2] Wallet service referral code overrides if non-empty
      final backendCode = (results[2] as String?) ?? '';
      if (backendCode.isNotEmpty) {
        _referralCode = backendCode;
        await _settingsStore?.setReferralCode(backendCode);
      }

      // Final fallback: SettingsStore cache (covers offline or API-failure case)
      if (_referralCode.isEmpty) {
        _referralCode = await _settingsStore?.getReferralCode() ?? '';
      }
      _referralEditCount =
          await _settingsStore?.getReferralEditCount() ?? _referralEditCount;

      // [4] Transactions
      final txList = results[4] as List<WalletTransaction>;
      if (mounted) setState(() => _recentTransactions = txList);
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _refreshAll() async {
    await _loadWalletData();
  }

  Future<void> _loadReferralSettings() async {
    try {
      final dio = await ApiService().getDioClient();
      // Send the code this phone has been showing so the server can adopt it
      // if this account has none stored yet (codes already shared keep working).
      _settingsStore ??= await SettingsStore.getInstance();
      final localCode = await _settingsStore?.getReferralCode() ?? '';
      final response = await dio.get('/api_referral.php', queryParameters: {
        'action': 'settings',
        if (localCode.isNotEmpty) 'local_code': localCode,
      });
      final data = response.data is String
          ? (jsonDecode(response.data) as Map<String, dynamic>)
          : (response.data as Map<String, dynamic>);
      if (data['status'] == 'success' && mounted) {
        final serverCode = (data['referral_code'] ?? '').toString().trim();
        if (serverCode.isNotEmpty) {
          await _settingsStore?.setReferralCode(serverCode);
        }
        setState(() {
          if (serverCode.isNotEmpty) _referralCode = serverCode;
          _referralCoinsReward = (data['coins_reward'] as num?)?.toInt() ?? 100;
          _playstoreUrl = (data['playstore_url'] as String?) ?? '';
          _appstoreUrl  = (data['appstore_url']  as String?) ?? '';
          // Already redeemed a friend's code -> hide the redeem box.
          if ((int.tryParse('${data['referral_used'] ?? 0}') ?? 0) == 1) {
            _referralUsed = true;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _redeemReferralCode() async {
    final code = _redeemController.text.trim().toUpperCase();
    if (code.isEmpty) {
      _showSnack('Enter a referral code first');
      return;
    }
    setState(() => _isRedeeming = true);
    try {
      final result = await _walletService.applyReferralCode(referralCode: code, source: 'manual');
      if (!mounted) return;
      if (result.success) {
        _redeemController.clear();
        if (mounted) setState(() => _referralUsed = true);
        NeonToast.success(context, result.message);
        await _loadWalletData();
      } else {
        NeonToast.error(context, result.message);
        // Server says this account already used a code: stop offering the box.
        if (result.message.toLowerCase().contains('already') && mounted) {
          setState(() => _referralUsed = true);
        }
      }
    } finally {
      if (mounted) setState(() => _isRedeeming = false);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    NeonToast.info(context, message);
  }

  void _hapticFeedback() {
    HapticFeedback.mediumImpact();
  }

  Future<void> _openDeposit() async {
    _hapticFeedback();
    // Coins are digital goods. The App Store (Guideline 3.1.1) and Google Play
    // (Payments policy) require their own billing for in-app purchases — coin
    // top-ups must NEVER route through external payment (QR/eSewa) on store
    // builds, or the app is rejected. Force native store billing on mobile.
    if (Platform.isIOS || Platform.isAndroid) {
      if (await StoreBillingService.instance.isAvailable()) {
        await _openStoreCoinSheet();
        await _refreshAll();
      } else if (mounted) {
        NeonToast.error(
            context, 'Store is not available right now. Please try again later.');
      }
      return;
    }
    // Non-store platforms only: legacy deposit flow.
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DepositFlowScreen()),
    );
    await _refreshAll();
  }

  Future<void> _openStoreCoinSheet() async {
    final store = StoreBillingService.instance;
    await store.init();
    final products = await store.loadProducts();
    if (!mounted) return;
    if (products.isEmpty) {
      // No store products configured yet — do NOT fall back to external
      // payment (that would be a store rejection). Surface a clear message.
      if (mounted) {
        NeonToast.error(context, 'Coin packs are not available right now.');
      }
      return;
    }
    products.sort((a, b) => a.rawPrice.compareTo(b.rawPrice));
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF14101C),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 14),
            const Text('Buy Coins',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Securely via the app store',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
            const SizedBox(height: 12),
            ...products.map((p) => ListTile(
                  leading: const CoinIcon(size: 26),
                  title: Text(p.title.isNotEmpty ? p.title : p.id,
                      style: const TextStyle(color: Colors.white)),
                  subtitle: Text(p.description,
                      style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 12)),
                  trailing: Text(p.price,
                      style: const TextStyle(
                          color: Color(0xFFD946EF),
                          fontWeight: FontWeight.bold)),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await _buyCoinProduct(p);
                  },
                )),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Future<void> _buyCoinProduct(ProductDetails product) async {
    final result = await StoreBillingService.instance.buyCoins(product);
    if (!mounted) return;
    switch (result) {
      case StorePurchaseResult.success:
        NeonToast.success(context, 'Coins added to your wallet!');
        break;
      case StorePurchaseResult.pending:
        NeonToast.info(context, 'Purchase pending approval.');
        break;
      case StorePurchaseResult.cancelled:
        break;
      case StorePurchaseResult.unavailable:
        NeonToast.error(context, 'Store is not available right now.');
        break;
      case StorePurchaseResult.failed:
        NeonToast.error(context, 'Purchase could not be completed.');
        break;
    }
    await _refreshAll();
  }

  Future<void> _openHistory() async {
    _hapticFeedback();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const WalletHistoryScreen()),
    );
    await _refreshAll();
  }

  Future<void> _openWithdraw() async {
    _hapticFeedback();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => WithdrawScreen(maxCoins: _walletCoins)),
    );
    await _refreshAll();
  }

  Future<void> _openSubscription() async {
    _hapticFeedback();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SubscriptionScreen()),
    );
    await _refreshAll();
  }

  Future<void> _shareReferralCode() async {
    _hapticFeedback();

    final code = _referralCode.trim();
    if (code.isEmpty) {
      _showSnack('Referral code not available');
      return;
    }

    final encodedCode = Uri.encodeComponent(code);

    // Single smart invite link. The landing page detects the platform and
    // routes to the right store — on Android it appends the Play Install
    // Referrer (ref_CODE) so the code auto-applies on signup.
    final inviteLink =
        'https://goreto.org/ekloadmin/invite.php?ref=$encodedCode';

    final message =
        'Join GORETO with my invite code $code and we both get bonus coins! 🎁\n$inviteLink';

    await SharePlus.instance.share(ShareParams(text: message, subject: 'GORETO Referral'));
  }

  Future<void> _editReferralCode() async {
    final remaining = _maxReferralEdits - _referralEditCount;
    if (remaining <= 0) {
      _showSnack('Referral code change limit reached');
      return;
    }

    final controller = TextEditingController(text: _referralCode);
    final formKey = GlobalKey<FormState>();
    final dio = await ApiService().getDioClient();
    if (!mounted) return;

    // Live availability, like picking a username: checked as you type so a
    // taken code is caught before Save instead of failing afterwards.
    Timer? debounce;
    bool? available;
    String status = '';
    bool checking = false;

    final newCode = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) {
          void check(String raw) {
            debounce?.cancel();
            final v = raw.trim().toUpperCase();
            if (v.length < 4 || !RegExp(r'^[A-Z0-9]+$').hasMatch(v)) {
              setDialog(() {
                available = null;
                status = '';
              });
              return;
            }
            if (v == _referralCode.toUpperCase()) {
              setDialog(() {
                available = null;
                status = 'This is your current code';
              });
              return;
            }
            setDialog(() => checking = true);
            debounce = Timer(const Duration(milliseconds: 400), () async {
              try {
                final r = await dio.get('/api_referral.php',
                    queryParameters: {'action': 'check_code', 'code': v});
                final d = r.data is String ? jsonDecode(r.data) : r.data;
                if (controller.text.trim().toUpperCase() != v) return;
                setDialog(() {
                  checking = false;
                  available = d['available'] == true;
                  status = (d['message'] ?? '').toString();
                });
              } catch (_) {
                setDialog(() => checking = false);
              }
            });
          }

          final statusColor = available == true
              ? const Color(0xFF22C55E)
              : (available == false ? const Color(0xFFFF4D6D) : Colors.white54);

          return AlertDialog(
            backgroundColor: const Color(0xFF1A1A1A),
            title: const Text(
              'Edit Referral Code',
              style: TextStyle(color: Colors.white),
            ),
            content: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFormField(
                    controller: controller,
                    style: const TextStyle(color: Colors.white),
                    textCapitalization: TextCapitalization.characters,
                    // Capital letters and digits only: lower-case is converted
                    // as you type, anything else is ignored.
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
                      _UpperCaseFormatter(),
                    ],
                    maxLength: 20,
                    onChanged: check,
                    decoration: InputDecoration(
                      hintText: 'Enter new code',
                      hintStyle: const TextStyle(color: Colors.white54),
                      counterText: '',
                      suffixIcon: checking
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2)),
                            )
                          : (available == null
                              ? null
                              : Icon(
                                  available! ? Icons.check_circle : Icons.cancel,
                                  color: statusColor,
                                )),
                    ),
                    validator: (value) {
                      final v = (value ?? '').trim();
                      if (v.length < 4) return 'Minimum 4 characters';
                      final ok = RegExp(r'^[A-Za-z0-9]+$').hasMatch(v);
                      if (!ok) return 'Use letters and numbers only';
                      return null;
                    },
                  ),
                  if (status.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(status, style: TextStyle(color: statusColor, fontSize: 12.5)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: (available == true && !checking)
                    ? () {
                        if (!(formKey.currentState?.validate() ?? false)) return;
                        Navigator.pop(context, controller.text.trim().toUpperCase());
                      }
                    : null,
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    debounce?.cancel();

    if (newCode == null || newCode.isEmpty) return;

    if (mounted) setState(() => _isLoading = true);

    try {
      final response = await dio.post(
        '/profile.php',
        queryParameters: {'action': 'update_referral_code'},
        data: {'referral_code': newCode},
        // The server answers a taken/invalid code with HTTP 400 + a message;
        // read that message instead of surfacing a raw Dio exception.
        options: Options(validateStatus: (_) => true),
      );
      final payload =
          response.data is String ? jsonDecode(response.data) : response.data;

      if (payload['status'] == 'success') {
        await _settingsStore?.setReferralCode(newCode);
        await _settingsStore?.setReferralEditCount(1);
        if (mounted) {
          setState(() {
            _referralCode = newCode;
            _referralEditCount = 1;
            _isLoading = false;
          });
        }
        _showSnack('Referral code updated successfully');
        return;
      } else {
        _showSnack(payload['message'] ?? 'Failed to update referral code');
      }
    } catch (e) {
      _showSnack('Could not update the referral code. Please try again.');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: GalacticTheme.laserPink),
            )
          : SafeArea(
              child: RefreshIndicator(
                onRefresh: _refreshAll,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  children: [
                    _buildHeader(),
                    _buildTabBar(),
                    if (_selectedTabIndex == 0) ...[
                      const SizedBox(height: 12),
                      _buildBalanceCard(),
                      const SizedBox(height: 14),
                      _buildQuickActions(),
                      const SizedBox(height: 14),
                      _buildReferralSection(),
                      const SizedBox(height: 14),
                      _buildRecentTransactions(),
                    ] else ...[
                      const SizedBox(height: 12),
                      WalletGiftsTab(
                        onBalanceUpdated: () {
                          _loadWalletData();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        GestureDetector(
          onTap: () => Navigator.pop(context),
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: const Color(0xFF1A1A1A),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white24),
            ),
            child: const Icon(Icons.arrow_back, color: Colors.white),
          ),
        ),
        const SizedBox(width: 12),
        const Text(
          'Wallet',
          style: TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
      ],
    );
  }

  Widget _buildTabBar() {
    return Container(
      margin: const EdgeInsets.only(top: 16, bottom: 4),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () {
                _hapticFeedback();
                setState(() => _selectedTabIndex = 0);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: _selectedTabIndex == 0
                      ? const Color(0xFF06B6D4).withValues(alpha: 0.2)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: _selectedTabIndex == 0
                        ? const Color(0xFF06B6D4).withValues(alpha: 0.5)
                        : Colors.transparent,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  'Overview',
                  style: TextStyle(
                    color: _selectedTabIndex == 0
                        ? const Color(0xFF06B6D4)
                        : Colors.white60,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () {
                _hapticFeedback();
                setState(() => _selectedTabIndex = 1);
              },
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: _selectedTabIndex == 1
                      ? const Color(0xFFF97316).withValues(alpha: 0.2)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: _selectedTabIndex == 1
                        ? const Color(0xFFF97316).withValues(alpha: 0.5)
                        : Colors.transparent,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  'My Gifts',
                  style: TextStyle(
                    color: _selectedTabIndex == 1
                        ? const Color(0xFFF97316)
                        : Colors.white60,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBalanceCard() {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [Color(0xFF22C55E), Color(0xFF06B6D4)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Current Balance',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(
                '$_walletCoins',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 8),
              const CoinIcon(size: 30, color: Colors.white),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _openDeposit,
              icon: const Icon(Icons.add_circle_outline),
              label: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Deposit'),
                  SizedBox(width: 4),
                  CoinIcon(size: 16, color: Colors.black),
                ],
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF0C1220),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActions() {
    return Row(
      children: [
        if (_withdrawalsEnabled) ...[
          Expanded(
            child: _actionCard(
              icon: Icons.phone_android_rounded,
              label: 'Redeem',
              color: const Color(0xFFFF9800),
              onTap: _openWithdraw,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: _actionCard(
            icon: Icons.history,
            label: 'History',
            color: const Color(0xFFD946EF),
            onTap: _openHistory,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _actionCard(
            icon: Icons.workspace_premium_outlined,
            label: 'Subscription',
            color: const Color(0xFF22C55E),
            onTap: _openSubscription,
          ),
        ),
      ],
    );
  }

  Widget _actionCard({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Ink(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF141414),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReferralSection() {
    final remaining = (_maxReferralEdits - _referralEditCount).clamp(
      0,
      _maxReferralEdits,
    );

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFFD946EF).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Referral Program',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFFD946EF).withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFD946EF).withValues(alpha: 0.4)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CoinIcon(size: 14, color: Color(0xFFD946EF)),
                    const SizedBox(width: 4),
                    Text(
                      '+$_referralCoinsReward each',
                      style: const TextStyle(color: Color(0xFFD946EF), fontSize: 12, fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'Invite friends — both of you earn coins.',
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF1D1D1D),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Your referral code',
                        style: TextStyle(color: Colors.white54),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _referralCode.isEmpty ? '—' : _referralCode,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _referralCode.isEmpty
                      ? null
                      : () {
                          Clipboard.setData(ClipboardData(text: _referralCode));
                          _showSnack('Referral code copied');
                        },
                  icon: const Icon(Icons.copy, color: Colors.white70),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _shareReferralCode,
                  icon: const Icon(Icons.share, size: 18),
                  label: const Text('Share Link'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFD946EF),
                    foregroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: remaining > 0 ? _editReferralCode : null,
                  icon: const Icon(Icons.edit, size: 18),
                  label: Text(
                    remaining > 0
                        ? 'Edit ($remaining left)'
                        : 'Edit unavailable',
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: BorderSide(
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Redeem a friend's code
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF0D1A0D),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF22C55E).withValues(alpha: 0.35)),
            ),
            child: _referralUsed
                // Already redeemed → no input, just a confirmation.
                ? Row(
                    children: const [
                      Icon(Icons.check_circle_rounded,
                          color: Color(0xFF22C55E), size: 22),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Referral code redeemed',
                          style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Redeem a Friend\'s Code',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Enter a referral code to claim $_referralCoinsReward coins',
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _redeemController,
                              style: const TextStyle(
                                  color: Colors.white, letterSpacing: 1.1),
                              textCapitalization:
                                  TextCapitalization.characters,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                    RegExp(r'[A-Za-z0-9]')),
                                _UpperCaseFormatter(),
                              ],
                              decoration: InputDecoration(
                                hintText: 'Enter code',
                                hintStyle:
                                    const TextStyle(color: Colors.white38),
                                filled: true,
                                fillColor: const Color(0xFF1A1A1A),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(10),
                                  borderSide: BorderSide.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 46,
                            child: ElevatedButton(
                              onPressed:
                                  _isRedeeming ? null : _redeemReferralCode,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF22C55E),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(10)),
                              ),
                              child: _isRedeeming
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white))
                                  : const Text('Redeem',
                                      style: TextStyle(
                                          fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentTransactions() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF141414),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Recent Transactions',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              TextButton(onPressed: _openHistory, child: const Text('See All')),
            ],
          ),
          if (_isLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_recentTransactions.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No transactions yet',
                style: TextStyle(color: Colors.white60),
              ),
            )
          else
            ..._recentTransactions.take(5).map(_transactionTile),
        ],
      ),
    );
  }

  Widget _transactionTile(WalletTransaction tx) {
    final color = _statusColor(tx.status);
    final amountWidget = _formatAmount(tx, color);
    final timeText = tx.createdAt == null
        ? 'Unknown time'
        : DateFormat('MMM d, yyyy • h:mm a').format(tx.createdAt!.toLocal());

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(_typeIcon(tx.type), color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _titleFromType(tx.type),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  timeText,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              amountWidget,
              if ((tx.rejectReason ?? '').isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    tx.rejectReason!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 10,
                    ),
                  ),
                ),
              const SizedBox(height: 2),
              _statusBadge(tx.status),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statusBadge(String status) {
    final color = _statusColor(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        status.toUpperCase(),
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Color _statusColor(String statusRaw) {
    final status = statusRaw.toLowerCase();
    if (status.contains('approved') || status.contains('completed')) {
      return const Color(0xFF22C55E);
    }
    if (status.contains('review') || status.contains('pending')) {
      return const Color(0xFFF59E0B);
    }
    if (status.contains('reject') || status.contains('failed')) {
      return const Color(0xFFEF4444);
    }
    return const Color(0xFF06B6D4);
  }

  IconData _typeIcon(String typeRaw) {
    final type = typeRaw.toLowerCase();
    if (type.contains('deposit')) return Icons.south_west;
    if (type.contains('withdraw')) return Icons.north_east;
    if (type.contains('referral')) return Icons.people_alt_outlined;
    if (type.contains('gift')) return Icons.card_giftcard;
    return Icons.receipt_long_outlined;
  }

  String _titleFromType(String typeRaw) {
    final type = typeRaw.toLowerCase();
    if (type.contains('deposit')) return 'Deposit';
    if (type.contains('withdraw')) return 'Withdraw';
    if (type.contains('referral')) return 'Referral Bonus';
    if (type.contains('gift')) return 'Gift';
    return toBeginningOfSentenceCase(typeRaw.replaceAll('_', ' ')) ??
        'Transaction';
  }

  Widget _formatAmount(WalletTransaction tx, Color color) {
    final type = tx.type.toLowerCase();
    final debit =
        tx.direction.toLowerCase() == 'debit' || type.contains('withdraw');
    final sign = debit ? '-' : '+';

    if (tx.currencyAmount != null) {
      return Text(
        '$sign${tx.currencyAmount!.abs().toStringAsFixed(2)} ${tx.currencyCode}',
        style: TextStyle(color: color, fontWeight: FontWeight.bold),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '$sign${tx.coins.abs()}',
          style: TextStyle(color: color, fontWeight: FontWeight.bold),
        ),
        const SizedBox(width: 4),
        CoinIcon(size: 14, color: color),
      ],
    );
  }
}

/// Turns typed letters into capitals (referral codes are upper-case only).
class _UpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    return newValue.copyWith(text: newValue.text.toUpperCase());
  }
}
