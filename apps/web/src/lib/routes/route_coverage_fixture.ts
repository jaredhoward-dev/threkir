/**
 * Builds `fixtures/route_coverage_cases.json`: made-up routes, finished runs
 * over them, and what `routeCoverage` and `routesTheRunFits` answer. The Dart
 * twin replays the same file, so a change to one copy fails the other.
 *
 * `min`, `max` and `attempt` are written from what the runner truly ran, which
 * the generator knows because it moved them; `route_coverage.test.ts` holds
 * the measure to them. `answer` is the measure's own output.
 */

import { coversRoute, routeCoverage, routesTheRunFits } from './route_coverage';
import { SQUARE, reversed, toPoint, walk, type Xy } from './route_follow_fixture';

const POINT_TO_POINT: Xy[] = [[0, 0], [1000, 0], [1000, 1000], [2000, 1000]];
const OUT_AND_BACK: Xy[] = [[0, 0], [2500, 0], [0, 0]];
/** A second 5 km loop from the same start, sharing the first loop's first leg the other way. */
export const SOUTH_SQUARE: Xy[] = [[0, 0], [0, -1250], [1250, -1250], [1250, 0], [0, 0]];
/** The first loop with its far corner cut off: 4.27 km. */
export const SHORT_SQUARE: Xy[] = [[0, 0], [1250, 0], [1250, 625], [625, 1250], [0, 1250], [0, 0]];

export interface CoverageCase {
	key: string;
	about: string;
	line: Xy[];
	fixes: Xy[];
	/** The share of the route truly run, as bounds the measure must land inside. */
	min: number;
	max: number;
	attempt: boolean;
	reversed: boolean;
	/** [route metres, covered metres, fraction, reversed, both ends reached]. */
	answer: [number, number, number, 0 | 1, 0 | 1];
	/** What `coversRoute` says, which `attempt` must equal. */
	covers: boolean;
}

export interface LinkCase {
	key: string;
	about: string;
	fixes: Xy[];
	runM: number;
	lines: Xy[][];
	/** Indices into `lines` of the routes the run fits, best first. */
	fits: number[];
}

type Spec = Omit<CoverageCase, 'answer' | 'covers'>;

function specs(): Spec[] {
	const run = (path: Xy[], opts?: Parameters<typeof walk>[1]) => walk(path, opts).fixes;
	return [
		{
			key: 'whole_loop',
			about: 'the loop from its start to its finish',
			line: SQUARE,
			fixes: run(SQUARE),
			min: 0.98,
			max: 1,
			attempt: true,
			reversed: false,
		},
		{
			key: 'noisy',
			about: 'the loop with 4 m of GPS noise on every fix',
			line: SQUARE,
			fixes: run(SQUARE, { jitterM: 4, seed: 3 }),
			min: 0.97,
			max: 1,
			attempt: true,
			reversed: false,
		},
		{
			key: 'abandoned',
			about: 'stopped 1.5 km into the 5 km loop',
			line: SQUARE,
			fixes: run([[0, 0], [1250, 0], [1250, 250]]),
			min: 0.28,
			max: 0.31,
			attempt: false,
			reversed: false,
		},
		{
			key: 'late_start',
			about: 'started the watch 500 m into a 3 km route: most of it, and not from its start',
			line: POINT_TO_POINT,
			fixes: run([[500, 0], [1000, 0], [1000, 1000], [2000, 1000]]),
			min: 0.82,
			max: 0.84,
			attempt: false,
			reversed: false,
		},
		{
			key: 'stopped_short',
			about: 'stopped 300 m short of the end of a 3 km route',
			line: POINT_TO_POINT,
			fixes: run([[0, 0], [1000, 0], [1000, 1000], [1700, 1000]]),
			min: 0.89,
			max: 0.91,
			attempt: false,
			reversed: false,
		},
		{
			key: 'ends_within_reach',
			about: 'started the watch 30 m in and stopped it 30 m short',
			line: POINT_TO_POINT,
			fixes: run([[30, 0], [1000, 0], [1000, 1000], [1970, 1000]]),
			min: 0.97,
			max: 0.99,
			attempt: true,
			reversed: false,
		},
		{
			key: 'loop_run_up_stopped',
			about: 'ran the last 300 m of the loop to its start, then 4 km of the lap',
			line: SQUARE,
			fixes: run([[0, 300], [0, 0], [1250, 0], [1250, 1250], [0, 1250], [0, 1000]]),
			min: 0.85,
			max: 0.87,
			attempt: false,
			reversed: false,
		},
		{
			key: 'loop_run_up_stopped_reversed',
			about: 'the same the other way round',
			line: SQUARE,
			fixes: run([[300, 0], [0, 0], [0, 1250], [1250, 1250], [1250, 0], [1000, 0]]),
			min: 0.85,
			max: 0.87,
			attempt: false,
			reversed: true,
		},
		{
			key: 'loop_run_up_whole',
			about: 'ran the last 300 m of the loop to its start, then the whole lap',
			line: SQUARE,
			fixes: run([[0, 300], ...SQUARE]),
			min: 0.98,
			max: 1,
			attempt: true,
			reversed: false,
		},
		{
			key: 'loop_late_start',
			about: 'started the watch 500 m into the loop and stopped at its start',
			line: SQUARE,
			fixes: run([[500, 0], [1250, 0], [1250, 1250], [0, 1250], [0, 0]]),
			min: 0.89,
			max: 0.91,
			attempt: false,
			reversed: false,
		},
		{
			key: 'loop_from_part_way',
			about: 'joined the loop 2 km round and ran one whole lap of it',
			line: SQUARE,
			fixes: run([[1250, 750], [1250, 1250], [0, 1250], [0, 0], [1250, 0], [1250, 750]]),
			min: 0.98,
			max: 1,
			attempt: true,
			reversed: false,
		},
		{
			key: 'very_late_start',
			about: 'started the watch 1.2 km into a 3 km route',
			line: POINT_TO_POINT,
			fixes: run([[1000, 200], [1000, 1000], [2000, 1000]]),
			min: 0.58,
			max: 0.61,
			attempt: false,
			reversed: false,
		},
		{
			key: 'detour',
			about: 'left the loop for a parallel street 150 m away for 500 m, then came back',
			line: SQUARE,
			fixes: run([[0, 0], [400, 0], [400, -150], [900, -150], [900, 0], [1250, 0], [1250, 1250], [0, 1250], [0, 0]]),
			min: 0.88,
			max: 0.92,
			attempt: true,
			reversed: false,
		},
		{
			key: 'cut_corner',
			about: 'cut 1.1 km off the loop across its first corner',
			line: SQUARE,
			fixes: run([[0, 0], [800, 0], [800, 600], [1250, 600], [1250, 1250], [0, 1250], [0, 0]]),
			min: 0.76,
			max: 0.8,
			attempt: true,
			reversed: false,
		},
		{
			key: 'cut_in_half',
			about: 'ran straight across the middle of the loop, skipping half of it',
			line: SQUARE,
			fixes: run([[0, 0], [1250, 0], [1250, 625], [0, 625], [0, 0]]),
			min: 0.48,
			max: 0.52,
			attempt: false,
			reversed: false,
		},
		{
			key: 'reversed_loop',
			about: 'the loop run the other way round',
			line: SQUARE,
			fixes: run(reversed(SQUARE)),
			min: 0.98,
			max: 1,
			attempt: true,
			reversed: true,
		},
		{
			key: 'two_laps',
			about: 'the loop twice round',
			line: SQUARE,
			fixes: run([...SQUARE, ...SQUARE.slice(1)]),
			min: 0.98,
			max: 1,
			attempt: true,
			reversed: false,
		},
		{
			key: 'turned_early',
			about: 'an out-and-back turned round 700 m short of its far end',
			line: OUT_AND_BACK,
			fixes: run([[0, 0], [1800, 0], [0, 0]]),
			min: 0.7,
			max: 0.74,
			attempt: false,
			reversed: false,
		},
		{
			key: 'other_route_nearby',
			about: 'ran a different loop that shares only its first leg with this one, the other way',
			line: SOUTH_SQUARE,
			fixes: run(SQUARE),
			min: 0.23,
			max: 0.27,
			attempt: false,
			reversed: true,
		},
		{
			key: 'crossed_once',
			about: 'crossed the route square on, once',
			line: POINT_TO_POINT,
			fixes: run([[500, -800], [500, 800]]),
			min: 0,
			max: 0.03,
			attempt: false,
			reversed: false,
		},
		{
			key: 'gap_in_fixes',
			about: 'no fixes for 600 m of a straight stretch',
			line: SQUARE,
			fixes: run(SQUARE, { gaps: [[300, 900]] }),
			min: 0.98,
			max: 1,
			attempt: true,
			reversed: false,
		},
		{
			key: 'gap_over_a_skip',
			about: 'no fixes while cutting straight across the loop, 2.5 km of it skipped',
			line: SQUARE,
			fixes: [...run([[0, 0], [1250, 0], [1250, 625]]), ...run([[0, 625], [0, 0]])],
			min: 0.48,
			max: 0.52,
			attempt: false,
			reversed: false,
		},
	];
}

const round1 = (v: number) => Math.round(v * 10) / 10 + 0;
const round4 = (v: number) => Math.round(v * 10000) / 10000 + 0;

export function buildCases(): CoverageCase[] {
	return specs().map((spec) => {
		const c = routeCoverage(spec.line.map(toPoint), spec.fixes.map(toPoint));
		if (c === null) throw new Error(`${spec.key}: nothing to judge`);
		return {
			...spec,
			covers: coversRoute(c),
			answer: [
				round1(c.routeM),
				round1(c.coveredM),
				round4(c.fraction),
				c.reversed ? 1 : 0,
				c.endsReached ? 1 : 0,
			],
		};
	});
}

export function buildLinkCases(): LinkCase[] {
	const link = (key: string, about: string, path: Xy[], lines: Xy[][]): LinkCase => {
		const run = walk(path);
		const runM = run.ran[run.ran.length - 1];
		const candidates = lines.map((line, index) => ({ index, waypoints: line.map(toPoint) }));
		const fits = routesTheRunFits(candidates, run.fixes.map(toPoint), runM).map((c) => c.index);
		return { key, about, fixes: run.fixes, runM, lines, fits };
	};
	return [
		link('one_fits', 'the loop, beside a second loop that only shares its start', SQUARE, [SOUTH_SQUARE, SQUARE]),
		link('two_fit', 'the loop, saved twice: once whole and once with a corner cut off', SQUARE, [SHORT_SQUARE, SQUARE]),
		link('none_fits', 'a run that only crosses the route', [[500, -800], [500, 800]], [
			[[0, 0], [1000, 0], [1000, 1000], [2000, 1000]],
		]),
		link('contains_the_route', 'a 10 km run that goes twice round a 5 km loop', [...SQUARE, ...SQUARE.slice(1)], [SQUARE]),
	];
}

/** The committed file, byte for byte. */
export function fixtureText(): string {
	const lists = Object.entries({ cases: buildCases(), links: buildLinkCases() }).map(
		([name, rows]) =>
			`"${name}": [\n${rows.map((row) => `\t${JSON.stringify(row)}`).join(',\n')}\n]`,
	);
	return `{\n"origin": {"lat":10,"lng":20},\n${lists.join(',\n')}\n}\n`;
}
