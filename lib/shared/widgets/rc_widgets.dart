/// Shared building blocks: photos, buttons, tiles, bars.
library;

import 'package:flutter/material.dart';

import '../../app/theme.dart';

/// 'late on 3 of 9 shots' → 'Late on 3 of 9 shots'.
String sentence(String s) =>
    s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// The photo that stands for a stroke, or for a whole session.
String strokePhoto(String stroke) => switch (stroke) {
  'forehand' || 'backhand' => 'court',
  'serve' => 'leap',
  'footwork' => 'footwork',
  _ => 'sunset',
};

/// Each photo's shape (width over height) and where its subject is (0..1),
/// so no crop cuts it off.
const _photos = {
  'court': (2 / 3, Offset(.72, .6)),
  'footwork': (2 / 3, Offset(.42, .5)),
  'leap': (1.5, Offset(.77, .42)),
  'sunset': (1.5, Offset(.7, .62)),
};

/// A bundled photo, cropped around its subject. Decorative: the text beside
/// it carries the meaning.
class RcPhoto extends StatelessWidget {
  const RcPhoto(this.name, {super.key, this.subjectAt = const Offset(.5, .5)});

  final String name;

  /// Where in the box the subject should sit (0..1).
  final Offset subjectAt;

  static double _align(double box, double image, double subject, double at) {
    final spare = image - box;
    if (spare <= 0) return 0;
    final start = (image * subject - box * at).clamp(0.0, spare);
    return start / spare * 2 - 1;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final (ratio, subject) = _photos[name]!;
      final size = box.biggest;
      var alignment = Alignment.center;
      if (size.isFinite && !size.isEmpty) {
        final wide = size.aspectRatio > ratio;
        final image = wide
            ? Size(size.width, size.width / ratio)
            : Size(size.height * ratio, size.height);
        alignment = Alignment(
          _align(size.width, image.width, subject.dx, subjectAt.dx),
          _align(size.height, image.height, subject.dy, subjectAt.dy),
        );
      }
      return Image.asset(
        'assets/photos/$name.webp',
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        alignment: alignment,
        excludeFromSemantics: true,
      );
    },
  );
}

/// Photo at the top of a screen that fades into the surface below it, with
/// [child] standing on the lower edge.
class RcPhotoHero extends StatelessWidget {
  const RcPhotoHero({
    super.key,
    required this.photo,
    required this.minHeight,
    required this.child,
    this.subjectAt = const Offset(.5, .42),
    this.photoPart = .84,
  });

  final String photo;
  final double minHeight;
  final Widget child;
  final Offset subjectAt;

  /// How much of the height the photo takes; the rest is plain court, so
  /// text there never sits on the picture.
  final double photoPart;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: minHeight),
    child: Stack(
      alignment: Alignment.bottomLeft,
      children: [
        Positioned.fill(
          child: FractionallySizedBox(
            alignment: Alignment.topCenter,
            heightFactor: photoPart,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0x660A1730),
                    Color(0x00164296),
                    Color(0x00164296),
                    Color(0xD9164296),
                    RcColors.court,
                  ],
                  stops: [0, .2, .5, .82, .98],
                ),
              ),
              child: RcPhoto(photo, subjectAt: subjectAt),
            ),
          ),
        ),
        child,
      ],
    ),
  );
}

/// Round icon button readable on any photo.
class RcPhotoButton extends StatelessWidget {
  const RcPhotoButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    style: IconButton.styleFrom(
      backgroundColor: RcColors.ink.withValues(alpha: .55),
      foregroundColor: RcColors.paper,
      minimumSize: const Size(48, 48),
    ),
    icon: Icon(icon),
    onPressed: onPressed,
  );
}

/// Full-width primary action, ball yellow. One per screen.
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
    height: 62,
    child: FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: RcColors.ball,
        foregroundColor: RcColors.ink,
        disabledBackgroundColor: RcColors.rule,
        disabledForegroundColor: RcColors.inkDim,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
      ),
      onPressed: onPressed,
      child: FittedBox(
        child: Text(
          label,
          style: RcType.body.copyWith(
            fontSize: 20,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    ),
  );
}

class RcOutlineButton extends StatelessWidget {
  const RcOutlineButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.expanded = true,
    this.height = 54,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool expanded;
  final double height;

  @override
  Widget build(BuildContext context) {
    final button = SizedBox(
      height: height,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: RcColors.ink,
          side: const BorderSide(color: RcColors.ink, width: 2),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 16),
        ),
        onPressed: onPressed,
        child: FittedBox(
          child: Text(
            label,
            style: RcType.body.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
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

/// Number with optional dim label, e.g. "FH 68".
class StatText extends StatelessWidget {
  const StatText({
    super.key,
    required this.value,
    this.label,
    this.size = 16,
    this.color = RcColors.ink,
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

/// Big tile you can pick: strokes and coaches. The chosen one turns ball
/// yellow.
class RcSelectTile extends StatelessWidget {
  const RcSelectTile({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.note,
    this.order,
    this.height = 88,
  });

  final String label;

  /// One line under the label.
  final String? note;

  /// Position in a multi-stroke session.
  final int? order;
  final bool selected;
  final VoidCallback onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final color = selected ? RcColors.ink : RcColors.paper;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? RcColors.ball : RcColors.courtLight,
        borderRadius: RcDims.corners,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            alignment: Alignment.bottomLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          style: RcType.heading.copyWith(
                            fontSize: 34,
                            color: color,
                          ),
                        ),
                      ),
                      if (note != null)
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            note!,
                            style: RcType.caption.copyWith(color: color),
                          ),
                        ),
                    ],
                  ),
                ),
                if (order != null)
                  Text('$order', style: RcType.heading.copyWith(fontSize: 34)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pill filter on the court.
class RcChip extends StatelessWidget {
  const RcChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: selected ? RcColors.ball : RcColors.courtLight,
    shape: const StadiumBorder(),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        alignment: Alignment.center,
        child: Text(
          label,
          style: RcType.body.copyWith(
            fontWeight: FontWeight.w700,
            color: selected ? RcColors.ink : RcColors.paper,
          ),
        ),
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
      color: RcColors.paperDim,
      borderRadius: BorderRadius.circular(RcDims.radius),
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

/// Court-blue card for the one thing to work on. One per screen.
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
      color: RcColors.court,
      borderRadius: RcDims.corners,
    ),
    padding: const EdgeInsets.all(22),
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
        Text(title, style: RcType.title.copyWith(color: RcColors.paper)),
        const SizedBox(height: 8),
        Text(detail, style: RcType.body.copyWith(color: RcColors.haze)),
        ?child,
      ],
    ),
  );
}

/// Heading above a block of content.
class RcSectionLabel extends StatelessWidget {
  const RcSectionLabel(
    this.text, {
    super.key,
    this.trailing,
    this.onCourt = false,
  });

  final String text;
  final bool onCourt;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: RcType.heading.copyWith(
              color: onCourt ? RcColors.paper : RcColors.ink,
            ),
          ),
        ),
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
    this.onCourt = false,
  });

  final String label;

  /// 0..1.
  final double value;
  final String? valueText;
  final bool flagged;
  final bool onCourt;

  @override
  Widget build(BuildContext context) {
    final text = onCourt ? RcColors.paper : RcColors.ink;
    final alarm = onCourt ? RcColors.coralLight : RcColors.coral;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: RcType.body.copyWith(
                    color: text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                valueText ?? '${(value * 100).round()}',
                style: RcType.stat.copyWith(color: flagged ? alarm : text),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: value.clamp(0.0, 1.0),
              backgroundColor: onCourt
                  ? RcColors.courtLight
                  : RcColors.paperDim,
              color: flagged
                  ? alarm
                  : onCourt
                  ? RcColors.paper
                  : RcColors.court,
              minHeight: 12,
            ),
          ),
        ],
      ),
    );
  }
}
