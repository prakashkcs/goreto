import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/widgets/coin_icon.dart';
import 'package:love_vibe_pro/widgets/neon_toast.dart';

enum _SubSort { newest, oldest, priceHigh, priceLow, expiringSoon }

const _kPink = Color(0xFFFF007F);
const _kPurple = Color(0xFFD946EF);
const _kCyan = Color(0xFF06B6D4);
const _kGold = Color(0xFFFFC83D);

class ActiveSubscribersScreen extends StatefulWidget {
  const ActiveSubscribersScreen({super.key});

  @override
  State<ActiveSubscribersScreen> createState() =>
      _ActiveSubscribersScreenState();
}

class _ActiveSubscribersScreenState extends State<ActiveSubscribersScreen> {
  final _api = ApiService();
  final _searchController = TextEditingController();
  bool _isLoading = true;
  List<Map<String, dynamic>> _subscribers = [];
  String? _errorMessage;
  String _query = '';
  _SubSort _sort = _SubSort.newest;
  final Set<int> _busy = {};

  @override
  void initState() {
    super.initState();
    _fetchSubscribers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchSubscribers() async {
    try {
      final list = await _api.getMySubscribers();
      if (!mounted) return;
      setState(() {
        _subscribers = list;
        _isLoading = false;
        _errorMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage =
            e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _isLoading = false;
      });
    }
  }

  int _price(Map<String, dynamic> s) =>
      int.tryParse('${s['price_coins'] ?? 0}') ?? 0;

  DateTime _date(Map<String, dynamic> s, String key) =>
      DateTime.tryParse('${s[key] ?? ''}') ?? DateTime(2000);

  List<Map<String, dynamic>> get _visible {
    final q = _query.trim().toLowerCase();
    final list = _subscribers.where((s) {
      if (q.isEmpty) return true;
      final name = '${s['name'] ?? ''}'.toLowerCase();
      final user = '${s['username'] ?? ''}'.toLowerCase();
      final plan = '${s['plan_name'] ?? ''}'.toLowerCase();
      return name.contains(q) || user.contains(q) || plan.contains(q);
    }).toList();
    switch (_sort) {
      case _SubSort.newest:
        list.sort((a, b) =>
            _date(b, 'subscribe_time').compareTo(_date(a, 'subscribe_time')));
      case _SubSort.oldest:
        list.sort((a, b) =>
            _date(a, 'subscribe_time').compareTo(_date(b, 'subscribe_time')));
      case _SubSort.priceHigh:
        list.sort((a, b) => _price(b).compareTo(_price(a)));
      case _SubSort.priceLow:
        list.sort((a, b) => _price(a).compareTo(_price(b)));
      case _SubSort.expiringSoon:
        list.sort((a, b) =>
            _date(a, 'expires_at').compareTo(_date(b, 'expires_at')));
    }
    return list;
  }

  String _sortLabel(_SubSort s) => switch (s) {
        _SubSort.newest => 'Newest',
        _SubSort.oldest => 'Oldest',
        _SubSort.priceHigh => 'Price: high to low',
        _SubSort.priceLow => 'Price: low to high',
        _SubSort.expiringSoon => 'Expiring soon',
      };

  String _formatDate(String raw) {
    final d = DateTime.tryParse(raw);
    return d == null ? raw : DateFormat('MMM d, yyyy').format(d);
  }

  @override
  Widget build(BuildContext context) {
    final totalCoins = _subscribers.fold<int>(0, (a, s) => a + _price(s));
    return Scaffold(
      backgroundColor: const Color(0xFF0D0B14),
      appBar: AppBar(
        title: const Text('Active Subscribers',
            style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          PopupMenuButton<_SubSort>(
            tooltip: 'Sort',
            icon: const Icon(Icons.sort_rounded, color: _kCyan),
            color: const Color(0xFF1A1428),
            initialValue: _sort,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => [
              for (final s in _SubSort.values)
                PopupMenuItem(
                  value: s,
                  child: Row(children: [
                    Icon(
                      s == _sort
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 18,
                      color: s == _sort ? _kPink : Colors.white54,
                    ),
                    const SizedBox(width: 10),
                    Text(_sortLabel(s),
                        style: const TextStyle(color: Colors.white)),
                  ]),
                ),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (!_isLoading && _errorMessage == null && _subscribers.isNotEmpty)
              _buildSummary(totalCoins),
            if (!_isLoading && _errorMessage == null && _subscribers.isNotEmpty)
              _buildSearch(),
            Expanded(child: _buildBody()),
          ],
        ),
      ),
    );
  }

  Widget _buildSummary(int totalCoins) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [
          _kPink.withValues(alpha: 0.18),
          _kPurple.withValues(alpha: 0.12),
        ]),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _kPurple.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.workspace_premium_rounded, color: _kGold, size: 22),
          const SizedBox(width: 10),
          Text('${_subscribers.length} active',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w800)),
          const Spacer(),
          const CoinIcon(size: 15, color: _kGold),
          const SizedBox(width: 4),
          Text('$totalCoins',
              style: const TextStyle(
                  color: _kGold, fontSize: 15, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }

  Widget _buildSearch() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _query = v),
        style: const TextStyle(color: Colors.white),
        cursorColor: _kPink,
        decoration: InputDecoration(
          hintText: 'Search by name, username or plan',
          hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4)),
          prefixIcon: const Icon(Icons.search_rounded, color: _kCyan),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white54),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
          filled: true,
          fillColor: Colors.white.withValues(alpha: 0.05),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.1)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _kPink),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(color: _kPink));
    }

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, color: Colors.redAccent, size: 60),
            const SizedBox(height: 16),
            Text(_errorMessage!,
                style: const TextStyle(color: Colors.white70, fontSize: 16)),
            const SizedBox(height: 24),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _kPink,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20)),
              ),
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _errorMessage = null;
                });
                _fetchSubscribers();
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_subscribers.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.people_outline,
                color: Colors.white.withValues(alpha: 0.5), size: 80),
            const SizedBox(height: 16),
            Text('No active subscribers yet',
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7), fontSize: 18)),
          ],
        ),
      );
    }

    final list = _visible;
    if (list.isEmpty) {
      return Center(
        child: Text('No subscribers match "$_query"',
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6))),
      );
    }

    return RefreshIndicator(
      color: _kPink,
      onRefresh: _fetchSubscribers,
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        itemCount: list.length,
        itemBuilder: (context, index) => _buildSubscriberCard(list[index]),
      ),
    );
  }

  int _subId(Map<String, dynamic> s) =>
      int.tryParse('${s['subscription_id'] ?? ''}') ?? 0;

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1428),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: _kPurple.withValues(alpha: 0.4)),
        ),
        title: Text(title, style: const TextStyle(color: Colors.white)),
        content: Text(body, style: const TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep', style: TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action, style: const TextStyle(color: _kPink)),
          ),
        ],
      ),
    );
    return ok == true;
  }

  Future<void> _runAction(
    Map<String, dynamic> sub,
    Future<Map<String, dynamic>> Function(int id) call,
    String successMsg,
  ) async {
    final id = _subId(sub);
    if (id <= 0) {
      NeonToast.error(context, 'Subscription id missing');
      return;
    }
    setState(() => _busy.add(id));
    try {
      final result = await call(id);
      if (!mounted) return;
      if (result['status'] == 'success') {
        NeonToast.success(context, result['message']?.toString() ?? successMsg);
        setState(() => _subscribers.removeWhere((s) => _subId(s) == id));
        _fetchSubscribers();
      } else {
        NeonToast.error(context, result['message']?.toString() ?? 'Failed');
      }
    } catch (e) {
      if (mounted) NeonToast.error(context, 'Network error: $e');
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _confirmTerminate(Map<String, dynamic> sub) async {
    final name = (sub['name'] ?? 'this subscriber').toString();
    final ok = await _confirm(
      'Terminate subscriber?',
      'End $name\'s subscription now? They lose access to your '
          'subscriber-only content immediately. No coins are returned.',
      'Terminate',
    );
    if (!ok || !mounted) return;
    await _runAction(sub, _api.terminateSubscriber, 'Subscriber terminated');
  }

  Future<void> _confirmRefund(Map<String, dynamic> sub) async {
    final name = (sub['name'] ?? 'this subscriber').toString();
    final coins = _price(sub);
    final ok = await _confirm(
      'Refund $coins coins?',
      '$coins coins go from your wallet back to $name, and their '
          'subscription ends now.',
      'Refund',
    );
    if (!ok || !mounted) return;
    await _runAction(sub, _api.refundSubscriber, 'Refunded');
  }

  Widget _buildSubscriberCard(Map<String, dynamic> sub) {
    final avatar = '${sub['avatar'] ?? ''}';
    final name = '${sub['name'] ?? 'Unknown User'}';
    final username = '${sub['username'] ?? ''}';
    final planName = '${sub['plan_name'] ?? 'Plan'}';
    final price = _price(sub);
    final days = int.tryParse('${sub['duration_days'] ?? 30}') ?? 30;
    final expires = _date(sub, 'expires_at');
    final daysLeft = expires.difference(DateTime.now()).inDays;
    final busy = _busy.contains(_subId(sub));

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _kPurple.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(2),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(colors: [_kPink, _kPurple]),
                ),
                child: CircleAvatar(
                  radius: 24,
                  backgroundColor: const Color(0xFF2A1A3E),
                  backgroundImage: avatar.startsWith('http')
                      ? CachedNetworkImageProvider(avatar)
                      : null,
                  child: avatar.startsWith('http')
                      ? null
                      : const Icon(Icons.person, color: Colors.white),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 16)),
                    if (username.isNotEmpty)
                      Text('@$username',
                          style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontSize: 13)),
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: _kGold.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _kGold.withValues(alpha: 0.5)),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const CoinIcon(size: 13, color: _kGold),
                  const SizedBox(width: 4),
                  Text('$price',
                      style: const TextStyle(
                          color: _kGold,
                          fontWeight: FontWeight.w800,
                          fontSize: 14)),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chip(Icons.workspace_premium_rounded, '$planName · $days days',
                  _kPurple),
              _chip(Icons.event_available_rounded,
                  'Since ${_formatDate('${sub['subscribe_time'] ?? ''}')}',
                  _kCyan),
              _chip(
                Icons.hourglass_bottom_rounded,
                daysLeft <= 0 ? 'Ends today' : '$daysLeft days left',
                daysLeft <= 3 ? _kPink : Colors.greenAccent,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _actionBtn(
                  icon: Icons.replay_rounded,
                  label: 'Refund',
                  color: _kGold,
                  onTap: busy ? null : () => _confirmRefund(sub),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _actionBtn(
                  icon: Icons.cancel_outlined,
                  label: 'Terminate',
                  color: _kPink,
                  onTap: busy ? null : () => _confirmTerminate(sub),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(IconData icon, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 5),
        Text(text,
            style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85), fontSize: 12)),
      ]),
    );
  }

  Widget _actionBtn({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback? onTap,
  }) {
    return Opacity(
      opacity: onTap == null ? 0.5 : 1,
      child: Material(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: color.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 17),
                const SizedBox(width: 6),
                Text(label,
                    style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
