// The offline queue of `settings.ts`, driven through a stand-in for the
// Supabase client: pushes go out one at a time in the order the changes were
// made, and a write that lands replaces only older queued values.

import { test, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { InMemoryPrefsCache } from './settings_cache';
import type { PrefsBag } from './settings_overlay';

type Answer = { data: unknown; error: { message: string; code?: string } | null; status?: number };
const offline: Answer = { data: null, error: { message: 'Failed to fetch' } };

let merges: PrefsBag[] = [];
let onMerge: (call: number, changes: PrefsBag) => Promise<Answer> | Answer = () => offline;
let serverPrefs: PrefsBag = {};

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

// Node has one, and the channel `settingsPing` would open on it never closes,
// which keeps the test process alive.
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

const settings = await import('./settings');
const { loadSettings, updateUniversal, withoutSuperseded } = settings;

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
	settings.__setCacheForTests(cache);
	deviceId = settings.getDeviceId();
	merges = [];
	serverPrefs = {};
	onMerge = () => offline;
});

test('a newer change that fails while an older one is being sent stays queued and in the bag', async () => {
	const older = gate();
	onMerge = async (call) => {
		if (call !== 1) return offline;
		await older.passed;
		return { data: { locale: 'de' }, error: null };
	};
	const first = updateUniversal(user, { locale: 'de' });
	const second = updateUniversal(user, { locale: 'fr' });
	await tick();
	assert.deepEqual(merges, [{ locale: 'de' }], 'the newer change waits its turn');
	older.open();
	await Promise.all([first, second]);
	assert.deepEqual(merges, [{ locale: 'de' }, { locale: 'fr' }]);
	assert.deepEqual(cache.readPending(user, deviceId), [{ isDevice: false, changes: { locale: 'fr' } }]);
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test('a queued change is not replayed once a later write of the same key has landed', async () => {
	await updateUniversal(user, {
		locale: 'de',
		week_start_day: 1,
		run_goals: { g1: { distance_m: 1000 }, g2: { distance_m: 2000 } },
	});
	assert.equal(cache.readPending(user, deviceId).length, 1);

	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await updateUniversal(user, { locale: 'fr', run_goals: { g1: { distance_m: 9000 } } });
	assert.deepEqual(cache.readPending(user, deviceId), [
		{ isDevice: false, changes: { week_start_day: 1, run_goals: { g2: { distance_m: 2000 } } } },
	]);
	assert.deepEqual(cache.readUniversal(user), {
		locale: 'fr',
		week_start_day: 1,
		run_goals: { g1: { distance_m: 9000 }, g2: { distance_m: 2000 } },
	});

	merges = [];
	serverPrefs = { locale: 'fr', run_goals: { g1: { distance_m: 9000 } } };
	await loadSettings(user);
	assert.deepEqual(merges, [{ week_start_day: 1, run_goals: { g2: { distance_m: 2000 } } }]);
	assert.deepEqual(cache.readPending(user, deviceId), []);
});

test('a change made while the queue drains is sent after it, and what the drain could not send stays queued', async () => {
	cache.appendPending(user, deviceId, { isDevice: false, changes: { week_start_day: 1 } });
	cache.appendPending(user, deviceId, { isDevice: false, changes: { locale: 'de' } });
	cache.appendPending(user, deviceId, { isDevice: false, changes: { map_style: 'dark' } });
	const held = gate();
	const draining = gate();
	onMerge = async (call, changes) => {
		if (call === 1) {
			draining.open();
			await held.passed;
		}
		if ('map_style' in changes) return offline;
		return { data: { locale: changes.locale ?? 'de' }, error: null };
	};
	const load = loadSettings(user);
	await draining.passed;
	const write = updateUniversal(user, { locale: 'fr' });
	await tick();
	held.open();
	const [loaded] = await Promise.all([load, write]);
	assert.deepEqual(merges, [
		{ week_start_day: 1 },
		{ locale: 'de' },
		{ map_style: 'dark' },
		{ locale: 'fr' },
	]);
	assert.deepEqual(cache.readPending(user, deviceId), [{ isDevice: false, changes: { map_style: 'dark' } }]);
	assert.equal(loaded.universal.locale, 'fr', 'the load never hands back the older value');
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
	assert.equal(cache.readUniversal(user)?.map_style, 'dark');
});

test('a refused change is undone without losing the changes waiting beside it', async () => {
	serverPrefs = { preferred_unit: 'km' };
	await loadSettings(user);
	const older = gate();
	onMerge = async (call) => {
		if (call === 1) {
			await older.passed;
			return { data: null, error: { message: 'check', code: '23514' }, status: 400 };
		}
		return offline;
	};
	const refused = updateUniversal(user, { privacy_default: 'nobody' });
	const queued = updateUniversal(user, { locale: 'fr' });
	older.open();
	await assert.rejects(refused);
	await queued;
	assert.deepEqual(cache.readUniversal(user), { preferred_unit: 'km', locale: 'fr' });
});

test('a stored key supersedes only its own bag, goal by goal, and never the weekly claim', () => {
	const claim = { id: 'g9', distance_m: 5000, entry: { distance_m: 5000 } };
	const queue = [
		{ isDevice: true, changes: { locale: 'it' } },
		{ isDevice: false, changes: { locale: 'de', run_goals: { g1: { d: 1 }, g2: { d: 2 } }, new_weekly_goal: claim } },
		{ isDevice: false, changes: { run_goals: { g1: null } } },
	];
	assert.deepEqual(
		withoutSuperseded(queue, false, { locale: 'fr', run_goals: { g1: { d: 9 } }, new_weekly_goal: claim }),
		[
			{ isDevice: true, changes: { locale: 'it' } },
			{ isDevice: false, changes: { run_goals: { g2: { d: 2 } }, new_weekly_goal: claim } },
		],
	);
	assert.deepEqual(withoutSuperseded(queue, false, { map_style: 'dark' }), queue);
	assert.deepEqual(withoutSuperseded(queue, false, { run_goals: null }).map((c) => Object.keys(c.changes)), [
		['locale'],
		['locale', 'new_weekly_goal'],
	]);
});
