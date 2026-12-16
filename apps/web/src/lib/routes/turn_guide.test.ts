// Twin of `apps/mobile_android/test/turn_guide_test.dart`.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { RouteFollower, RouteLine } from './route_follow';
import { SPUR, SQUARE, TIGHT_TURNS, reversed, toPoint, walk, type Xy } from './route_follow_fixture';
import { generateTurnCues } from './turn_cues';
import { TurnGuide, type UpcomingTurn } from './turn_guide';

interface Told {
	ranM: number;
	turn: UpcomingTurn | null;
}

function told(line: Xy[], path: Xy[], stepM = 5): Told[] {
	const points = line.map(toPoint);
	const route = RouteLine.of(points)!;
	const follower = new RouteFollower(route);
	const guide = new TurnGuide(route, generateTurnCues(points));
	const run = walk(path, { stepM });
	return run.fixes.map((f, i) => ({
		ranM: run.ran[i],
		turn: guide.update(follower.update(toPoint(f))!, toPoint(f)),
	}));
}

const at = (rows: Told[], ranM: number) => rows.find((r) => r.ranM >= ranM)!.turn;

/** The side each corner of `path` really is, for a runner on it. */
function corners(path: Xy[]): { ranM: number; side: string }[] {
	const out: { ranM: number; side: string }[] = [];
	let ranM = 0;
	for (let i = 1; i < path.length - 1; i++) {
		const [ax, ay] = [path[i][0] - path[i - 1][0], path[i][1] - path[i - 1][1]];
		const [bx, by] = [path[i + 1][0] - path[i][0], path[i + 1][1] - path[i][1]];
		ranM += Math.hypot(ax, ay);
		const deg = (Math.atan2(ax * by - ay * bx, ax * bx + ay * by) * 180) / Math.PI;
		if (Math.abs(deg) < 30) continue;
		out.push({ ranM, side: Math.abs(deg) >= 150 ? 'uturn' : deg > 0 ? 'left' : 'right' });
	}
	return out;
}

for (const [name, line] of [
	['a loop', SQUARE],
	['a loop with a doubled-back spur', SPUR],
	['close turns', TIGHT_TURNS],
] as [string, Xy[]][]) {
	for (const path of [line, reversed(line)]) {
		test(`${name}, ${path === line ? 'as drawn' : 'reversed'}: every corner is named as the runner meets it`, () => {
			const rows = told(line, path);
			for (const { ranM, side } of corners(path)) {
				const turn = at(rows, ranM - 10);
				assert.ok(turn, `nothing 10 m before the corner at ${ranM} m`);
				assert.equal(turn.direction, side, `corner at ${ranM} m`);
				assert.ok(turn.distanceM <= 12, `corner at ${ranM} m: ${turn.distanceM} m ahead`);
			}
		});
	}
}

test('a passed turn is dropped at once and the next is due', () => {
	const rows = told(TIGHT_TURNS, TIGHT_TURNS, 1);
	assert.deepEqual(
		[895, 901, 918, 932].map((m) => [at(rows, m)!.direction, at(rows, m)!.then]),
		[['left', 'left'], ['left', 'right'], ['right', null], ['right', null]],
	);
	assert.ok(Math.abs(at(rows, 901)!.distanceM - 16) < 1);
});

test('a runner coming back to a missed turn is told the side from where they are', () => {
	const line: Xy[] = [[0, 0], [1000, 0], [1000, 1000]];
	const rows = told(line, [[0, 0], [1200, 0], [1000, 0], [1000, 400]]);
	assert.equal(at(rows, 990)!.direction, 'left');
	assert.equal(at(rows, 1100), null, 'running away from it');
	const back = at(rows, 1300)!;
	assert.equal(back.returning, true);
	assert.equal(back.direction, 'right');
	assert.ok(Math.abs(back.distanceM - 100) < 2);
	assert.equal(at(rows, 1500), null, 'taken');
});

test('coming back beside the route needs no turn when the line carries straight on', () => {
	const line: Xy[] = [[0, 0], [1000, 0], [1000, 1000]];
	const rows = told(line, [[0, 0], [1000, 0], [1000, -200], [1000, 400]]);
	assert.equal(at(rows, 1350), null);
});

test('nothing is due until the route is joined, off it, or after its end', () => {
	const line: Xy[] = [[0, 0], [1000, 0], [1000, 1000]];
	const rows = told(line, [[0, 300], [0, 0], [500, 0], [500, -200], [500, 0], [1000, 0], [1000, 1000], [1000, 1300]]);
	assert.equal(at(rows, 100), null);
	assert.equal(at(rows, 600)!.direction, 'left');
	assert.equal(at(rows, 900), null);
	assert.equal(at(rows, 2300), null);
	assert.equal(at(rows, 2500), null);
});

test('a second lap gets its turns again, and the finish names none far off', () => {
	const rows = told(SQUARE, [...SQUARE, ...SQUARE.slice(1)]);
	assert.equal(at(rows, 5050), null);
	assert.equal(at(rows, 5200)!.direction, 'left');
	assert.ok(Math.abs(at(rows, 5200)!.distanceM - 1050) < 6);
});
