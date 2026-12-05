import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:love_vibe_pro/services/chat_package_service.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/services/settings_store.dart';
import 'package:love_vibe_pro/services/user_prefs_cache.dart';
import 'package:love_vibe_pro/services/profile_service.dart';
import 'package:love_vibe_pro/widgets/creator_ui.dart';
import 'package:love_vibe_pro/services/app_flags.dart';
import 'package:love_vibe_pro/screens/settings/kyc_screen.dart';

// Kept for backward-compat navigation — now routes to ChatPackagesScreen.
class PayPerMinuteScreen extends StatelessWidget {
  const PayPerMinuteScreen({super.key});

  @override
  Widget build(BuildContext context) =>
      const ChatPackagesScreen();
}

/// Chat time-package manager — creators create packages (5 min / 10 min /
/// 20 min etc.) with a coin price. Buyers buy them from the chat composer.
class ChatPackagesScreen extends StatefulWidget {
  const ChatPackagesScreen({super.key});

  @override
  State<ChatPackagesScreen> createState() => _ChatPackagesScreenState();
}

class _ChatPackagesScreenState extends State<ChatPackagesScreen> {
  final ApiService _api = ApiService();
  bool _isLoading = true;
  bool _kycVerified = false;
  bool _chargeFriends = false;
  List<ChatPackage> _packages = [];

  // Form
  final _nameCtrl = TextEditingController();
  final _minutesCtrl = TextEditingController();
  final _coinsCtrl = TextEditingController();
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _minutesCtrl.dispose();
    _coinsCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    AppFlags.load();
    final store = await SettingsStore.getInstance();
    final kyc = await store.getKycVerified();

    // Load creator's own packages
    final dio = await _api.getDioClient();
    try {
      final res = await dio.get('chat_packages.php',
          queryParameters: {'action': 'list'});
      final body = _map(res.data);
      final pkgs = (body['packages'] as List? ?? [])
          .map((e) => ChatPackage.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();

      // Load charge-friends pref from profile
      bool cf = false;
      try {
        // profile_v19 only answers with a user_id; without it the switch
        // always looked off even though "charge friends too" was saved.
        final myId = UserPrefsCache.instance.userId ??
            await ProfileService.instance.getCurrentUserId() ?? '';
        final prRes = await dio.get('profile_v19.php', queryParameters: {'user_id': myId});
        final pr = _map(prRes.data);
        final u = (pr['user'] is Map ? pr['user'] : pr) as Map;
        // The API may send 1, "1" or true.
        final raw = u['ppm_charge_friends'];
        cf = raw == true || raw.toString() == '1';
      } catch (_) {}

      if (mounted) {
        setState(() {
          _packages = pkgs;
          _kycVerified = kyc;
          _chargeFriends = cf;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _createPackage() async {
    final mins = int.tryParse(_minutesCtrl.text.trim()) ?? 0;
    final typed = _nameCtrl.text.trim();
    final name = typed.isEmpty && mins > 0 ? '$mins Min Chat' : typed;
    final coins = int.tryParse(_coinsCtrl.text.trim()) ?? 0;
    if (mins <= 0) {
      NeonToast.error(context, 'Enter how many minutes');
      return;
    }
    setState(() => _creating = true);
    try {
      final dio = await _api.getDioClient();
      final res = await dio.post(
        'chat_packages.php?action=create',
        data: {'name': name, 'minutes': mins, 'price_coins': coins, 'is_free': 0},
      );
      final body = _map(res.data);
      if (body['status'] == 'success') {
        _nameCtrl.clear();
        _minutesCtrl.clear();
        _coinsCtrl.clear();
        NeonToast.success(context, 'Package created');
        await _load();
      } else {
        NeonToast.error(context, body['message']?.toString() ?? 'Failed');
      }
    } catch (e) {
      NeonToast.error(context, e.toString().replaceAll('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _deletePackage(ChatPackage p) async {
    final ok = await confirmDialog(context,
        title: 'Remove "${p.name}"?',
        message: 'People will no longer be able to buy this package.',
        confirm: 'Remove');
    if (!ok) return;
    try {
      final dio = await _api.getDioClient();
      await dio.post('chat_packages.php?action=delete', data: {'id': p.id});
      if (mounted) {
        setState(() => _packages.removeWhere((x) => x.id == p.id));
        NeonToast.info(context, 'Package removed');
      }
    } catch (_) {}
  }

  Future<void> _toggleChargeFriends(bool v) async {
    setState(() => _chargeFriends = v);
    final ok = await _api.updatePpmChargeFriends(v);
    if (!ok && mounted) setState(() => _chargeFriends = !v);
  }

  int get _formMinutes => int.tryParse(_minutesCtrl.text.trim()) ?? 0;
  int get _formCoins => int.tryParse(_coinsCtrl.text.trim()) ?? 0;

  @override
  Widget build(BuildContext context) {
    final cheapest = _packages.where((p) => p.priceCoins > 0).fold<int?>(
        null, (m, p) => m == null || p.priceCoins < m ? p.priceCoins : m);
    return CreatorPage(
      title: 'Chat Time Packages',
      subtitle: 'Sell minutes of chat with you',
      glow: CreatorColors.pink,
      onRefresh: _load,
      children: _isLoading
          ? [
              const SizedBox(height: 120),
              const Center(child: CircularProgressIndicator(color: CreatorColors.pink)),
            ]
          : [
              CreatorHero(
                icon: Icons.timer_rounded,
                title: 'Paid chat, your way',
                subtitle: 'Everyone gets 5 free minutes with you. After that they buy a package to keep chatting.',
                pills: [
                  HeroPill('${_packages.length} ${_packages.length == 1 ? 'package' : 'packages'}',
                      icon: Icons.inventory_2_rounded),
                  if (cheapest != null) HeroPill('from $cheapest coins', icon: Icons.sell_rounded),
                ],
              ),
              const CreatorLabel('How it works', icon: Icons.lightbulb_outline_rounded, color: CreatorColors.gold),
              const StepsCard(steps: [
                'Everyone gets 5 minutes free with you.',
                'They buy one of your packages for more minutes.',
                'A timer counts down live inside the chat.',
                'When the time ends, chat pauses until they buy again.',
              ]),
              const CreatorLabel('Settings', icon: Icons.tune_rounded, color: CreatorColors.cyan),
              GlassSwitchRow(
                icon: Icons.people_rounded,
                title: 'Charge friends too',
                subtitle: 'When on, mutual friends also need a package to message you',
                value: _chargeFriends,
                onChanged: _toggleChargeFriends,
                color: CreatorColors.cyan,
              ),
              CreatorLabel('Your packages', icon: Icons.inventory_2_outlined, color: CreatorColors.pink,
                  trailing: Text('${_packages.length}',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontWeight: FontWeight.w800))),
              if (_packages.isEmpty)
                GlassCard(
                  child: Row(
                    children: [
                      const Text('⏳', style: TextStyle(fontSize: 26)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('No packages yet. Create your first one below.',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              for (final p in _packages) ...[
                _PackageTicket(
                  minutes: p.minutes,
                  name: p.name,
                  coins: p.priceCoins,
                  onDelete: () => _deletePackage(p),
                ),
                const SizedBox(height: 10),
              ],
              const CreatorLabel('Create a package', icon: Icons.add_circle_outline_rounded, color: CreatorColors.purple),
              if (!_kycVerified) ...[
                ValueListenableBuilder<bool>(
                  valueListenable: AppFlags.kycOpen,
                  builder: (_, open, __) => open
                      ? NoticeBanner(
                          text: 'Verify your identity (KYC) to sell chat packages.',
                          action: 'Complete KYC',
                          icon: Icons.verified_user_outlined,
                          onAction: () async {
                            await Navigator.push(context, MaterialPageRoute(builder: (_) => const KycScreen()));
                            _load();
                          },
                        )
                      : const NoticeBanner(
                          text: 'Selling chat packages needs KYC, which is coming soon.',
                          icon: Icons.schedule_rounded,
                          color: CreatorColors.purple,
                        ),
                ),
                const SizedBox(height: 12),
              ],
              GlassCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    NeonField(
                      label: 'Minutes',
                      hint: 'e.g. 10',
                      controller: _minutesCtrl,
                      icon: Icons.timer_outlined,
                      keyboard: TextInputType.number,
                      digitsOnly: true,
                      suffix: 'min',
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                    QuickChips<int>(
                      values: const [5, 10, 15, 30, 60],
                      selected: _formMinutes,
                      label: (v) => '$v min',
                      onPick: (v) => setState(() {
                        _minutesCtrl.text = '$v';
                        if (_nameCtrl.text.trim().isEmpty || RegExp(r'^\d+ Min Chat$').hasMatch(_nameCtrl.text.trim())) {
                          _nameCtrl.text = '$v Min Chat';
                        }
                      }),
                    ),
                    const SizedBox(height: 16),
                    NeonField(
                      label: 'Price',
                      hint: '0 = free',
                      controller: _coinsCtrl,
                      icon: Icons.monetization_on_outlined,
                      keyboard: TextInputType.number,
                      digitsOnly: true,
                      suffix: 'coins',
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 10),
                    QuickChips<int>(
                      values: const [0, 50, 100, 200, 500],
                      selected: _coinsCtrl.text.isEmpty ? null : _formCoins,
                      label: (v) => v == 0 ? 'Free' : '$v',
                      color: CreatorColors.gold,
                      onPick: (v) => setState(() => _coinsCtrl.text = '$v'),
                    ),
                    const SizedBox(height: 16),
                    NeonField(
                      label: 'Package name',
                      hint: 'e.g. 10 Min Chat',
                      controller: _nameCtrl,
                      icon: Icons.label_outline_rounded,
                      maxLength: 40,
                      onChanged: (_) => setState(() {}),
                    ),
                    if (_formMinutes > 0) ...[
                      const SizedBox(height: 16),
                      Text('PREVIEW',
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.4),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2)),
                      const SizedBox(height: 8),
                      _PackageTicket(
                        minutes: _formMinutes,
                        name: _nameCtrl.text.trim().isEmpty ? '$_formMinutes Min Chat' : _nameCtrl.text.trim(),
                        coins: _formCoins,
                      ),
                    ],
                    const SizedBox(height: 16),
                    GradientButton(
                      label: 'Create package',
                      icon: Icons.add_rounded,
                      loading: _creating,
                      onTap: _kycVerified ? _createPackage : null,
                    ),
                  ],
                ),
              ),
            ],
    );
  }

  static Map<String, dynamic> _map(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String) {
      try {
        final v = jsonDecode(raw);
        if (v is Map) return Map<String, dynamic>.from(v);
      } catch (_) {}
    }
    return {};
  }
}

/// A package shown like a ticket: minutes on the left, name and price on
/// the right, with the coins-per-minute rate.
class _PackageTicket extends StatelessWidget {
  final int minutes;
  final String name;
  final int coins;
  final VoidCallback? onDelete;
  const _PackageTicket({required this.minutes, required this.name, required this.coins, this.onDelete});

  @override
  Widget build(BuildContext context) {
    final free = coins <= 0;
    final rate = minutes > 0 && !free ? (coins / minutes) : 0;
    return Container(
      height: 86,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: CreatorColors.card,
        border: Border.all(color: CreatorColors.pink.withValues(alpha: 0.28)),
        boxShadow: [BoxShadow(color: CreatorColors.pink.withValues(alpha: 0.10), blurRadius: 14, spreadRadius: -4)],
      ),
      child: Row(
        children: [
          Container(
            width: 86,
            decoration: const BoxDecoration(
              borderRadius: BorderRadius.horizontal(left: Radius.circular(17)),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [CreatorColors.pink, CreatorColors.purple],
              ),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('$minutes',
                    style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w900, height: 1.0)),
                const Text('MIN',
                    style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
              ],
            ),
          ),
          // Dashed tear line.
          SizedBox(
            width: 14,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: List.generate(
                7,
                (_) => Container(width: 1.5, height: 5, color: Colors.white.withValues(alpha: 0.12)),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (free)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            color: CreatorColors.green.withValues(alpha: 0.18),
                          ),
                          child: const Text('FREE',
                              style: TextStyle(color: CreatorColors.green, fontSize: 11, fontWeight: FontWeight.w900)),
                        )
                      else ...[
                        const CoinIcon(size: 15, color: CreatorColors.gold),
                        const SizedBox(width: 4),
                        Text('$coins',
                            style: const TextStyle(color: CreatorColors.gold, fontSize: 15, fontWeight: FontWeight.w900)),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text('≈ ${rate.toStringAsFixed(rate >= 10 ? 0 : 1)} / min',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11.5)),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (onDelete != null)
            IconButton(
              onPressed: onDelete,
              icon: Icon(Icons.delete_outline_rounded, color: CreatorColors.red.withValues(alpha: 0.85), size: 21),
            )
          else
            const SizedBox(width: 12),
        ],
      ),
    );
  }
}
