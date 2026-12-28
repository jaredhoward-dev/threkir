package internal

import "math"

// Cross-provider near-duplicate detection.
//
// The per-provider dedupe key (`metadata.strava_id`, checked by
// FindStravaRun) only catches a re-import of the SAME Strava
// activity. A single physical activity that reaches us under two
// providers — a Garmin watch that auto-uploads to Strava, then the same
// run imported from a Garmin bulk-export ZIP or an Apple HealthKit copy —
// lands as two rows with different provider ids, so the strava_id key
// never sees the other. Two recordings of one effort start within seconds,
// cover ~the same distance and are under way at the same moment; a short lap
// that starts after another ended is a second run. Keep in lockstep with the
// TS twins `isCrossProviderDuplicate` and `isStoredCopy` in
// `apps/web/src/lib/integrations/garmin_dedupe.ts` +
// `apps/backend/supabase/functions/_shared/strava.ts` and the Dart twins in
// `packages/core_models/lib/src/same_effort.dart`.

// RunIdentity is a run's identity for cross-provider matching: start
// instant (epoch ms) and total distance (metres).
type RunIdentity struct {
	StartedAtMs int64
	DistanceM   float64
}

// CrossProviderStartToleranceS is the max start-time gap (seconds) for two
// rows to be the same effort. A few minutes absorbs the offset between a
// watch's and a service's start stamp.
const CrossProviderStartToleranceS = 180

// CrossProviderDistanceFraction is the max relative distance difference for
// two rows to be the same effort. GPS / algorithm differences between
// providers move total distance a percent or two; 5 % matches the same run
// across providers without merging two different-length efforts.
const CrossProviderDistanceFraction = 0.05

// IsCrossProviderDuplicate reports whether candidate is a near-duplicate of
// any row in existing — start within the tolerance AND distance within the
// fraction. A run with no distance is never one: the start alone does not say
// (decisions § 3433). Two short laps can pass it: IsStoredCopy is what decides
// against another source.
func IsCrossProviderDuplicate(candidate RunIdentity, existing []RunIdentity) bool {
	for _, row := range existing {
		dtS := math.Abs(float64(candidate.StartedAtMs-row.StartedAtMs)) / 1000
		if dtS > CrossProviderStartToleranceS {
			continue
		}
		larger := math.Max(math.Abs(candidate.DistanceM), math.Abs(row.DistanceM))
		diff := math.Abs(candidate.DistanceM - row.DistanceM)
		if larger > 0 && diff <= larger*CrossProviderDistanceFraction {
			return true
		}
	}
	return false
}

// IsStoredCopy reports whether candidate is one of held, runs from another
// source: the same start and distance, and under way at the same moment, so a
// short lap is not taken for the one before it. A run stored with no duration
// does not say when it ended and is judged by the first two alone (decisions
// § 3448, § 3463). The same answers as `isStoredCopy` on web, in
// `_shared/strava.ts` and in `core_models`, pinned by `stored_copy_cases` in
// `fixtures/strava_other_upload_cases.json`.
func IsStoredCopy(candidate TimedEffort, held []TimedEffort) bool {
	for _, h := range held {
		first, second := h, candidate
		if candidate.StartedAtMs < h.StartedAtMs {
			first, second = candidate, h
		}
		if (first.DurationS <= 0 || second.StartedAtMs < first.StartedAtMs+int64(first.DurationS)*1000) &&
			IsCrossProviderDuplicate(candidate.RunIdentity, []RunIdentity{h.RunIdentity}) {
			return true
		}
	}
	return false
}

// IsDeletedRun reports whether candidate is deleted, a run in Recently
// deleted: both started in the same second, which two runs cannot do, or it is
// a stored copy of it. The same answers as `isDeletedRun` on web and in
// `_shared/strava.ts` and `isDeletedEffort` in `core_models`, pinned by
// `deleted_run_cases` in `fixtures/strava_other_upload_cases.json` (decisions
// § 3469, § 3484).
func IsDeletedRun(candidate, deleted TimedEffort) bool {
	apart := candidate.StartedAtMs - deleted.StartedAtMs
	return (apart > -1000 && apart < 1000) || IsStoredCopy(candidate, []TimedEffort{deleted})
}

// TimedEffort is a run's start, distance and the duration it is stored with
// (0 when it has none).
type TimedEffort struct {
	RunIdentity
	DurationS int
}

// HeldRuns is the runs already here that start near a new Strava activity,
// split by the rule each is compared under.
type HeldRuns struct {
	FromElsewhere []TimedEffort
	FromStrava    []TimedEffort
	// IDs names every run the read returned. The insert is refused while a run
	// not among them starts in the same window (decisions § 3439).
	IDs []string
}

// IsOtherStravaUpload reports whether candidate is one of held uploaded to
// Strava a second time (a watch and a phone): the same start and distance,
// and under way at the same moment. Start and distance alone are not enough
// inside one account: each repeat of a track session is its own activity, two
// 400 m repeats start within the window and measure the same, and nobody is
// on two runs at once (decisions § 3315). The same answers as
// `isOtherStravaUpload` in `_shared/strava.ts` and the archive importers,
// pinned by `fixtures/strava_other_upload_cases.json`.
func IsOtherStravaUpload(candidate TimedEffort, held []TimedEffort) bool {
	if candidate.DistanceM <= 0 {
		return false
	}
	for _, h := range held {
		first, second := h, candidate
		if candidate.StartedAtMs < h.StartedAtMs {
			first, second = candidate, h
		}
		if second.StartedAtMs < first.StartedAtMs+int64(first.DurationS)*1000 &&
			IsCrossProviderDuplicate(candidate.RunIdentity, []RunIdentity{h.RunIdentity}) {
			return true
		}
	}
	return false
}

// storedStravaDurationS is the duration a Strava activity is stored with,
// which is what a later upload of the same run is compared with.
func storedStravaDurationS(act *StravaActivity) int {
	if act.MovingTime == 0 {
		return act.ElapsedTime
	}
	return act.MovingTime
}
