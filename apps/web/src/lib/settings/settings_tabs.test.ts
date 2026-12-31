// Two tabs of one browser over one settings queue: two instances of
// `settings.ts` sharing one cache (the shared `localStorage`), one stand-in
// server and one fake `navigator.locks`.

import { test, beforeEach, after } from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { InMemoryPrefsCache } from './settings_cache';
import type { PrefsBag } from './settings_overlay';
import { settingsQueueLockName, underSettingsLock } from './settings_lock';

type Answer = { data: unknown; error: { message: string; code?: string } | null };
const offline: Answer = { data: null, error: { message: 'Failed to fetch' } };

let merges: PrefsBag[] = [];
let serverPrefs: PrefsBag = {};
let onMerge: (call: number, changes: PrefsBag) => Promise<Answer> | Answer = () => offline;

const read = {
	select: () => read,
	eq: () => read,
	maybeSingle: async () => ({ data: { prefs: serverPrefs }, error: null }),
	upsert: async () => ({ error: null }),
};

(globalThis as { __settingsTestSupabase?: unknown }).__settingsTestSupabase = {
	from: () => read,
	rpc: async (_name: string, params: { p_changes: PrefsBag }) => {
		merges.push(params.p_changes);
		return onMerge(merges.length, params.p_changes);
	},
};

Object.defineProperty(globalThis, 'BroadcastChannel', { value: undefined, configurable: true });

registerHooks({
	resolve(specifier, context, nextResolve) {
		if (specifier.endsWith('/core/supabase')) {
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
	serverPrefs = {};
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
