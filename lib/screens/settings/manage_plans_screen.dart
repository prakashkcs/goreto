import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:love_vibe_pro/services/feedback_fx.dart';
import 'package:love_vibe_pro/services/subscription_plan_service.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/widgets/creator_ui.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';

const _planGradients = [
  [Color(0xFFFF007F), Color(0xFFB026D9), Color(0xFF5B21B6)],
  [Color(0xFFFFB020), Color(0xFFFF6B35), Color(0xFFFF007F)],
];

List<String> _features(dynamic raw) {
  if (raw == null) return [];
  try {
    final List<dynamic> list = raw is String ? jsonDecode(raw) : raw as List;
    return list.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList();
  } catch (_) {
    return [];
  }
}

String _durationLabel(int days) {
  if (days == 7) return 'week';
  if (days == 30 || days == 31) return 'month';
  if (days == 90) return '3 months';
  if (days == 180) return '6 months';
  if (days == 365) return 'year';
  return '$days days';
}

/// Creators manage their subscription plans (max 2). Subscribers unlock the
/// creator's subscriber-only posts.
class ManagePlansScreen extends StatefulWidget {
  const ManagePlansScreen({super.key});

  @override
  State<ManagePlansScreen> createState() => _ManagePlansScreenState();
}

class _ManagePlansScreenState extends State<ManagePlansScreen> {
  final SubscriptionPlanService _service = SubscriptionPlanService();
  List<Map<String, dynamic>> _plans = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPlans();
  }

  Future<void> _loadPlans() async {
    setState(() => _isLoading = true);
    final plans = await _service.getMyPlans();
    if (mounted) {
      setState(() {
        _plans = plans;
        _isLoading = false;
      });
    }
  }

  Future<void> _openEditor({Map<String, dynamic>? existing}) async {
    FeedbackFx.play(Fx.open);
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _PlanEditorSheet(
        existing: existing,
        service: _service,
        gradient: _planGradients[existing == null
            ? _plans.length.clamp(0, 1)
            : _plans.indexOf(existing).clamp(0, 1)],
      ),
    );
    if (result == true) _loadPlans();
  }

  Future<void> _deletePlan(Map<String, dynamic> plan) async {
    final ok = await confirmDialog(
      context,
      title: 'Delete "${plan['name']}"?',
      message: 'Existing subscribers keep access until their subscription ends.',
    );
    if (!ok) return;
    final result = await _service.deletePlan(int.parse(plan['id'].toString()));
    if (!mounted) return;
    if (result['status'] == 'success') {
      NeonToast.success(context, 'Plan deleted');
      _loadPlans();
    } else {
      NeonToast.error(context, result['message'] ?? 'Failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    return CreatorPage(
      title: 'Subscription Plans',
      subtitle: 'Up to 2 plans for your fans',
      glow: CreatorColors.purple,
      onRefresh: _loadPlans,
      children: _isLoading
          ? [
              const SizedBox(height: 120),
              const Center(child: CircularProgressIndicator(color: CreatorColors.pink)),
            ]
          : [
              CreatorHero(
                icon: Icons.workspace_premium_rounded,
                title: 'Your fans, your plans',
                subtitle: 'Subscribers unlock your Subscriber-only posts and the perks you list.',
                pills: [
                  HeroPill('${_plans.length} of 2 plans', icon: Icons.layers_rounded),
                ],
              ),
              CreatorLabel('Your plans', icon: Icons.star_rounded, color: CreatorColors.pink),
              for (var i = 0; i < _plans.length; i++) ...[
                _PlanCard(
                  plan: _plans[i],
                  gradient: _planGradients[i.clamp(0, 1)],
                  onEdit: () => _openEditor(existing: _plans[i]),
                  onDelete: () => _deletePlan(_plans[i]),
                ),
                const SizedBox(height: 14),
              ],
              if (_plans.length < 2)
                GestureDetector(
                  onTap: () => _openEditor(),
                  child: GlassCard(
                    padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 16),
                    borderColor: CreatorColors.pink.withValues(alpha: 0.35),
                    child: Column(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: const LinearGradient(colors: [CreatorColors.pink, CreatorColors.purple]),
                            boxShadow: [
                              BoxShadow(color: CreatorColors.pink.withValues(alpha: 0.45), blurRadius: 14),
                            ],
                          ),
                          child: const Icon(Icons.add_rounded, color: Colors.white, size: 26),
                        ),
                        const SizedBox(height: 10),
                        Text(_plans.isEmpty ? 'Create your first plan' : 'Add a second plan',
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 3),
                        Text('Set a price, how long it lasts and its perks',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
                      ],
                    ),
                  ),
                )
              else
                const NoticeBanner(
                  text: 'You have the maximum of 2 plans. Edit one to change it.',
                  icon: Icons.check_circle_outline_rounded,
                  color: CreatorColors.cyan,
                ),
              const CreatorLabel('Tips', icon: Icons.lightbulb_outline_rounded, color: CreatorColors.gold),
              const StepsCard(color: CreatorColors.gold, steps: [
                'Post Subscriber-only photos and reels often; that is what people pay for.',
                'A cheaper monthly plan and a better-value longer plan work well together.',
                'List clear perks, like priority replies or free chat time.',
              ]),
            ],
    );
  }
}

/// A plan shown like a premium membership card.
class _PlanCard extends StatelessWidget {
  final Map<String, dynamic> plan;
  final List<Color> gradient;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  const _PlanCard({required this.plan, required this.gradient, this.onEdit, this.onDelete});

  @override
  Widget build(BuildContext context) {
    final name = (plan['name'] ?? 'Plan').toString();
    final price = int.tryParse('${plan['price_coins']}') ?? 0;
    final days = int.tryParse('${plan['duration_days']}') ?? 30;
    final features = _features(plan['custom_features']);
    final subsOnlyChat = plan['can_message_first'] == 1 ||
        plan['can_message_first'] == true ||
        plan['can_message_first'] == '1';

    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: gradient),
        boxShadow: [BoxShadow(color: gradient.first.withValues(alpha: 0.35), blurRadius: 22, spreadRadius: -8)],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          children: [
            Positioned(
              right: -30,
              top: -30,
              child: Icon(Icons.workspace_premium_rounded, size: 160, color: Colors.white.withValues(alpha: 0.10)),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(8),
                          color: Colors.black.withValues(alpha: 0.22),
                        ),
                        child: const Text('MEMBERSHIP',
                            style: TextStyle(
                                color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: 1.3)),
                      ),
                      const Spacer(),
                      if (onEdit != null) _miniBtn(Icons.edit_rounded, onEdit!),
                      if (onDelete != null) ...[const SizedBox(width: 6), _miniBtn(Icons.delete_outline_rounded, onDelete!)],
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const CoinIcon(size: 22, color: Colors.white),
                      const SizedBox(width: 5),
                      Text('$price',
                          style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900, height: 1.0)),
                      const SizedBox(width: 6),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 3),
                        child: Text('/ ${_durationLabel(days)}',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 13, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  ...[
                    const SizedBox(height: 14),
                    Container(height: 1, color: Colors.white.withValues(alpha: 0.2)),
                    const SizedBox(height: 12),
                    _perk(Icons.lock_open_rounded, 'Subscriber-only posts'),
                    for (final f in features) _perk(Icons.check_circle_rounded, f),
                    _perk(
                      subsOnlyChat ? Icons.lock_rounded : Icons.chat_bubble_rounded,
                      subsOnlyChat ? 'Only subscribers can message you first' : 'Free chat for everyone',
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniBtn(IconData icon, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.black.withValues(alpha: 0.22)),
          child: Icon(icon, color: Colors.white, size: 16),
        ),
      );

  Widget _perk(IconData icon, String text) => Padding(
        padding: const EdgeInsets.only(bottom: 7),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: Colors.white, size: 16),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.92), fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
}

/// Create / edit a plan, with a live preview of the card.
class _PlanEditorSheet extends StatefulWidget {
  final Map<String, dynamic>? existing;
  final SubscriptionPlanService service;
  final List<Color> gradient;

  const _PlanEditorSheet({this.existing, required this.service, required this.gradient});

  @override
  State<_PlanEditorSheet> createState() => _PlanEditorSheetState();
}

class _PlanEditorSheetState extends State<_PlanEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _priceCtrl;
  late final TextEditingController _durationCtrl;
  final List<TextEditingController> _featureCtrls = [];
  bool _freeUnlimitedChat = true;
  bool _saving = false;

  static const _suggestions = [
    'Exclusive photos',
    'Exclusive reels',
    'Priority replies',
    'Free chat time',
    'Behind the scenes',
    'Live shout-out',
  ];

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: (e?['name'] ?? '').toString());
    _priceCtrl = TextEditingController(text: (e?['price_coins'] ?? '').toString());
    _durationCtrl = TextEditingController(text: (e?['duration_days'] ?? '30').toString());
    // free_unlimited_chat ON means can_message_first = 0 (no restriction).
    _freeUnlimitedChat = !(e?['can_message_first'] == 1 ||
        e?['can_message_first'] == true ||
        e?['can_message_first'] == '1');
    for (final f in _features(e?['custom_features'])) {
      _featureCtrls.add(TextEditingController(text: f));
    }
    if (_featureCtrls.isEmpty) _featureCtrls.add(TextEditingController());
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _priceCtrl.dispose();
    _durationCtrl.dispose();
    for (final c in _featureCtrls) {
      c.dispose();
    }
    super.dispose();
  }

  int get _price => int.tryParse(_priceCtrl.text.trim()) ?? 0;
  int get _days => int.tryParse(_durationCtrl.text.trim()) ?? 30;
  List<String> get _featureList =>
      _featureCtrls.map((c) => c.text.trim()).where((s) => s.isNotEmpty).toList();

  void _addFeature([String text = '']) {
    setState(() {
      final empty = _featureCtrls.where((c) => c.text.trim().isEmpty).toList();
      if (text.isNotEmpty && empty.isNotEmpty) {
        empty.first.text = text;
      } else {
        _featureCtrls.add(TextEditingController(text: text));
      }
    });
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      NeonToast.error(context, 'Plan name is required');
      return;
    }
    if (_price <= 0) {
      NeonToast.error(context, 'Price must be more than 0');
      return;
    }
    setState(() => _saving = true);
    final Map<String, dynamic> result;
    if (widget.existing != null) {
      result = await widget.service.updatePlan(
        planId: int.parse(widget.existing!['id'].toString()),
        name: name,
        priceCoins: _price,
        durationDays: _days,
        customFeatures: _featureList,
        canMessageFirst: !_freeUnlimitedChat,
      );
    } else {
      result = await widget.service.createPlan(
        name: name,
        priceCoins: _price,
        durationDays: _days,
        customFeatures: _featureList,
        canMessageFirst: !_freeUnlimitedChat,
      );
    }
    if (!mounted) return;
    setState(() => _saving = false);
    final ok = result['status'] == 'success';
    if (ok) {
      FeedbackFx.play(Fx.success);
      Navigator.pop(context, true);
      NeonToast.success(context, result['message'] ?? 'Saved');
    } else {
      NeonToast.error(context, result['message'] ?? 'Failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final insets = MediaQuery.of(context).viewInsets.bottom;
    final preview = <String, dynamic>{
      'name': _nameCtrl.text.trim().isEmpty ? 'Plan name' : _nameCtrl.text.trim(),
      'price_coins': _price,
      'duration_days': _days,
      'custom_features': _featureList,
      'can_message_first': !_freeUnlimitedChat,
    };
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.92),
        decoration: const BoxDecoration(
          color: Color(0xFF110D18),
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 4),
              child: Row(
                children: [
                  Text(isEdit ? 'Edit plan' : 'New plan',
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded, color: Colors.white70),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                children: [
                  _PlanCard(plan: preview, gradient: widget.gradient),
                  const SizedBox(height: 18),
                  NeonField(
                    label: 'Plan name',
                    hint: 'e.g. VIP Access',
                    controller: _nameCtrl,
                    icon: Icons.label_outline_rounded,
                    maxLength: 40,
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 14),
                  NeonField(
                    label: 'Price',
                    hint: 'e.g. 300',
                    controller: _priceCtrl,
                    icon: Icons.monetization_on_outlined,
                    keyboard: TextInputType.number,
                    digitsOnly: true,
                    suffix: 'coins',
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  QuickChips<int>(
                    values: const [100, 300, 500, 1000, 2000],
                    selected: _priceCtrl.text.isEmpty ? null : _price,
                    label: (v) => '$v',
                    color: CreatorColors.gold,
                    onPick: (v) => setState(() => _priceCtrl.text = '$v'),
                  ),
                  const SizedBox(height: 14),
                  NeonField(
                    label: 'Lasts for',
                    hint: '30',
                    controller: _durationCtrl,
                    icon: Icons.calendar_month_outlined,
                    keyboard: TextInputType.number,
                    digitsOnly: true,
                    suffix: 'days',
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 10),
                  QuickChips<int>(
                    values: const [7, 30, 90, 365],
                    selected: _days,
                    label: (v) => v == 7 ? '1 week' : (v == 30 ? '1 month' : (v == 90 ? '3 months' : '1 year')),
                    color: CreatorColors.cyan,
                    onPick: (v) => setState(() => _durationCtrl.text = '$v'),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Text('Perks',
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6), fontSize: 12, fontWeight: FontWeight.w700)),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => _addFeature(),
                        child: const Row(
                          children: [
                            Icon(Icons.add_rounded, color: CreatorColors.pink, size: 17),
                            Text('Add',
                                style: TextStyle(color: CreatorColors.pink, fontSize: 12.5, fontWeight: FontWeight.w800)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  for (var i = 0; i < _featureCtrls.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                color: const Color(0xFF1C1726),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                              ),
                              child: TextField(
                                controller: _featureCtrls[i],
                                onChanged: (_) => setState(() {}),
                                style: const TextStyle(color: Colors.white, fontSize: 14),
                                decoration: InputDecoration(
                                  hintText: 'Perk',
                                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.3)),
                                  prefixIcon: const Icon(Icons.check_circle_outline_rounded,
                                      color: CreatorColors.purple, size: 18),
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                                  border: InputBorder.none,
                                ),
                              ),
                            ),
                          ),
                          if (_featureCtrls.length > 1)
                            IconButton(
                              onPressed: () => setState(() => _featureCtrls.removeAt(i).dispose()),
                              icon: const Icon(Icons.remove_circle_outline_rounded, color: Colors.white38, size: 20),
                            ),
                        ],
                      ),
                    ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final s in _suggestions.where((s) => !_featureList.contains(s)))
                        GestureDetector(
                          onTap: () {
                            FeedbackFx.play(Fx.tick);
                            _addFeature(s);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              color: CreatorColors.purple.withValues(alpha: 0.10),
                              border: Border.all(color: CreatorColors.purple.withValues(alpha: 0.30)),
                            ),
                            child: Text('+ $s',
                                style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w700)),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  GlassSwitchRow(
                    icon: Icons.chat_bubble_outline_rounded,
                    title: 'Free chat for everyone',
                    subtitle: 'Off: only subscribers can message you first',
                    value: _freeUnlimitedChat,
                    onChanged: (v) => setState(() => _freeUnlimitedChat = v),
                    color: CreatorColors.cyan,
                  ),
                  const SizedBox(height: 18),
                  GradientButton(
                    label: isEdit ? 'Save changes' : 'Create plan',
                    icon: isEdit ? Icons.check_rounded : Icons.add_rounded,
                    loading: _saving,
                    onTap: _save,
                    colors: widget.gradient.take(2).toList(),
                  ),
                  SizedBox(height: MediaQuery.of(context).padding.bottom),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
