import { test } from 'node:test';
import assert from 'node:assert/strict';
import { WaterDays, type WaterDayView } from './water_days.ts';

interface Call {
	day: string;
	delta: number | null;
	resolve: (ml: number) => void;
	reject: (e: unknown) => void;
}

function harness() {
	const calls: Call[] = [];
	const shown: Record<string, WaterDayView> = {};
	const ask = (day: string, delta: number | null) =>
		new Promise<number>((resolve, reject) => calls.push({ day, delta, resolve, reject }));
	const water = new WaterDays({
		read: (day) => ask(day, null),
		adjust: (day, delta) => ask(day, delta),
		onchange: (day, view) => (shown[day] = view),
	});
	return { calls, shown, water };
}

const settle = () => new Promise((r) => setImmediate(r));

async function loaded(h: ReturnType<typeof harness>, day: string, ml: number) {
	const done = h.water.load(day);
	await settle();
	h.calls.at(-1)!.resolve(ml);
	await done;
}

test('a reply for one day never changes the day the runner stepped to', async () => {
	const h = harness();
	await loaded(h, '2026-12-20', 500);
	const tap = h.water.change('2026-12-20', 250);
	await settle();
	const late = h.calls.at(-1)!;
	await loaded(h, '2026-12-21', 1000);
	late.resolve(750);
	await tap;
	assert.deepEqual(h.shown['2026-12-21'], { ml: 1000, failed: false });
	assert.deepEqual(h.shown['2026-12-20'], { ml: 750, failed: false });
});

test('a failed tap is taken back on its own day only', async () => {
	const h = harness();
	await loaded(h, '2026-12-20', 500);
	const tap = h.water.change('2026-12-20', 250);
	await settle();
	const late = h.calls.at(-1)!;
	await loaded(h, '2026-12-21', 1000);
	late.reject(new Error('offline'));
	await assert.rejects(tap, /offline/);
	assert.equal(h.shown['2026-12-21'].ml, 1000);
	assert.equal(h.shown['2026-12-20'].ml, 500);
});

test('quick taps all show at once, and one that fails takes back only itself', async () => {
	const h = harness();
	await loaded(h, 'd', 0);
	const first = h.water.change('d', 250);
	const second = h.water.change('d', 250);
	assert.equal(h.shown.d.ml, 500);
	await settle();
	h.calls.at(-1)!.reject(new Error('offline'));
	await assert.rejects(first);
	assert.equal(h.shown.d.ml, 250);
	await settle();
	h.calls.at(-1)!.resolve(250);
	await second;
	assert.equal(h.shown.d.ml, 250);
});

test('a reload waits for the tap before it, so it cannot show the count from before it', async () => {
	const h = harness();
	await loaded(h, 'd', 0);
	const tap = h.water.change('d', 250);
	const reload = h.water.load('d');
	await settle();
	assert.equal(h.calls.length, 2, 'the read is not sent until the tap is answered');
	h.calls[1].resolve(250);
	await tap;
	await settle();
	assert.equal(h.calls[2].delta, null);
	h.calls[2].resolve(250);
	await reload;
	assert.equal(h.shown.d.ml, 250);
});

test('a failed read is unknown, not 0, and takes no tap until a read works', async () => {
	const h = harness();
	const read = h.water.load('d');
	await settle();
	h.calls[0].reject(new Error('offline'));
	await assert.rejects(read, /offline/);
	assert.deepEqual(h.shown.d, { ml: null, failed: true });
	await h.water.change('d', 250);
	assert.equal(h.calls.length, 1, 'no tap is sent on an unknown count');
	await loaded(h, 'd', 750);
	assert.deepEqual(h.shown.d, { ml: 750, failed: false });
});

test('a failed re-read keeps the count already known', async () => {
	const h = harness();
	await loaded(h, 'd', 750);
	const again = h.water.load('d');
	await settle();
	h.calls.at(-1)!.reject(new Error('offline'));
	await assert.rejects(again, /offline/);
	assert.deepEqual(h.shown.d, { ml: 750, failed: false });
});

test('the shown count never goes below zero', async () => {
	const h = harness();
	await loaded(h, 'd', 250);
	void h.water.change('d', -250);
	void h.water.change('d', -250);
	assert.equal(h.shown.d.ml, 0);
});
