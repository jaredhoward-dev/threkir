import { test } from 'node:test';
import assert from 'node:assert/strict';
import { WaterDays, waterQueueKey, withTabLock, type WaterDayView } from './water_days.ts';
import type { WaterTap } from './water_queue.ts';

const KEY = waterQueueKey('u1');
const NOW = '2026-12-21T12:00:00.000Z';

interface Call {
	day: string;
	tap: WaterTap | null;
	resolve: (ml: number) => void;
	reject: (e: unknown) => void;
}

class FakeStore {
	data = new Map<string, string>();
	broken = false;
	#check() {
		if (this.broken) throw new DOMException('full', 'QuotaExceededError');
	}
	getItem(k: string) {
		return this.data.get(k) ?? null;
	}
	setItem(k: string, v: string) {
		this.#check();
		this.data.set(k, v);
	}
	removeItem(k: string) {
		this.#check();
		this.data.delete(k);
	}
	taps(): WaterTap[] {
		return JSON.parse(this.data.get(KEY) ?? '[]');
	}
}

let ids = 0;

function harness(
	store: FakeStore | null = new FakeStore(),
	userId = 'u1',
	moveFirst: () => Promise<void> = async () => {},
) {
	const calls: Call[] = [];
	const shown: Record<string, WaterDayView> = {};
	const lost: unknown[] = [];
	const ask = (day: string, tap: WaterTap | null) =>
		new Promise<number>((resolve, reject) => calls.push({ day, tap, resolve, reject }));
	const water = new WaterDays({
		userId,
		store,
		now: () => new Date(NOW),
		newId: () => `tap-${++ids}`,
		read: (day) => ask(day, null),
		moveFirst,
		adjust: (tap) => ask(tap.day, tap),
		exclusive: (send) => send(),
		onchange: (day, view) => (shown[day] = view),
		onlost: (e) => lost.push(e),
	});
	return { calls, shown, lost, water, store };
}

const settle = () => new Promise((r) => setImmediate(r));
const offline = () => new TypeError('Failed to fetch');
const refusal = () => Object.assign(new Error('refused'), { code: '22023' });
const tapOf = (id: string, day: string, delta_ml = 250): WaterTap => ({ id, day, delta_ml, at: NOW });

function stored(...taps: WaterTap[]): FakeStore {
	const store = new FakeStore();
	store.data.set(KEY, JSON.stringify(taps));
	return store;
}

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

test('a tap is stored before it is sent, and leaves once saved', async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 500);
	const tap = h.water.change('2026-12-21', 250);
	const [kept] = h.store!.taps();
	assert.equal(h.calls.length, 1, 'nothing sent yet');
	assert.deepEqual({ ...kept, id: '' }, { id: '', day: '2026-12-21', delta_ml: 250, at: NOW });
	await settle();
	assert.equal(h.calls.at(-1)!.tap!.id, kept.id);
	h.calls.at(-1)!.resolve(750);
	await tap;
	assert.equal(h.store!.data.has(KEY), false);
	assert.equal(h.shown['2026-12-21'].ml, 750);
});

test('a tap that cannot be sent is kept, still counted, and sent later under the same id', async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 500);
	const tap = h.water.change('2026-12-21', 250);
	await settle();
	const first = h.calls.at(-1)!;
	first.reject(offline());
	await tap;
	assert.equal(h.shown['2026-12-21'].ml, 750);
	assert.deepEqual(h.lost, []);
	assert.equal(h.store!.taps().length, 1);
	const again = h.water.send();
	await settle();
	assert.equal(h.calls.at(-1)!.tap!.id, first.tap!.id);
	h.calls.at(-1)!.resolve(750);
	await again;
	assert.equal(h.shown['2026-12-21'].ml, 750);
	assert.equal(h.store!.data.has(KEY), false);
});

test('a tap the server refuses goes back, is reported, and the next one is still sent', async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 0);
	const first = h.water.change('2026-12-21', 250);
	const second = h.water.change('2026-12-21', 250);
	assert.equal(h.shown['2026-12-21'].ml, 500);
	await settle();
	h.calls.at(-1)!.reject(refusal());
	await settle();
	assert.equal(h.lost.length, 1);
	assert.equal(h.shown['2026-12-21'].ml, 250);
	h.calls.at(-1)!.resolve(250);
	await Promise.all([first, second]);
	assert.equal(h.calls.length, 3);
	assert.equal(h.shown['2026-12-21'].ml, 250);
	assert.equal(h.store!.data.has(KEY), false);
});

test('stored taps go oldest first across days, and stop at the first that is kept', async () => {
	const h = harness(stored(tapOf('a', '2026-12-20'), tapOf('b', '2026-12-21'), tapOf('c', '2026-12-20')));
	const sent = h.water.send();
	await settle();
	h.calls[0].resolve(250);
	await settle();
	h.calls[1].reject(offline());
	await sent;
	assert.deepEqual(h.calls.map((c) => c.tap!.id), ['a', 'b']);
	assert.deepEqual(h.store!.taps().map((t) => t.id), ['b', 'c']);
});

test('taps kept before a reload show on top of the saved count', async () => {
	const h = harness(stored(tapOf('a', '2026-12-21')));
	const load = h.water.load('2026-12-21');
	await settle();
	assert.equal(h.calls[0].tap!.id, 'a', 'the tap goes before the read');
	h.calls[0].reject(offline());
	await settle();
	h.calls[1].resolve(500);
	await load;
	assert.deepEqual(h.shown['2026-12-21'], { ml: 750, failed: false });
});

test('taps waiting on a day whose count cannot be read leave it unknown', async () => {
	const h = harness(stored(tapOf('a', '2026-12-21')));
	const load = h.water.load('2026-12-21');
	await settle();
	h.calls[0].reject(offline());
	await settle();
	h.calls[1].reject(offline());
	await assert.rejects(load);
	assert.deepEqual(h.shown['2026-12-21'], { ml: null, failed: true });
});

test('a reload waits for the tap before it, so it cannot show the count from before it', async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 0);
	const tap = h.water.change('2026-12-21', 250);
	const reload = h.water.load('2026-12-21');
	await settle();
	assert.equal(h.calls.length, 2, 'the read is not sent until the tap is answered');
	h.calls[1].resolve(250);
	await tap;
	await settle();
	assert.equal(h.calls[2].tap, null);
	h.calls[2].resolve(250);
	await reload;
	assert.equal(h.shown['2026-12-21'].ml, 250);
});

test('a failed read is unknown, not 0, and takes no tap until a read works', async () => {
	const h = harness();
	const read = h.water.load('2026-12-21');
	await settle();
	h.calls[0].reject(offline());
	await assert.rejects(read, /fetch/);
	assert.deepEqual(h.shown['2026-12-21'], { ml: null, failed: true });
	await h.water.change('2026-12-21', 250);
	assert.equal(h.calls.length, 1, 'no tap is sent on an unknown count');
	assert.equal(h.store!.data.has(KEY), false);
	await loaded(h, '2026-12-21', 750);
	assert.deepEqual(h.shown['2026-12-21'], { ml: 750, failed: false });
});

test('a failed re-read keeps the count already known', async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 750);
	const again = h.water.load('2026-12-21');
	await settle();
	h.calls.at(-1)!.reject(offline());
	await assert.rejects(again, /fetch/);
	assert.deepEqual(h.shown['2026-12-21'], { ml: 750, failed: false });
});

for (const [name, store] of [
	['no storage', null],
	['storage that throws on write', Object.assign(new FakeStore(), { broken: true })],
] as const) {
	test(`${name}: a tap is sent at once, and one that fails is taken back and reported`, async () => {
		const h = harness(store);
		await loaded(h, '2026-12-21', 500);
		const saved = h.water.change('2026-12-21', 250);
		await settle();
		h.calls.at(-1)!.resolve(750);
		await saved;
		assert.equal(h.shown['2026-12-21'].ml, 750);
		const failed = h.water.change('2026-12-21', 250);
		assert.equal(h.shown['2026-12-21'].ml, 1000);
		await settle();
		h.calls.at(-1)!.reject(offline());
		await failed;
		assert.equal(h.shown['2026-12-21'].ml, 750);
		assert.equal(h.lost.length, 1);
	});
}

test('a saved tap storage will not let go of is not sent twice by this tab', async () => {
	const store = stored(tapOf('a', '2026-12-21'));
	store.broken = true;
	const h = harness(store);
	const sent = h.water.send();
	await settle();
	h.calls[0].resolve(250);
	await sent;
	await h.water.send();
	assert.equal(h.calls.length, 1);
});

test("another account's taps are neither shown nor sent", async () => {
	const h = harness(stored(tapOf('a', '2026-12-21')), 'u2');
	await loaded(h, '2026-12-21', 500);
	await h.water.send();
	assert.equal(h.calls.length, 1);
	assert.equal(h.shown['2026-12-21'].ml, 500);
	assert.equal(h.store!.taps().length, 1);
});

test('a tap 60 days old is dropped from storage', async () => {
	const h = harness(stored({ ...tapOf('a', '2026-10-01'), at: '2026-10-01T08:00:00.000Z' }));
	await h.water.send();
	assert.equal(h.calls.length, 0);
	assert.equal(h.store!.data.has(KEY), false);
});

test('two tabs: each write keeps the taps the other stored', async () => {
	const store = new FakeStore();
	const a = harness(store);
	const b = harness(store);
	await loaded(a, '2026-12-21', 0);
	await loaded(b, '2026-12-21', 0);
	void a.water.change('2026-12-21', 250);
	void b.water.change('2026-12-21', -250);
	assert.deepEqual(store.taps().map((t) => t.delta_ml), [250, -250]);
	await settle();
	a.calls.at(-1)!.resolve(250);
	await settle();
	assert.ok(store.taps().some((t) => t.delta_ml === -250), 'saving one leaves the other');
});

test('two tabs: a tap the other tab saved is counted at once and the day read again', async () => {
	const store = new FakeStore();
	const h = harness(store);
	await loaded(h, '2026-12-21', 500);
	const before = JSON.stringify([tapOf('a', '2026-12-21')]);
	store.data.set(KEY, before);
	h.water.storageChanged(KEY, null);
	assert.equal(h.shown['2026-12-21'].ml, 750);
	assert.equal(h.calls.length, 1, "the tab that made it sends it");
	store.data.delete(KEY);
	h.water.storageChanged(KEY, before);
	assert.equal(h.shown['2026-12-21'].ml, 750);
	await settle();
	assert.equal(h.calls.at(-1)!.tap, null);
	h.calls.at(-1)!.resolve(1250);
	await settle();
	assert.equal(h.shown['2026-12-21'].ml, 1250);
});

test('two tabs: a tap added and saved before this tab looked still has its day read again', async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 500);
	h.water.storageChanged(KEY, JSON.stringify([tapOf('a', '2026-12-21')]));
	await settle();
	assert.equal(h.calls.length, 2);
	h.water.storageChanged('theme', null);
	await settle();
	assert.equal(h.calls.length, 2);
});

test("two tabs: a write that raced ours cannot lose this tab's tap", async () => {
	const h = harness();
	await loaded(h, '2026-12-21', 0);
	const tap = h.water.change('2026-12-21', 250);
	await settle();
	h.store!.data.delete(KEY);
	h.calls.at(-1)!.reject(offline());
	await tap;
	assert.equal(h.store!.taps().length, 1, 'written back');
	assert.equal(h.shown['2026-12-21'].ml, 250);
});

test('withTabLock runs once under the lock, and plainly without one or when refused', async () => {
	let runs = 0;
	const send = async () => void runs++;
	const names: string[] = [];
	const granted = {
		request: async (name: string, cb: () => Promise<void>) => {
			names.push(name);
			return cb();
		},
	} as unknown as LockManager;
	const refused = { request: () => Promise.reject(new DOMException('no', 'SecurityError')) } as unknown as LockManager;
	await withTabLock(granted, 'water', send);
	assert.deepEqual([runs, names], [1, ['water']]);
	await withTabLock(undefined, 'water', send);
	await withTabLock(refused, 'water', send);
	assert.equal(runs, 3);
});

test('a day with an unanswered tap keeps its known count instead of showing the tap twice', async () => {
	const h = harness();
	await loaded(h, 'd', 500);
	const tap = h.water.change('d', 250);
	await settle();
	h.calls.at(-1)!.reject(offline());
	await tap;
	const again = h.water.load('d');
	await settle();
	h.calls.at(-1)!.reject(offline());
	await again;
	assert.equal(h.calls.filter((c) => !c.tap).length, 1, 'the total, which may hold the tap, is not read');
	assert.equal(h.shown.d.ml, 750);
});

test("a tap waits until this browser's older counts have moved", async () => {
	let moves = 0;
	const h = harness(stored(tapOf('tap-old-1', '2026-12-21')), 'u1', async () => {
		if (++moves === 1) throw offline();
	});
	await h.water.send();
	assert.equal(h.calls.length, 0, 'not sent under counts still to be imported');
	const sent = h.water.send();
	await settle();
	assert.equal(h.calls.at(-1)!.tap!.id, 'tap-old-1');
	h.calls.at(-1)!.resolve(250);
	await sent;
	assert.equal(h.store!.data.has(KEY), false);
});
