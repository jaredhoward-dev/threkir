/// ±180 seconds: the start tolerance every importer shares, in lockstep with
/// `CROSS_PROVIDER_START_TOLERANCE_S` in the web twin
/// (`apps/web/src/lib/integrations/garmin_dedupe.ts`), the Deno twin
/// (`apps/backend/supabase/functions/_shared/strava.ts`), and the Go worker
/// (`apps/job_worker/internal/cross_provider.go`). A few minutes absorbs the
/// offset between a watch's and a service's start stamp; two genuinely
/// distinct runs can't start this close (you can't record two tracks at once).
const Duration kCrossSourceTimeWindow = Duration(seconds: 180);

/// ±5% relative distance: `CROSS_PROVIDER_DISTANCE_FRACTION` in the twins. GPS
/// and algorithm differences between providers move total distance a percent or
/// two.
const double kCrossSourceDistanceFraction = 0.05;

/// Whether two runs are one effort: starts within [kCrossSourceTimeWindow] and
/// distances within [kCrossSourceDistanceFraction] of the larger. A run with no
/// distance matches nothing: the start alone does not say (decisions § 3433).
bool isSameEffort(
    DateTime startA, double metresA, DateTime startB, double metresB) {
  if (startA.difference(startB).abs() > kCrossSourceTimeWindow) return false;
  if (metresA <= 0 || metresB <= 0) return false;
  final larger = metresA > metresB ? metresA : metresB;
  return (metresA - metresB).abs() <= larger * kCrossSourceDistanceFraction;
}

/// A run as an import compares it: when it started, how far it went and the
/// duration it is stored with, zero when it does not say.
typedef TimedEffort = ({
  DateTime startedAt,
  double distanceMetres,
  Duration duration,
});

/// Whether [run] is [stored], from whichever source each came: one effort
/// ([isSameEffort]), and under way at the same moment, so a short lap is not
/// taken for the one before it. A run that does not say how long it lasted is
/// judged by start and distance alone (decisions § 3448, § 3463). Twins:
/// `isStoredCopy` (web `garmin_dedupe.ts`, Edge Functions `_shared/strava.ts`)
/// and the worker's `IsStoredCopy`.
bool isStoredCopy(TimedEffort run, TimedEffort stored) {
  if (!isSameEffort(run.startedAt, run.distanceMetres, stored.startedAt,
      stored.distanceMetres)) {
    return false;
  }
  final (first, second) = run.startedAt.isBefore(stored.startedAt)
      ? (run, stored)
      : (stored, run);
  return first.duration <= Duration.zero ||
      second.startedAt.isBefore(first.startedAt.add(first.duration));
}

/// A run in Recently deleted, as an import can know it when a file does not
/// name it. The distance is null from a database older than decisions § 3432, and
/// the duration from one older than § 3469.
typedef DeletedRun = ({
  DateTime? startedAt,
  double? distanceMetres,
  Duration? duration,
});

/// Whether a run being imported is [deleted]: both started in the same second,
/// which two runs cannot do, or it is a copy of it ([isStoredCopy]). A false
/// start the runner deleted can sit that close to the run they kept, so the
/// distance has to agree, and a lap that began after the deleted one ended is a
/// run of its own. Web twin: `isDeletedRun` (`garmin_dedupe.ts`).
bool isDeletedEffort(TimedEffort run, DeletedRun deleted) {
  final at = deleted.startedAt;
  if (at == null) return false;
  if (run.startedAt.difference(at).abs() < const Duration(seconds: 1)) {
    return true;
  }
  final metres = deleted.distanceMetres;
  return metres != null &&
      isStoredCopy(run, (
        startedAt: at,
        distanceMetres: metres,
        duration: deleted.duration ?? Duration.zero,
      ));
}
