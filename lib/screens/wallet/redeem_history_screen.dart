import 'package:flutter/material.dart';

import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/widgets/creator_ui.dart';

/// Your redeem (NTC / Ncell / gift card) requests: what you asked for, the
/// status (pending / successful / rejected) and, when rejected, the reason.
class RedeemHistoryScreen extends StatefulWidget {
  const RedeemHistoryScreen({super.key});

  @override
  State<RedeemHistoryScreen> createState() => _RedeemHistoryScreenState();
}

class _RedeemHistoryScreenState extends State<RedeemHistoryScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await ApiService().fetchWithdrawals();
    if (!mounted) return;
    setState(() {
      _items = list;
      _loading = false;
    });
  }

  static String _s(dynamic v) {
    final t = (v ?? '').toString().trim();
    return t.toLowerCase() == 'null' ? '' : t;
  }

  static DateTime? _time(dynamic v) {
    final t = _s(v);
    if (t.isEmpty) return null;
    // Server time is UTC without a zone.
    return DateTime.tryParse(t.contains('T') ? t : '${t.replaceFirst(' ', 'T')}Z')?.toLocal();
  }

  static String _fmt(DateTime? d) {
    if (d == null) return '';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${d.day} ${m[d.month - 1]} ${d.year}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  static String _maskPhone(String p) {
    final digits = p.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 6) return p;
    return '${digits.substring(0, 3)}••••${digits.substring(digits.length - 3)}';
  }

  @override
  Widget build(BuildContext context) {
    final approved = _items.where((e) => _s(e['status']) == 'approved');
    final pending = _items.where((e) => _s(e['status']) == 'pending').length;
    final rejected = _items.where((e) => _s(e['status']) == 'rejected').length;
    final totalRs = approved.fold<double>(0, (s, e) => s + (double.tryParse(_s(e['currency_amount'])) ?? 0));

    return CreatorPage(
      title: 'Redeem history',
      subtitle: 'Your recharge and gift card requests',
      glow: CreatorColors.green,
      onRefresh: _load,
      children: _loading
          ? [
              const SizedBox(height: 120),
              const Center(child: CircularProgressIndicator(color: CreatorColors.green)),
            ]
          : [
              CreatorHero(
                icon: Icons.receipt_long_rounded,
                title: 'Rs ${totalRs.toStringAsFixed(totalRs == totalRs.roundToDouble() ? 0 : 2)} redeemed',
                subtitle: 'Successful requests are recharged to your number. Rejected requests return the coins to your wallet.',
                colors: const [Color(0xFF16A34A), Color(0xFF0E7490), Color(0xFF1E1036)],
                pills: [
                  HeroPill('${approved.length} successful', icon: Icons.check_circle_rounded),
                  HeroPill('$pending pending', icon: Icons.schedule_rounded),
                  if (rejected > 0) HeroPill('$rejected rejected', icon: Icons.cancel_rounded),
                ],
              ),
              const CreatorLabel('Requests', icon: Icons.history_rounded, color: CreatorColors.green),
              if (_items.isEmpty)
                GlassCard(
                  child: Row(
                    children: [
                      const Text('🧾', style: TextStyle(fontSize: 26)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('No redeem requests yet.',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              for (final e in _items) ...[
                _card(e),
                const SizedBox(height: 10),
              ],
            ],
    );
  }

  Widget _card(Map<String, dynamic> e) {
    final status = _s(e['status']);
    final coins = int.tryParse(_s(e['coins'])) ?? 0;
    final rs = double.tryParse(_s(e['currency_amount'])) ?? 0;
    final method = _s(e['method']).isEmpty ? 'Recharge' : _s(e['method']);
    final phone = _s(e['phone']);
    final note = _s(e['admin_note']);
    final created = _time(e['created_at']);
    final decided = _time(e['decided_at']);

    late final Color c;
    late final IconData icon;
    late final String label;
    switch (status) {
      case 'approved':
        c = CreatorColors.green;
        icon = Icons.check_circle_rounded;
        label = 'Successful';
        break;
      case 'rejected':
        c = CreatorColors.red;
        icon = Icons.cancel_rounded;
        label = 'Rejected';
        break;
      default:
        c = const Color(0xFFF59E0B);
        icon = Icons.schedule_rounded;
        label = 'Pending';
    }

    return GlassCard(
      borderColor: c.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: LinearGradient(colors: [c.withValues(alpha: 0.30), c.withValues(alpha: 0.10)]),
                ),
                child: Icon(
                  method.toLowerCase().contains('gift') ? Icons.card_giftcard_rounded : Icons.phone_android_rounded,
                  color: c,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(method,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                    if (phone.isNotEmpty)
                      Text(_maskPhone(phone),
                          style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  color: c.withValues(alpha: 0.15),
                  border: Border.all(color: c.withValues(alpha: 0.45)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, color: c, size: 13),
                    const SizedBox(width: 4),
                    Text(label, style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w800)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const CoinIcon(size: 14, color: CreatorColors.gold),
              const SizedBox(width: 4),
              Text('$coins coins',
                  style: const TextStyle(color: CreatorColors.gold, fontSize: 13.5, fontWeight: FontWeight.w800)),
              const SizedBox(width: 8),
              Icon(Icons.arrow_forward_rounded, color: Colors.white.withValues(alpha: 0.4), size: 14),
              const SizedBox(width: 8),
              Text('Rs ${rs.toStringAsFixed(rs == rs.roundToDouble() ? 0 : 2)}',
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            [
              if (created != null) 'Requested ${_fmt(created)}',
              if (decided != null) '${status == 'rejected' ? 'Rejected' : 'Completed'} ${_fmt(decided)}',
            ].join('\n'),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11.5, height: 1.4),
          ),
          if (status == 'rejected') ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: CreatorColors.red.withValues(alpha: 0.10),
              ),
              child: Text(
                note.isNotEmpty
                    ? 'Reason: $note\n$coins coins were returned to your wallet.'
                    : 'Not approved. $coins coins were returned to your wallet.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5, height: 1.4),
              ),
            ),
          ] else if (status == 'approved' && note.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: CreatorColors.green.withValues(alpha: 0.10),
              ),
              child: Text('Note: $note',
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5)),
            ),
          ] else if (status == 'pending') ...[
            const SizedBox(height: 8),
            Text('Waiting for review. Your coins are held until then.',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11.5)),
          ],
        ],
      ),
    );
  }
}
