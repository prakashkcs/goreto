import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/screens/insights/insights_widgets.dart';

/// Opens the stats sheet for one of the user's own posts.
Future<void> showPostInsightsSheet(BuildContext context, String postId) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => PostInsightsSheet(postId: postId),
  );
}

const _sourceLabels = {
  'feed': 'Home feed',
  'reels': 'Reels (For You)',
  'following': 'Following',
  'profile': 'Your profile',
  'sound': 'Sound page',
  'search': 'Search',
  'explore': 'Explore',
  'collection': 'Collections',
};

/// Server times are UTC; show them in the phone's time.
String insWhen(dynamic raw) {
  final s = '${raw ?? ''}'.trim();
  if (s.isEmpty) return '';
  final d = DateTime.tryParse(s.contains('T') ? s : '${s.replaceFirst(' ', 'T')}Z');
  return d == null ? s : DateFormat('MMM d, h:mm a').format(d.toLocal());
}

class PostInsightsSheet extends StatefulWidget {
  final String postId;
  const PostInsightsSheet({super.key, required this.postId});

  @override
  State<PostInsightsSheet> createState() => _PostInsightsSheetState();
}

class _PostInsightsSheetState extends State<PostInsightsSheet> {
  Map<String, dynamic>? _data;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await ApiService().getPostInsights(widget.postId);
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) {
        setState(() => _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), ''));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scroll) => Container(
        decoration: BoxDecoration(
          color: kInsBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border.all(color: kInsPink.withValues(alpha: 0.3)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 44,
              height: 4,
              decoration: BoxDecoration(
                  color: Colors.white24, borderRadius: BorderRadius.circular(2)),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Row(children: [
                Icon(Icons.insights_rounded, color: kInsPink),
                SizedBox(width: 8),
                Text('Post Insights',
                    style: TextStyle(
                        color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900)),
              ]),
            ),
            Expanded(child: _body(scroll)),
          ],
        ),
      ),
    );
  }

  Widget _body(ScrollController scroll) {
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70)),
        ),
      );
    }
    final d = _data;
    if (d == null) {
      return const Center(child: CircularProgressIndicator(color: kInsPink));
    }

    final isVideo = d['type'] == 'video';
    final counts = d['counts'] is Map
        ? Map<String, dynamic>.from(d['counts'] as Map)
        : <String, dynamic>{};
    final views = insInt(d['views']);
    final status = '${d['rank_status'] ?? 'testing'}';
    final stage = insInt(d['stage']);
    final quality = d['quality'];
    final vsAvg = d['vs_your_average'];

    final extra = <String>[
      'Audience level ${stage + 1} of 6',
      if (insWhen(d['viral_since']).isNotEmpty) 'Viral since ${insWhen(d['viral_since'])}',
      if (insWhen(d['viral_until']).isNotEmpty) 'Viral until ${insWhen(d['viral_until'])}',
      if (insWhen(d['peak_at']).isNotEmpty) 'Most views around ${insWhen(d['peak_at'])}',
    ].join(' · ');

    final sources = (d['sources'] as List?) ?? const [];
    final retention = (d['retention'] as List?) ?? const [];

    return ListView(
      controller: scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        InsStatusBanner(status: status, extra: extra),
        const SizedBox(height: 14),
        InsStatGrid([
          InsStatTile(
              label: 'Views', value: insCompact(views), icon: Icons.visibility_rounded),
          InsStatTile(
              label: 'People reached',
              value: insCompact(insInt(d['viewers'])),
              icon: Icons.people_alt_rounded,
              color: kInsPurple),
          if (isVideo)
            InsStatTile(
                label: 'Avg. watched',
                value: '${insNum(d['avg_watch_pct']).round()}%',
                icon: Icons.timelapse_rounded,
                color: kInsPink)
          else
            InsStatTile(
                label: 'Avg. time on post',
                value: '${insNum(d['avg_time_sec']).toStringAsFixed(1)}s',
                icon: Icons.timer_outlined,
                color: kInsPink),
          if (isVideo)
            InsStatTile(
                label: 'Watched to the end',
                value: '${insNum(d['completion_pct']).round()}%',
                icon: Icons.flag_rounded,
                color: kInsGreen)
          else
            InsStatTile(
                label: 'Scrolled past fast',
                value: '${insNum(d['skip_pct']).round()}%',
                icon: Icons.fast_forward_rounded,
                color: kInsGold),
          if (isVideo)
            InsStatTile(
                label: 'Watched again',
                value: '${insNum(d['rewatch_pct']).round()}%',
                icon: Icons.replay_rounded,
                color: kInsCyan),
          if (isVideo)
            InsStatTile(
                label: 'Swiped away < 2s',
                value: '${insNum(d['skip_pct']).round()}%',
                icon: Icons.fast_forward_rounded,
                color: kInsGold),
        ]),
        if (quality != null) ...[
          const SizedBox(height: 4),
          InsCard(
            child: Row(children: [
              const Icon(Icons.auto_graph_rounded, color: kInsCyan),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    const TextSpan(
                        text: 'Post score ',
                        style: TextStyle(color: Colors.white70, fontSize: 13)),
                    TextSpan(
                        text: '$quality/100',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900)),
                    if (vsAvg != null)
                      TextSpan(
                        text: insInt(vsAvg) >= 0
                            ? '  ·  ${insInt(vsAvg)}% better than your average'
                            : '  ·  ${-insInt(vsAvg)}% below your average',
                        style: TextStyle(
                            color: insInt(vsAvg) >= 0 ? kInsGreen : kInsGold,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700),
                      ),
                  ]),
                ),
              ),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        InsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const InsSectionTitle('Views per day'),
              InsDayBars((d['views_by_day'] as List?) ?? const []),
            ],
          ),
        ),
        if (views > 0 && retention.isNotEmpty) ...[
          const SizedBox(height: 14),
          InsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                InsSectionTitle(isVideo ? 'How far people watched' : 'How long people stayed'),
                for (final r in retention)
                  InsPctBar(
                    label: isVideo
                        ? (r['label'] == 'End' ? 'To the end' : 'Past ${r['label']}')
                        : 'Over ${r['label']}',
                    pct: insNum(r['pct']),
                    color: kInsPink,
                  ),
              ],
            ),
          ),
        ],
        if (sources.isNotEmpty) ...[
          const SizedBox(height: 14),
          InsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const InsSectionTitle('Where views came from'),
                for (final s in sources)
                  InsPctBar(
                    label: _sourceLabels['${s['source']}'] ?? '${s['source']}',
                    pct: views == 0 ? 0 : insInt(s['views']) * 100 / views,
                    trailing: insCompact(insInt(s['views'])),
                    color: kInsPurple,
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        InsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const InsSectionTitle('What people did'),
              InsStatGrid([
                InsStatTile(
                    label: 'Likes',
                    value: insCompact(insInt(counts['likes'])),
                    icon: Icons.favorite_rounded,
                    color: kInsPink),
                InsStatTile(
                    label: 'Comments',
                    value: insCompact(insInt(counts['comments'])),
                    icon: Icons.chat_bubble_rounded,
                    color: kInsCyan),
                InsStatTile(
                    label: 'Shares',
                    value: insCompact(insInt(counts['shares'])),
                    icon: Icons.send_rounded,
                    color: kInsPurple),
                InsStatTile(
                    label: 'Saves',
                    value: insCompact(insInt(counts['saves'])),
                    icon: Icons.bookmark_rounded,
                    color: kInsGold),
                InsStatTile(
                    label: 'New followers',
                    value: insCompact(insInt(counts['followers_gained'])),
                    icon: Icons.person_add_alt_1_rounded,
                    color: kInsGreen),
                InsStatTile(
                    label: 'Profile visits',
                    value: insCompact(insInt(counts['profile_visits'])),
                    icon: Icons.account_circle_rounded,
                    color: kInsCyan),
                if (insInt(counts['gift_coins']) > 0)
                  InsStatTile(
                      label: 'Gift coins',
                      value: insCompact(insInt(counts['gift_coins'])),
                      icon: Icons.card_giftcard_rounded,
                      color: kInsGold),
              ]),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          'Stats update every few minutes.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white38, fontSize: 11.5),
        ),
      ],
    );
  }
}
