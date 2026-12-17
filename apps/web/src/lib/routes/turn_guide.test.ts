// Twin of `apps/mobile_android/test/turn_guide_test.dart`.

import { test } from 'node:test';
import assert from 'node:assert/strict';

import { RouteFollower, RouteLine } from './route_follow';
import { SPUR, SQUARE, STAGGER, STAGGER_DRIFT, TIGHT_TURNS, reversed, toPoint, walk, type Xy } from './route_follow_fixture';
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
	assert.deepEqual(
		[895, 901, 918].map((m) => Math.round(at(rows, m)!.thenDistanceM ?? -1)),
		[17, 14, -1],
	);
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

test('poor fixes beside a corner that is taken neither hide the turn nor call it missed', () => {
	const rows = told(STAGGER, STAGGER_DRIFT);
	assert.ok(rows.every((r) => r.turn?.returning !== true));
	const left = rows.filter((r) => r.turn?.direction === 'left');
	assert.ok(left.length > 0 && left.at(-1)!.turn!.distanceM <= 5, 'counted down to the corner');
	const right = rows.filter((r) => r.turn?.direction === 'right');
	assert.ok(right.length > 0 && right[0].turn!.distanceM >= 50, 'the second is next once the first is taken');
	assert.ok(right.at(-1)!.turn!.distanceM <= 30, 'until the drifting match passes it');
	const last = rows.indexOf(right.at(-1)!);
	const silent = rows.slice(0, last).filter((r) => r.turn === null);
	assert.deepEqual(silent, []);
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
	assert.deepEqual([at(rows, 1000)!.lap, at(rows, 5200)!.lap, at(rows, 6300)!.lap], [1, 2, 2]);
});

test('a slight turn and a U-turn carry their distance like any other', () => {
	const bend = at(told([[0, 0], [500, 0], [900, 280]], [[0, 0], [500, 0], [900, 280]]), 300)!;
	assert.equal(bend.direction, 'slight_left');
	assert.ok(Math.abs(bend.distanceM - 200) < 1);
	const back = at(told([[0, 0], [1000, 0], [0, 0]], [[0, 0], [1000, 0], [0, 0]]), 700)!;
	assert.equal(back.direction, 'uturn');
	assert.ok(Math.abs(back.distanceM - 300) < 1);
});

test('the distance to a turn is worked out when it is asked for, and gone once the turn is passed', () => {
	const points = TIGHT_TURNS.map(toPoint);
	const route = RouteLine.of(points)!;
	const follower = new RouteFollower(route);
	const guide = new TurnGuide(route, generateTurnCues(points));
	const run = walk(TIGHT_TURNS, { stepM: 5 });
	const upTo = (ranM: number) =>
		run.fixes.forEach((f, i) => {
			if (run.ran[i] <= ranM && run.ran[i] > (follower.progress?.alongM ?? -1)) {
				guide.update(follower.update(toPoint(f))!, toPoint(f));
			}
		});
	upTo(800);
	const queued = guide.next!;
	assert.ok(Math.abs(queued.distanceM - 100) < 1);
	upTo(860);
	assert.ok(Math.abs(guide.distanceTo(queued)! - 40) < 1);
	upTo(905);
	assert.equal(guide.distanceTo(queued), null);
	assert.equal(guide.next!.direction, 'left');
});

test('a turn passed under weak GPS is dropped by the distance credited', () => {
	const points = SQUARE.map(toPoint);
	const route = RouteLine.of(points)!;
	const follower = new RouteFollower(route);
	const guide = new TurnGuide(route, generateTurnCues(points));
	let last = toPoint([0, 0]);
	for (const f of walk([[0, 0], [1200, 0]]).fixes) {
		last = toPoint(f);
		guide.update(follower.update(last)!, last);
	}
	assert.ok(Math.abs(guide.next!.distanceM - 50) < 1);
	const ahead = guide.update(follower.credit(100)!, last)!;
	assert.ok(Math.abs(ahead.positionM - 2500) < 1);
	assert.ok(Math.abs(ahead.distanceM - 1200) < 1);
});
