import 'package:core_models/core_models.dart';

import 'goals.dart' show weekStartLocal;
import 'l10n/date_format.dart';

/// One bucket on the mileage-trend chart. [label] is the short
/// human-readable axis label (week start "5 May", month "May '26",
/// year "2026"); [distanceM] is the summed run distance in metres
/// across runs that fell in this bucket. Storage is in metres so the
/// render side can honour the user's distance-unit preference.
class MileagePeriod {
  final String label;
  final int distanceM;

  /// Local midnight the period starts on.
  final DateTime startsAt;

  const MileagePeriod({
    required this.label,
    required this.distanceM,
    required this.startsAt,
  });
}

/// Granularity of the mileage trend chart. Mirrors web's
/// `mileageView` state.
enum MileageView { weekly, monthly, yearly }

/// Minimum number of buckets to show on the yearly chart even when
/// most years have zero runs — keeps a single-year user from seeing
/// a lonely bar.
const int _kYearlyMinBuckets = 5;

/// Group [runs] into one [MileagePeriod] per week, month or year of [view], in
/// chronological order.
///
/// The output is continuous and always ends at the period holding [now]: every
/// period back to the first run's gets a slot, zero where nothing was run, so
/// time off reads as a gap and the last bar is the one the card calls "this
/// week". Only the most recent [maxBuckets] are kept. A run dated after the
/// current period is dropped; one import with a wrong clock would otherwise
/// push the real ones out of the window (decisions § 3350, § 3358).
///
/// Weeks start on [weekStartDay] via `weekStartLocal` in `lib/goals.dart`,
/// the window the Home "This week" tile, the weekly goal and the week
/// summary all use, so the chart's current-week bucket is the tile's seven
/// days.
List<MileagePeriod> aggregateMileage(
  List<Run> runs, {
  required MileageView view,
  required DateTime now,
  int maxBuckets = 12,

  /// Pads back past the first run to at least this many slots, so a chart
  /// with little or no data still has a frame. At 0, no runs means no slots.
  int minBuckets = 0,

  /// Pads the yearly view to [_kYearlyMinBuckets] instead of [minBuckets].
  bool padYearlyToMin = false,
  String localeTag = 'en',
  String weekStartDay = 'monday',
}) {
  final current = _startOfBucket(now, view, weekStartDay);
  final totals = <DateTime, double>{};
  var first = current;
  for (final r in runs) {
    final start = _startOfBucket(r.startedAt.toLocal(), view, weekStartDay);
    if (start.isAfter(current)) continue;
    if (start.isBefore(first)) first = start;
    totals[start] = (totals[start] ?? 0) + r.distanceMetres;
  }

  final effectiveMin = (padYearlyToMin && view == MileageView.yearly)
      ? _kYearlyMinBuckets
      : minBuckets;

  final periods = <MileagePeriod>[];
  for (var start = current;
      periods.length < maxBuckets &&
          (periods.length < effectiveMin ||
              (totals.isNotEmpty && !start.isBefore(first)));
      start = _previousBucketStart(start, view)) {
    periods.add(MileagePeriod(
      label: _labelFor(start, view, localeTag),
      distanceM: (totals[start] ?? 0).round(),
      startsAt: start,
    ));
  }
  return periods.reversed.toList();
}

/// Step back one bucket in the chosen view. Weekly: -7 days from a
/// week-start-anchored start. Monthly: previous month-start. Yearly:
/// previous January 1st.
DateTime _previousBucketStart(DateTime d, MileageView view) {
  switch (view) {
    case MileageView.weekly:
      // Calendar arithmetic, not 7×24 h — a week spanning a DST transition is
      // 167 or 169 hours, so a fixed Duration walks the boundary off local
      // midnight and the back-filled bars are labelled a week early. Same
      // reasoning as weekStartLocal in goals.dart.
      return DateTime(d.year, d.month, d.day - 7);
    case MileageView.monthly:
      return DateTime(d.year, d.month - 1);
    case MileageView.yearly:
      return DateTime(d.year - 1);
  }
}

DateTime _startOfBucket(DateTime d, MileageView view, String weekStartDay) {
  switch (view) {
    case MileageView.weekly:
      return weekStartLocal(d, weekStartDay: weekStartDay);
    case MileageView.monthly:
      return DateTime(d.year, d.month);
    case MileageView.yearly:
      return DateTime(d.year);
  }
}

/// [start] is a bucket start from [_startOfBucket].
String _labelFor(DateTime start, MileageView view, String localeTag) {
  switch (view) {
    case MileageView.weekly:
      return formatDateShort(start, localeTag);
    case MileageView.monthly:
      final yy = (start.year % 100).toString().padLeft(2, '0');
      return "${formatMonthAbbr(start, localeTag)} '$yy";
    case MileageView.yearly:
      return start.year.toString();
  }
}
