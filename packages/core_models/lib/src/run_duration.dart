/// How long one run can last, and the entry rules for a typed duration.
/// Shared with `apps/web/src/lib/runs/run_duration.ts`: keep the two in
/// lockstep — constants, algorithm, edge cases, and test counts.
///
/// Nothing bounded a manual duration at any layer, so a runner who typed
/// "12333" into the Hours box saved a 2 km run lasting 12,333 hours and every
/// weekly total, recap and challenge that summed it read the same absurd
/// number (issue #1300 § 5, decisions § 2359). It lives in core_models rather
/// than the app because `api_client`'s batch push reads the bound too.
library;

/// Ten days. The longest single efforts this product records are multi-day
/// ultras — the Moab 240's cutoff is 112 h, the longest plausible push about
/// five days — so ten days refuses no real activity and refuses every typo
/// that lands an hours figure in the thousands. `runs_duration_s_max_check`
/// on the server holds the same literal.
const int kMaxRunDurationS = 864000;

/// 1 km/h. A typed duration this slow for its distance is almost certainly a
/// figure in the wrong box, so the form asks before saving rather than
/// refusing. By Naismith's rule (5 km/h, plus an hour per 600 m climbed) a
/// sustained 45 % grade still moves about 1.15 km/h along the slope; only
/// vertical-kilometre terrain near 60 % drops under 1 km/h, and that rare case
/// gets the question, not a refusal. A 240-mile ultra finishing at its 112 h
/// cutoff averages 3.4 km/h.
const int kSlowPaceConfirmSecPerKm = 3600;

/// The fastest pace taken as human, in seconds per km, by the least distance it
/// holds from. Each step sits a few percent past the world record for its
/// distance (marathon 1:59:30, 169.9 s/km, against 163), so a real run never
/// meets it, and nobody averages faster over a longer distance than the record
/// for a shorter one, so a step holds until the next. Walks and hikes are held
/// to race walking, rides to time trials and descents. The SQL half is
/// `private.fastest_plausible_s_per_km` (decisions § 3114).
const List<(int, int)> _fastestOnFoot = [
  (300000, 260),
  (160000, 235),
  (100000, 210),
  (50000, 185),
  (42000, 163),
  (21000, 155),
  (10000, 150),
  (5000, 145),
  (3000, 140),
  (1500, 130),
  (800, 120),
  (400, 103),
  (0, 90),
];
const List<(int, int)> _fastestWalk = [
  (50000, 240),
  (20000, 220),
  (10000, 215),
  (0, 200),
];
const List<(int, int)> _fastestCycle = [
  (500000, 78),
  (100000, 60),
  (50000, 57),
  (20000, 50),
  (0, 36),
];

/// The phone's Add run date picker starts here, and the server refuses an
/// earlier run from Claude.
const int kEarliestRunYear = 2000;

/// Input widths. Three hour digits hold 240 h, the whole bound; two are the
/// most 0–59 ever needs.
const int kHoursMaxDigits = 3;
const int kMinutesSecondsMaxDigits = 2;

enum ManualDurationError {
  invalid,
  minutesOutOfRange,
  secondsOutOfRange,
  zero,
  tooLong,
}

/// Either [seconds] (valid) or [error], never both.
class ManualDurationResult {
  final int? seconds;
  final ManualDurationError? error;

  const ManualDurationResult.ok(int this.seconds) : error = null;
  const ManualDurationResult.failed(ManualDurationError this.error)
      : seconds = null;

  bool get ok => seconds != null;

  @override
  bool operator ==(Object other) =>
      other is ManualDurationResult &&
      other.seconds == seconds &&
      other.error == error;

  @override
  int get hashCode => Object.hash(seconds, error);

  @override
  String toString() => ok
      ? 'ManualDurationResult.ok($seconds)'
      : 'ManualDurationResult.failed($error)';
}

final RegExp _digits = RegExp(r'^\d*$');
final RegExp _leadingZeros = RegExp(r'^0+');

/// Past nine significant digits a box is over every bound, and `int.parse`
/// would throw where TS's `Number` returns Infinity — so both halves read it
/// as this one value instead.
const int _overflow = 1000000000;

int? _part(String raw) {
  final t = raw.trim();
  if (!_digits.hasMatch(t)) return null;
  if (t.replaceFirst(_leadingZeros, '').length > 9) return _overflow;
  return t.isEmpty ? 0 : int.parse(t);
}

/// Grade the three boxes of a typed duration. An empty box reads as 0; any
/// character other than a digit is `invalid`, so a sign or a decimal point can
/// never be read as something else. Minutes and seconds are clock fields, 0–59.
ManualDurationResult validateManualDuration(
  String hours,
  String minutes,
  String seconds,
) {
  final h = _part(hours);
  final m = _part(minutes);
  final s = _part(seconds);
  if (h == null || m == null || s == null) {
    return const ManualDurationResult.failed(ManualDurationError.invalid);
  }
  if (m > 59) {
    return const ManualDurationResult.failed(
        ManualDurationError.minutesOutOfRange);
  }
  if (s > 59) {
    return const ManualDurationResult.failed(
        ManualDurationError.secondsOutOfRange);
  }
  final total = h * 3600 + m * 60 + s;
  if (total <= 0) {
    return const ManualDurationResult.failed(ManualDurationError.zero);
  }
  if (total >= kMaxRunDurationS) {
    return const ManualDurationResult.failed(ManualDurationError.tooLong);
  }
  return ManualDurationResult.ok(total);
}

/// The read-side bound: a stored duration a total may sum. A row outside it
/// predates the CHECK (or reached the table before it was validated) and
/// contributes nothing to a duration aggregate rather than swamping it. The
/// bound itself is outside: exactly [kMaxRunDurationS] is the placeholder
/// the 20271218000002 repair stored over such a row (decisions § 2464), so
/// it is left out with them, and the form refuses it for the same reason.
bool isPlausibleRunDuration(num durationS) =>
    durationS.isFinite && durationS >= 0 && durationS < kMaxRunDurationS;

/// Whether a typed duration is slower than [kSlowPaceConfirmSecPerKm] over
/// its distance. False with no distance — there is no pace to judge.
bool isImplausiblySlow(num durationS, num distanceM) {
  if (!(distanceM > 0) || !(durationS > 0)) return false;
  return durationS / (distanceM / 1000) > kSlowPaceConfirmSecPerKm;
}

int fastestPlausibleSecPerKm(String activityType, num distanceM) {
  final steps = switch (activityType) {
    'cycle' => _fastestCycle,
    'walk' || 'hike' => _fastestWalk,
    _ => _fastestOnFoot,
  };
  for (final (from, secPerKm) in steps) {
    if (distanceM >= from) return secPerKm;
  }
  return steps.last.$2;
}

/// Whether a typed time is faster than any person has gone that distance, so
/// the form refuses it: a 10-minute 5 km would otherwise become the runner's
/// record. False with no distance or time, as there is no pace to judge.
bool isImpossiblyFast(String activityType, num durationS, num distanceM) {
  if (!(distanceM > 0) || !(durationS > 0)) return false;
  return durationS <
      distanceM / 1000 * fastestPlausibleSecPerKm(activityType, distanceM);
}
