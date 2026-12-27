import 'dart:math' as math;

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../mileage_trend.dart';
import '../preferences.dart';

/// Dashboard "Mileage" card — bar chart of total distance per week,
/// month, or year over the most-recent 12 periods, an empty one
/// included. Mirrors the segmented mileage chart on web's
/// `/dashboard`. Stateful so the week / month / year toggle persists
/// across rebuilds within the same dashboard mount.
///
/// The bar height encodes distance relative to the tallest bucket in
/// the window. Each bar is one screen-reader stop naming its period and
/// distance, because only some bars have room for a printed date.
class MileageTrendCard extends StatefulWidget {
  final List<Run> runs;
  final DistanceUnit unit;

  /// The runner's `week_start_day`. Required, not defaulted: a default is
  /// how this card came to bucket Monday-first beside a Sunday-first tile.
  final String weekStartDay;
  final DateTime now;

  const MileageTrendCard({
    super.key,
    required this.runs,
    required this.unit,
    required this.weekStartDay,
    required this.now,
  });

  @override
  State<MileageTrendCard> createState() => _MileageTrendCardState();
}

class _MileageTrendCardState extends State<MileageTrendCard> {
  MileageView _view = MileageView.weekly;

  @override
  Widget build(BuildContext context) {
    // No early return on empty runs anymore — user request:
    // "ensure if there is little to no data a minimum of 3
    // weeks, 3 months, and 3 years are shown." Empty input now
    // back-fills 3 empty buckets so the chart frame still
    // renders. Yearly view keeps its 5-year minimum via
    // padYearlyToMin so the prior-years context isn't lost.
    final periods = aggregateMileage(
      widget.runs,
      view: _view,
      now: widget.now,
      minBuckets: 3,
      padYearlyToMin: true,
      localeTag: localeToTag(Localizations.localeOf(context)),
      weekStartDay: widget.weekStartDay,
    );
    if (periods.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final maxDistance = periods
        .map((p) => p.distanceM)
        .fold<int>(0, (a, b) => a > b ? a : b);
    final latest = periods.last;
    final latestLabel = _latestLabel(l10n, _view);

    return ListCard(
      // Never name a horizontal margin here: the dashboard ListView already
      // supplies the 16 px gutter, and an explicit `fromLTRB(16, 8, 16, 8)`
      // doubled it — field report: "the Mileage modal looks less wide
      // (thinner) than the other modals on the dashboard."
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ChartCardHeader(
            title: l10n.mileageTitle,
            action: _ViewToggle(
              view: _view,
              onChanged: (v) => setState(() => _view = v),
            ),
          ),
          // Spotlight headline — the most-recent bucket's value
          // surfaced once at the top so the bars can drop their
          // per-bar numeric labels (those overflow into next-line
          // wraps on the narrow weekly view + look cramped on the
          // wider yearly view).
          const SizedBox(height: 8),
          // A Wrap, so at a large text size the label takes its own line
          // rather than overflowing beside the figure.
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Text(
                UnitFormat.distance(latest.distanceM.toDouble(), widget.unit),
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                latestLabel,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _BarChart(
            periods: periods,
            maxDistanceM: maxDistance,
            unit: widget.unit,
          ),
        ],
      ),
    );
  }

  /// "this week" / "this month" / "this year" — the suffix on the
  /// spotlight headline so the user reads the value in context.
  static String _latestLabel(AppLocalizations l10n, MileageView v) =>
      switch (v) {
        MileageView.weekly => l10n.mileageThisWeek,
        MileageView.monthly => l10n.mileageThisMonth,
        MileageView.yearly => l10n.mileageThisYear,
      };
}

class _ViewToggle extends StatelessWidget {
  final MileageView view;
  final ValueChanged<MileageView> onChanged;
  const _ViewToggle({required this.view, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // The shared reflowing single-select (§ 500), not a SegmentedButton: it
    // keeps the checkmark, so selection is not fill colour alone (§ 488), and
    // reserves the checkmark's slot so a switch does not resize the chips.
    return ChoiceChipRow<MileageView>(
      selected: view,
      onChanged: onChanged,
      options: [
        ChoiceChipOption(value: MileageView.weekly, label: l10n.mileageWeek),
        ChoiceChipOption(value: MileageView.monthly, label: l10n.mileageMonth),
        ChoiceChipOption(value: MileageView.yearly, label: l10n.mileageYear),
      ],
    );
  }
}

class _BarChart extends StatelessWidget {
  final List<MileagePeriod> periods;
  final int maxDistanceM;
  final DistanceUnit unit;
  const _BarChart({
    required this.periods,
    required this.maxDistanceM,
    required this.unit,
  });

  static const double _barAreaHeight = 110;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = ChartPalette.of(context).bar;
    final dim = theme.colorScheme.onSurfaceVariant;
    final style = theme.textTheme.labelSmall;
    final scaler = MediaQuery.textScalerOf(context);
    var labelWidth = 0.0;
    var labelHeight = 0.0;
    for (final p in periods) {
      final painter = TextPainter(
        text: TextSpan(text: p.label, style: style),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      labelWidth = math.max(labelWidth, painter.width);
      labelHeight = math.max(labelHeight, painter.height);
      painter.dispose();
    }
    return SizedBox(
      height: _barAreaHeight + 4 + labelHeight,
      child: LayoutBuilder(builder: (context, box) {
        // Level labels under as many bars as they fit under, counted back
        // from the latest, which always has one. Tilted under every bar they
        // ran across the neighbour in any language with a long month name.
        // The end labels lie along the chart's edge, so each reaches one and
        // a half of its widths from the next one's bar.
        final column = box.maxWidth / math.max(1, periods.length);
        final step = math.max(
            1, ((1.5 * labelWidth + 4 - column / 2) / column).ceil());
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, p) in periods.indexed)
              Expanded(
                child: _BarColumn(
                  period: p,
                  fraction: maxDistanceM <= 0
                      ? 0
                      : (p.distanceM / maxDistanceM).clamp(0.0, 1.0),
                  accent: accent,
                  dim: dim,
                  unit: unit,
                  barAreaHeight: _barAreaHeight,
                  labelLane: labelHeight,
                  labelled: (periods.length - 1 - i) % step == 0,
                  labelAlignment: labelWidth <= column
                      ? Alignment.topCenter
                      : i == periods.length - 1
                          ? Alignment.topRight
                          : (i + 0.5) * column < labelWidth / 2
                              ? Alignment.topLeft
                              : Alignment.topCenter,
                ),
              ),
          ],
        );
      }),
    );
  }
}

class _BarColumn extends StatelessWidget {
  final MileagePeriod period;
  final double fraction;
  final Color accent;
  final Color dim;
  final DistanceUnit unit;
  final double barAreaHeight;
  final double labelLane;

  /// Whether this bar carries its date, and which edge of the bar the date
  /// lines up with.
  final bool labelled;
  final Alignment labelAlignment;
  const _BarColumn({
    required this.period,
    required this.fraction,
    required this.accent,
    required this.dim,
    required this.unit,
    required this.barAreaHeight,
    required this.labelLane,
    required this.labelled,
    required this.labelAlignment,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    // Bars with zero distance still render a 2 px marker so an off
    // week is visually distinguishable from a missing one.
    final barHeight = period.distanceM <= 0
        ? 2.0
        : (barAreaHeight * fraction).clamp(2.0, barAreaHeight);
    return Semantics(
      container: true,
      excludeSemantics: true,
      label: l10n.commonLabelValue(period.label,
          UnitFormat.distance(period.distanceM.toDouble(), unit)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Container(
              height: barHeight,
              decoration: BoxDecoration(
                color: accent,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(4)),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: labelLane,
              child: labelled
                  ? OverflowBox(
                      alignment: labelAlignment,
                      minWidth: 0,
                      maxWidth: double.infinity,
                      child: Text(
                        period.label,
                        style: theme.textTheme.labelSmall?.copyWith(color: dim),
                        maxLines: 1,
                        softWrap: false,
                      ),
                    )
                  : null,
            ),
          ],
        ),
      ),
    );
  }
}
