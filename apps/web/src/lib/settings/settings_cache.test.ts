import { test } from 'node:test';
import assert from 'node:assert/strict';

import {
	DropEpochs,
	InMemoryPrefsCache,
	LocalStoragePrefsCache,
	applyPrefsChanges,
	fenceWrites,
	SENT_RECORD_MAX,
	type PrefsCache,
} from './settings_cache';

// ───────────────── applyPrefsChanges (pure merge) ─────────────────
//
// Mirrors the Dart `SettingsService.applyPrefsChanges` reference
// (`packages/api_client/lib/src/settings_service.dart`). The two
// implementations are the load-bearing seam that makes a write on web
// and a write on mobile produce identical bag shapes.

test('applyPrefsChanges: run_goals merges goal by goal, null removing one', () => {
	const base = { run_goals: { a: { period: 'week', run_count: 4 }, b: { period: 'month' } } };
	assert.deepEqual(applyPrefsChanges(base, { run_goals: { a: null, c: { period: 'week' } } }), {
		run_goals: { b: { period: 'month' }, c: { period: 'week' } },
	});
	assert.deepEqual(applyPrefsChanges(base, { run_goals: null }), {});
	assert.deepEqual(base.run_goals.b, { period: 'month' });
});

test('applyPrefsChanges: new_weekly_goal is decided over the bag and never stored', () => {
	const claim = {
		id: 'g', distance_m: 30000, moved_id: 'mv', if_taken: 'keep',
		entry: { period: 'week', distance_m: 30000 }, extras: null,
	};
	assert.deepEqual(applyPrefsChanges({ run_goals: { weekly: { period: 'week', run_count: 2 } } }, { new_weekly_goal: claim }), {
		weekly_mileage_goal_m: 30000,
		run_goals: { mv: { period: 'week', run_count: 2 } },
	});
	assert.deepEqual(applyPrefsChanges({ weekly_mileage_goal_m: 1 }, { new_weekly_goal: { ...claim, if_taken: 'drop' } }), {
		weekly_mileage_goal_m: 1,
	});
	assert.deepEqual(applyPrefsChanges({}, { new_weekly_goal: { ...claim, distance_m: 0 } }), {});
});

test('applyPrefsChanges: empty base + empty changes → empty result', () => {
	assert.deepEqual(applyPrefsChanges({}, {}), {});
});

test('applyPrefsChanges: changes override base on identical keys', () => {
	assert.deepEqual(
		applyPrefsChanges({ a: 1, b: 2 }, { a: 9 }),
		{ a: 9, b: 2 },
	);
});

test('applyPrefsChanges: new keys are added', () => {
	assert.deepEqual(
		applyPrefsChanges({ a: 1 }, { b: 2, c: 3 }),
		{ a: 1, b: 2, c: 3 },
	);
});

test('applyPrefsChanges: null deletes the key (mobile + web parity)', () => {
	assert.deepEqual(
		applyPrefsChanges({ a: 1, b: 2 }, { a: null }),
		{ b: 2 },
	);
});

test('applyPrefsChanges: undefined also deletes (JS-only, treated identically to null)', () => {
	assert.deepEqual(
		applyPrefsChanges({ a: 1, b: 2 }, { a: undefined }),
		{ b: 2 },
	);
});

test('applyPrefsChanges: deleting a missing key is a no-op (no error)', () => {
	assert.deepEqual(applyPrefsChanges({ a: 1 }, { b: null }), { a: 1 });
});

test('applyPrefsChanges: 0 / "" / false are kept (only null+undefined trigger delete)', () => {
	// Persona-hunt-relevant: a user setting `weekly_mileage_goal_m`
	// to 0 must persist as zero, not be deleted. Same for any boolean
	// pref defaulting to off.
	assert.deepEqual(
		applyPrefsChanges({}, { a: 0, b: '', c: false }),
		{ a: 0, b: '', c: false },
	);
});

test('applyPrefsChanges: returns a fresh map; mutating result does not affect base', () => {
	const base = { a: 1 };
	const merged = applyPrefsChanges(base, { b: 2 }) as Record<string, number>;
	merged.b = 999;
	assert.deepEqual(base, { a: 1 });
});

test('applyPrefsChanges: mutating base after the call does not affect result', () => {
	const base: Record<string, number> = { a: 1 };
	const merged = applyPrefsChanges(base, { b: 2 });
	base.a = 999;
	assert.deepEqual(merged, { a: 1, b: 2 });
});

// ───────────────── shared cache contract ─────────────────
//
// Every cache impl must pass this suite. Driven through a fixture so
// both InMemoryPrefsCache and a localStorage-stubbed
// LocalStoragePrefsCache exercise identical behaviour.

function runCacheContract(name: string, factory: () => PrefsCache): void {
	test(`${name}: readUniversal returns null on cache miss`, () => {
		const cache = factory();
		assert.equal(cache.readUniversal('user-a'), null);
	});

	test(`${name}: readDevice returns null on cache miss`, () => {
		const cache = factory();
		assert.equal(cache.readDevice('user-a', 'device-1'), null);
	});

	test(`${name}: writeUniversal + readUniversal round-trips a bag`, () => {
		const cache = factory();
		cache.writeUniversal('user-a', { preferred_unit: 'km', resting_hr_bpm: 52 });
		assert.deepEqual(cache.readUniversal('user-a'), {
			preferred_unit: 'km',
			resting_hr_bpm: 52,
		});
	});

	test(`${name}: writeDevice + readDevice round-trips a bag scoped by deviceId`, () => {
		const cache = factory();
		cache.writeDevice('user-a', 'device-1', { map_style: 'dark' });
		assert.deepEqual(cache.readDevice('user-a', 'device-1'), { map_style: 'dark' });
		// Different device → no read-through.
		assert.equal(cache.readDevice('user-a', 'device-2'), null);
	});

	test(`${name}: separate users do not see each other's universal bags`, () => {
		const cache = factory();
		cache.writeUniversal('user-a', { preferred_unit: 'km' });
		cache.writeUniversal('user-b', { preferred_unit: 'mi' });
		assert.deepEqual(cache.readUniversal('user-a'), { preferred_unit: 'km' });
		assert.deepEqual(cache.readUniversal('user-b'), { preferred_unit: 'mi' });
	});

	test(`${name}: separate users do not see each other's device bags`, () => {
		const cache = factory();
		cache.writeDevice('user-a', 'device-1', { map_style: 'dark' });
		cache.writeDevice('user-b', 'device-1', { map_style: 'light' });
		assert.deepEqual(cache.readDevice('user-a', 'device-1'), { map_style: 'dark' });
		assert.deepEqual(cache.readDevice('user-b', 'device-1'), { map_style: 'light' });
	});

	test(`${name}: appendPending stacks changes in order`, () => {
		const cache = factory();
		cache.appendPending('user-a', 'device-1', { isDevice: false, changes: { a: 1 } });
		cache.appendPending('user-a', 'device-1', { isDevice: true, changes: { b: 2 } });
		const queue = cache.readPending('user-a', 'device-1');
		assert.equal(queue.length, 2);
		assert.deepEqual(queue[0], { isDevice: false, changes: { a: 1 } });
		assert.deepEqual(queue[1], { isDevice: true, changes: { b: 2 } });
	});

	test(`${name}: pending queue is scoped by (userId, deviceId)`, () => {
		const cache = factory();
		cache.appendPending('user-a', 'device-1', { isDevice: false, changes: { a: 1 } });
		cache.appendPending('user-a', 'device-2', { isDevice: false, changes: { b: 2 } });
		assert.deepEqual(cache.readPending('user-a', 'device-1'), [
			{ isDevice: false, changes: { a: 1 } },
		]);
		assert.deepEqual(cache.readPending('user-a', 'device-2'), [
			{ isDevice: false, changes: { b: 2 } },
		]);
	});

	test(`${name}: clearPending wipes only the targeted queue`, () => {
		const cache = factory();
		cache.appendPending('user-a', 'device-1', { isDevice: false, changes: { a: 1 } });
		cache.appendPending('user-a', 'device-2', { isDevice: false, changes: { b: 2 } });
		cache.clearPending('user-a', 'device-1');
		assert.deepEqual(cache.readPending('user-a', 'device-1'), []);
		assert.deepEqual(cache.readPending('user-a', 'device-2'), [
			{ isDevice: false, changes: { b: 2 } },
		]);
	});

	test(`${name}: updatePending replaces the queue with what it returns`, () => {
		const cache = factory();
		cache.appendPending('user-a', 'device-1', { id: 'x', isDevice: false, changes: { a: 1 } });
		cache.appendPending('user-a', 'device-1', { id: 'y', isDevice: true, changes: { b: 2 } });
		cache.updatePending('user-a', 'device-1', (queue) => queue.slice(1));
		assert.deepEqual(cache.readPending('user-a', 'device-1'), [{ id: 'y', isDevice: true, changes: { b: 2 } }]);
	});

	test(`${name}: the sent record keeps the newest ids, per user, and goes with the user`, () => {
		const cache = factory();
		assert.deepEqual(cache.readSent('user-a', 'device-1'), []);
		cache.markSent('user-a', 'device-1', ['first', 'again']);
		cache.markSent('user-a', 'device-1', ['last', 'again']);
		assert.deepEqual(cache.readSent('user-a', 'device-1'), ['first', 'last', 'again']);
		cache.markSent('user-a', 'device-1', Array.from({ length: SENT_RECORD_MAX }, (_, i) => `n${i}`));
		assert.equal(cache.readSent('user-a', 'device-1').length, SENT_RECORD_MAX);
		assert.equal(cache.readSent('user-a', 'device-1')[0], 'n0');
		cache.markSent('user-a', 'device-1', ['kept-other'], ['privacy_default']);
		cache.markSent('user-b', 'device-1', ['kept-b'], ['locale']);
		assert.deepEqual(cache.readNotApplied('user-a', 'device-1', 'kept-other'), ['privacy_default']);
		assert.deepEqual(cache.readNotApplied('user-a', 'device-1', 'n0'), []);
		cache.markSent('user-b', 'device-1', ['b']);
		cache.dropUser('user-a');
		assert.deepEqual(cache.readSent('user-a', 'device-1'), []);
		assert.deepEqual(cache.readSent('user-b', 'device-1'), ['kept-b', 'b']);
		assert.deepEqual(cache.readNotApplied('user-a', 'device-1', 'kept-other'), []);
		assert.deepEqual(cache.readNotApplied('user-b', 'device-1', 'kept-b'), ['locale']);
	});

	test(`${name}: dropUser clears every entry for that user, leaves others`, () => {
		const cache = factory();
		cache.writeUniversal('user-a', { preferred_unit: 'km' });
		cache.writeDevice('user-a', 'device-1', { map_style: 'dark' });
		cache.appendPending('user-a', 'device-1', { isDevice: false, changes: { a: 1 } });
		cache.writeUniversal('user-b', { preferred_unit: 'mi' });
		cache.writeDevice('user-b', 'device-1', { map_style: 'light' });
		cache.appendPending('user-b', 'device-1', { isDevice: false, changes: { b: 2 } });

		cache.dropUser('user-a');

		assert.equal(cache.readUniversal('user-a'), null);
		assert.equal(cache.readDevice('user-a', 'device-1'), null);
		assert.deepEqual(cache.readPending('user-a', 'device-1'), []);
		// user-b is untouched — the prefix scope is exact.
		assert.deepEqual(cache.readUniversal('user-b'), { preferred_unit: 'mi' });
		assert.deepEqual(cache.readDevice('user-b', 'device-1'), { map_style: 'light' });
		assert.deepEqual(cache.readPending('user-b', 'device-1'), [
			{ isDevice: false, changes: { b: 2 } },
		]);
	});

	test(`${name}: appendPending preserves a deep copy of changes (caller mutation is harmless)`, () => {
		const cache = factory();
		const changes: Record<string, number> = { a: 1 };
		cache.appendPending('user-a', 'device-1', { isDevice: false, changes });
		changes.a = 999;
		assert.deepEqual(cache.readPending('user-a', 'device-1')[0].changes, { a: 1 });
	});

	test(`${name}: writeUniversal preserves a deep copy (caller mutation is harmless)`, () => {
		const cache = factory();
		const prefs: Record<string, number> = { a: 1 };
		cache.writeUniversal('user-a', prefs);
		prefs.a = 999;
		assert.deepEqual(cache.readUniversal('user-a'), { a: 1 });
	});

	test(`${name}: prefix overlap — user "ab" does not leak from user "a" dropUser`, () => {
		// Persona-hunt-relevant: a naive `startsWith(userId)` sweep
		// would clobber a sibling user whose id happens to be a
		// prefix-extension. The key shape `..._<userId>_<deviceId>`
		// guards against this only when the trailing underscore is
		// matched. Verify the contract explicitly.
		const cache = factory();
		cache.writeUniversal('ab', { x: 1 });
		cache.writeDevice('ab', 'd1', { x: 1 });
		cache.appendPending('ab', 'd1', { isDevice: false, changes: { x: 1 } });
		cache.writeUniversal('a', { y: 2 });
		cache.writeDevice('a', 'd1', { y: 2 });
		cache.appendPending('a', 'd1', { isDevice: false, changes: { y: 2 } });

		cache.dropUser('a');

		assert.equal(cache.readUniversal('a'), null);
		assert.equal(cache.readDevice('a', 'd1'), null);
		// "ab" must still be intact — its keys (`..._ab`) survive a
		// dropUser scoped to `a` only when the drop check is anchored
		// at a key boundary (universal: full match on the trailing
		// segment; device + pending: requires the underscore separator).
		assert.deepEqual(cache.readUniversal('ab'), { x: 1 });
		assert.deepEqual(cache.readDevice('ab', 'd1'), { x: 1 });
		assert.deepEqual(cache.readPending('ab', 'd1'), [
			{ isDevice: false, changes: { x: 1 } },
		]);
	});
}

runCacheContract('InMemoryPrefsCache', () => new InMemoryPrefsCache());

// LocalStoragePrefsCache contract — driven through a minimal Storage
// stub. We can't import the global localStorage in node, but the
// LocalStoragePrefsCache only reaches for `localStorage` through
// `localStore()`. Re-declaring it as a global stub before instantiating
// the cache is enough to exercise the full path.
function makeStorageStub(): Storage {
	const map = new Map<string, string>();
	const stub: Storage = {
		get length() {
			return map.size;
		},
		key(i: number) {
			return Array.from(map.keys())[i] ?? null;
		},
		getItem(k: string) {
			return map.get(k) ?? null;
		},
		setItem(k: string, v: string) {
			map.set(k, v);
		},
		removeItem(k: string) {
			map.delete(k);
		},
		clear() {
			map.clear();
		},
	};
	return stub;
}

runCacheContract('LocalStoragePrefsCache', () => {
	(globalThis as unknown as { localStorage: Storage }).localStorage = makeStorageStub();
	return new LocalStoragePrefsCache();
});

// ───────────────── LocalStorage-specific resilience ─────────────────

test('LocalStoragePrefsCache: corrupt JSON returns null (read-side recovery)', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	storage.setItem('settings_cache_universal_user-a', '{ this is not json');
	const cache = new LocalStoragePrefsCache();
	assert.equal(cache.readUniversal('user-a'), null);
});

test('LocalStoragePrefsCache: JSON of wrong shape (array) returns null', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	storage.setItem('settings_cache_universal_user-a', '[1,2,3]');
	const cache = new LocalStoragePrefsCache();
	assert.equal(cache.readUniversal('user-a'), null);
});

test('LocalStoragePrefsCache: corrupt pending queue returns [] (drain-from-zero)', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	storage.setItem('settings_cache_pending_user-a_device-1', 'not even json');
	const cache = new LocalStoragePrefsCache();
	assert.deepEqual(cache.readPending('user-a', 'device-1'), []);
});

test('LocalStoragePrefsCache: queue entries missing required fields are dropped on read', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	// Mix one valid + one shape-broken entry; the broken one drops
	// silently so the valid one still drains.
	storage.setItem(
		'settings_cache_pending_user-a_device-1',
		JSON.stringify([
			{ isDevice: false, changes: { a: 1 } },
			{ isDevice: 'not-a-bool' },
			{ changes: { b: 2 } },
		]),
	);
	const cache = new LocalStoragePrefsCache();
	const queue = cache.readPending('user-a', 'device-1');
	assert.equal(queue.length, 1);
	assert.deepEqual(queue[0], { isDevice: false, changes: { a: 1 } });
});

test('LocalStoragePrefsCache: setItem throw is swallowed (quota / private-mode lockdown)', () => {
	const failing: Storage = {
		length: 0,
		key: () => null,
		getItem: () => null,
		setItem: () => {
			throw new Error('QuotaExceeded');
		},
		removeItem: () => undefined,
		clear: () => undefined,
	};
	(globalThis as unknown as { localStorage: Storage }).localStorage = failing;
	const cache = new LocalStoragePrefsCache();
	// Must not throw — caller's call site (settings.ts) treats the
	// cache as additive, never load-bearing.
	cache.writeUniversal('user-a', { a: 1 });
	cache.appendPending('user-a', 'd1', { isDevice: false, changes: {} });
	// And the subsequent read returns null (the write was lost), which
	// just forces a network round-trip on the next loadSettings.
	assert.equal(cache.readUniversal('user-a'), null);
});

test('LocalStoragePrefsCache: every waiting change has a storage key of its own', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	const [a, b] = [new LocalStoragePrefsCache(), new LocalStoragePrefsCache()];
	a.appendPending('u', 'd', { id: 'one', isDevice: false, changes: { a: 1 } });
	// Two tabs add a change at once: both have read the queue before either
	// writes. Under one shared key the second write drops the first's change.
	const real = storage.setItem.bind(storage);
	let crossed = false;
	storage.setItem = (k, v) => {
		if (!crossed) {
			crossed = true;
			b.appendPending('u', 'd', { id: 'two', isDevice: false, changes: { b: 2 } });
		}
		real(k, v);
	};
	a.appendPending('u', 'd', { id: 'three', isDevice: false, changes: { c: 3 } });
	assert.deepEqual(new Set(a.readPending('u', 'd').map((c) => c.id)), new Set(['one', 'two', 'three']));
	assert.equal(a.readPending('u', 'd')[0].id, 'one');
});

test('LocalStoragePrefsCache: a change put back takes its place, and the others are not rewritten', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	const cache = new LocalStoragePrefsCache();
	for (const id of ['a', 'b', 'c']) cache.appendPending('u', 'd', { id, isDevice: false, changes: { [id]: 1 } });
	const written: string[] = [];
	const real = storage.setItem.bind(storage);
	storage.setItem = (k, v) => {
		written.push(k);
		real(k, v);
	};
	const between = { id: 'x', isDevice: false, changes: { x: 1 } };
	cache.updatePending('u', 'd', (q) => [q[0], between, ...q.slice(1)]);
	cache.updatePending('u', 'd', (q) => [{ id: 'y', isDevice: true, changes: {} }, ...q]);
	assert.deepEqual(cache.readPending('u', 'd').map((c) => c.id), ['y', 'a', 'x', 'b', 'c']);
	assert.deepEqual(written.map((k) => k.slice(-1)), ['x', 'y']);
	cache.updatePending('u', 'd', (q) => q.filter((c) => c.id !== 'x').reverse());
	assert.deepEqual(cache.readPending('u', 'd').map((c) => c.id), ['c', 'b', 'a', 'y']);
});

test('LocalStoragePrefsCache: what an earlier version left waiting is moved once, ahead of newer changes', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	const cache = new LocalStoragePrefsCache();
	cache.appendPending('u', 'd', { id: 'new', isDevice: false, changes: { n: 1 } });
	const old = JSON.stringify([
		{ isDevice: false, changes: { a: 1 } },
		{ id: 'z', isDevice: true, changes: { b: 2 } },
	]);
	storage.setItem('settings_cache_pending_u_d', old);
	const moved = [
		{ isDevice: false, changes: { a: 1 } },
		{ id: 'z', isDevice: true, changes: { b: 2 } },
		{ id: 'new', isDevice: false, changes: { n: 1 } },
	];
	assert.deepEqual(cache.readPending('u', 'd'), moved);
	assert.equal(storage.getItem('settings_cache_pending_u_d'), null);
	// A tab closed before it could remove the old key moves the same entries again.
	storage.setItem('settings_cache_pending_u_d', old);
	assert.deepEqual(cache.readPending('u', 'd'), moved);
	cache.dropUser('u');
	assert.equal(storage.length, 0);
});

test('LocalStoragePrefsCache: a change an old tab made later goes behind the ones made before it', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	const cache = new LocalStoragePrefsCache();
	const id = (ms: number): string => `${ms.toString(36)}-0-x`;
	const t = 1_700_000_000_000;
	cache.appendPending('u', 'd', { id: id(t + 10), isDevice: false, changes: { a: 1 } });
	cache.appendPending('u', 'd', { id: id(t + 30), isDevice: false, changes: { a: 2 } });
	storage.setItem(
		'settings_cache_pending_u_d',
		JSON.stringify([
			{ isDevice: false, changes: { a: 0 } },
			{ id: id(t + 20), isDevice: false, changes: { a: 3 } },
			{ id: id(t + 40), isDevice: false, changes: { a: 4 } },
		]),
	);
	const order = [undefined, id(t + 10), id(t + 20), id(t + 30), id(t + 40)];
	assert.deepEqual(cache.readPending('u', 'd').map((c) => c.id), order);
	assert.deepEqual(new LocalStoragePrefsCache().readPending('u', 'd').map((c) => c.id), order, 'and stays there');
	assert.equal(storage.getItem('settings_cache_pending_u_d'), null);
});

test('LocalStoragePrefsCache: with no room to record what was not applied, no send is recorded', () => {
	const storage = makeStorageStub();
	const setItem = storage.setItem.bind(storage);
	storage.setItem = (key, value) => {
		if (key.includes('not_applied')) throw new DOMException('full', 'QuotaExceededError');
		setItem(key, value);
	};
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	const cache = new LocalStoragePrefsCache();
	cache.markSent('u', 'd', ['x'], ['privacy_default']);
	assert.deepEqual(cache.readSent('u', 'd'), [], 'the tab that waits sends it itself and is told');
});

test('LocalStoragePrefsCache: with no room to move it, the old queue is still read and kept', () => {
	const storage = makeStorageStub();
	(globalThis as unknown as { localStorage: Storage }).localStorage = storage;
	storage.setItem('settings_cache_pending_u_d', JSON.stringify([{ id: 'z', isDevice: false, changes: { b: 2 } }]));
	storage.setItem = () => {
		throw new Error('QuotaExceeded');
	};
	const cache = new LocalStoragePrefsCache();
	assert.deepEqual(cache.readPending('u', 'd').map((c) => c.id), ['z']);
	assert.notEqual(storage.getItem('settings_cache_pending_u_d'), null);
});

test('LocalStoragePrefsCache: a device id that begins with another does not read its changes', () => {
	(globalThis as unknown as { localStorage: Storage }).localStorage = makeStorageStub();
	const cache = new LocalStoragePrefsCache();
	cache.appendPending('u', 'd_1', { id: 'a_b', isDevice: false, changes: { a: 1 } });
	assert.deepEqual(cache.readPending('u', 'd'), []);
	assert.deepEqual(cache.readPending('u', 'd_1').map((c) => c.id), ['a_b']);
});

// ───────────────── fenceWrites + DropEpochs (sign-out fence) ─────────────────
//
// Mirrors settings.ts `cacheFor`: a handle is taken when a settings call
// starts, and `dropUserCache` bumps the user's epoch before sweeping.

function handleFor(inner: PrefsCache, epochs: DropEpochs, userId: string): PrefsCache {
	const taken = epochs.current(userId);
	return fenceWrites(inner, () => epochs.current(userId) === taken);
}

function dropUser(inner: PrefsCache, epochs: DropEpochs, userId: string): void {
	epochs.bump(userId);
	inner.dropUser(userId);
}

test('fenceWrites: a load still in flight at sign-out cannot put the bag back', () => {
	const inner = new InMemoryPrefsCache();
	const epochs = new DropEpochs();
	const inFlight = handleFor(inner, epochs, 'user-a');
	inFlight.writeUniversal('user-a', { resting_hr_bpm: 50 });

	dropUser(inner, epochs, 'user-a');
	// The fetch resolves after the sign-out swept the keys.
	inFlight.writeUniversal('user-a', { resting_hr_bpm: 52 });
	inFlight.writeDevice('user-a', 'd1', { theme: 'dark' });
	inFlight.appendPending('user-a', 'd1', { isDevice: false, changes: { a: 1 } });

	assert.equal(inner.readUniversal('user-a'), null);
	assert.equal(inner.readDevice('user-a', 'd1'), null);
	assert.deepEqual(inner.readPending('user-a', 'd1'), []);
});

test('fenceWrites: a stale drain cannot clear the queue a later session wrote', () => {
	const inner = new InMemoryPrefsCache();
	const epochs = new DropEpochs();
	const stale = handleFor(inner, epochs, 'user-a');
	dropUser(inner, epochs, 'user-a');

	const fresh = handleFor(inner, epochs, 'user-a');
	fresh.appendPending('user-a', 'd1', { isDevice: true, changes: { b: 2 } });
	stale.clearPending('user-a', 'd1');
	stale.updatePending('user-a', 'd1', () => []);
	stale.markSent('user-a', 'd1', ['late']);
	assert.deepEqual(fresh.readSent('user-a', 'd1'), []);

	assert.equal(inner.readPending('user-a', 'd1').length, 1);
});

test('fenceWrites: signing back in as the same user takes a handle that writes again', () => {
	const inner = new InMemoryPrefsCache();
	const epochs = new DropEpochs();
	dropUser(inner, epochs, 'user-a');
	const next = handleFor(inner, epochs, 'user-a');
	next.writeUniversal('user-a', { a: 1 });
	assert.deepEqual(inner.readUniversal('user-a'), { a: 1 });
});

test('fenceWrites: dropping one user leaves another user\'s handle live', () => {
	const inner = new InMemoryPrefsCache();
	const epochs = new DropEpochs();
	const b = handleFor(inner, epochs, 'user-b');
	dropUser(inner, epochs, 'user-a');
	b.writeUniversal('user-b', { a: 1 });
	assert.deepEqual(inner.readUniversal('user-b'), { a: 1 });
});
