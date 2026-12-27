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
// never sees the other. Two recordings of one effort start within seconds
// and cover ~the same distance; two genuinely distinct runs can't start
// within a few minutes of each other (you can't record two tracks at
// once). We gate on BOTH axes so a warm-up + race of similar distance but
// well-separated starts is never suppressed. Keep in lockstep with the TS
// twin `isCrossProviderDuplicate` in
// `apps/web/src/lib/integrations/garmin_dedupe.ts` +
// `apps/backend/supabase/functions/_shared/strava.ts` and the Dart twin in
// `apps/mobile_android/lib/cross_source_dedup.dart`.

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
// (decisions § 3433). Callers skip the import when this returns true so a run already
// present under ANY source isn't re-inserted.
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

// StravaEffort is a run from Strava: its start, distance and the duration it
// is stored with (0 when it has none).
type StravaEffort struct {
	RunIdentity
	DurationS int
}

// HeldRuns is the runs already here that start near a new Strava activity,
// split by the rule each is compared under.
type HeldRuns struct {
	FromElsewhere []RunIdentity
	FromStrava    []StravaEffort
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
func IsOtherStravaUpload(candidate StravaEffort, held []StravaEffort) bool {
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
