import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppRadius, AppIconSize;

import '../l10n/gen/app_localizations.dart';
import '../plan_current.dart';
import '../planned_size_label.dart';
import '../preferences.dart' show compactDistanceForPref;
import '../training.dart';
import '../training_labels.dart';
import '../workout_kind_color.dart';
import 'plan_workout_status_style.dart';

/// Below this width a 7-column cell holds about 29-33 dp of text, so the kind
/// reads as its abbreviation; web switches at the same 600 px.
const double kPlanCellShortLabelBelow = 600;

/// What a cell's margin, border and padding take from its width.
const double kPlanDayCellInset = 15;

/// A cell's widest text style: today's weekday.
TextStyle? planDayCellStyle(ThemeData theme) => theme.textTheme.labelSmall
    ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: 0.4);

/// One day of a plan grid: the month calendar and the current-week strip
/// share it so a state looks the same in both. [header] is the day number or
/// the weekday. A null [workout] draws an empty in-plan day.
class PlanDayCell extends StatelessWidget {
  final String header;
  final PlanWorkoutRow? workout;
  final String todayIso;
  final bool isToday;
  final String semanticsDay;
  final double minHeight;

  /// Draws the day as one full-width row, its kind in full, for text too
  /// large for a grid.
  final bool asRow;
  final void Function(PlanWorkoutRow workout)? onSelect;

  const PlanDayCell({
    super.key,
    required this.header,
    required this.workout,
    required this.todayIso,
    required this.isToday,
    required this.semanticsDay,
    this.minHeight = 56,
    this.asRow = false,
    this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final wo = workout;
    final kind = wo == null ? null : workoutKindFromDb(wo.kind);
    final status = wo == null ? null : planWorkoutStatusOf(wo, todayIso);
    final look = status == null ? null : planWorkoutStatusLook(theme, status);
    final short = !asRow &&
        MediaQuery.sizeOf(context).width < kPlanCellShortLabelBelow;
    final radius = BorderRadius.circular(AppRadius.sm);
    // The web cell's size: a walk-run session in minutes, any other as its
    // distance, compact so a seventh of a phone holds it ("15 km").
    final size = wo == null
        ? null
        : plannedSizeLabel(l10n, wo, distance: compactDistanceForPref);

    final texts = [
      Text(
        header,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: isToday ? FontWeight.w800 : FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
      if (wo != null) ...[
        Text(
          short
              ? workoutKindShortLabel(l10n, kind!)
              : workoutKindLabel(l10n, kind!).toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurface,
            fontWeight: FontWeight.w800,
            letterSpacing: short ? 0 : 0.4,
            decoration: status == PlanWorkoutStatus.skipped
                ? TextDecoration.lineThrough
                : null,
          ),
          maxLines: asRow ? null : 1,
          overflow: asRow ? null : TextOverflow.ellipsis,
        ),
        if (size != null)
          Text(
            size,
            // "15 km" breaks before its unit rather than losing it.
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
      ],
    ];
    final glyph = look?.glyph == null
        ? null
        : Icon(look!.glyph, size: AppIconSize.dense, color: look.glyphColor);

    Widget cell = Container(
      margin: const EdgeInsets.all(2),
      padding: const EdgeInsets.all(4),
      constraints: BoxConstraints(minHeight: minHeight),
      decoration: BoxDecoration(
        color: wo == null
            ? Colors.transparent
            : (look?.fill ?? theme.colorScheme.surfaceContainerHigh),
        border: Border.all(
          color: isToday
              ? theme.colorScheme.primary
              : (look?.dashed ?? false)
                  ? Colors.transparent
                  : (look?.outline ?? theme.dividerColor),
          width: isToday ? 1.5 : 1,
        ),
        borderRadius: radius,
      ),
      foregroundDecoration: wo != null
          ? BoxDecoration(
              border: Border(
                left: BorderSide(
                    color: workoutKindMarkColor(theme, kind!), width: 3),
              ),
              borderRadius: radius,
            )
          : null,
      child: asRow
          ? Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Wrap(spacing: 8, children: texts),
                  ),
                ),
                ?glyph,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ...texts,
                if (glyph != null)
                  Align(
                      alignment: AlignmentDirectional.bottomEnd, child: glyph),
              ],
            ),
    );

    if (look != null && look.dashed && !isToday) {
      cell = CustomPaint(
        foregroundPainter: _InsetDashedOutline(look.outline!),
        child: cell,
      );
    }
    if (wo == null) return cell;
    return Semantics(
      button: onSelect != null,
      label: planWorkoutSemanticsLabel(
        l10n,
        wo,
        todayIso,
        day: semanticsDay,
        kind: workoutKindLabel(l10n, kind!),
        distance: plannedSizeLabel(l10n, wo),
      ),
      // excludeSemantics drops the InkWell's own tap action, so the node
      // carries it or a screen reader's double-tap does nothing.
      onTap: onSelect == null ? null : () => onSelect!(wo),
      excludeSemantics: true,
      child: InkWell(
        key: ValueKey('planDayCell-${toIsoDate(wo.scheduledDate)}'),
        onTap: onSelect == null ? null : () => onSelect!(wo),
        borderRadius: radius,
        child: cell,
      ),
    );
  }
}

// The cell carries a 2 dp margin, so the dash is drawn inside it.
class _InsetDashedOutline extends CustomPainter {
  final Color color;
  const _InsetDashedOutline(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.translate(2, 2);
    DashedOutlinePainter(color: color)
        .paint(canvas, Size(size.width - 4, size.height - 4));
    canvas.restore();
  }

  @override
  bool shouldRepaint(_InsetDashedOutline old) => old.color != color;
}
