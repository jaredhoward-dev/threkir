/**
 * Live cutoff ETA — the SPECTATOR-side projection. From a runner's current
 * distance-along-route + recent pace, find the next cutoff ahead and project
 * whether they'll make it (`on` / `tight` / `behind`).
 *
 * Sibling of `checkpoint_projection.ts`: that one grades a race-director's
 * runner from logged aid-station CROSSINGS; this one is the family-at-home view
 * driven by a single live position fix + recent pace. They share the tight
 * threshold (`CUTOFF_TIGHT_S`, re-exported here) so "tight" means the same span
 * on both surfaces.
 *
 * The honesty rule that justifies the extra status: when the live fix is
 * **stale**, return `status: 'unknown'` with a null ETA rather than fabricate an
 * arrival off an 18h-old position — a lost-signal runner must not read as
 * "on pace". An unknown/zero recent pace is treated the same way.
 *
 * The projection is deliberately FLAT pace (no grade adjustment) — the same
 * honest simplification `checkpoint_projection.ts` makes; a future refinement
 * can fold in `gradeFactor` the way `roadbook.ts`'s allocation does.
 *
 * `requiredPaceSecPerKm` is the flip side of the projection: the flat pace the
 * runner must average over the remaining distance to arrive exactly at the
 * limit. Unlike the ETA it does NOT depend on recent pace, so it is still
 * computed when the fix is stale or pace is unknown — a runner with no recent
 * pace still deserves "you need 6:30s to make it". It is null when there is no
 * checkpoint, when the cutoff is < 50 m away (too close for a meaningful
 * pace), or when the limit has already passed (no pace can make it).
 *
 * A null `distAlongRouteM` means the runner has not been located on the course
 * at all (no fix yet, or a fix that would not project onto the line). There is
 * then no way to know which cutoff is *next*, so the whole result collapses to
 * the no-checkpoint shape. A caller that substituted 0 would instead name the
 * FIRST cutoff and state a distance-to-go measured from the start line — a
 * spectator whose runner is at km 80 would read "Aid 1, 12 km to go".
 *
 * A runner who has left the course is the third thing the projection cannot
 * speak for. `coursePlaceAfter` holds the place they left the line at and says
 * how far off they are; `offRoute` then keeps the checkpoint's name and
 * withholds the arrival, the margin and the required pace, because the ground
 * between the runner and the checkpoint is no longer the course's.
 * Twin of `apps/mobile_android/lib/live_cutoff_eta.dart` — keep logic, edge
 * cases, and test count in lockstep.
 */
import { CUTOFF_TIGHT_S, type RoadbookLeg } from '../routes/roadbook';
import { ON_ROUTE_M, positionAtDistance, type RouteLine } from '../routes/route_follow';

export { CUTOFF_TIGHT_S };

export type LiveCutoffStatus = 'on' | 'tight' | 'behind' | 'unknown';

export interface LiveCutoffInput {
	/**
	 * Runner's current distance along the planned route, metres. Null when the
	 * runner has not been located on the course yet — never substitute 0.
	 */
	distAlongRouteM: number | null;
	/** Runner's current elapsed time since the start, seconds. */
	elapsedS: number;
	/** Recent average pace, seconds per km. Null when not yet known. */
	recentPaceSecPerKm: number | null;
	/** Roadbook legs (reuse the cutoff legs for the limits). */
	legs: RoadbookLeg[];
	/** From live_freshness: the last position fix is stale. */
	stale: boolean;
	/** The runner is off the course: `distAlongRouteM` is where they left it. */
	offRoute?: boolean;
}

/** Where a spectator's runner is on the course they follow. */
export interface CoursePlace {
	/** Distance along the line, held where the runner left it while off route. Null until located. */
	alongM: number | null;
	/** How far off the line the runner is, or null while on it. */
	offRouteM: number | null;
}

export const NO_COURSE_PLACE: CoursePlace = { alongM: null, offRouteM: null };

export interface CourseFix {
	lat: number;
	lng: number;
	/** The runner's own recorded distance, which says which lap or leg they are on. */
	ranM: number;
	/** A coarsened or weak-GPS fix: too loose to say on or off the line. */
	approximate: boolean;
}

/**
 * The runner's place on the course after one more fix. A viewer sees no track,
 * so the place is read from the position and the distance run; a fix off the
 * line keeps the last place on it and reports the distance off, and a fix too
 * loose to judge changes nothing.
 */
export function coursePlaceAfter(
	prev: CoursePlace,
	line: RouteLine | null,
	fix: CourseFix | null,
): CoursePlace {
	if (!line || !fix) return NO_COURSE_PLACE;
	if (fix.approximate) return prev;
	const alongM = positionAtDistance(line, fix, fix.ranM);
	if (alongM != null) return { alongM, offRouteM: null };
	if (!Number.isFinite(fix.lat) || !Number.isFinite(fix.lng)) return prev;
	const offM = line.nearest(fix).offM;
	if (!Number.isFinite(offM) || offM <= ON_ROUTE_M) return { alongM: prev.alongM, offRouteM: null };
	return { alongM: prev.alongM, offRouteM: offM };
}

export interface LiveCutoffEta {
	/** The next cutoff checkpoint ahead, or null when none remain (hide the card). */
	checkpoint: { kind: string; label: string } | null;
	/** Distance from the runner to that cutoff, metres (0 when no checkpoint). */
	distanceToM: number;
	/** Projected arrival as elapsed seconds from start; null when unknown. */
	projectedArrivalElapsedS: number | null;
	/** limitElapsedS - projectedArrival; null when unknown. */
	marginS: number | null;
	/**
	 * Flat pace (s/km) needed over the remaining distance to hit the limit
	 * exactly; independent of recent pace, so present even when status is
	 * 'unknown'. Null when no checkpoint, < 50 m out, or the limit has passed.
	 */
	requiredPaceSecPerKm: number | null;
	/**
	 * The cutoff's limit is already in the past — no pace can make it. The
	 * explicit flag exists because requiredPaceSecPerKm is null for TWO
	 * reasons (limit passed / too close to project a meaningful pace) and a
	 * "you cannot make it" surface must never fire from the second.
	 */
	limitPassed: boolean;
	/** The runner is off the course, so nothing is projected. */
	offRoute: boolean;
	status: LiveCutoffStatus;
}

export function nextCutoffEta(input: LiveCutoffInput): LiveCutoffEta {
	const along = input.distAlongRouteM;
	const ahead =
		along == null || !Number.isFinite(along)
			? []
			: input.legs
					.filter((l) => l.cutoff != null && l.cumDistM > along)
					.sort((a, b) => a.cumDistM - b.cumDistM);

	const leg = ahead[0];
	if (!leg) {
		return {
			checkpoint: null,
			distanceToM: 0,
			projectedArrivalElapsedS: null,
			marginS: null,
			requiredPaceSecPerKm: null,
			limitPassed: false,
			offRoute: false,
			status: 'unknown'
		};
	}

	const checkpoint =
		typeof leg.checkpoint === 'object'
			? { kind: leg.checkpoint.kind, label: leg.checkpoint.label }
			: { kind: 'cutoff', label: '' };
	const distanceToM = leg.cumDistM - along!;
	const remainingS = leg.cutoff!.limitElapsedS - input.elapsedS;
	const limitPassed = remainingS <= 0;
	if (input.offRoute === true) {
		return {
			checkpoint,
			distanceToM,
			projectedArrivalElapsedS: null,
			marginS: null,
			requiredPaceSecPerKm: null,
			limitPassed,
			offRoute: true,
			status: 'unknown'
		};
	}
	const requiredPaceSecPerKm =
		distanceToM >= 50 && remainingS > 0 ? remainingS / (distanceToM / 1000) : null;

	if (
		input.stale ||
		input.recentPaceSecPerKm == null ||
		!Number.isFinite(input.recentPaceSecPerKm) ||
		input.recentPaceSecPerKm <= 0
	) {
		return {
			checkpoint,
			distanceToM,
			projectedArrivalElapsedS: null,
			marginS: null,
			requiredPaceSecPerKm,
			limitPassed,
			offRoute: false,
			status: 'unknown'
		};
	}

	const projectedArrivalElapsedS =
		input.elapsedS + (distanceToM / 1000) * input.recentPaceSecPerKm;
	const marginS = leg.cutoff!.limitElapsedS - projectedArrivalElapsedS;
	const status: LiveCutoffStatus =
		marginS < 0 ? 'behind' : marginS < CUTOFF_TIGHT_S ? 'tight' : 'on';

	return {
		checkpoint,
		distanceToM,
		projectedArrivalElapsedS,
		marginS,
		requiredPaceSecPerKm,
		limitPassed,
		offRoute: false,
		status
	};
}
