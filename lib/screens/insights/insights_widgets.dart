import 'package:flutter/material.dart';

// Shared pieces for the creator insights screens (dark neon style).

const kInsBg = Color(0xFF0D0B14);
const kInsCard = Color(0xFF16121F);
const kInsPink = Color(0xFFFF007F);
const kInsPurple = Color(0xFFD946EF);
const kInsCyan = Color(0xFF06B6D4);
const kInsGold = Color(0xFFFFC83D);
const kInsGreen = Color(0xFF22C55E);

int insInt(dynamic v) => int.tryParse('${v ?? 0}') ?? (v is num ? v.toInt() : 0);
double insNum(dynamic v) => double.tryParse('${v ?? 0}') ?? 0;

String insCompact(num n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
  return n is int ? '$n' : n.toStringAsFixed(n == n.roundToDouble() ? 0 : 1);
}

/// What the ranking status means, in plain words.
({String label, String hint, Color color, IconData icon}) insStatus(String s) {
  switch (s) {
    case 'viral':
      return (
        label: 'Viral',
        hint: 'People keep watching and sharing it, so it is shown to many new people.',
        color: kInsPink,
        icon: Icons.local_fire_department_rounded,
      );
    case 'growing':
      return (
        label: 'Growing',
        hint: 'It passed its first test audience and is being shown to more people.',
        color: kInsGreen,
        icon: Icons.trending_up_rounded,
      );
    case 'cooling':
      return (
        label: 'Cooling down',
        hint: 'It was spreading fast. New views are slowing now.',
        color: kInsGold,
        icon: Icons.ac_unit_rounded,
      );
    case 'stopped':
      return (
        label: 'Done spreading',
        hint: 'It is now shown mostly to your followers.',
        color: Colors.white54,
        icon: Icons.pause_circle_outline_rounded,
      );
    default:
      return (
        label: 'Testing',
        hint: 'It is being shown to a small audience first. If they watch it to the end, it goes to more people.',
        color: kInsCyan,
        icon: Icons.science_outlined,
      );
  }
}

class InsCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const InsCard({super.key, required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: kInsCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: kInsPurple.withValues(alpha: 0.18)),
        ),
        child: child,
      );
}

class InsSectionTitle extends StatelessWidget {
  final String text;
  const InsSectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10, top: 4),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
      );
}

class InsStatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final IconData icon;
  const InsStatTile({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    this.color = kInsCyan,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.25)),
        ),
        child: Row(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w800)),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white54, fontSize: 11.5)),
                ],
              ),
            ),
          ],
        ),
      );
}

/// Two-column grid of stat tiles.
class InsStatGrid extends StatelessWidget {
  final List<InsStatTile> tiles;
  const InsStatGrid(this.tiles, {super.key});

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < tiles.length; i += 2) {
      rows.add(Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Expanded(child: tiles[i]),
          const SizedBox(width: 10),
          Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox()),
        ]),
      ));
    }
    return Column(children: rows);
  }
}

/// Views per day as small bars; the latest day is on the right.
class InsDayBars extends StatelessWidget {
  final List<dynamic> days;
  const InsDayBars(this.days, {super.key});

  @override
  Widget build(BuildContext context) {
    final values = days.map((d) => insInt((d as Map)['views'])).toList();
    final maxV = values.fold<int>(0, (a, b) => b > a ? b : a);
    final total = values.fold<int>(0, (a, b) => a + b);
    if (days.isEmpty) return const SizedBox();
    String short(dynamic d) {
      final s = '${(d as Map)['date'] ?? ''}';
      return s.length >= 10 ? '${s.substring(8, 10)}/${s.substring(5, 7)}' : s;
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${insCompact(total)} views in ${days.length} days',
            style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
        const SizedBox(height: 12),
        SizedBox(
          height: 90,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var i = 0; i < values.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Tooltip(
                      message: '${short(days[i])}: ${values[i]} views',
                      child: Container(
                        height: maxV == 0 ? 3 : 3 + 87 * values[i] / maxV,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(4),
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: i == values.length - 1
                                ? const [kInsPink, kInsPurple]
                                : [kInsPurple.withValues(alpha: 0.45), kInsCyan.withValues(alpha: 0.65)],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(short(days.first), style: const TextStyle(color: Colors.white38, fontSize: 10.5)),
            const Text('Today', style: TextStyle(color: Colors.white38, fontSize: 10.5)),
          ],
        ),
      ],
    );
  }
}

/// Horizontal percentage bar with a label on the left.
class InsPctBar extends StatelessWidget {
  final String label;
  final double pct;
  final String? trailing;
  final Color color;
  const InsPctBar({
    super.key,
    required this.label,
    required this.pct,
    this.trailing,
    this.color = kInsCyan,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 9),
        child: Row(
          children: [
            SizedBox(
              width: 84,
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12.5)),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: (pct / 100).clamp(0.0, 1.0),
                  minHeight: 9,
                  backgroundColor: Colors.white.withValues(alpha: 0.06),
                  valueColor: AlwaysStoppedAnimation(color),
                ),
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 48,
              child: Text(trailing ?? '${pct.round()}%',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      );
}

class InsStatusBanner extends StatelessWidget {
  final String status;
  final String? extra;
  const InsStatusBanner({super.key, required this.status, this.extra});

  @override
  Widget build(BuildContext context) {
    final s = insStatus(status);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(colors: [
          s.color.withValues(alpha: 0.22),
          s.color.withValues(alpha: 0.05),
        ]),
        border: Border.all(color: s.color.withValues(alpha: 0.45)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(s.icon, color: s.color, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.label,
                    style: TextStyle(
                        color: s.color, fontSize: 16, fontWeight: FontWeight.w900)),
                const SizedBox(height: 3),
                Text(s.hint,
                    style: const TextStyle(color: Colors.white70, fontSize: 12.5, height: 1.35)),
                if (extra != null && extra!.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(extra!,
                      style: const TextStyle(color: Colors.white54, fontSize: 11.5, height: 1.3)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class InsStatusChip extends StatelessWidget {
  final String status;
  const InsStatusChip(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = insStatus(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: s.color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: s.color.withValues(alpha: 0.4)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(s.icon, color: s.color, size: 11),
        const SizedBox(width: 3),
        Text(s.label,
            style: TextStyle(color: s.color, fontSize: 10, fontWeight: FontWeight.w800)),
      ]),
    );
  }
}
