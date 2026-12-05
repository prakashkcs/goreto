import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:love_vibe_pro/services/feedback_fx.dart';

const _orange = Color(0xFFFF6B35);
const _amber = Color(0xFFFFC83D);
const _pink = Color(0xFFFF007F);

/// Daily-streak pill for the home header: a flickering gradient flame and
/// the day count. Tap for the streak sheet.
class StreakChip extends StatefulWidget {
  final int days;
  final int secondsLeft;
  final String Function(int seconds) formatLeft;

  const StreakChip({
    super.key,
    required this.days,
    required this.secondsLeft,
    required this.formatLeft,
  });

  @override
  State<StreakChip> createState() => _StreakChipState();
}

class _StreakChipState extends State<StreakChip> with SingleTickerProviderStateMixin {
  late final AnimationController _flick = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _flick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        FeedbackFx.play(Fx.open);
        StreakSheet.show(context,
            days: widget.days, secondsLeft: widget.secondsLeft, formatLeft: widget.formatLeft);
      },
      child: Container(
        padding: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(colors: [_amber, _orange, _pink]),
          boxShadow: [
            BoxShadow(color: _orange.withValues(alpha: 0.35), blurRadius: 10, spreadRadius: -3),
          ],
        ),
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 3, 9, 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            color: const Color(0xFF1A1016),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _flick,
                builder: (_, child) {
                  final t = Curves.easeInOut.transform(_flick.value);
                  return Transform.scale(
                    scale: 0.92 + 0.14 * t,
                    alignment: Alignment.bottomCenter,
                    child: Transform.rotate(angle: 0.06 * math.sin(t * math.pi * 2), child: child),
                  );
                },
                child: ShaderMask(
                  shaderCallback: (r) => const LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [_pink, _orange, _amber],
                  ).createShader(r),
                  child: const Icon(Icons.local_fire_department_rounded, color: Colors.white, size: 17),
                ),
              ),
              const SizedBox(width: 3),
              Text(
                '${widget.days}',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w900,
                  height: 1.0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bottom sheet with the streak: big flame, days, time left, last 7 days
/// and the next milestone.
class StreakSheet extends StatefulWidget {
  final int days;
  final int secondsLeft;
  final String Function(int seconds) formatLeft;

  const StreakSheet({super.key, required this.days, required this.secondsLeft, required this.formatLeft});

  static Future<void> show(BuildContext context,
      {required int days, required int secondsLeft, required String Function(int) formatLeft}) {
    return showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => StreakSheet(days: days, secondsLeft: secondsLeft, formatLeft: formatLeft),
    );
  }

  @override
  State<StreakSheet> createState() => _StreakSheetState();
}

class _StreakSheetState extends State<StreakSheet> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  int get _next {
    for (final m in const [3, 7, 14, 30, 60, 100, 180, 365]) {
      if (widget.days < m) return m;
    }
    return ((widget.days ~/ 100) + 1) * 100;
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.days;
    final next = _next;
    final prevMilestone = const [0, 3, 7, 14, 30, 60, 100, 180, 365].lastWhere((m) => m <= d, orElse: () => 0);
    final progress = next == prevMilestone ? 1.0 : (d - prevMilestone) / (next - prevMilestone);
    final filled = d >= 7 ? 7 : d;
    final left = widget.secondsLeft > 0 ? widget.formatLeft(widget.secondsLeft) : '';

    return Container(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + MediaQuery.of(context).padding.bottom),
      decoration: const BoxDecoration(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2A1218), Color(0xFF0E0A12)],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 120,
            child: Stack(
              alignment: Alignment.center,
              children: [
                AnimatedBuilder(
                  animation: _a,
                  builder: (_, __) => Container(
                    width: 110 + 16 * _a.value,
                    height: 110 + 16 * _a.value,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [
                        _orange.withValues(alpha: 0.45),
                        Colors.transparent,
                      ]),
                    ),
                  ),
                ),
                AnimatedBuilder(
                  animation: _a,
                  builder: (_, child) => Transform.scale(
                    scale: 0.94 + 0.1 * Curves.easeInOut.transform(_a.value),
                    alignment: Alignment.bottomCenter,
                    child: child,
                  ),
                  child: ShaderMask(
                    shaderCallback: (r) => const LinearGradient(
                      begin: Alignment.bottomCenter,
                      end: Alignment.topCenter,
                      colors: [_pink, _orange, _amber],
                    ).createShader(r),
                    child: const Icon(Icons.local_fire_department_rounded, color: Colors.white, size: 92),
                  ),
                ),
              ],
            ),
          ),
          Text('$d-day streak',
              style: const TextStyle(color: Colors.white, fontSize: 26, fontWeight: FontWeight.w900)),
          const SizedBox(height: 4),
          Text(
            left.isNotEmpty
                ? 'Open Goreto again within $left to keep it going'
                : 'Open Goreto every day to keep it going',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13),
          ),
          const SizedBox(height: 20),
          // Last 7 days.
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List.generate(7, (i) {
              final on = i >= 7 - filled;
              final today = i == 6;
              return Column(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: on ? const LinearGradient(colors: [_amber, _orange, _pink]) : null,
                      color: on ? null : Colors.white.withValues(alpha: 0.06),
                      border: today ? Border.all(color: Colors.white, width: 1.5) : null,
                      boxShadow: on ? [BoxShadow(color: _orange.withValues(alpha: 0.35), blurRadius: 8)] : null,
                    ),
                    child: Icon(
                      on ? Icons.local_fire_department_rounded : Icons.circle_outlined,
                      color: on ? Colors.white : Colors.white24,
                      size: on ? 18 : 12,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(today ? 'Today' : '',
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 10)),
                ],
              );
            }),
          ),
          const SizedBox(height: 16),
          // Next milestone.
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: Colors.white.withValues(alpha: 0.05),
              border: Border.all(color: _orange.withValues(alpha: 0.25)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    const Icon(Icons.flag_rounded, color: _amber, size: 16),
                    const SizedBox(width: 6),
                    Text('Next: $next days',
                        style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    Text('${next - d} to go',
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 10),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 0, end: progress.clamp(0.0, 1.0)),
                    duration: const Duration(milliseconds: 900),
                    curve: Curves.easeOutCubic,
                    builder: (_, v, __) => Stack(
                      children: [
                        Container(height: 8, color: Colors.white.withValues(alpha: 0.08)),
                        FractionallySizedBox(
                          widthFactor: v,
                          child: Container(
                            height: 8,
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(colors: [_amber, _orange, _pink]),
                            ),
                          ),
                        ),
                      ],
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
}
