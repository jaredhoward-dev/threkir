/// One run uploaded to Strava twice, told from two runs. A parity pair with
/// the phone: `KnownEfforts.addFromSameSource` in `cross_source_dedup.dart`
/// and the duration in `_runFrom` of `strava_importer.dart` apply the same
/// rules (`docs/architecture/parity_pairs.md`).

import type { TrackPoint } from '../types';
import type { NearRunRule } from '../core/imported_run_save';
import { CROSS_PROVIDER_START_TOLERANCE_S, isCrossProviderDuplicate, type RunIdentity } from './garmin_dedupe';

/// A Strava activity's start, distance and how long it lasted.
export interface StravaEffort extends RunIdentity {
	durationS: number;
}

/// Whether [candidate] is one of [held] uploaded to Strava a second time (a
/// watch and a phone): the same start and distance, and under way at the same
/// moment. The id alone does not say, since each upload has its own. Start
/// and distance alone are not enough inside one account: each repeat of a
/// track session is its own activity, two 400 m repeats start within the
/// window and measure the same, and nobody is on two runs at once.
export function isOtherUpload(candidate: StravaEffort, held: readonly StravaEffort[]): boolean {
	if (!Number.isFinite(candidate.startedAtMs) || candidate.distanceM <= 0) return false;
	return held.some((h) => {
		const [first, second] = candidate.startedAtMs < h.startedAtMs ? [candidate, h] : [h, candidate];
		return (
			second.startedAtMs < first.startedAtMs + first.durationS * 1000 &&
			isCrossProviderDuplicate(candidate, [h])
		);
	});
}

/// How an import settles a run it did not know of, which the database names
/// while saving (decisions § 3448): by the rule its own list was read with. One
/// from the same source must also have been under way at the same moment, so a
/// repeat of a track session is kept. Dart twin: `_isStoredCopy` (`api_client.dart`).
export const NEAR_RUN_RULE: NearRunRule = {
	toleranceS: CROSS_PROVIDER_START_TOLERANCE_S,
	isCopy: (run, stored) => {
		const [a, b] = [run, stored].map((r) => ({
			startedAtMs: Date.parse(r.started_at),
			distanceM: r.distance_m,
			durationS: r.duration_s,
		}));
		return run.source === stored.source ? isOtherUpload(a, [b]) : isCrossProviderDuplicate(a, [b]);
	},
};

/// How long the run is stored as lasting, which is what a later upload of it
/// is compared with: the row's time (`Moving Time`, else elapsed), and for a
/// row with neither, from the first point of its track to the last when both
/// carry a time. A track of one point, or none, gives 0.
export function storedDurationS(rowDurationS: number | null, track: readonly TrackPoint[] | null): number {
	if (rowDurationS !== null) return Math.round(rowDurationS);
	const first = Date.parse(track?.[0]?.ts ?? '');
	const last = Date.parse(track?.[track.length - 1]?.ts ?? '');
	if (!Number.isFinite(first) || !Number.isFinite(last)) return 0;
	return Math.max(0, Math.trunc((last - first) / 1000));
}
