// Invocation: npx tsx --test src/lib/runs/change_reads.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { CHANGE_READ_LIMIT_MS, CHANGE_SETTLE_MS, ChangeReads, ReadOrder } from './change_reads';

/// A clock moved by hand, and a tab that can be hidden.
function bench(options: { gapMs?: number; settleMs?: number } = {}) {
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
			read: () => new Promise((answer, fail) => asked.push({ at: now, answer, fail })),
			onFail: (e) => failures.push(e)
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
