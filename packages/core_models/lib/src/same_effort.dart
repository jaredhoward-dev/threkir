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
/// distance matches nothing, unlike the web twin, which treats two runs with no
/// distance as one.
bool isSameEffort(
    DateTime startA, double metresA, DateTime startB, double metresB) {
  if (startA.difference(startB).abs() > kCrossSourceTimeWindow) return false;
  if (metresA <= 0 || metresB <= 0) return false;
  final larger = metresA > metresB ? metresA : metresB;
  return (metresA - metresB).abs() <= larger * kCrossSourceDistanceFraction;
}
