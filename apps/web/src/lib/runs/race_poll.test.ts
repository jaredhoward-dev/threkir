import { test } from 'node:test';
import assert from 'node:assert/strict';

import { landRead, ReadOrder } from './change_reads';
import { LIVE_STALE_AFTER_MS } from './live_freshness';
import {
	BoardPace,
	LIVE_BOARD_POLL_MS,
	LIVE_BOARD_QUIET_POLL_MS,
	LIVE_BOARD_RUN_POLL_MS,
	RACE_POLL_LIMIT_MS,
	pollInTurn,
	racePollDelay,
	raceRearmMs,
	raceRowPace,
	RACE_ROW_IDLE_POLL_MS,
	RACE_ROW_POLL_MS,
	startRacePoll,
	type RacePollDeps
} from './race_poll';

const settle = () => new Promise((r) => setImmediate(r));

function harness(opts: { hidden?: boolean; freshAt?: () => number; lastMs?: number; lastTries?: number; baseMs?: () => number } = {}) {
	let now = 1_000_000;
	let id = 0;
	const timers = new Map<number, { at: number; fn: () => void }>();
	const listeners = new Set<() => void>();
	const doc = {
		visibilityState: opts.hidden ? 'hidden' : 'visible',
		addEventListener: (_: 'visibilitychange', fn: () => void) => listeners.add(fn),
		removeEventListener: (_: 'visibilitychange', fn: () => void) => listeners.delete(fn)
	};
	const deps: RacePollDeps = {
		setTimeout: (fn, ms) => {
			timers.set(++id, { at: now + ms, fn });
			return id;
		},
		clearTimeout: (h) => timers.delete(h as number),
		now: () => now,
		random: () => 0,
		doc
	};
	const asks: { resolve: (v: string) => void; reject: (e: unknown) => void }[] = [];
	const applied: string[] = [];
	const failed: number[] = [];
	const ends: number[] = [];
	const stop = startRacePoll<string>(
		{
			baseMs: opts.baseMs ?? 1_000,
			capMs: 4_000,
			freshAt: opts.freshAt,
			lastMs: opts.lastMs,
			lastTries: opts.lastTries,
			onEnd: () => ends.push(applied.length + failed.length),
			ask: () => new Promise((resolve, reject) => asks.push({ resolve, reject })),
			apply: (v) => applied.push(v),
			onFail: (n) => failed.push(n)
		},
		deps
	);
	return {
		asks,
		applied,
		failed,
		ends,
		timers,
		listeners,
		stop,
		now: () => now,
		advance(ms: number) {
			const end = now + ms;
			for (;;) {
				const due = [...timers].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
				if (!due) break;
				timers.delete(due[0]);
				now = due[1].at;
				due[1].fn();
			}
			now = end;
		},
		show(state: 'visible' | 'hidden') {
			doc.visibilityState = state;
			listeners.forEach((fn) => fn());
		}
	};
}

test('the delay doubles with each failure up to the cap, and spreads viewers by up to a quarter', () => {
	assert.deepEqual([0, 1, 2, 9].map((n) => racePollDelay(30_000, 120_000, n, 0)), [30_000, 60_000, 120_000, 120_000]);
	assert.equal(racePollDelay(30_000, 120_000, 0, 1), 37_500);
});

test('a board read on the slowest beat is not yet old enough to mark a runner delayed', () => {
	assert.ok(racePollDelay(LIVE_BOARD_POLL_MS, LIVE_BOARD_POLL_MS, 0, 1) < LIVE_STALE_AFTER_MS / 2);
});

test('a running board is asked for every 5 to 7.5 seconds', () => {
	const wait = (random: number) => racePollDelay(LIVE_BOARD_RUN_POLL_MS, LIVE_BOARD_POLL_MS, 0, random);
	assert.ok(wait(0) >= 5_000);
	assert.ok(wait(1) <= 7_500);
	assert.equal(racePollDelay(LIVE_BOARD_RUN_POLL_MS, LIVE_BOARD_POLL_MS, 9, 0), LIVE_BOARD_POLL_MS);
});

const pingAt = (user_id: string, at: string) => ({ user_id, at });

test('the board slows only once no ping has come for as long as marks a runner delayed', () => {
	const pace = new BoardPace(0);
	assert.equal(pace.baseMs(LIVE_STALE_AFTER_MS - 1), LIVE_BOARD_RUN_POLL_MS, 'an empty board at the start is watched closely');
	assert.equal(pace.baseMs(LIVE_STALE_AFTER_MS), LIVE_BOARD_QUIET_POLL_MS);

	pace.saw([pingAt('a', 't1'), pingAt('b', 't1')], 100_000);
	pace.saw([pingAt('b', 't1'), pingAt('a', 't1')], 150_000);
	assert.equal(pace.baseMs(189_999), LIVE_BOARD_RUN_POLL_MS);
	assert.equal(pace.baseMs(190_000), LIVE_BOARD_QUIET_POLL_MS, 'the same rows in another order are not news');

	pace.saw([pingAt('a', 't1'), pingAt('b', 't2')], 200_000);
	assert.equal(pace.baseMs(200_001), LIVE_BOARD_RUN_POLL_MS, 'one runner is enough');
	pace.saw([pingAt('b', 't2')], 280_000);
	assert.equal(pace.baseMs(290_000), LIVE_BOARD_QUIET_POLL_MS, 'a runner taken off the board is not a ping');
	pace.saw([pingAt('b', 't2'), pingAt('c', 't0')], 300_000);
	assert.equal(pace.baseMs(300_000), LIVE_BOARD_RUN_POLL_MS, 'an old clock on a new runner still counts');
});

test('a runner who moves again is on the board by about their second ping, and not yet marked delayed', () => {
	const slowest = racePollDelay(LIVE_BOARD_QUIET_POLL_MS, LIVE_BOARD_POLL_MS, 0, 1);
	assert.ok(slowest < 20_000);
	assert.ok(slowest + RACE_POLL_LIMIT_MS < LIVE_STALE_AFTER_MS);
});

test('a pace that changes is used from the next wait', async () => {
	let base = 1_000;
	const h = harness({ baseMs: () => base });
	h.advance(1_000);
	base = 3_000;
	h.asks[0].resolve('a');
	await settle();
	h.advance(2_999);
	assert.equal(h.asks.length, 1);
	h.advance(1);
	assert.equal(h.asks.length, 2);
	base = 1_000;
	h.asks[1].resolve('b');
	await settle();
	h.advance(1_000);
	assert.equal(h.asks.length, 3);
});

test('a cancelled race is read until two hours after its start, and not after', () => {
	const start = Date.UTC(2026, 5, 20, 8);
	const iso = new Date(start).toISOString();
	const hour = 3_600_000;
	assert.equal(raceRearmMs(iso, start - hour), 3 * hour);
	assert.equal(raceRearmMs(iso, start + 2 * hour), 0);
	assert.equal(raceRearmMs(iso, start + 9 * hour), 0);
	assert.equal(raceRearmMs('not a date', start), 0);
});

test('it asks one question at a time, and again one period after the answer', async () => {
	const h = harness();
	h.advance(1_000);
	assert.equal(h.asks.length, 1);
	h.advance(5_000);
	assert.equal(h.asks.length, 1, 'no second ask over one still open');
	h.asks[0].resolve('a');
	await settle();
	assert.deepEqual(h.applied, ['a']);
	h.advance(999);
	assert.equal(h.asks.length, 1);
	h.advance(1);
	assert.equal(h.asks.length, 2);
});

test('failures back off and are counted, and one good answer resets both', async () => {
	const h = harness();
	h.advance(1_000);
	h.asks[0].reject(new Error('x'));
	await settle();
	h.advance(1_999);
	assert.equal(h.asks.length, 1);
	h.advance(1);
	h.asks[1].reject(new Error('x'));
	await settle();
	assert.deepEqual(h.failed, [1, 2]);
	h.advance(4_000);
	h.asks[2].resolve('back');
	await settle();
	h.advance(1_000);
	h.asks[3].reject(new Error('x'));
	await settle();
	assert.deepEqual(h.failed, [1, 2, 1]);
});

test('an ask that never settles is a failure, and its answer cannot land over a later one', async () => {
	const h = harness();
	h.advance(1_000);
	h.advance(RACE_POLL_LIMIT_MS);
	assert.deepEqual(h.failed, [1]);
	h.advance(2_000);
	assert.equal(h.asks.length, 2);
	h.asks[1].resolve('new');
	await settle();
	h.asks[0].resolve('old');
	await settle();
	assert.deepEqual(h.applied, ['new']);
});

test('an answer past the limit still counts while nothing newer was asked, and fails once', async () => {
	const h = harness();
	h.advance(1_000);
	h.advance(RACE_POLL_LIMIT_MS);
	h.asks[0].resolve('late');
	await settle();
	assert.deepEqual(h.applied, ['late']);
	h.advance(1_000);
	h.advance(RACE_POLL_LIMIT_MS);
	h.asks[1].reject(new Error('late too'));
	await settle();
	assert.deepEqual(h.failed, [1, 1]);
});

test('a hidden tab asks nothing and catches up at once when shown', async () => {
	const h = harness({ hidden: true });
	h.advance(60_000);
	assert.equal(h.asks.length, 0);
	h.show('visible');
	assert.equal(h.asks.length, 1);
	h.show('hidden');
	h.show('visible');
	assert.equal(h.asks.length, 1, 'the open ask is the catch-up');
	h.show('hidden');
	h.asks[0].resolve('a');
	await settle();
	assert.deepEqual(h.applied, ['a']);
	assert.equal(h.timers.size, 0);
});

test('a board another path just read is left alone until it is a period old', () => {
	let read = 0;
	const h = harness({ freshAt: () => read });
	read = h.now() + 700;
	h.advance(1_000);
	assert.equal(h.asks.length, 0);
	h.advance(699);
	assert.equal(h.asks.length, 0);
	h.advance(1);
	assert.equal(h.asks.length, 1);
});

test('a bounded poll ends with the first answer past its limit, and says so once', async () => {
	const h = harness({ lastMs: 2_500 });
	for (const [i, answer] of ['a', 'b', 'c'].entries()) {
		h.advance(1_000);
		h.asks[i].resolve(answer);
		await settle();
	}
	assert.deepEqual(h.applied, ['a', 'b', 'c'], 'the last answer still counts');
	assert.deepEqual(h.ends, [3], 'told after the answer is drawn');
	h.show('hidden');
	h.show('visible');
	h.advance(60_000);
	assert.equal(h.asks.length, 3);
	assert.equal(h.ends.length, 1);
	assert.equal(h.timers.size + h.listeners.size, 0);
});

test('a bounded poll whose last ask fails tells the failure and the end', async () => {
	const h = harness({ lastMs: 500 });
	h.advance(1_000);
	h.asks[0].reject(new Error('x'));
	await settle();
	assert.deepEqual(h.failed, [1]);
	assert.deepEqual(h.ends, [1]);
	assert.equal(h.timers.size, 0);
});

test('a last ask that fails is made again, a bounded number of times, and then the end is told', async () => {
	const h = harness({ lastMs: 500, lastTries: 2 });
	h.advance(1_000);
	h.asks[0].reject(new Error('x'));
	await settle();
	assert.deepEqual([h.failed, h.ends], [[1], []], 'the failure is told, and the poll goes on');
	h.advance(1_999);
	assert.equal(h.asks.length, 1, 'at the backoff of any failed ask');
	h.advance(1);
	h.asks[1].reject(new Error('x'));
	await settle();
	h.advance(4_000);
	assert.equal(h.asks.length, 3);
	assert.deepEqual(h.ends, []);
	h.asks[2].reject(new Error('x'));
	await settle();
	assert.deepEqual([h.failed, h.ends], [[1, 2, 3], [3]]);
	h.advance(60_000);
	assert.equal(h.asks.length, 3);
	assert.equal(h.timers.size + h.listeners.size, 0);
});

test('a last ask made again and answered ends the poll there', async () => {
	const h = harness({ lastMs: 500, lastTries: 3 });
	h.advance(1_000);
	h.asks[0].reject(new Error('x'));
	await settle();
	h.advance(2_000);
	h.asks[1].resolve('a');
	await settle();
	assert.deepEqual([h.applied, h.ends], [['a'], [2]]);
	h.advance(60_000);
	assert.equal(h.asks.length, 2);
});

test('failures before the last ask use none of its tries', async () => {
	const h = harness({ lastMs: 6_000, lastTries: 1 });
	for (const [i, ms] of [1_000, 2_000, 4_000].entries()) {
		h.advance(ms);
		h.asks[i].reject(new Error('x'));
		await settle();
	}
	assert.deepEqual(h.ends, [], 'the third ask, seven seconds in, is the last');
	h.advance(4_000);
	h.asks[3].reject(new Error('x'));
	await settle();
	assert.deepEqual(h.ends, [4]);
});

test('a tab shown again after the limit asks once before the poll ends', async () => {
	const h = harness({ hidden: true, lastMs: 500 });
	h.advance(60_000);
	assert.equal(h.ends.length, 0);
	h.show('visible');
	assert.equal(h.asks.length, 1);
	h.asks[0].resolve('a');
	await settle();
	assert.deepEqual(h.applied, ['a']);
	assert.equal(h.ends.length, 1);
});

test('after teardown nothing is asked, applied or told', async () => {
	const h = harness();
	h.advance(1_000);
	h.stop();
	h.asks[0].resolve('a');
	await settle();
	h.advance(60_000);
	assert.equal(h.asks.length, 1);
	assert.deepEqual([h.applied, h.failed], [[], []]);
	assert.equal(h.timers.size + h.listeners.size, 0);
});

test('the race row is asked for quickly only while it is about to change', () => {
	const start = '2026-12-27T12:00:00Z';
	const at = (h: number) => new Date(start).getTime() + h * 3_600_000;
	const pace = (status: 'armed' | 'running' | null, hostGo: boolean, h: number) =>
		raceRowPace({ status, hostGo, start }, at(h));
	assert.equal(pace(null, true, -72).baseMs, RACE_ROW_IDLE_POLL_MS);
	assert.equal(pace(null, true, -72).forMs, 70 * 3_600_000);
	assert.equal(pace(null, true, -2).baseMs, RACE_ROW_POLL_MS);
	assert.equal(pace(null, true, -2).forMs, 4 * 3_600_000);
	assert.equal(pace(null, true, 2).baseMs, RACE_ROW_IDLE_POLL_MS);
	assert.equal(pace(null, true, 2).forMs, undefined);
	assert.equal(pace('armed', false, -20).baseMs, RACE_ROW_IDLE_POLL_MS);
	assert.equal(pace('armed', true, -20).baseMs, RACE_ROW_POLL_MS);
	assert.equal(pace('running', false, 30).baseMs, RACE_ROW_POLL_MS);
	assert.equal(raceRowPace({ status: null, hostGo: true, start: 'x' }, 0).baseMs, RACE_ROW_POLL_MS);
});

/// The event page's results as its poll and its reloads write them: a reload
/// takes its turn when it begins and writes only if that turn still lands.
function resultsPage() {
	let now = 0;
	let id = 0;
	const timers = new Map<number, { at: number; fn: () => void }>();
	const order = new ReadOrder();
	const page = { rows: 'first', stale: false, failed: false };
	const asks: { resolve: (rows: string) => void; reject: (e: unknown) => void }[] = [];
	const stop = startRacePoll<string>(
		{
			baseMs: 1_000,
			capMs: 4_000,
			...pollInTurn<string>(order, {
				ask: () => new Promise((resolve, reject) => asks.push({ resolve, reject })),
				apply: (rows, turn) => {
					if (!turn.lands('results')) return;
					if (turn.clears('results')) page.stale = false;
					page.rows = rows;
					page.failed = false;
				},
				onFail: (_, __, turn) => {
					if (turn.fails('results')) page.stale = true;
				}
			})
		},
		{
			setTimeout: (fn, ms) => {
				timers.set(++id, { at: now + ms, fn });
				return id;
			},
			clearTimeout: (h) => timers.delete(h as number),
			now: () => now,
			random: () => 0,
			doc: null
		}
	);
	return {
		page,
		asks,
		stop,
		advance(ms: number) {
			const end = now + ms;
			for (;;) {
				const due = [...timers].filter(([, t]) => t.at <= end).sort((a, b) => a[1].at - b[1].at)[0];
				if (!due) break;
				timers.delete(due[0]);
				now = due[1].at;
				due[1].fn();
			}
			now = end;
		},
		beginReload() {
			const turn = order.begin();
			return (rows: string | null) =>
				landRead(order.at(turn), 'results', rows === null ? null : { value: rows }, {
					read: (value) => {
						page.rows = value;
						page.failed = false;
					},
					clear: () => (page.stale = false),
					failed: () => (page.failed = true)
				});
		}
	};
}

test('a reload that began before a failed ask does not clear the failure when it lands after it', async () => {
	const p = resultsPage();
	const reloadLands = p.beginReload();
	p.advance(1_000);
	p.asks[0].reject(new Error('offline'));
	await settle();
	assert.equal(p.page.stale, true);
	reloadLands('older');
	assert.deepEqual(p.page, { rows: 'older', stale: true, failed: false }, 'its rows go up under the message');
	p.beginReload()('newer');
	assert.deepEqual(p.page, { rows: 'newer', stale: false, failed: false }, 'a reload begun after the failure clears it');
	p.stop();
});

test('a reload that began before an ask does not put its rows back over the answer', async () => {
	const p = resultsPage();
	const reloadLands = p.beginReload();
	p.advance(1_000);
	p.asks[0].resolve('polled');
	await settle();
	reloadLands('older');
	assert.deepEqual(p.page, { rows: 'polled', stale: false, failed: false });
	p.stop();
});

test('a reload that failed does not drop the rows of an ask that began before it', async () => {
	const p = resultsPage();
	p.advance(1_000);
	assert.equal(p.beginReload()(null), 'failed');
	assert.equal(p.page.failed, true);
	p.asks[0].resolve('polled');
	await settle();
	assert.deepEqual(p.page, { rows: 'polled', stale: false, failed: false });
	p.stop();
});

test('an ask answered or failed after a later reload landed changes nothing', async () => {
	const p = resultsPage();
	p.advance(1_000);
	p.beginReload()('reloaded');
	p.asks[0].resolve('polled');
	await settle();
	assert.deepEqual(p.page, { rows: 'reloaded', stale: false, failed: false });

	p.advance(1_000);
	p.beginReload()('reloaded again');
	p.asks[1].reject(new Error('offline'));
	await settle();
	assert.deepEqual(p.page, { rows: 'reloaded again', stale: false, failed: false });
	p.stop();
});

test('an ask that ran out of time fails in its own turn, and its late answer still lands', async () => {
	const p = resultsPage();
	const reloadLands = p.beginReload();
	p.advance(1_000);
	p.advance(RACE_POLL_LIMIT_MS);
	assert.equal(p.page.stale, true);
	reloadLands('older');
	assert.deepEqual(p.page, { rows: 'older', stale: true, failed: false });
	p.asks[0].resolve('late');
	await settle();
	assert.deepEqual(p.page, { rows: 'late', stale: false, failed: false });
	p.stop();
});
