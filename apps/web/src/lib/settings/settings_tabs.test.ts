// Two tabs of one browser over one settings queue: two instances of
// `settings.ts` sharing one cache (the shared `localStorage`), one stand-in
// server and one fake `navigator.locks`.

import { test, beforeEach, after, mock } from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { InMemoryPrefsCache, LocalStoragePrefsCache, applyPrefsChanges } from './settings_cache';
import type { PrefsBag } from './settings_overlay';
import { settingsQueueLockName, underSettingsLock } from './settings_lock';

type Answer = { data: unknown; error: { message: string; code?: string } | null };
const offline: Answer = { data: null, error: { message: 'Failed to fetch' } };

type MergeParams = {
	p_changes: PrefsBag;
	p_change_id: string;
	p_made_us: number;
	p_sent_us: number;
	p_certain: boolean;
	p_line?: string;
	p_n?: number;
};
let merges: PrefsBag[] = [];
let sends: MergeParams[] = [];
let serverPrefs: PrefsBag = {};
let notApplied: (changes: PrefsBag) => string[] = () => [];
let onMerge: (call: number, changes: PrefsBag) => Promise<Answer> | Answer = () => offline;

type Session = { user: { id: string }; access_token: string } | null;
let signedInAs = 'user-1';
let getSession: () => Promise<{ data: { session: Session }; error: unknown }>;
const readSignIn = async (): Promise<{ data: { session: Session }; error: unknown }> => ({
	data: { session: { user: { id: signedInAs }, access_token: `token-${signedInAs}` } },
	error: null,
});
let bearers: string[] = [];

const read = {
	select: () => read,
	eq: () => read,
	maybeSingle: async () => ({ data: { prefs: serverPrefs }, error: null }),
	upsert: async () => ({ error: null }),
};

(globalThis as { __settingsTestSupabase?: unknown }).__settingsTestSupabase = {
	from: () => read,
	auth: { getSession: () => getSession() },
	rpc: (name: string, params: MergeParams) => {
		let bearer = '';
		const request = {
			setHeader: (_name: string, value: string) => {
				bearer = value;
				return request;
			},
			abortSignal: async () => {
				if (name === 'settings_clock_us') return { data: Date.now() * 1000, error: null };
				bearers.push(bearer);
				merges.push(params.p_changes);
				sends.push(params);
				const answer = await onMerge(merges.length, params.p_changes);
				return answer.data === null
					? answer
					: { ...answer, data: { clock_us: Date.now() * 1000, prefs: answer.data, not_applied: notApplied(params.p_changes) } };
			},
		};
		return request;
	},
};

Object.defineProperty(globalThis, 'BroadcastChannel', { value: undefined, configurable: true });

registerHooks({
	resolve(specifier, context, nextResolve) {
		if (/\/(core\/)?supabase$/.test(specifier) && !specifier.startsWith('@')) {
			return {
				url: 'data:text/javascript,export const supabase = globalThis.__settingsTestSupabase;',
				shortCircuit: true,
			};
		}
		return nextResolve(specifier, context);
	},
});

/// Exclusive locks by name, granted in the order asked for.
class FakeLocks {
	private tails = new Map<string, Promise<unknown>>();
	requested: string[] = [];
	refuse = false;

	request<T>(name: string, task: () => Promise<T>): Promise<T> {
		this.requested.push(name);
		if (this.refuse) return Promise.reject(new DOMException('refused', 'SecurityError'));
		const before = this.tails.get(name) ?? Promise.resolve();
		const run = before.then(task);
		this.tails.set(
			name,
			run.then(
				() => undefined,
				() => undefined,
			),
		);
		return run;
	}
}

const nav = (globalThis as { navigator: object }).navigator;
const ownLocks = Object.getOwnPropertyDescriptor(nav, 'locks');
let locks: FakeLocks;

function installLocks(value: unknown): void {
	Object.defineProperty(nav, 'locks', { value, configurable: true });
}

after(() => {
	if (ownLocks) Object.defineProperty(nav, 'locks', ownLocks);
	else delete (nav as { locks?: unknown }).locks;
});

type Tab = typeof import('./settings');
const tabA: Tab = await import('./settings');
// A query makes it a second module instance: its own order, its own unsent list.
const secondTab = './settings.ts?tab=b';
const tabB: Tab = await import(secondTab);

const user = 'user-1';
let cache: InMemoryPrefsCache;
let deviceId: string;

function gate(): { open: () => void; passed: Promise<void> } {
	let open = (): void => {};
	const passed = new Promise<void>((resolve) => {
		open = resolve;
	});
	return { open, passed };
}

const tick = (): Promise<void> => new Promise((resolve) => setTimeout(resolve, 0));

beforeEach(() => {
	cache = new InMemoryPrefsCache();
	tabA.__setCacheForTests(cache);
	tabB.__setCacheForTests(cache);
	deviceId = tabA.getDeviceId();
	locks = new FakeLocks();
	installLocks(locks);
	merges = [];
	sends = [];
	bearers = [];
	signedInAs = user;
	getSession = readSignIn;
	serverPrefs = {};
	notApplied = () => [];
	onMerge = () => offline;
});

const inQueue = (): PrefsBag[] => cache.readPending(user, deviceId).map((c) => c.changes);

test('the two instances are two tabs: separate module state over one cache', () => {
	assert.notEqual(tabA, tabB);
	assert.notEqual(tabA.loadSettings, tabB.loadSettings);
});

test('a tab that loads while another tab is sending a change does not send it again', async () => {
	const held = gate();
	onMerge = async (_call, changes) => {
		await held.passed;
		return { data: { ...changes }, error: null };
	};
	const write = tabA.updateUniversal(user, { locale: 'de' });
	await tick();
	assert.deepEqual(merges, [{ locale: 'de' }]);
	assert.deepEqual(inQueue(), [{ locale: 'de' }], 'written ahead, so the other tab can see it');

	const load = tabB.loadSettings(user);
	await tick();
	await tick();
	assert.deepEqual(merges, [{ locale: 'de' }], 'the loading tab waits for the lock');

	held.open();
	await write;
	const loaded = await load;
	assert.deepEqual(merges, [{ locale: 'de' }]);
	assert.deepEqual(inQueue(), []);
	assert.equal(loaded.universal.locale, 'de');
	assert.ok(locks.requested.every((name) => name === settingsQueueLockName(user)));
});

test('without the lock API the same load sends the change a second time', async () => {
	// The fault the lock closes, so the test above cannot pass for another reason.
	installLocks(undefined);
	const held = gate();
	onMerge = async (_call, changes) => {
		await held.passed;
		return { data: { ...changes }, error: null };
	};
	const write = tabA.updateUniversal(user, { locale: 'de' });
	await tick();
	const load = tabB.loadSettings(user);
	await tick();
	await tick();
	held.open();
	await Promise.all([write, load]);
	assert.deepEqual(merges, [{ locale: 'de' }, { locale: 'de' }]);
});

test("a change another tab's drain already sent is not sent again by the tab that made it", async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return { data: { ...changes }, error: null };
	};
	// Tab A holds the lock on one change, with a second waiting behind it in
	// its own order: that one asks for the lock only once the first settles.
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	const second = tabA.updateUniversal(user, { locale: 'fr' });
	await tick();
	// Tab B's load asks for the lock in between, and its drain finds the
	// second change in the queue.
	const load = tabB.loadSettings(user);
	await tick();
	await tick();
	assert.deepEqual(merges, [{ map_style: 'dark' }]);
	assert.deepEqual(inQueue(), [{ map_style: 'dark' }, { locale: 'fr' }]);

	held.open();
	await Promise.all([first, second, load]);
	assert.deepEqual(merges, [{ map_style: 'dark' }, { locale: 'fr' }], 'each change reached the server once');
	assert.deepEqual(inQueue(), []);
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test('each tab sends in turn, and the change made last is the last one sent for its key', async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return { data: { ...changes }, error: null };
	};
	// Tab A holds the lock on an unrelated change.
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	await tick();
	// Tab B's older change and tab A's newer one both wait; A's own chain puts
	// its newer one behind its first, B's waits on the lock.
	const older = tabB.updateUniversal(user, { locale: 'de', week_start_day: 1 });
	const newer = tabA.updateUniversal(user, { locale: 'fr' });
	await tick();
	assert.deepEqual(merges, [{ map_style: 'dark' }], 'one tab sends at a time');

	held.open();
	await Promise.all([first, older, newer]);
	assert.equal(merges.length, 3);
	const sentLocales = (merges as PrefsBag[]).map((c) => c.locale).filter((l) => l !== undefined);
	assert.equal(sentLocales[sentLocales.length - 1], 'fr', 'the change made last is the last one sent for its key');
	assert.deepEqual(inQueue(), []);
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test('an older change still waiting sends only what a newer one from another tab did not replace', async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	await tick();
	// Tab B: one change waiting on the lock, and the older one behind it in
	// B's own order. Tab A's newer one is queued after both and asks for the
	// lock before B's older one does.
	const ahead = tabB.updateUniversal(user, { voice_cues: true });
	const older = tabB.updateUniversal(user, { locale: 'de', week_start_day: 1 });
	const newer = tabA.updateUniversal(user, { locale: 'fr' });
	await tick();
	assert.deepEqual(inQueue(), [
		{ map_style: 'dark' },
		{ voice_cues: true },
		{ locale: 'de', week_start_day: 1 },
		{ locale: 'fr' },
	]);

	held.open();
	await Promise.all([first, ahead, older, newer]);
	assert.deepEqual(merges, [{ map_style: 'dark' }, { voice_cues: true }, { locale: 'fr' }, { week_start_day: 1 }]);
	assert.deepEqual(inQueue(), []);
});

test('a refused lock request falls back to the in-tab order and still sends', async () => {
	locks.refuse = true;
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await tabA.updateUniversal(user, { locale: 'de' });
	assert.deepEqual(merges, [{ locale: 'de' }]);
	assert.deepEqual(inQueue(), []);
});

test('a task that fails under the lock is not run a second time', async () => {
	let runs = 0;
	await assert.rejects(
		underSettingsLock(user, async () => {
			runs++;
			throw new Error('boom');
		}),
		/boom/,
	);
	assert.equal(runs, 1);
});

test('with no lock manager the task runs at once', async () => {
	installLocks(undefined);
	assert.equal(await underSettingsLock(user, async () => 7), 7);
});

/// A browser whose queue lost `changes` to another tab's write: the queue is
/// read, written over from before the append, and nothing says it was sent.
function overwrite(gone: PrefsBag): void {
	cache.updatePending(user, deviceId, (queue) =>
		queue.filter((c) => JSON.stringify(c.changes) !== JSON.stringify(gone)),
	);
}

const stores: InstanceType<typeof LocalStoragePrefsCache>[] = [];
function sharedStorage(hooks: { afterGet?: () => void }): Map<string, string> {
	const items = new Map<string, string>();
	const storage = {
		get length() {
			return items.size;
		},
		key: (i: number) => [...items.keys()][i] ?? null,
		getItem: (k: string) => {
			const value = items.get(k) ?? null;
			hooks.afterGet?.();
			return value;
		},
		setItem: (k: string, v: string) => void items.set(k, v),
		removeItem: (k: string) => void items.delete(k),
	};
	stores.length = 0;
	for (let i = 0; i < 2; i++) {
		const store = new LocalStoragePrefsCache();
		Object.defineProperty(store, 'store', { value: storage });
		stores.push(store);
	}
	return items;
}

test('an entry overwritten by another tab, not sent by it, is sent from memory', async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	await tick();
	const lost = tabB.updateUniversal(user, { locale: 'fr' });
	overwrite({ locale: 'fr' });
	assert.deepEqual(inQueue(), [{ map_style: 'dark' }]);
	held.open();
	await Promise.all([first, lost]);
	assert.deepEqual(merges, [{ map_style: 'dark' }, { locale: 'fr' }]);
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test('an overwritten entry that cannot be sent goes back where it was, ahead of newer ones', async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return call === 2 ? offline : { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	await tick();
	const lost = tabB.updateUniversal(user, { locale: 'de', week_start_day: 1 });
	const newer = tabB.updateUniversal(user, { locale: 'fr' });
	overwrite({ locale: 'de', week_start_day: 1 });
	held.open();
	await Promise.all([first, lost, newer]);
	assert.deepEqual(merges, [{ map_style: 'dark' }, { locale: 'de', week_start_day: 1 }, { locale: 'fr' }]);
	assert.deepEqual(inQueue(), [{ week_start_day: 1 }], 'the newer value replaced the older one');
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test("a missing entry that lands leaves another tab's newer change alone", async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return call === 3 ? offline : { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	await tick();
	const lost = tabA.updateUniversal(user, { locale: 'de' });
	await new Promise((resolve) => setTimeout(resolve, 5));
	const newer = tabB.updateUniversal(user, { locale: 'fr' });
	overwrite({ locale: 'de' });
	held.open();
	await Promise.all([first, lost, newer]);
	const locales = merges.map((c) => c.locale).filter((l) => l !== undefined);
	assert.deepEqual(locales.sort(), ['de', 'fr']);
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test('a sent entry another tab puts back is not sent again', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	cache.appendPending(user, deviceId, { id: 'a', isDevice: false, changes: { locale: 'de' } });
	await tabA.loadSettings(user);
	cache.appendPending(user, deviceId, { id: 'a', isDevice: false, changes: { locale: 'de' } });
	serverPrefs = { locale: 'fr' };
	assert.equal((await tabB.loadSettings(user)).universal.locale, 'fr');
	assert.deepEqual(merges, [{ locale: 'de' }]);
	assert.deepEqual(inQueue(), []);
});

test('an entry appended while another tab rewrites the queue is kept', () => {
	const hooks: { afterGet?: () => void } = {};
	const items = sharedStorage(hooks);
	const [a, b] = stores;
	a.appendPending(user, 'd', { id: 'one', isDevice: false, changes: { locale: 'de' } });
	hooks.afterGet = () => {
		hooks.afterGet = undefined;
		b.appendPending(user, 'd', { id: 'two', isDevice: false, changes: { week_start_day: 1 } });
	};
	a.updatePending(user, 'd', (queue) => queue.filter((c) => c.id !== 'one'));
	assert.deepEqual(b.readPending(user, 'd').map((c) => c.id), ['two']);
	a.updatePending(user, 'd', () => []);
	assert.equal(items.size, 0);
});

test("a change the other tab's drain had refused is refused to the tab that made it", async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		if ('privacy_default' in changes) return { data: null, error: { message: 'check', code: '23514' } };
		return { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	const refused = tabA.updateUniversal(user, { privacy_default: 'nobody' });
	const told = assert.rejects(refused);
	await tick();
	const load = tabB.loadSettings(user);
	await tick();
	await tick();
	held.open();
	await Promise.all([first, load, told]);
	assert.equal(cache.readUniversal(user)?.privacy_default, undefined);
});

test("a change the other tab's drain sent and the server did not take is not saved for the tab that made it", async () => {
	const held = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		return { data: 'privacy_default' in changes ? { privacy_default: 'private' } : { ...changes }, error: null };
	};
	notApplied = (changes) => ('privacy_default' in changes ? ['privacy_default'] : []);
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	const told = assert.rejects(tabA.updateUniversal(user, { privacy_default: 'public' }), {
		code: 'not_applied',
		keys: ['privacy_default'],
	});
	await tick();
	const load = tabB.loadSettings(user);
	await tick();
	await tick();
	held.open();
	await Promise.all([first, load, told]);
	assert.equal(merges.length, 2, 'the other tab sent it');
	assert.equal(cache.readUniversal(user)?.privacy_default, 'private');
});

test('a change refused for want of consent is refused to the tab that made it, after the rest of it was stored', async () => {
	const held = gate();
	const answered = new Set<string>();
	onMerge = async (call, changes) => {
		if (call === 1) await held.passed;
		// The server answers an id it knows without looking at the change.
		const id = sends[call - 1].p_change_id;
		if (!answered.has(id) && 'body_weight_kg' in changes) {
			return { data: null, error: { message: 'consent', code: '42501' } };
		}
		answered.add(id);
		serverPrefs = { ...serverPrefs, ...('body_weight_kg' in changes ? {} : changes) };
		return { data: serverPrefs, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	const told = assert.rejects(tabA.updateUniversal(user, { locale: 'fr', body_weight_kg: 50 }), { code: '42501' });
	await tick();
	const load = tabB.loadSettings(user);
	await tick();
	await tick();
	held.open();
	await Promise.all([first, load, told]);
	assert.equal(serverPrefs.locale, 'fr');
	const [whole, rest] = sends.slice(1).map((s) => s.p_change_id);
	assert.equal(rest, `${whole}/rest`);
});

test('a zone edit still unsent is kept when a later one is stored, and both reach the server', async () => {
	const zone = (lat: number) => ({ lat, lng: 0, radius_m: 200 });
	serverPrefs = { privacy_zones: [zone(1), zone(7)] };
	cache.writeUniversal(user, { privacy_zones: [zone(1)] });
	onMerge = (call, changes) => {
		if (call === 1) return offline;
		serverPrefs = applyPrefsChanges(serverPrefs, changes);
		return { data: serverPrefs, error: null };
	};
	await tabA.updateUniversal(user, { privacy_zones: [zone(1), zone(8)], privacy_zones_from: [zone(1)] });
	await tabA.updateUniversal(user, {
		privacy_zones: [zone(1), zone(8), zone(9)],
		privacy_zones_from: [zone(1), zone(8)],
	});
	assert.equal(inQueue().length, 1);
	await tabA.loadSettings(user);
	assert.deepEqual(inQueue(), []);
	const lats = (serverPrefs.privacy_zones as { lat: number }[]).map((z) => z.lat).sort();
	assert.deepEqual(lats, [1, 7, 8, 9]);
	assert.deepEqual(cache.readUniversal(user), serverPrefs);
});

test('a send that never answers ends, frees the other tab and stays queued', { timeout: 10_000 }, async () => {
	mock.timers.enable({ apis: ['setTimeout'] });
	try {
		const turn = async (): Promise<void> => {
			for (let i = 0; i < 5; i++) await new Promise<void>((resolve) => setImmediate(resolve));
		};
		let answerLate = (_a: Answer): void => {};
		onMerge = (call, changes) =>
			call === 1
				? new Promise<Answer>((resolve) => {
						answerLate = resolve;
					})
				: { data: { ...changes }, error: null };
		const stuck = tabA.updateUniversal(user, { locale: 'de' });
		await turn();
		// The other tab's load waits its own limit, not the lock's.
		let loaded: PrefsBag | null = null;
		const load = tabB.loadSettings(user).then((s) => (loaded = s.universal));
		await turn();
		assert.equal(loaded, null);
		mock.timers.tick(tabB.DRAIN_WAIT_MS);
		await load;
		assert.equal((loaded as PrefsBag | null)?.locale, 'de', 'shown from the queue');
		const newer = tabB.updateUniversal(user, { locale: 'fr' });
		await turn();
		assert.deepEqual(merges, [{ locale: 'de' }]);

		onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
		mock.timers.tick(tabA.PUSH_LIMIT_MS);
		await stuck;
		await newer;
		await turn();
		assert.equal((merges.at(-1) as PrefsBag).locale, 'fr');
		assert.deepEqual(inQueue(), []);
		// The first answer arrives after all: it is older than what is stored.
		answerLate({ data: { locale: 'de' }, error: null });
		await turn();
		assert.equal(cache.readUniversal(user)?.locale, 'fr');
	} finally {
		mock.timers.reset();
	}
});

test('a load with an empty queue does not ask for the lock', async () => {
	serverPrefs = { locale: 'it' };
	assert.equal((await tabB.loadSettings(user)).universal.locale, 'it');
	assert.deepEqual(locks.requested, []);
});

test("a load whose rows were read before another tab's write landed keeps that write", async () => {
	serverPrefs = { locale: 'en' };
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	const reads = gate();
	const before = read.maybeSingle;
	read.maybeSingle = async () => {
		const row = await before();
		await reads.passed;
		return row;
	};
	try {
		const load = tabB.loadSettings(user);
		await tabA.updateUniversal(user, { locale: 'fr' });
		reads.open();
		assert.equal((await load).universal.locale, 'fr');
	} finally {
		read.maybeSingle = before;
	}
});

test('a change waiting for the lock is not sent once another account is signed in', async () => {
	const held = gate();
	onMerge = async (_call, changes) => {
		await held.passed;
		return { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	await tick();
	// Storage refuses the entry, so only this tab knows of it.
	const own = tabB.updateUniversal(user, { locale: 'fr' });
	overwrite({ locale: 'fr' });
	// And a load of the same account that will drain what is left.
	const load = tabB.loadSettings(user);
	await tick();
	signedInAs = 'user-2';
	held.open();
	await Promise.all([first, own, load]);
	assert.deepEqual(merges, [{ map_style: 'dark' }]);
	assert.deepEqual(bearers, ['Bearer token-user-1'], 'each send carries the token that was checked');
	assert.deepEqual(inQueue(), [{ locale: 'fr' }], "it stays in its own account's queue");
});

test('a change waiting when its account signs out is dropped with the queue', async () => {
	const held = gate();
	onMerge = async (_call, changes) => {
		await held.passed;
		return { data: { ...changes }, error: null };
	};
	const first = tabA.updateUniversal(user, { map_style: 'dark' });
	const waiting = tabA.updateUniversal(user, { locale: 'fr' });
	await tick();
	tabA.dropUserCache(user);
	held.open();
	await Promise.all([first, waiting]);
	assert.deepEqual(merges, [{ map_style: 'dark' }]);
	assert.equal(cache.readUniversal(user), null);
	assert.deepEqual(cache.readSent(user, deviceId), []);
});

test('two tabs number their changes on one line, so neither overtakes the other', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await tabA.updateUniversal(user, { locale: 'a' });
	await tabB.updateUniversal(user, { locale: 'b' });
	await tabA.updateUniversal(user, { locale: 'c' });
	assert.equal(new Set(sends.map((c) => c.p_line)).size, 1);
	const n = sends.map((c) => c.p_n ?? 0);
	assert.deepEqual(n, [n[0], n[0] + 1, n[0] + 2]);
});
