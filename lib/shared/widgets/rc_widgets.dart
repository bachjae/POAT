/// Shared Fresh Court building blocks: buttons, hairlines, chips, stats.
library;

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// 'late on 3 of 9 shots' → 'Late on 3 of 9 shots'.
String sentence(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// Full-width primary CTA — ball-green fill, deep-green Archivo.
/// The only ball-green button allowed per screen.
class RcPrimaryButton extends StatelessWidget {
  const RcPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    height: 56,
    child: FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: RcColors.ball,
        foregroundColor: RcColors.line,
        disabledBackgroundColor: RcColors.net,
        disabledForegroundColor: RcColors.lineDim,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(RcDims.radius)),
        ),
      ),
      onPressed: onPressed,
      child: Text(label, style: RcType.heading.copyWith(color: RcColors.line)),
    ),
  );
}

class RcOutlineButton extends StatelessWidget {
  const RcOutlineButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.expanded = true,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      height: 52,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: RcColors.line,
          side: const BorderSide(color: RcColors.line, width: 1),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(RcDims.radius)),
          ),
        ),
        onPressed: onPressed,
        child: Text(label, style: RcType.heading.copyWith(fontSize: 16)),
      ),
    );
    return expanded ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// 1dp divider that reads as a court line.
class Hairline extends StatelessWidget {
  const Hairline({super.key});

  @override
  Widget build(BuildContext context) => const Divider(height: RcDims.hairline);
}

/// Monospace stat with optional dim label, e.g. "FH 68".
class StatText extends StatelessWidget {
  const StatText({
    super.key,
    required this.value,
    this.label,
    this.size = 16,
    this.color = RcColors.line,
  });

  final String value;
  final String? label;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        if (label != null)
          TextSpan(
            text: '$label ',
            style: RcType.caption.copyWith(fontSize: size * 0.8),
          ),
        TextSpan(
          text: value,
          style: RcType.stat.copyWith(fontSize: size, color: color),
        ),
      ],
    ),
  );
}

/// Selectable tile used in the drill grid; the chosen one goes dark.
class RcSelectTile extends StatelessWidget {
  const RcSelectTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.note,
  });

  final String label;

  /// One line under the label.
  final String? note;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: const BorderRadius.all(Radius.circular(RcDims.radius)),
    child: AnimatedContainer(
      // Colour snaps — no scale bounce, per motion rules.
      duration: const Duration(milliseconds: 120),
      constraints: const BoxConstraints(minHeight: 68),
      decoration: BoxDecoration(
        color: selected ? RcColors.line : RcColors.courtRaised,
        borderRadius: const BorderRadius.all(Radius.circular(RcDims.radius)),
      ),
      alignment: Alignment.centerLeft,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: RcType.heading.copyWith(
              fontSize: 18,
              color: selected ? RcColors.court : RcColors.line,
            ),
          ),
          if (note != null)
            Text(
              note!,
              style: RcType.caption.copyWith(
                color: selected ? RcColors.net : RcColors.lineDim,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Choice with a short tagline (coach picker, settings).
class RcChip extends StatelessWidget {
  const RcChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.sublabel,
  });

  final String label;
  final String? sublabel;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(RcDims.radius),
    child: Container(
      constraints: const BoxConstraints(minHeight: 48),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: selected ? RcColors.line : RcColors.courtRaised,
        borderRadius: BorderRadius.circular(RcDims.radius),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: RcType.body.copyWith(
              fontWeight: FontWeight.w600,
              color: selected ? RcColors.court : RcColors.line,
            ),
          ),
          if (sublabel != null)
            Text(
              sublabel!,
              style: RcType.caption.copyWith(
                color: selected ? RcColors.net : RcColors.lineDim,
              ),
            ),
        ],
      ),
    ),
  );
}

/// Status chip with a leading dot (camera setup, brain status).
class RcStatusChip extends StatelessWidget {
  const RcStatusChip({
    super.key,
    required this.text,
    required this.dotColor,
    this.pulsing = false,
  });

  final String text;
  final Color dotColor;
  final bool pulsing;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: RcColors.court.withValues(alpha: 0.9),
      borderRadius: const BorderRadius.all(Radius.circular(RcDims.radius)),
      border: Border.all(color: RcColors.net),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Dot(color: dotColor, pulsing: pulsing),
        const SizedBox(width: 8),
        Text(text, style: RcType.body.copyWith(fontSize: 14)),
      ],
    ),
  );
}

class _Dot extends StatefulWidget {
  const _Dot({required this.color, required this.pulsing});

  final Color color;
  final bool pulsing;

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    // Created here, not on first use: a dot that never pulsed would otherwise
    // build its controller inside dispose() and throw.
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.pulsing) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(_Dot old) {
    super.didUpdateWidget(old);
    if (widget.pulsing && !_c.isAnimating) {
      _c.repeat(reverse: true);
    } else if (!widget.pulsing && _c.isAnimating) {
      _c.stop();
      _c.value = 1.0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
    opacity: widget.pulsing
        ? Tween(begin: 0.3, end: 1.0).animate(_c)
        : const AlwaysStoppedAnimation(1.0),
    child: Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
    ),
  );
}

/// Dark card for the one thing to work on. One per screen.
class RcFocusCard extends StatelessWidget {
  const RcFocusCard({
    super.key,
    required this.label,
    required this.title,
    required this.detail,
    this.child,
  });

  final String label;
  final String title;
  final String detail;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    decoration: const BoxDecoration(
      color: RcColors.line,
      borderRadius: BorderRadius.all(Radius.circular(RcDims.radius)),
    ),
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: RcType.body.copyWith(
            color: RcColors.ball,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Text(title, style: RcType.title.copyWith(color: RcColors.court)),
        const SizedBox(height: 8),
        Text(detail, style: RcType.body.copyWith(color: RcColors.net)),
        ?child,
      ],
    ),
  );
}

/// Heading above a block of content.
class RcSectionLabel extends StatelessWidget {
  const RcSectionLabel(this.text, {super.key, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      children: [
        Expanded(child: Text(text, style: RcType.heading)),
        ?trailing,
      ],
    ),
  );
}

/// Labelled 0–100 bar. [flagged] marks the one that needs work.
class RcScoreBar extends StatelessWidget {
  const RcScoreBar({
    super.key,
    required this.label,
    required this.value,
    this.valueText,
    this.flagged = false,
  });

  final String label;

  /// 0..1.
  final double value;
  final String? valueText;
  final bool flagged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(
          width: 148,
          child: Text(
            label,
            style: RcType.body.copyWith(fontSize: 15),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              backgroundColor: RcColors.courtRaised,
              color: flagged ? RcColors.clay : RcColors.ballText,
              minHeight: 10,
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            valueText ?? '${(value * 100).round()}',
            textAlign: TextAlign.end,
            style: RcType.stat.copyWith(
              fontSize: 15,
              color: flagged ? RcColors.clay : RcColors.line,
            ),
          ),
        ),
      ],
    ),
  );
}
