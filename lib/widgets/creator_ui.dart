import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:love_vibe_pro/services/feedback_fx.dart';

/// Shared look for the creator screens (chat packages, subscription plans,
/// KYC): dark page with a soft neon glow, glass cards, gradient hero,
/// neon inputs and gradient buttons.
class CreatorColors {
  static const bg = Color(0xFF0B0911);
  static const card = Color(0xFF15111F);
  static const pink = Color(0xFFFF007F);
  static const purple = Color(0xFFD946EF);
  static const cyan = Color(0xFF06B6D4);
  static const gold = Color(0xFFFFC83D);
  static const green = Color(0xFF22C55E);
  static const red = Color(0xFFFF3B5C);
}

/// Page frame: glow, back button, big title (+ optional subtitle / action).
class CreatorPage extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Color glow;
  final List<Widget> children;
  final Widget? action;
  final Future<void> Function()? onRefresh;
  final Widget? bottom;

  const CreatorPage({
    super.key,
    required this.title,
    this.subtitle,
    this.glow = CreatorColors.purple,
    required this.children,
    this.action,
    this.onRefresh,
    this.bottom,
  });

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      padding: EdgeInsets.fromLTRB(16, 0, 16, 32 + MediaQuery.of(context).padding.bottom),
      children: children,
    );
    return Scaffold(
      backgroundColor: CreatorColors.bg,
      body: Stack(
        children: [
          Positioned(
            top: -140,
            left: -80,
            right: -80,
            height: 340,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: RadialGradient(colors: [glow.withValues(alpha: 0.20), Colors.transparent]),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                  child: Row(
                    children: [
                      GlassCircleButton(
                        icon: Icons.arrow_back_ios_new_rounded,
                        onTap: () => Navigator.maybePop(context),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800)),
                            if (subtitle != null)
                              Text(subtitle!,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 12)),
                          ],
                        ),
                      ),
                      if (action != null) action!,
                    ],
                  ),
                ),
                Expanded(
                  child: onRefresh == null
                      ? list
                      : RefreshIndicator(color: glow, onRefresh: onRefresh!, child: list),
                ),
                if (bottom != null) bottom!,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class GlassCircleButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  final Color? color;
  const GlassCircleButton({super.key, required this.icon, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: 38,
          height: 38,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withValues(alpha: 0.06),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Icon(icon, color: color ?? Colors.white, size: 17),
        ),
      );
}

/// Big gradient card at the top of a screen.
class CreatorHero extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final List<Color> colors;
  final List<Widget> pills;

  const CreatorHero({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.colors = const [Color(0xFFFF007F), Color(0xFFB026D9), Color(0xFF5B21B6)],
    this.pills = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors),
        boxShadow: [BoxShadow(color: colors.first.withValues(alpha: 0.35), blurRadius: 24, spreadRadius: -8)],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: Stack(
          children: [
            Positioned(
              right: -24,
              bottom: -28,
              child: Icon(icon, size: 150, color: Colors.white.withValues(alpha: 0.10)),
            ),
            Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(13),
                      color: Colors.white.withValues(alpha: 0.18),
                    ),
                    child: Icon(icon, color: Colors.white, size: 22),
                  ),
                  const SizedBox(height: 12),
                  Text(title,
                      style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                  const SizedBox(height: 4),
                  Text(subtitle,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 13, height: 1.35)),
                  if (pills.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Wrap(spacing: 6, runSpacing: 6, children: pills),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class HeroPill extends StatelessWidget {
  final String text;
  final IconData? icon;
  const HeroPill(this.text, {super.key, this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          color: Colors.white.withValues(alpha: 0.18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, color: Colors.white, size: 12), const SizedBox(width: 4)],
            Text(text, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ],
        ),
      );
}

class CreatorLabel extends StatelessWidget {
  final String text;
  final IconData icon;
  final Color color;
  final Widget? trailing;
  const CreatorLabel(this.text,
      {super.key, required this.icon, this.color = CreatorColors.purple, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 22, 4, 10),
        child: Row(
          children: [
            Icon(icon, color: color, size: 15),
            const SizedBox(width: 7),
            Expanded(
              child: Text(text.toUpperCase(),
                  style: TextStyle(
                      color: color.withValues(alpha: 0.9),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2)),
            ),
            if (trailing != null) trailing!,
          ],
        ),
      );
}

class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final List<Color>? tint;
  const GlassCard({super.key, required this.child, this.padding = const EdgeInsets.all(14), this.borderColor, this.tint});

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: tint == null ? CreatorColors.card : null,
          gradient: tint == null
              ? null
              : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: tint!),
          border: Border.all(color: borderColor ?? Colors.white.withValues(alpha: 0.06)),
        ),
        child: child,
      );
}

/// Numbered "how it works" steps.
class StepsCard extends StatelessWidget {
  final List<String> steps;
  final Color color;
  const StepsCard({super.key, required this.steps, this.color = CreatorColors.pink});

  @override
  Widget build(BuildContext context) => GlassCard(
        child: Column(
          children: [
            for (var i = 0; i < steps.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i == steps.length - 1 ? 0 : 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 22,
                      height: 22,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(colors: [color, CreatorColors.purple]),
                      ),
                      child: Text('${i + 1}',
                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w900)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(steps[i],
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.78), fontSize: 13, height: 1.3)),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
}

/// Text field with a label, an icon and a neon focus ring.
class NeonField extends StatefulWidget {
  final String label;
  final String? hint;
  final TextEditingController controller;
  final IconData? icon;
  final TextInputType keyboard;
  final String? suffix;
  final int maxLines;
  final int? maxLength;
  final bool digitsOnly;
  final ValueChanged<String>? onChanged;
  final bool readOnly;
  final List<TextInputFormatter>? inputFormatters;
  final String? prefixText;
  final Widget? prefix;

  const NeonField({
    super.key,
    required this.label,
    required this.controller,
    this.hint,
    this.icon,
    this.keyboard = TextInputType.text,
    this.suffix,
    this.maxLines = 1,
    this.maxLength,
    this.digitsOnly = false,
    this.onChanged,
    this.readOnly = false,
    this.inputFormatters,
    this.prefixText,
    this.prefix,
  });

  @override
  State<NeonField> createState() => _NeonFieldState();
}

class _NeonFieldState extends State<NeonField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final on = _focus.hasFocus;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(widget.label,
              style: TextStyle(
                  color: on ? CreatorColors.pink : Colors.white.withValues(alpha: 0.6),
                  fontSize: 12,
                  fontWeight: FontWeight.w700)),
        ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: const Color(0xFF1C1726),
            border: Border.all(
              color: on ? CreatorColors.pink.withValues(alpha: 0.8) : Colors.white.withValues(alpha: 0.08),
              width: on ? 1.4 : 1,
            ),
            boxShadow: on
                ? [BoxShadow(color: CreatorColors.pink.withValues(alpha: 0.18), blurRadius: 12, spreadRadius: -2)]
                : null,
          ),
          child: TextField(
            controller: widget.controller,
            focusNode: _focus,
            keyboardType: widget.keyboard,
            maxLines: widget.maxLines,
            maxLength: widget.maxLength,
            onChanged: widget.onChanged,
            readOnly: widget.readOnly,
            inputFormatters: widget.digitsOnly
                ? [FilteringTextInputFormatter.digitsOnly, ...?widget.inputFormatters]
                : widget.inputFormatters,
            style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              counterText: '',
              hintText: widget.hint,
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.28), fontSize: 14),
              prefixIcon: widget.prefix ??
                  (widget.icon == null
                      ? null
                      : Icon(widget.icon, color: on ? CreatorColors.pink : Colors.white38, size: 19)),
              prefixText: widget.prefixText,
              prefixStyle: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 13.5),
              suffixText: widget.suffix,
              suffixStyle: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              border: InputBorder.none,
            ),
          ),
        ),
      ],
    );
  }
}

/// Wide gradient button with a loading state.
class GradientButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool loading;
  final IconData? icon;
  final List<Color> colors;
  final double height;

  const GradientButton({
    super.key,
    required this.label,
    required this.onTap,
    this.loading = false,
    this.icon,
    this.colors = const [CreatorColors.pink, CreatorColors.purple],
    this.height = 52,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !loading;
    return GestureDetector(
      onTap: enabled
          ? () {
              FeedbackFx.play(Fx.tap);
              onTap!();
            }
          : null,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 200),
        opacity: enabled || loading ? 1 : 0.45,
        child: Container(
          height: height,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            gradient: LinearGradient(colors: colors),
            boxShadow: enabled
                ? [BoxShadow(color: colors.first.withValues(alpha: 0.4), blurRadius: 18, spreadRadius: -4)]
                : null,
          ),
          child: loading
              ? const SizedBox(
                  width: 22, height: 22, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (icon != null) ...[Icon(icon, color: Colors.white, size: 19), const SizedBox(width: 8)],
                    Text(label,
                        style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                  ],
                ),
        ),
      ),
    );
  }
}

/// Row of quick-pick chips.
class QuickChips<T> extends StatelessWidget {
  final List<T> values;
  final T? selected;
  final String Function(T) label;
  final ValueChanged<T> onPick;
  final Color color;

  const QuickChips({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onPick,
    this.color = CreatorColors.pink,
  });

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in values)
            GestureDetector(
              onTap: () {
                FeedbackFx.play(Fx.tick);
                onPick(v);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  gradient: v == selected ? LinearGradient(colors: [color, CreatorColors.purple]) : null,
                  color: v == selected ? null : Colors.white.withValues(alpha: 0.05),
                  border: Border.all(
                      color: v == selected ? Colors.transparent : Colors.white.withValues(alpha: 0.10)),
                ),
                child: Text(label(v),
                    style: TextStyle(
                        color: v == selected ? Colors.white : Colors.white70,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800)),
              ),
            ),
        ],
      );
}

/// Switch row inside a [GlassCard].
class GlassSwitchRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Color color;

  const GlassSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.color = CreatorColors.pink,
  });

  @override
  Widget build(BuildContext context) => GlassCard(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                gradient: LinearGradient(colors: [color.withValues(alpha: 0.3), color.withValues(alpha: 0.12)]),
              ),
              child: Icon(icon, color: color, size: 19),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(color: Colors.white, fontSize: 14.5, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(color: Colors.white.withValues(alpha: 0.48), fontSize: 12)),
                ],
              ),
            ),
            Transform.scale(
              scale: 0.85,
              child: Switch(
                value: value,
                onChanged: (v) {
                  FeedbackFx.play(Fx.toggle);
                  onChanged(v);
                },
                activeThumbColor: Colors.white,
                activeTrackColor: color,
              ),
            ),
          ],
        ),
      );
}

/// Amber notice with an optional action (e.g. "Complete KYC").
class NoticeBanner extends StatelessWidget {
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final Color color;
  final IconData icon;

  const NoticeBanner({
    super.key,
    required this.text,
    this.action,
    this.onAction,
    this.color = const Color(0xFFF59E0B),
    this.icon = Icons.info_outline_rounded,
  });

  @override
  Widget build(BuildContext context) => GlassCard(
        tint: [color.withValues(alpha: 0.16), color.withValues(alpha: 0.05)],
        borderColor: color.withValues(alpha: 0.35),
        padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
        child: Row(
          children: [
            Icon(icon, color: color, size: 19),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: TextStyle(color: Colors.white.withValues(alpha: 0.85), fontSize: 12.5, height: 1.3)),
            ),
            if (action != null) ...[
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onAction,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: color),
                  child: Text(action!,
                      style: const TextStyle(color: Color(0xFF1A1000), fontSize: 11.5, fontWeight: FontWeight.w900)),
                ),
              ),
            ],
          ],
        ),
      );
}

/// Simple dark confirm dialog. Returns true when confirmed.
Future<bool> confirmDialog(BuildContext context,
    {required String title, required String message, String confirm = 'Delete', Color color = CreatorColors.red}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF17121F),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: color.withValues(alpha: 0.4)),
      ),
      title: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
      content: Text(message, style: const TextStyle(color: Colors.white70)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel', style: TextStyle(color: Colors.white60))),
        TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(confirm, style: TextStyle(color: color, fontWeight: FontWeight.w800))),
      ],
    ),
  );
  return ok == true;
}
