import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
	mergeBoard,
	NO_BOARD_MARK,
	RACE_BOARD_WHOLE_MS,
	RACE_CHANGES_OVERLAP_MS,
	readBoard,
	type BoardChanges,
	type BoardMark
} from './race_board';

type Ping = { user_id: string; at: string; distance_m: number; elapsed_s: number };
const ping = (user_id: string, at: string, distance_m: number): Ping => ({
	user_id,
	at: `2026-07-04T12:00:${at}+00:00`,
	distance_m,
	elapsed_s: 60
});

test('a change moves its runner, adds a new one, and leaves the rest', () => {
	const held = [ping('a', '10', 300), ping('b', '10', 200)];
	const board = mergeBoard(held, [ping('b', '20', 400), ping('c', '20', 100)]);
	assert.deepEqual(
		board.map((p) => [p.user_id, p.distance_m]),
		[
			['b', 400],
			['a', 300],
			['c', 100]
		]
	);
	assert.deepEqual(held.map((p) => p.distance_m), [300, 200], 'the board on screen is not edited in place');
});

test('a late ping, and one sent twice, move nobody', () => {
	const held = [ping('a', '20', 300)];
	assert.equal(mergeBoard(held, [ping('a', '10', 250)]), held);
	assert.equal(mergeBoard(held, [ping('a', '20', 300)]), held);
	assert.equal(mergeBoard(held, []), held);
});

test('pings of one second are told apart by their fraction', () => {
	const whole = ping('a', '20', 300);
	const later = ping('a', '20.000482', 310);
	const latest = ping('a', '20.5', 320);
	assert.equal(mergeBoard([whole], [later])[0], later);
	assert.equal(mergeBoard([later], [latest])[0], latest);
	const held = [latest];
	assert.equal(mergeBoard(held, [later]), held);
});

const AS_OF = Date.parse('2026-07-04T12:00:00.000Z');

/// A board read against a server of its own: what it was asked, in order.
function server(answer: {
	whole?: () => Ping[];
	changes?: (since: string | null) => BoardChanges<Ping> | undefined;
}) {
	const asked: string[] = [];
	let held: Ping[] = [];
	return {
		asked,
		hold: (rows: Ping[]) => (held = rows),
		read: (mark: BoardMark, now: number, running = true) =>
			readBoard<Ping>({
				held: () => held,
				mark,
				running,
				now: () => now,
				whole: async () => {
					asked.push('whole');
					return answer.whole?.() ?? [];
				},
				changes: async (since) => {
					asked.push(since ?? 'as of');
					return answer.changes
						? answer.changes(since)
						: { as_of: new Date(AS_OF).toISOString(), pings: since ? [] : null };
				}
			})
	};
}

test('the time to go on from is taken before the board is read whole', async () => {
	const s = server({ whole: () => [ping('a', '10', 1)] });
	const { board, mark } = await s.read(NO_BOARD_MARK, 5_000);
	assert.deepEqual(s.asked, ['as of', 'whole']);
	assert.equal(board.length, 1);
	assert.deepEqual(mark, { asOf: '2026-07-04T12:00:00.000Z', wholeAt: 5_000, wholeOnly: false });
});

test('the next read asks for what came since, going back over the overlap', async () => {
	const next = '2026-07-04T12:00:07.123456+00:00';
	const s = server({ changes: () => ({ as_of: next, pings: [ping('a', '06', 50)] }) });
	s.hold([ping('a', '01', 10), ping('b', '01', 20)]);
	const mark = { asOf: '2026-07-04T12:00:00.500482+00:00', wholeAt: 1_000, wholeOnly: false };
	const got = await s.read(mark, 8_000);
	assert.deepEqual(s.asked, [new Date(AS_OF + 500 - RACE_CHANGES_OVERLAP_MS).toISOString()]);
	assert.deepEqual(got.board.map((p) => p.user_id), ['a', 'b']);
	assert.deepEqual(got.mark, { ...mark, asOf: next }, 'the whole read is not put off by it');
});

test('the board is read whole again after its time, and after the clock was set back', async () => {
	const mark = { asOf: new Date(AS_OF).toISOString(), wholeAt: 100_000, wholeOnly: false };
	for (const now of [100_000 + RACE_BOARD_WHOLE_MS, 99_999]) {
		const s = server({ whole: () => [] });
		s.hold([ping('gone', '01', 10)]);
		const { board } = await s.read(mark, now);
		assert.deepEqual(s.asked, ['as of', 'whole']);
		assert.deepEqual(board, [], 'a runner whose pings were removed leaves the board');
	}
});

test('a time the server will not go on from is a whole read', async () => {
	const s = server({ changes: () => ({ as_of: 'later', pings: null }), whole: () => [ping('a', '10', 1)] });
	const { board, mark } = await s.read({ asOf: new Date(AS_OF).toISOString(), wholeAt: 0, wholeOnly: false }, 5_000);
	assert.deepEqual(s.asked.slice(1), ['whole']);
	assert.equal(board.length, 1);
	assert.equal(mark.asOf, 'later');
});

test('a database without the read is asked for it once', async () => {
	const s = server({ changes: () => undefined });
	const first = await s.read(NO_BOARD_MARK, 0);
	const second = await s.read(first.mark, 6_000);
	assert.deepEqual(s.asked, ['as of', 'whole', 'whole']);
	assert.equal(second.mark.wholeOnly, true);
});

test('a failed read of changes is a whole read, and a failed whole read is a failure', async (t) => {
	t.mock.method(console, 'warn', () => {});
	const refuse = () => {
		throw new Error('timeout');
	};
	const mark = { asOf: new Date(AS_OF).toISOString(), wholeAt: 0, wholeOnly: false };
	const s = server({ changes: refuse, whole: () => [ping('a', '10', 1)] });
	const got = await s.read(mark, 5_000);
	assert.equal(got.board.length, 1);
	assert.deepEqual(got.mark, { asOf: null, wholeAt: 5_000, wholeOnly: false });
	await assert.rejects(server({ changes: refuse, whole: refuse }).read(mark, 5_000));
});

test('a race that takes no pings is read whole, and asked nothing else', async () => {
	const s = server({});
	await s.read({ asOf: new Date(AS_OF).toISOString(), wholeAt: 0, wholeOnly: false }, 5_000, false);
	assert.deepEqual(s.asked, ['whole']);
});
