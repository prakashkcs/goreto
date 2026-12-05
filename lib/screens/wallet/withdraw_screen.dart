import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:love_vibe_pro/core/theme.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/screens/wallet/redeem_history_screen.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';

class WithdrawScreen extends StatefulWidget {
  final int maxCoins;
  const WithdrawScreen({super.key, required this.maxCoins});

  @override
  State<WithdrawScreen> createState() => _WithdrawScreenState();
}

class _WithdrawScreenState extends State<WithdrawScreen> {
  final _amountController = TextEditingController();
  final _phoneController = TextEditingController();
  final ApiService _api = ApiService();

  List<Map<String, dynamic>> _methods = [];
  Map<String, dynamic>? _selectedMethod;
  bool _isLoadingMethods = true;
  bool _withdrawalEnabled = true;
  int _minCoins = 100;
  double _coinRateNpr = 0.1; // 10 coins = Rs 1 (admin can change)

  /// Earned coins (gifts, paid chat, subscriptions) — the only coins that can
  /// be redeemed. Null until the server answers.
  int? _redeemable;
  int get _maxRedeem => _redeemable == null ? widget.maxCoins : (_redeemable! < widget.maxCoins ? _redeemable! : widget.maxCoins);

  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    _loadMethods();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _loadMethods() async {
    try {
      final data = await _api.fetchWithdrawMethods();
      final rawMethods =
          (data['methods'] as List?)
              ?.whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList() ??
          [];
      final settingsMap = data['settings'] as Map? ?? {};

      setState(() {
        _methods = rawMethods.isNotEmpty
            ? rawMethods
            : [
                {
                  'name': 'NTC Recharge',
                  'account_hint': 'Enter your NTC number',
                },
                {
                  'name': 'Ncell Recharge',
                  'account_hint': 'Enter your Ncell number',
                },
              ];
        _selectedMethod = _methods.isNotEmpty ? _methods.first : null;
        _withdrawalEnabled = settingsMap['withdrawal_enabled'] != false;
        _minCoins =
            int.tryParse(settingsMap['min_coins']?.toString() ?? '100') ?? 100;
        _coinRateNpr =
            double.tryParse(settingsMap['coin_rate_npr']?.toString() ?? '0.1') ?? 0.1;
        _redeemable = int.tryParse(settingsMap['redeemable_coins']?.toString() ?? '');
        _isLoadingMethods = false;
      });
    } catch (_) {
      setState(() {
        _methods = [
          {'name': 'NTC Recharge', 'account_hint': 'Enter your NTC number'},
          {'name': 'Ncell Recharge', 'account_hint': 'Enter your Ncell number'},
        ];
        _selectedMethod = _methods.first;
        _isLoadingMethods = false;
      });
    }
  }

  String get _currentHint =>
      _selectedMethod?['account_hint']?.toString() ??
      'Enter your phone number';

  String get _currentMethodName =>
      _selectedMethod?['name']?.toString() ?? 'Unknown';

  String? _methodLogo(String name) {
    final n = name.toLowerCase();
    if (n.contains('ntc')) return 'assets/images/ntc_logo.png';
    if (n.contains('ncell')) return 'assets/images/ncell_logo.png';
    return null;
  }

  void _submitWithdrawal() async {
    if (!_withdrawalEnabled) {
      NeonToast.error(context, 'Withdrawals are temporarily disabled');
      return;
    }

    final amountText = _amountController.text.trim();
    final phone = _phoneController.text.trim();

    if (amountText.isEmpty) {
      NeonToast.error(context, 'Enter an amount to withdraw');
      return;
    }

    final coins = int.tryParse(amountText) ?? 0;
    if (coins < _minCoins) {
      NeonToast.error(context, 'Minimum withdrawal is $_minCoins coins');
      return;
    }
    if (coins > widget.maxCoins) {
      NeonToast.error(context, 'Insufficient coin balance');
      return;
    }
    if (coins > _maxRedeem) {
      NeonToast.error(context,
          "You can redeem up to $_maxRedeem earned coins. Coins you bought or got as bonuses can't be redeemed.");
      return;
    }
    if (phone.isEmpty || phone.length != 10 || !RegExp(r'^9[78]\d{8}$').hasMatch(phone)) {
      NeonToast.error(context, 'Enter a valid 10-digit phone number');
      return;
    }

    setState(() => _isSubmitting = true);

    final res = await _api.requestWithdrawal(
      coins: coins,
      paymentMethod: _currentMethodName,
      paymentDetails: phone,
    );

    if (!mounted) return;
    setState(() => _isSubmitting = false);

    if (res['status'] == true) {
      NeonToast.success(context, 'Recharge request submitted!');
      // Show it in the history right away (the wallet still refreshes).
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const RedeemHistoryScreen()),
        result: true,
      );
    } else {
      NeonToast.error(context, res['message'] ?? 'Failed to submit request');
    }
  }

  void _setMax() {
    setState(() => _amountController.text = widget.maxCoins.toString());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Redeem Coins',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const RedeemHistoryScreen()),
            ),
            icon: const Icon(Icons.history_rounded, color: Color(0xFF22C55E), size: 19),
            label: const Text('History',
                style: TextStyle(color: Color(0xFF22C55E), fontWeight: FontWeight.w800)),
          ),
        ],
      ),
      body: _isLoadingMethods
          ? const Center(
              child: CircularProgressIndicator(color: GalacticTheme.laserPink),
            )
          : !_withdrawalEnabled
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(32),
                child: Text(
                  'Withdrawals are temporarily disabled by the admin.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white70, fontSize: 16),
                ),
              ),
            )
          : SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Balance Info
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: GalacticTheme.laserPink.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: GalacticTheme.laserPink.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Redeemable (earned)',
                                style: TextStyle(color: Colors.white70, fontSize: 15),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                'Wallet balance ${widget.maxCoins}',
                                style: const TextStyle(color: Colors.white38, fontSize: 12),
                              ),
                            ],
                          ),
                          Row(
                            children: [
                              Text(
                                '$_maxRedeem',
                                style: const TextStyle(
                                  color: GalacticTheme.laserPink,
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const CoinIcon(size: 18, color: GalacticTheme.laserPink),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.info_outline_rounded, color: Colors.white38, size: 15),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Only coins you earned (gifts, paid chat, subscriptions) can be redeemed. '
                            'Coins you bought or got as bonuses stay in the app.',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 12, height: 1.35),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 26),

                    // Recharge method selection (NTC / Ncell)
                    const Text(
                      'Recharge To',
                      style: TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: _methods.map((method) {
                        final selected = _selectedMethod == method;
                        final name = method['name']?.toString() ?? '';
                        final logo = _methodLogo(name);
                        return Expanded(
                          child: GestureDetector(
                            onTap: () => setState(() {
                              _selectedMethod = method;
                              _phoneController.clear();
                            }),
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 6),
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              decoration: BoxDecoration(
                                color: selected
                                    ? GalacticTheme.laserPink.withValues(alpha: 0.15)
                                    : const Color(0xFF141414),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: selected
                                      ? GalacticTheme.laserPink
                                      : Colors.white12,
                                  width: selected ? 2 : 1,
                                ),
                              ),
                              child: Column(
                                children: [
                                  if (logo != null)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Image.asset(logo, width: 48, height: 48, fit: BoxFit.cover),
                                    )
                                  else
                                    const Icon(Icons.phone_android, color: Colors.white54, size: 48),
                                  const SizedBox(height: 8),
                                  Text(
                                    name,
                                    style: TextStyle(
                                      color: selected ? GalacticTheme.laserPink : Colors.white70,
                                      fontWeight: selected ? FontWeight.bold : FontWeight.normal,
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 28),

                    // Phone number
                    const Text(
                      'Phone Number',
                      style: TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF141414),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: TextField(
                        controller: _phoneController,
                        keyboardType: TextInputType.phone,
                        maxLength: 10,
                        style: const TextStyle(color: Colors.white, fontSize: 20, letterSpacing: 2),
                        decoration: InputDecoration(
                          hintText: _currentHint,
                          hintStyle: const TextStyle(color: Colors.white24, fontSize: 14),
                          border: InputBorder.none,
                          counterText: '',
                          contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                          prefixIcon: const Padding(
                            padding: EdgeInsets.only(left: 16, right: 8),
                            child: Text('+977', style: TextStyle(color: Colors.white38, fontSize: 16)),
                          ),
                          prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
                        ),
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Amount
                    const Text(
                      'Coins to Redeem',
                      style: TextStyle(color: Colors.white, fontSize: 16),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF141414),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _amountController,
                              keyboardType: TextInputType.number,
                              style: const TextStyle(color: Colors.white, fontSize: 24),
                              decoration: const InputDecoration(
                                hintText: '0',
                                hintStyle: TextStyle(color: Colors.white24),
                                border: InputBorder.none,
                                contentPadding: EdgeInsets.symmetric(horizontal: 20),
                              ),
                              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                              onChanged: (_) => setState(() {}),
                            ),
                          ),
                          TextButton(
                            onPressed: _setMax,
                            child: const Text(
                              'MAX',
                              style: TextStyle(color: Color(0xFF06B6D4), fontWeight: FontWeight.bold),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 8, left: 4),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Row(children: [
                            Text('Min $_minCoins', style: const TextStyle(color: Colors.white38, fontSize: 12)),
                            const SizedBox(width: 4),
                            const CoinIcon(size: 12, color: Colors.white38),
                          ]),
                          Builder(builder: (_) {
                            final c = int.tryParse(_amountController.text) ?? 0;
                            if (c <= 0) return const SizedBox.shrink();
                            final nprV = c * _coinRateNpr;
                            final npr = nprV == nprV.roundToDouble() ? nprV.toStringAsFixed(0) : nprV.toStringAsFixed(1);
                            return Text('≈ Rs $npr recharge', style: const TextStyle(color: Color(0xFF06B6D4), fontSize: 13, fontWeight: FontWeight.w600));
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 48),

                    // Submit Button
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        onPressed: _isSubmitting ? null : _submitWithdrawal,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: GalacticTheme.laserPink,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(28),
                          ),
                          elevation: 5,
                          shadowColor: GalacticTheme.laserPink,
                        ),
                        child: _isSubmitting
                            ? const SizedBox(
                                width: 24,
                                height: 24,
                                child: CircularProgressIndicator(
                                  color: Colors.white,
                                  strokeWidth: 3,
                                ),
                              )
                            : const Text(
                                'Request Recharge',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.2,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
