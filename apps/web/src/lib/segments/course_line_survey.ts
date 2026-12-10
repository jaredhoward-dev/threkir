// Where the runs recorded on a park course sit against its drawn line
// (issue #1588, Slice 1). A course line is traced from OpenStreetMap ways,
// which can sit metres off the ground; the tracks runners record on it show
// where. The survey measures and a person decides: nothing here moves a line.
//
// The line is walked in STATION_M stations. A fix projects onto the nearest
// point of the whole line and lands in the station that holds that point;
// A fix before the line's start or past its finish is dropped: its distance
// to the line is distance along the course, not across it, and the start and
// finish pens are where every runner lingers. Where the line passes over its
// own earlier ground (a lapped race course repeats its loop, and runs its
// lead-in out and back), the later station is folded onto the earlier one, so
// every pass over one stretch of trail counts toward one row. The offset is a property of the ground, not of the runner's
// heading: it is signed by the drawn line's direction at the station the fix
// is folded onto, negative to the left and positive to the right, and a fold
// onto a stretch drawn the other way flips it.
//
// Not a parity pair: only the server job that writes the survey table calls
// this, and no phone or watch surveys a line.

import { planeXY } from '../races/course_gates';

/** How far apart the stations are, and how long the stretch each one stands for. */
export const STATION_M = 10;
/** A fix whose reported horizontal accuracy is worse than this says nothing about the ground. */
export const MAX_ACCURACY_M = 15;
/** A fix further from the line than this is not on the course (a warm-up, a wrong turn) and is dropped. */
export const MAX_OFFSET_M = 50;
/** A station whose point lies within this of ground the line covered earlier is folded onto that earlier station. */
export const FOLD_M = 5;

/** A course position as the catalogue stores it: `[lng, lat]`, with an optional elevation after. */
export type CourseLinePosition = readonly number[];

export interface SurveyFix {
	lat: number;
	lng: number;
	accuracy_m?: number | null;
}

export interface SurveyTrack {
	runner_id: string;
	fixes: readonly SurveyFix[];
}

export interface SurveyStation {
	/** Distance along the line where the station's stretch starts. */
	station_m: number;
	/** Distinct runners with at least one kept fix on the stretch. */
	runners: number;
	/** Median over runners of each runner's mean offset on the stretch; null with no runners. */
	median_offset_m: number | null;
	/** Interquartile range of the same values; null with no runners. */
	iqr_m: number | null;
}

interface PlaneLine {
	xs: Float64Array;
	ys: Float64Array;
	along: Float64Array;
}

interface Projection {
	distM: number;
	alongM: number;
	/** Signed sideways offset in the frame of the segment the fix projects onto. */
	offsetM: number;
	segment: number;
	/** The nearest point is the line's first or last point and the fix lies before or past it, off the course's ends. */
	pastEnd: boolean;
}

function planeLine(line: readonly CourseLinePosition[]): PlaneLine | null {
	if (line.length < 2) return null;
	const origin = { lat: line[0][1], lng: line[0][0] };
	const xs = new Float64Array(line.length);
	const ys = new Float64Array(line.length);
	const along = new Float64Array(line.length);
	for (let k = 0; k < line.length; k++) {
		const [lng, lat] = line[k];
		if (!Number.isFinite(lat) || !Number.isFinite(lng)) return null;
		const q = planeXY(origin, { lat, lng });
		xs[k] = q.x;
		ys[k] = q.y;
		if (k > 0) along[k] = along[k - 1] + Math.hypot(xs[k] - xs[k - 1], ys[k] - ys[k - 1]);
	}
	if (!(along[line.length - 1] > 0)) return null;
	return { xs, ys, along };
}

/**
 * The nearest point of the line to (x, y), over the part of the line up to
 * `maxAlongM` (the whole line by default). The first of two equally near
 * segments wins, so a fix over repeated ground projects onto the earlier pass.
 */
function project(pl: PlaneLine, x: number, y: number, maxAlongM = Infinity): Projection | null {
	const { xs, ys, along } = pl;
	let best: Projection | null = null;
	for (let i = 0; i + 1 < xs.length && along[i] < maxAlongM; i++) {
		const len = along[i + 1] - along[i];
		if (!(len > 0)) continue;
		const dx = xs[i + 1] - xs[i];
		const dy = ys[i + 1] - ys[i];
		const rx = x - xs[i];
		const ry = y - ys[i];
		const raw = (rx * dx + ry * dy) / (len * len);
		const t = Math.min(Math.max(raw, 0), 1, (maxAlongM - along[i]) / len);
		const d = Math.hypot(xs[i] + t * dx - x, ys[i] + t * dy - y);
		if (best !== null && !(d < best.distM)) continue;
		const cross = dx * ry - dy * rx;
		const pastEnd = (i === 0 && raw < 0) || (i === xs.length - 2 && raw > 1);
		best = { distM: d, alongM: along[i] + t * len, offsetM: cross > 0 ? -d : d, segment: i, pastEnd };
	}
	return best;
}

function pointAt(pl: PlaneLine, alongM: number): { x: number; y: number; dx: number; dy: number } {
	const { xs, ys, along } = pl;
	let i = 0;
	while (i + 2 < xs.length && along[i + 1] <= alongM) i++;
	const len = along[i + 1] - along[i];
	const t = len > 0 ? Math.min(Math.max((alongM - along[i]) / len, 0), 1) : 0;
	const dx = xs[i + 1] - xs[i];
	const dy = ys[i + 1] - ys[i];
	return { x: xs[i] + t * dx, y: ys[i] + t * dy, dx, dy };
}

/**
 * For each station, the station it folds onto (itself when none) and the sign
 * its offsets take there. A station folds when the midpoint of its stretch lies
 * within FOLD_M of the line further back than one station and half the fold
 * distance: on a line that does not revisit its ground that part is too far
 * away to fold onto, while the first stretch back from a turnaround, whose
 * midpoint sits half a station past the outbound ground, does fold. The sign
 * is negative when the earlier stretch is drawn the opposite way. The midpoint
 * rather than the start, so a stretch whose ground ends exactly on an earlier
 * station boundary is not sent to either neighbour by rounding.
 */
function foldStations(pl: PlaneLine, count: number): { to: Int32Array; sign: Int8Array } {
	const to = new Int32Array(count);
	const sign = new Int8Array(count);
	for (let k = 0; k < count; k++) {
		to[k] = k;
		sign[k] = 1;
		const midM = k * STATION_M + STATION_M / 2;
		const p = pointAt(pl, midM);
		const earlier = project(pl, p.x, p.y, midM - STATION_M - FOLD_M / 2);
		if (earlier === null || earlier.distM > FOLD_M) continue;
		const root = Math.min(Math.floor(earlier.alongM / STATION_M), count - 1);
		const segDx = pl.xs[earlier.segment + 1] - pl.xs[earlier.segment];
		const segDy = pl.ys[earlier.segment + 1] - pl.ys[earlier.segment];
		const same = p.dx * segDx + p.dy * segDy >= 0 ? 1 : -1;
		to[k] = to[root];
		sign[k] = same * sign[root];
	}
	return { to, sign };
}

function quantile(sorted: readonly number[], q: number): number {
	const pos = q * (sorted.length - 1);
	const lo = Math.floor(pos);
	const hi = Math.ceil(pos);
	return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - lo);
}

/**
 * The survey of one course line over the tracks recorded on it. One track per
 * runner: a second track under a runner id already seen is ignored. Returns a
 * row per station of the folded line, from the line's start to its end, with
 * `runners: 0` and null offsets where no kept fix landed; a station folded onto
 * an earlier one has no row of its own.
 */
export function surveyCourseLine(line: readonly CourseLinePosition[], tracks: readonly SurveyTrack[]): SurveyStation[] {
	const pl = planeLine(line);
	if (pl === null) return [];
	const lengthM = pl.along[pl.along.length - 1];
	const count = Math.max(1, Math.ceil(lengthM / STATION_M - 1e-6));
	const fold = foldStations(pl, count);
	const origin = { lat: line[0][1], lng: line[0][0] };

	const sums: Map<string, { sum: number; n: number }>[] = Array.from({ length: count }, () => new Map());
	const seen = new Set<string>();
	for (const track of tracks) {
		if (seen.has(track.runner_id)) continue;
		seen.add(track.runner_id);
		for (const fix of track.fixes) {
			if (!Number.isFinite(fix.lat) || !Number.isFinite(fix.lng)) continue;
			if (typeof fix.accuracy_m === 'number' && fix.accuracy_m > MAX_ACCURACY_M) continue;
			const q = planeXY(origin, fix);
			const hit = project(pl, q.x, q.y);
			if (hit === null || hit.pastEnd || hit.distM > MAX_OFFSET_M) continue;
			const k = Math.min(Math.floor(hit.alongM / STATION_M), count - 1);
			const station = fold.to[k];
			const offset = hit.offsetM * fold.sign[k];
			const acc = sums[station].get(track.runner_id);
			if (acc) {
				acc.sum += offset;
				acc.n += 1;
			} else {
				sums[station].set(track.runner_id, { sum: offset, n: 1 });
			}
		}
	}

	const rows: SurveyStation[] = [];
	for (let k = 0; k < count; k++) {
		if (fold.to[k] !== k) continue;
		const byRunner = sums[k];
		if (byRunner.size === 0) {
			rows.push({ station_m: k * STATION_M, runners: 0, median_offset_m: null, iqr_m: null });
			continue;
		}
		const means = [...byRunner.values()].map((a) => a.sum / a.n).sort((a, b) => a - b);
		rows.push({
			station_m: k * STATION_M,
			runners: means.length,
			median_offset_m: quantile(means, 0.5),
			iqr_m: quantile(means, 0.75) - quantile(means, 0.25),
		});
	}
	return rows;
}
