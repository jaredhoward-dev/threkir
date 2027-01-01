// Invocation: npx tsx --test src/lib/runs/change_reads.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import {
	CHANGE_READ_LIMIT_MS,
	CHANGE_SETTLE_MS,
	ChangeReads,
	type ChangeReadsOptions,
	landRead,
	ReadOrder,
	readsInTurn,
	ToldAbout
} from './change_reads';

/// A clock moved by hand, and a tab that can be hidden.
function bench(
	options: { gapMs?: number; settleMs?: number } = {},
	wrap: (o: Pick<ChangeReadsOptions, 'read' | 'onFail'>) => Pick<ChangeReadsOptions, 'read' | 'onFail'> = (o) => o
) {
	let now = 0;
	let next = 1;
	const timers = new Map<number, { at: number; fn: () => void }>();
	const listeners = new Set<() => void>();
	const doc = {
		visibilityState: 'visible',
		addEventListener: (_: 'visibilitychange', fn: () => void) => void listeners.add(fn),
		removeEventListener: (_: 'visibilitychange', fn: () => void) => void listeners.delete(fn)
	};
	const asked: { at: number; answer: () => void; fail: (e: unknown) => void }[] = [];
	const failures: unknown[] = [];
	const reads = new ChangeReads(
		{
			...options,
			...wrap({
				read: () => new Promise((answer, fail) => asked.push({ at: now, answer, fail })),
				onFail: (e) => failures.push(e)
			})
		},
		{
			setTimeout: (fn, ms) => {
				timers.set(next, { at: now + ms, fn });
				return next++;
			},
			clearTimeout: (h) => void timers.delete(h as number),
			doc
		}
	);
	const settle = () => new Promise((r) => setImmediate(r));
	return {
		reads,
		asked,
		failures,
		listeners,
		settle,
		async pass(ms: number) {
			const until = now + ms;
			for (;;) {
				const due = [...timers].filter(([, t]) => t.at <= until).sort((a, b) => a[1].at - b[1].at)[0];
				if (!due) break;
				timers.delete(due[0]);
				now = due[1].at;
				due[1].fn();
				await settle();
			}
			now = until;
		},
		show(visible: boolean) {
			doc.visibilityState = visible ? 'visible' : 'hidden';
			for (const fn of [...listeners]) fn();
		}
	};
}

test('changes that arrive together are one read, soon after the first', async () => {
	const b = bench({ gapMs: 5000 });
	b.reads.changed();
	await b.pass(CHANGE_SETTLE_MS - 1);
	b.reads.changed();
	assert.equal(b.asked.length, 0);
	await b.pass(1);
	assert.equal(b.asked.length, 1, 'a later change must not put the read off');
});

test('a steady stream is read once in each gap, and its last change is read', async () => {
	const b = bench({ gapMs: 5000 });
	for (let i = 0; i < 100; i++) {
		b.reads.changed();
		await b.pass(100);
		b.asked.at(-1)?.answer();
		await b.settle();
	}
	await b.pass(20_000);
	assert.deepEqual(b.asked.map((a) => a.at), [250, 5500, 10_750]);
});

test('one read at a time: a change during it is one more read after it', async () => {
	const b = bench();
	b.reads.changed();
	await b.pass(CHANGE_SETTLE_MS);
	b.reads.changed();
	b.reads.changed();
	await b.pass(2000);
	assert.equal(b.asked.length, 1);
	b.asked[0].answer();
	await b.settle();
	await b.pass(CHANGE_SETTLE_MS);
	assert.equal(b.asked.length, 2);
	b.asked[1].answer();
	await b.settle();
	await b.pass(60_000);
	assert.equal(b.asked.length, 2);
});

test('a hidden tab reads nothing, and once when it is shown again', async () => {
	const b = bench({ gapMs: 1000 });
	b.reads.changed();
	b.show(false);
	await b.pass(60_000);
	b.reads.changed();
	await b.pass(60_000);
	assert.equal(b.asked.length, 0);
	b.show(true);
	await b.pass(CHANGE_SETTLE_MS);
	assert.equal(b.asked.length, 1);
	b.asked[0].answer();
	await b.settle();
	b.show(false);
	b.show(true);
	await b.pass(60_000);
	assert.equal(b.asked.length, 1, 'nothing changed, so nothing is read');
});

test('a failed read is told, or in a hidden tab asked again on the way back', async () => {
	const b = bench();
	b.reads.changed();
	await b.pass(CHANGE_SETTLE_MS);
	b.asked[0].fail(new Error('boom'));
	await b.settle();
	assert.equal(b.failures.length, 1);
	await b.pass(60_000);
	assert.equal(b.asked.length, 1, 'a told failure waits for Retry or the next change');

	b.reads.changed();
	await b.pass(CHANGE_SETTLE_MS);
	b.show(false);
	b.asked[1].fail(new Error('boom'));
	await b.settle();
	assert.equal(b.failures.length, 1);
	b.show(true);
	await b.pass(CHANGE_SETTLE_MS);
	assert.equal(b.asked.length, 3);
});

test('a read that never settles is told once and does not hold up the next change', async () => {
	const b = bench();
	b.reads.changed();
	await b.pass(CHANGE_SETTLE_MS + CHANGE_READ_LIMIT_MS);
	assert.equal(b.failures.length, 1);
	b.reads.changed();
	await b.pass(CHANGE_SETTLE_MS);
	assert.equal(b.asked.length, 2);
	b.asked[0].fail(new Error('late'));
	await b.settle();
	assert.equal(b.failures.length, 1);
});

test('a page that has gone reads nothing more', async () => {
	const b = bench();
	b.reads.changed();
	b.reads.dispose();
	b.reads.changed();
	await b.pass(60_000);
	assert.equal(b.asked.length, 0);
	assert.equal(b.listeners.size, 0);
});

test('an answer never lands over one from a read that began after it', () => {
	const order = new ReadOrder();
	const first = order.begin();
	const second = order.begin();
	assert.equal(order.lands('event', second), true);
	assert.equal(order.lands('event', first), false);
	assert.equal(order.lands('race', first), true, 'another thing has its own order');
	assert.equal(order.lands('event', order.begin()), true);
});

/// The results list as the event page keeps it: rows, the message over them,
/// and whether the last read of them failed. A reload lands its answer through
/// `landRead`; the read behind realtime is a real `ChangeReads` in turn.
function resultsPage() {
	const order = new ReadOrder();
	const page = { rows: 'first', stale: false, failed: false };
	const turns: number[] = [];
	let answer: string | null = null;
	const b = bench({}, () =>
		readsInTurn(order, {
			read: async (turn) => {
				turns.push(turn);
				await new Promise<void>((done, fail) => b.asked.push({ at: 0, answer: done, fail }));
				if (!order.lands('results', turn)) return;
				page.rows = answer ?? page.rows;
				page.failed = false;
				if (order.clears('results', turn)) page.stale = false;
			},
			onFail: (_, turn) => {
				if (turn.fails('results')) page.stale = true;
			}
		})
	);
	return {
		...b,
		order,
		page,
		turns,
		answerWith(rows: string) {
			answer = rows;
			b.asked[b.asked.length - 1].answer();
		},
		beginReload(o: { tellResults?: boolean } = {}) {
			const turn = order.begin();
			return (rows: string | null) =>
				landRead(order.at(turn), 'results', rows === null ? null : { value: rows }, {
					read: (value) => {
						page.rows = value;
						page.failed = false;
					},
					clear: () => (page.stale = false),
					failed: () => (page.failed = true),
					tell: o.tellResults ? () => (page.stale = true) : undefined
				});
		}
	};
}

test('a read takes its turn as it begins and is handed it', async () => {
	const p = resultsPage();
	const before = p.order.begin();
	p.reads.changed();
	await p.pass(CHANGE_SETTLE_MS);
	assert.deepEqual(p.turns, [before + 1]);
	assert.equal(p.order.begin(), before + 2);
});

test('a failure that began before a newer success does not raise the message', async () => {
	const p = resultsPage();
	p.reads.changed();
	await p.pass(CHANGE_SETTLE_MS);
	const reload = p.beginReload();
	assert.equal(reload('second'), 'read');
	p.asked[0].fail(new Error('offline'));
	await p.settle();
	assert.deepEqual(p.page, { rows: 'second', stale: false, failed: false });
});

test('a read with no answer in time is told in its own turn, not a later one', async () => {
	const p = resultsPage();
	p.reads.changed();
	await p.pass(CHANGE_SETTLE_MS);
	const reload = p.beginReload();
	await p.pass(CHANGE_READ_LIMIT_MS - 1);
	assert.equal(reload('second'), 'read');
	await p.pass(1);
	assert.equal(p.page.stale, false, 'the reload began after the read that ran out of time');
});

test('an older success does not clear a newer told failure', async () => {
	const p = resultsPage();
	const reload = p.beginReload();
	p.reads.changed();
	await p.pass(CHANGE_SETTLE_MS);
	p.asked[0].fail(new Error('offline'));
	await p.settle();
	assert.equal(p.page.stale, true);
	assert.equal(reload('older'), 'read');
	assert.deepEqual(p.page, { rows: 'older', stale: true, failed: false }, 'its rows go up under the message');
	assert.equal(p.beginReload()('newer'), 'read');
	assert.deepEqual(p.page, { rows: 'newer', stale: false, failed: false });
});

test('an older read behind realtime does not clear a newer told failure either', async () => {
	const p = resultsPage();
	p.reads.changed();
	await p.pass(CHANGE_SETTLE_MS);
	const retry = p.beginReload({ tellResults: true });
	assert.equal(retry(null), 'failed');
	p.answerWith('older');
	await p.settle();
	assert.deepEqual(p.page, { rows: 'older', stale: true, failed: false });
});

test('Retry reports the outcome of its own read only', async () => {
	const failedLate = resultsPage();
	let retry = failedLate.beginReload({ tellResults: true });
	assert.equal(failedLate.beginReload()('newer'), 'read');
	assert.equal(retry(null), 'late');
	assert.deepEqual(failedLate.page, { rows: 'newer', stale: false, failed: false }, 'a failure a newer read has answered');

	const readLate = resultsPage();
	retry = readLate.beginReload({ tellResults: true });
	assert.equal(readLate.beginReload({ tellResults: true })(null), 'failed');
	assert.equal(retry('older'), 'read');
	assert.deepEqual(readLate.page, { rows: 'older', stale: true, failed: false }, 'a newer failure stays told over its rows');

	const own = resultsPage();
	own.page.failed = true;
	assert.equal(own.beginReload({ tellResults: true })('mine'), 'read');
	assert.deepEqual(own.page, { rows: 'mine', stale: false, failed: false });
	assert.equal(own.beginReload({ tellResults: true })(null), 'failed');
	assert.deepEqual(own.page, { rows: 'mine', stale: true, failed: true });
	assert.equal(own.beginReload()(null), 'failed');
	assert.equal(own.page.stale, true);
});

test('a reload that is not a Retry marks its failed read without raising the message', () => {
	const p = resultsPage();
	assert.equal(p.beginReload()(null), 'failed');
	assert.deepEqual(p.page, { rows: 'first', stale: false, failed: true });
});

test('a failure that is not told leaves an earlier message to the next answer', () => {
	const p = resultsPage();
	assert.equal(p.beginReload({ tellResults: true })(null), 'failed');
	const older = p.beginReload();
	assert.equal(p.beginReload()(null), 'failed');
	assert.equal(older('older'), 'read');
	assert.deepEqual(p.page, { rows: 'older', stale: false, failed: false });
});

test('an older failure told late does not lower the newest one', () => {
	const order = new ReadOrder();
	const [first, second, third] = [order.begin(), order.begin(), order.begin()];
	assert.equal(order.fails('race', third), true);
	assert.equal(order.fails('race', first), true);
	assert.equal(order.lands('race', second), true, 'a failure holds no rows back');
	assert.equal(order.clears('race', second), false);
	assert.equal(order.fails('race', first), false, 'a newer read has answered');
	assert.equal(order.clears('race', third), true);
});

test('a poll that restarts keeps its message; another date or a Retry does not', () => {
	const about = new ToldAbout();
	const seen = ['mon 0', 'mon 0', 'tue 0', 'tue 0', 'tue 1', 'tue 1', 'mon 1'].map((key) => about.is(key));
	assert.deepEqual(seen, [true, false, true, false, true, false, true]);
});
