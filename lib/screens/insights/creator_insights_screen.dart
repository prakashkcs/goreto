import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:love_vibe_pro/services/api_service.dart';
import 'package:love_vibe_pro/screens/insights/insights_widgets.dart';
import 'package:love_vibe_pro/screens/insights/post_insights_sheet.dart';

/// Overview for creators: reach, what kind of posts work, and tips.
class CreatorInsightsScreen extends StatefulWidget {
  const CreatorInsightsScreen({super.key});

  @override
  State<CreatorInsightsScreen> createState() => _CreatorInsightsScreenState();
}

class _CreatorInsightsScreenState extends State<CreatorInsightsScreen> {
  int _days = 30;
  Map<String, dynamic>? _data;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await ApiService().getMyInsights(days: _days);
      if (!mounted) return;
      setState(() {
        _data = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kInsBg,
      appBar: AppBar(
        title: const Text('Creator Insights', style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
      ),
      body: RefreshIndicator(
        color: kInsPink,
        backgroundColor: kInsCard,
        onRefresh: _load,
        child: _body(),
      ),
    );
  }

  Widget _periodPicker() {
    return Row(
      children: [
        for (final d in const [7, 30, 90])
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text('$d days'),
              selected: _days == d,
              onSelected: (_) {
                if (_days == d) return;
                _days = d;
                _load();
              },
              labelStyle: TextStyle(
                color: _days == d ? Colors.white : Colors.white70,
                fontWeight: FontWeight.w700,
              ),
              selectedColor: kInsPink.withValues(alpha: 0.35),
              backgroundColor: kInsCard,
              side: BorderSide(
                  color: _days == d ? kInsPink : Colors.white.withValues(alpha: 0.12)),
              showCheckmark: false,
            ),
          ),
      ],
    );
  }

  Widget _body() {
    if (_loading && _data == null) {
      return const Center(child: CircularProgressIndicator(color: kInsPink));
    }
    if (_error != null && _data == null) {
      return ListView(children: [
        const SizedBox(height: 120),
        Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(children: [
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70)),
              const SizedBox(height: 12),
              TextButton(
                  onPressed: _load,
                  child: const Text('Try again', style: TextStyle(color: kInsPink))),
            ]),
          ),
        ),
      ]);
    }

    final d = _data!;
    final t = _map(d['totals']);
    final momentum = insInt(d['momentum']);
    final tips = (d['tips'] is List ? d['tips'] as List : const []).map((e) => '$e').toList();
    final ww = _map(d['what_works']);
    final posts = (d['posts'] is List ? d['posts'] as List : const []).whereType<Map>().toList();
    final trending = (d['trending'] is List ? d['trending'] as List : const []).map((e) => '$e').toList();

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
      children: [
        _periodPicker(),
        if (_loading)
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(color: kInsPink, minHeight: 2),
          ),
        const SizedBox(height: 14),
        InsStatGrid([
          InsStatTile(
              label: 'Views', value: insCompact(insInt(t['views'])), icon: Icons.visibility_rounded),
          InsStatTile(
              label: 'People reached',
              value: insCompact(insInt(t['viewers'])),
              icon: Icons.people_alt_rounded,
              color: kInsPurple),
          InsStatTile(
              label: 'Avg. video watched',
              value: '${insNum(t['avg_watch_pct']).round()}%',
              icon: Icons.timelapse_rounded,
              color: kInsPink),
          InsStatTile(
              label: 'New followers',
              value: insCompact(insInt(t['followers_gained'])),
              icon: Icons.person_add_alt_1_rounded,
              color: kInsGreen),
          InsStatTile(
              label: 'Likes',
              value: insCompact(insInt(t['likes'])),
              icon: Icons.favorite_rounded,
              color: kInsPink),
          InsStatTile(
              label: 'Comments',
              value: insCompact(insInt(t['comments'])),
              icon: Icons.chat_bubble_rounded,
              color: kInsCyan),
        ]),
        if (momentum > 0) ...[
          const SizedBox(height: 4),
          _momentumCard(momentum),
        ],
        const SizedBox(height: 14),
        InsCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const InsSectionTitle('Views per day'),
              InsDayBars((d['views_by_day'] is List ? d['views_by_day'] as List : const []).whereType<Map>().toList()),
            ],
          ),
        ),
        if (tips.isNotEmpty) ...[
          const SizedBox(height: 14),
          InsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const InsSectionTitle('Tips for you'),
                for (final tip in tips)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Padding(
                          padding: EdgeInsets.only(top: 1),
                          child: Icon(Icons.lightbulb_rounded, color: kInsGold, size: 18),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(tip,
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 13, height: 1.4)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        ..._whatWorks(ww),
        if (trending.isNotEmpty) ...[
          const SizedBox(height: 14),
          InsCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const InsSectionTitle('Trending on Goreto'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final h in trending)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: kInsPink.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: kInsPink.withValues(alpha: 0.4)),
                        ),
                        child: Text(h,
                            style: const TextStyle(
                                color: Colors.white, fontWeight: FontWeight.w700)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
        if (posts.isNotEmpty) ...[
          const SizedBox(height: 18),
          const InsSectionTitle('Your posts'),
          for (final p in posts) _postRow(Map<String, dynamic>.from(p)),
        ],
      ],
    );
  }

  /// PHP sends an empty map as [] — treat anything that is not a map as empty
  /// instead of crashing the whole screen.
  static Map<String, dynamic> _map(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  Widget _momentumCard(int momentum) {
    final hot = momentum >= 50;
    return InsCard(
      child: Row(children: [
        Icon(hot ? Icons.local_fire_department_rounded : Icons.bolt_rounded,
            color: hot ? kInsPink : kInsGold, size: 28),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(hot ? 'Your account is hot' : 'Your account has momentum',
                  style: const TextStyle(
                      color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w800)),
              const SizedBox(height: 3),
              const Text(
                'A recent post did well, so your new posts start with a bigger audience for a while. They still need people to watch them to keep spreading.',
                style: TextStyle(color: Colors.white60, fontSize: 12, height: 1.35),
              ),
            ],
          ),
        ),
      ]),
    );
  }

  List<Widget> _whatWorks(Map<String, dynamic> ww) {
    const titles = {
      'type': ('Best post type', Icons.category_rounded),
      'length': ('Best video length', Icons.straighten_rounded),
      'hashtag': ('Your best hashtags', Icons.tag_rounded),
      'hour': ('Best time to post', Icons.schedule_rounded),
    };
    final out = <Widget>[];
    for (final e in titles.entries) {
      final list = (ww[e.key] is List ? ww[e.key] as List : const [])
          .whereType<Map>()
          .toList();
      if (list.isEmpty) continue;
      out.add(const SizedBox(height: 14));
      out.add(InsCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(e.value.$2, color: kInsCyan, size: 18),
              const SizedBox(width: 6),
              InsSectionTitle(e.value.$1),
            ]),
            for (var i = 0; i < list.length; i++)
              InsPctBar(
                label: '${list[i]['label']}',
                pct: insNum(list[i]['score']),
                trailing: '${insInt(list[i]['score'])}',
                color: i == 0 ? kInsPink : kInsPurple.withValues(alpha: 0.8),
              ),
            Text(
              'Score out of 100, from how long people watch and how much they like, share and save. ${list.length < 2 ? 'Post more to compare.' : ''}',
              style: const TextStyle(color: Colors.white38, fontSize: 11),
            ),
          ],
        ),
      ));
    }
    return out;
  }

  Widget _postRow(Map<String, dynamic> p) {
    final thumb = '${p['thumbnail_url'] ?? ''}';
    final caption = '${p['caption'] ?? ''}'.trim();
    final isVideo = p['type'] == 'video';
    return GestureDetector(
      onTap: () => showPostInsightsSheet(context, '${p['id']}'),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: kInsCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 54,
                height: 72,
                child: thumb.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: thumb,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => _thumbFallback(isVideo),
                      )
                    : _thumbFallback(isVideo),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    caption.isEmpty ? (isVideo ? 'Video' : 'Post') : caption,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Row(children: [
                    InsStatusChip('${p['rank_status'] ?? 'testing'}'),
                    const SizedBox(width: 8),
                    const Icon(Icons.visibility_rounded, color: Colors.white38, size: 13),
                    const SizedBox(width: 3),
                    Text(insCompact(insInt(p['views'])),
                        style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    if (isVideo) ...[
                      const SizedBox(width: 8),
                      const Icon(Icons.timelapse_rounded, color: Colors.white38, size: 13),
                      const SizedBox(width: 3),
                      Text('${insNum(p['avg_watch_pct']).round()}%',
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ]),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white38),
          ],
        ),
      ),
    );
  }

  Widget _thumbFallback(bool isVideo) => Container(
        color: kInsPurple.withValues(alpha: 0.15),
        child: Icon(isVideo ? Icons.play_arrow_rounded : Icons.notes_rounded,
            color: Colors.white54),
      );
}
