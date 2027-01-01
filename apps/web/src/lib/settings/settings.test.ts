// The offline queue of `settings.ts`, driven through a stand-in for the
// Supabase client: pushes go out one at a time in the order the changes were
// made, each is in the queue before it is sent and leaves it when it lands,
// and a write that lands replaces only older queued values.

import { test, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { registerHooks } from 'node:module';
import { InMemoryPrefsCache, applyPrefsChanges } from './settings_cache';
import type { PrefsBag } from './settings_overlay';
import { onSettingsReadAgain } from './settings_refresh';
import { onSettingsNotKept } from './settings_not_kept';
import { SettingsNotAppliedError } from './settings_write';

type Answer = { data: unknown; error: { message: string; code?: string } | null; status?: number };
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
let sends: (MergeParams & { name: string })[] = [];
/// How far the server's clock is ahead of this device's.
let serverAheadMs = 0;
/// The highest number the server has seen on the sender's line.
let lineKnown: number | null = null;
let notApplied: string[] = [];
const serverNow = (): number => (Date.now() + serverAheadMs) * 1000;
let readClock = (): Answer => ({ data: serverNow(), error: null });
let onMerge: (call: number, changes: PrefsBag) => Promise<Answer> | Answer = () => offline;
let serverPrefs: PrefsBag = {};
let afterRead: () => Promise<void> = async () => {};

type Session = { user: { id: string }; access_token: string } | null;
let signedInAs: string | null = 'user-1';
let getSession: () => Promise<{ data: { session: Session }; error: unknown }>;
const readSignIn = async (): Promise<{ data: { session: Session }; error: unknown }> => ({
	data: { session: signedInAs === null ? null : { user: { id: signedInAs }, access_token: `token-${signedInAs}` } },
	error: null,
});

const read = {
	select: () => read,
	eq: () => read,
	maybeSingle: async () => {
		const row = { data: { prefs: serverPrefs }, error: null };
		await afterRead();
		return row;
	},
	upsert: async () => ({ error: null }),
};

(globalThis as { __settingsTestSupabase?: unknown }).__settingsTestSupabase = {
	from: () => read,
	auth: { getSession: () => getSession() },
	rpc: (name: string, params: MergeParams) => {
		const request = {
			setHeader: () => {
				return request;
			},
			abortSignal: async () => {
				if (name === 'settings_clock_us') return readClock();
				sends.push({ name, ...params });
				if (Math.abs(serverNow() - params.p_sent_us) > 30_000_000) {
					return { data: { clock_us: serverNow() }, error: null };
				}
				merges.push(params.p_changes);
				const answer = await onMerge(merges.length, params.p_changes);
				return answer.data === null ? answer : { ...answer, data: { clock_us: serverNow(), prefs: answer.data, not_applied: notApplied, line_n: lineKnown } };
			},
		};
		return request;
	},
};

// Node has one, and the channel `settingsPing` would open on it never closes,
// which keeps the test process alive.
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

const settings = await import('./settings');
/// A query makes it a module of its own, as a newly opened page has.
const freshPage = (name: string): string => `./settings.ts?fresh=${name}`;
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
	sends = [];
	serverAheadMs = 0;
	notApplied = [];
	lineKnown = null;
	readClock = () => ({ data: serverNow(), error: null });
	signedInAs = user;
	getSession = readSignIn;
	serverPrefs = {};
	afterRead = async () => {};
	onMerge = () => offline;
});

const inQueue = (): PrefsBag[] => cache.readPending(user, deviceId).map((c) => c.changes);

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
	assert.deepEqual(inQueue(), [{ locale: 'fr' }]);
	assert.equal(cache.readUniversal(user)?.locale, 'fr');
});

test('the caller is told of a change that was queued, not of one sent or refused', async () => {
	const told: string[] = [];
	const save = (value: string) => updateUniversal(user, { locale: value }, () => told.push(value));
	await save('offline');
	onMerge = (_call, changes) => ({ data: changes, error: null });
	await save('sent');
	onMerge = () => ({ data: null, error: { message: 'refused', code: '23514' } });
	await assert.rejects(save('refused'));
	assert.deepEqual(told, ['offline']);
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
	assert.deepEqual(inQueue(), [{ week_start_day: 1, run_goals: { g2: { distance_m: 2000 } } }]);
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
	assert.deepEqual(inQueue(), [{ map_style: 'dark' }]);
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
	assert.deepEqual(inQueue(), [{ locale: 'fr' }], 'the refused change left the queue, the other stayed');
});

test('a refused change made before the server ever answered keeps the change waiting behind it on screen', async () => {
	const older = gate();
	onMerge = async (call) => {
		if (call !== 1) return offline;
		await older.passed;
		return { data: null, error: { message: 'check', code: '23514' }, status: 400 };
	};
	const cold = 'user-never-loaded';
	signedInAs = cold;
	const refused = updateUniversal(cold, { privacy_default: 'nobody' });
	const waiting = updateUniversal(cold, { locale: 'fr' });
	older.open();
	await assert.rejects(refused);
	await waiting;
	assert.deepEqual(settings.peekCachedSettings(cold).universal, { locale: 'fr' });
});

test('a change is in the queue before it is sent, in the order made across both bags, and leaves it when it lands', async () => {
	const first = gate();
	onMerge = async (call, changes) => {
		if (call === 1) await first.passed;
		return { data: { ...changes }, error: null };
	};
	const sent = updateUniversal(user, { locale: 'de' });
	const waits = settings.updateDevice(user, { map_style: 'dark' });
	const last = updateUniversal(user, { privacy_zones: ['home'] });
	await tick();
	assert.deepEqual(merges, [{ locale: 'de' }]);
	const stored = cache.readPending(user, deviceId);
	assert.deepEqual(
		stored.map((c) => [c.isDevice, c.changes]),
		[
			[false, { locale: 'de' }],
			[true, { map_style: 'dark' }],
			[false, { privacy_zones: ['home'] }],
		],
		'a tab closed now leaves all three for the next load',
	);
	assert.equal(new Set(stored.map((c) => c.id)).size, 3);
	assert.ok(stored.every((c) => typeof c.id === 'string' && c.id !== ''));
	first.open();
	await Promise.all([sent, waits, last]);
	assert.deepEqual(inQueue(), []);
});

test('what a closed tab left queued, with or without ids, is replayed once in order', async () => {
	cache.appendPending(user, deviceId, { isDevice: false, changes: { locale: 'de' } });
	cache.appendPending(user, deviceId, { id: 'kept-id', isDevice: false, changes: { week_start_day: 1 } });
	cache.appendPending(user, deviceId, { isDevice: false, changes: { map_style: 'dark' } });
	onMerge = (call, changes) => (call === 2 ? offline : { data: { ...serverPrefs, ...changes }, error: null });
	await loadSettings(user);
	assert.deepEqual(merges, [{ locale: 'de' }, { week_start_day: 1 }]);
	const left = cache.readPending(user, deviceId);
	assert.deepEqual(left.map((c) => c.changes), [{ week_start_day: 1 }, { map_style: 'dark' }]);
	assert.equal(left[0].id, 'kept-id');
	assert.ok(typeof left[1].id === 'string' && left[1].id !== '', 'an entry stored without an id is given one');

	merges = [];
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await loadSettings(user);
	assert.deepEqual(merges, [{ week_start_day: 1 }, { map_style: 'dark' }]);
	assert.deepEqual(inQueue(), []);
	await loadSettings(user);
	assert.equal(merges.length, 2, 'nothing is replayed twice');
});

test('a load whose rows were read before a write landed does not put the older bag back', async () => {
	serverPrefs = { locale: 'en', week_start_day: 1 };
	await loadSettings(user);
	const reads = gate();
	const reading = gate();
	afterRead = async () => {
		reading.open();
		await reads.passed;
	};
	const load = loadSettings(user);
	await reading.passed;
	onMerge = () => ({ data: { locale: 'fr', week_start_day: 1, map_style: 'dark' }, error: null });
	await updateUniversal(user, { locale: 'fr' });
	reads.open();
	const loaded = await load;
	assert.deepEqual(cache.readUniversal(user), { locale: 'fr', week_start_day: 1, map_style: 'dark' });
	assert.equal(loaded.universal.locale, 'fr');

	afterRead = async () => {};
	serverPrefs = { locale: 'it' };
	assert.equal((await loadSettings(user)).universal.locale, 'it', 'the next load is stamped as usual');
});

test('an older queued "clear every goal" is replayed with the goals written after it put back', async () => {
	await updateUniversal(user, { run_goals: null });
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await updateUniversal(user, { run_goals: { g1: { distance_m: 5000 } } });
	assert.deepEqual(inQueue(), [{ run_goals: null }, { run_goals: { g1: { distance_m: 5000 } } }]);
	merges = [];
	await loadSettings(user);
	assert.deepEqual(merges, [{ run_goals: null }, { run_goals: { g1: { distance_m: 5000 } } }]);
	assert.deepEqual(inQueue(), []);
});

test('an older queued clear of every goal is kept, with the goals stored after it queued again behind it', () => {
	const queue = [
		{ id: 'a', isDevice: false, changes: { run_goals: null, locale: 'de' } },
		{ id: 'b', isDevice: false, changes: { run_goals: { g2: { distance_m: 2000 } } } },
	];
	const kept = withoutSuperseded(queue, false, { run_goals: { g1: { distance_m: 9000 }, g3: null } });
	assert.deepEqual(
		kept.map((c) => c.changes),
		[
			{ run_goals: null, locale: 'de' },
			{ run_goals: { g2: { distance_m: 2000 } } },
			{ run_goals: { g1: { distance_m: 9000 } } },
		],
	);
	assert.equal(kept[0].id, 'a');
	assert.deepEqual(withoutSuperseded(queue, false, { run_goals: { g3: null } }), queue);
	assert.deepEqual(withoutSuperseded(queue, true, { run_goals: { g1: { distance_m: 1 } } }), queue);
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

test('a change that removes a key keeps the removal while it is queued', async () => {
	await updateUniversal(user, { map_style: undefined });
	assert.deepEqual(JSON.parse(JSON.stringify(inQueue())), [{ map_style: null }], 'JSON storage drops an undefined key');
});

test('a load with nothing to send returns at once, whatever this tab is still sending', async () => {
	const held = gate();
	onMerge = async (_call, changes) => {
		await held.passed;
		return { data: { ...changes }, error: null };
	};
	const write = updateUniversal(user, { locale: 'fr' });
	await tick();
	assert.equal((await loadSettings(user)).universal.locale, 'fr');
	assert.deepEqual(merges, [{ locale: 'fr' }]);
	held.open();
	await write;
});

test('a queued change the server refuses on replay leaves the queue and the screen', async () => {
	serverPrefs = { locale: 'en' };
	cache.appendPending(user, deviceId, { id: 'a', isDevice: false, changes: { locale: 'xx' } });
	onMerge = () => ({ data: null, error: { message: 'check', code: '23514' }, status: 400 });
	assert.equal((await loadSettings(user)).universal.locale, 'en');
	assert.deepEqual(inQueue(), []);
	assert.deepEqual(cache.readSent(user, deviceId), [], 'a refused change is not recorded as sent');
});

test('a queued weekly goal is shown once on a load that finds a change still being sent', async () => {
	const claim = { id: 'g1', distance_m: 5000, entry: { distance_m: 5000 } };
	await updateUniversal(user, { new_weekly_goal: claim });
	const shown = cache.readUniversal(user);
	const held = gate();
	onMerge = async () => {
		await held.passed;
		return offline;
	};
	const write = updateUniversal(user, { locale: 'fr' });
	await tick();
	const load = loadSettings(user);
	await tick();
	held.open();
	await write;
	assert.deepEqual((await load).universal, { ...shown, locale: 'fr' });
});

test('with nobody signed in a change is refused to the caller, and a drain keeps the queue', async () => {
	signedInAs = null;
	await assert.rejects(updateUniversal(user, { locale: 'fr' }), { code: 'signed_out' });
	assert.deepEqual(inQueue(), []);
	cache.appendPending(user, deviceId, { id: 'a', isDevice: false, changes: { locale: 'de' } });
	await loadSettings(user);
	assert.deepEqual(merges, []);
	assert.deepEqual(inQueue(), [{ locale: 'de' }]);
});

test('a sign-in that could not be refreshed keeps the change queued', async () => {
	getSession = async () => ({ data: { session: null }, error: new Error('refresh failed') });
	await updateUniversal(user, { locale: 'fr' });
	assert.deepEqual(merges, []);
	assert.deepEqual(inQueue(), [{ locale: 'fr' }]);
});

/// A server that stores what it is sent, and holds reads and answers on ask.
function storingServer(prefs: PrefsBag): { reads: ReturnType<typeof gate>; answers: ReturnType<typeof gate> } {
	const reads = gate();
	const answers = gate();
	serverPrefs = prefs;
	afterRead = () => reads.passed;
	onMerge = async (_call, changes) => {
		await answers.passed;
		serverPrefs = applyPrefsChanges(serverPrefs, changes);
		return { data: { ...serverPrefs }, error: null };
	};
	return { reads, answers };
}

test('a change made during the first read of all leaves the privacy zones to add to, not to replace', async () => {
	const home = { lat: 1, lng: 2, radius_m: 200 };
	const work = { lat: 3, lng: 4, radius_m: 250 };
	const { reads, answers } = storingServer({ privacy_zones: [home], safety_overdue_minutes: 60 });
	const load = loadSettings(user);
	const other = updateUniversal(user, { dashboard_hidden_cards: ['volume'] });
	reads.open();
	const loaded = await load;
	assert.equal(loaded.universalUnknown, undefined);
	assert.deepEqual(loaded.universal.dashboard_hidden_cards, ['volume'], 'the change shows on top of what was read');
	assert.equal(settings.effective(loaded, 'safety_overdue_minutes'), 60, 'Safety does not say Off');

	// What /settings/privacy does with the picker's Save: the list it read, and the new zone.
	const shown = settings.effective<PrefsBag[]>(loaded, 'privacy_zones') ?? [];
	const save = updateUniversal(user, { privacy_zones: [...shown, work] });
	answers.open();
	await Promise.all([other, save]);
	assert.deepEqual(serverPrefs.privacy_zones, [home, work]);
	assert.deepEqual(cache.readUniversal(user), serverPrefs);
});

test('a change that fails or is refused during the first read does not set that read aside', async () => {
	for (const answer of [offline, { data: null, error: { message: 'check', code: '23514' }, status: 400 }]) {
		cache = new InMemoryPrefsCache();
		settings.__setCacheForTests(cache);
		settings.dropUserCache(user);
		const { reads } = storingServer({ safety_overdue_minutes: 60 });
		onMerge = () => answer;
		const load = loadSettings(user);
		await updateUniversal(user, { locale: 'fr' }).catch(() => undefined);
		reads.open();
		const loaded = await load;
		assert.equal(loaded.universal.safety_overdue_minutes, 60);
		assert.equal(loaded.universal.locale, answer === offline ? 'fr' : undefined);
		assert.equal(loaded.universalUnknown, undefined);
	}
});

test('a device change stored during the reads sets only the device bag aside', async () => {
	cache.writeUniversal(user, { locale: 'en' });
	const { reads, answers } = storingServer({ locale: 'it' });
	const load = loadSettings(user);
	answers.open();
	await settings.updateDevice(user, { map_style: 'dark' });
	reads.open();
	assert.equal((await load).universal.locale, 'it');
});

test("changes made before the account's settings were ever read are shown and never pass for them", async () => {
	const cold = 'user-cold';
	signedInAs = cold;
	afterRead = async () => {
		throw new Error('offline');
	};
	await updateUniversal(cold, { dashboard_hidden_cards: ['volume'] });
	assert.equal(cache.readUniversal(cold), null);
	for (const seen of [settings.peekCachedSettings(cold), await loadSettings(cold)]) {
		assert.deepEqual(seen.universal, { dashboard_hidden_cards: ['volume'] });
		assert.equal(seen.universalUnknown, true);
		assert.equal(settings.knownEffective(seen, 'privacy_zones'), null);
		assert.deepEqual(settings.knownEffective(seen, 'dashboard_hidden_cards'), ['volume']);
	}

	onMerge = () => ({ data: null, error: { message: 'check', code: '23514' }, status: 400 });
	await assert.rejects(updateUniversal(cold, { privacy_default: 'nobody' }));
	assert.equal((await loadSettings(cold)).universalUnknown, true, 'an undone change does not leave an empty bag behind');
});

test('a saved copy holding only what is queued is not the account\'s; one holding more is', async () => {
	const old = 'user-old-copy';
	afterRead = async () => {
		throw new Error('offline');
	};
	cache.appendPending(old, deviceId, { id: 'a', isDevice: false, changes: { locale: 'fr' } });
	cache.writeUniversal(old, { locale: 'fr' });
	assert.equal((await loadSettings(old)).universalUnknown, true);
	cache.writeUniversal(old, { locale: 'fr', week_start_day: 1 });
	assert.equal((await loadSettings(old)).universalUnknown, undefined);
});

const near = (us: number, ms: number): void => assert.ok(Math.abs(us - ms * 1000) < 2_000_000, `${us} is not near ${ms}`);

test('a change is sent with its id and the time it was made, on the server\'s clock', async () => {
	serverAheadMs = 3 * 86_400_000;
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	// The page may think it knows the clock: the answer that applies nothing
	// corrects it, and the same change goes out again.
	await updateUniversal(user, { locale: 'de' });
	assert.deepEqual(merges, [{ locale: 'de' }], 'applied once');
	const sent = sends.at(-1);
	assert.equal(sent?.name, 'merge_my_settings_in_order');
	near(sent?.p_made_us ?? 0, Date.now() + serverAheadMs);
	assert.ok(new Set(sends.map((c) => c.p_change_id)).size === 1);

	serverAheadMs = -86_400_000;
	await updateUniversal(user, { map_style: 'dark' });
	near(sends.at(-1)?.p_made_us ?? 0, Date.now() + serverAheadMs);
	assert.deepEqual(inQueue(), []);
});

test('a change queued an hour ago is dated an hour ago, and one with no time as older than all', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	const hourAgo = Date.now() - 3_600_000;
	cache.appendPending(user, deviceId, { isDevice: false, changes: { map_style: 'dark' } });
	cache.appendPending(user, deviceId, { id: `${hourAgo.toString(36)}-0-abc`, isDevice: false, changes: { locale: 'de' } });
	await loadSettings(user);
	const applied = sends.slice(-2);
	assert.equal(applied[0].p_made_us, 0);
	near(applied[1].p_made_us, hourAgo);
});

test('two changes made in one millisecond keep their order', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await Promise.all([1, 2, 3, 4].map((n) => updateUniversal(user, { week_start_day: n })));
	const times = sends.slice(-4).map((c) => c.p_made_us);
	assert.deepEqual(times, [...new Set(times)].sort((a, b) => a - b));
	assert.deepEqual(merges.at(-1), { week_start_day: 4 });
});

test('a change the server holds a newer value for shows the newer one', async () => {
	onMerge = () => ({ data: { privacy_default: 'private' }, error: null });
	notApplied = ['privacy_default'];
	const shown: unknown[] = [];
	const stop = onSettingsReadAgain((s) => shown.push(s.universal.privacy_default));
	await assert.rejects(updateUniversal(user, { privacy_default: 'public' }), (e) => {
		assert.ok(e instanceof SettingsNotAppliedError);
		assert.deepEqual(e.keys, ['privacy_default']);
		return true;
	});
	stop();
	assert.deepEqual(shown, ['private'], 'the open page is given it');
	assert.equal(cache.readUniversal(user)?.privacy_default, 'private');
	assert.deepEqual(inQueue(), []);
});

test('a server whose clock never agrees leaves the change queued', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	const drift = (): number => (serverAheadMs += 86_400_000);
	const own = Object.getOwnPropertyDescriptor(Date, 'now');
	const realNow = Date.now.bind(Date);
	Date.now = () => realNow() + drift();
	try {
		await updateUniversal(user, { locale: 'fr' });
	} finally {
		if (own) Object.defineProperty(Date, 'now', own);
	}
	assert.deepEqual(merges, []);
	assert.deepEqual(inQueue(), [{ locale: 'fr' }]);
});

test('goals queued again behind a clear carry the time of the change that stored them', () => {
	const at = 1_700_000_000_000;
	const kept = withoutSuperseded(
		[{ id: 'a', isDevice: false, changes: { run_goals: null } }],
		false,
		{ run_goals: { g1: { distance_m: 1 } } },
		{ id: `${at.toString(36)}-4-xyz`, stamp: { line: 'l', n: 4 } },
	);
	assert.equal(parseInt(kept[1].id ?? '', 36), at);
	assert.deepEqual(kept[1].stamp, { line: 'l', n: 4 });
});

/// Two offline changes with the clock `firstAheadMs` ahead for the first one.
async function offlineThenClockPutRight(firstAheadMs: number): Promise<void> {
	onMerge = () => offline;
	readClock = () => offline;
	const realNow = Date.now.bind(Date);
	try {
		Date.now = () => realNow() + firstAheadMs;
		await updateUniversal(user, { privacy_default: 'public' });
	} finally {
		Date.now = realNow;
	}
	await updateUniversal(user, { privacy_default: 'private' });
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	readClock = () => ({ data: serverNow(), error: null });
	sends = [];
	await loadSettings(user);
}

test('two changes of one browser are numbered in order, and a moved clock is said to be', async () => {
	for (const ahead of [3_600_000, -3_600_000]) {
		await offlineThenClockPutRight(ahead);
		const [first, second] = sends.slice(-2);
		assert.deepEqual([first.p_changes, second.p_changes], [{ privacy_default: 'public' }, { privacy_default: 'private' }]);
		assert.equal(first.p_line, second.p_line);
		assert.ok((second.p_n ?? 0) > (first.p_n ?? 0));
		assert.equal(first.p_certain, false, 'made on another clock than the one it is sent on');
		assert.equal(second.p_certain, true);
	}
});

test('a change left by a closed tab is certain only when the clock is where it was', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await updateUniversal(user, { locale: 'fr' });
	const at = Date.now() - 60_000;
	const left = (n: number, ahead?: number) => ({
		id: `${(at + n).toString(36)}-${n}-abc`,
		isDevice: false,
		changes: { [`k${n}`]: n },
		stamp: { line: 'closed', n, ...(ahead !== undefined && { ahead, heard: Date.now() * 1000 - 5_000_000 }) },
	});
	cache.appendPending(user, deviceId, left(1, 0));
	cache.appendPending(user, deviceId, left(2, 7_200_000_000));
	cache.appendPending(user, deviceId, left(3));
	sends = [];
	await loadSettings(user);
	assert.deepEqual(sends.map((c) => c.p_certain), [true, false, false]);
	near(sends[0].p_made_us, at);
	near(sends[1].p_made_us, Date.now() - 5000);
});

test('the numbers go on after a reload and start a new line after a sign-out', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await updateUniversal(user, { locale: 'fr' });
	const before = sends.at(-1);
	cache.writeLine(user, deviceId, { line: before?.p_line ?? '', n: 40 });
	await updateUniversal(user, { locale: 'de' });
	assert.deepEqual([sends.at(-1)?.p_line, sends.at(-1)?.p_n], [before?.p_line, 41], 'past what another tab has taken');
	settings.dropUserCache(user);
	await updateUniversal(user, { locale: 'es' });
	assert.notEqual(sends.at(-1)?.p_line, before?.p_line);
});

test('a browser put back to an earlier state goes on under a new line, and its change is kept', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	await updateUniversal(user, { locale: 'fr' });
	const old = sends.at(-1);
	onMerge = (call, changes) => {
		notApplied = call === 2 ? ['locale', 'privacy_zones'] : [];
		return { data: { ...changes }, error: null };
	};
	lineKnown = 500;
	await assert.rejects(
		updateUniversal(user, { locale: 'de', map_style: 'dark', privacy_zones: [], privacy_zones_from: [] }),
		(e: { keys?: readonly string[] }) => {
			assert.deepEqual(e.keys, ['privacy_zones']);
			return true;
		},
	);
	const [refused, again] = sends.slice(-2);
	assert.equal(sends.length, 3);
	assert.deepEqual(again.p_changes, { locale: 'de' }, 'only what its number lost is sent again');
	assert.equal(refused.p_line, old?.p_line);
	assert.notEqual(again.p_line, old?.p_line);
	assert.equal(again.p_n, refused.p_n);
	assert.equal(again.p_change_id, `${refused.p_change_id}/line`);
	assert.equal(again.p_made_us, refused.p_made_us);
	lineKnown = null;
	await updateUniversal(user, { locale: 'es' });
	assert.deepEqual([sends.at(-1)?.p_line, sends.at(-1)?.p_n], [again.p_line, (again.p_n ?? 0) + 1]);
});

test('a change that lost to a newer one of another device is not sent again', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	notApplied = ['locale'];
	lineKnown = 1;
	await assert.rejects(updateUniversal(user, { locale: 'fr' }));
	assert.equal(sends.length, 1);
});

test('a refused token on the clock reading reaches the person, and drops nothing that waits', async () => {
	// Two clocks that contradict leave only a wide reading, so the next send reads.
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	const fresh = (await import(freshPage('clock'))) as typeof settings;
	fresh.__setCacheForTests(cache);
	readClock = () => ({ data: null, error: { message: 'JWT expired', code: 'PGRST301' } });
	cache.appendPending(user, deviceId, { id: 'x', isDevice: false, changes: { locale: 'de' } });
	await fresh.loadSettings(user);
	assert.deepEqual(inQueue(), [{ locale: 'de' }], 'the drain keeps what waits');
	await assert.rejects(fresh.updateUniversal(user, { privacy_default: 'private' }), { code: 'PGRST301' });
	assert.deepEqual(merges, []);
	assert.deepEqual(inQueue(), [{ locale: 'de' }]);
});

test('a slow first reading of the clock is taken again', async () => {
	onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
	const fresh = (await import(freshPage('slow'))) as typeof settings;
	fresh.__setCacheForTests(new InMemoryPrefsCache());
	const realNow = Date.now.bind(Date);
	let late = 0;
	let reads = 0;
	Date.now = () => realNow() + late;
	readClock = () => {
		const data = Date.now() * 1000;
		if (reads++ === 0) late += 8000;
		return { data, error: null };
	};
	try {
		await fresh.updateUniversal(user, { locale: 'de' });
		assert.equal(reads, 2);
		near(sends.at(-1)?.p_sent_us ?? 0, Date.now());
	} finally {
		Date.now = realNow;
	}
});

/// Runs `work` with the wall clock `ms` ahead of where it was, and nothing
/// said to the page's other clock: a computer that slept, or a clock moved on.
async function laterBy<T>(ms: number, work: () => Promise<T>): Promise<T> {
	const realNow = Date.now;
	Date.now = () => realNow() + ms;
	try {
		return await work();
	} finally {
		Date.now = realNow;
	}
}

test('a change made offline after the computer slept is certain, unless it was the clock that moved', async () => {
	const hour = 3_600_000;
	for (const slept of [true, false]) {
		cache = new InMemoryPrefsCache();
		settings.__setCacheForTests(cache);
		serverAheadMs = 0;
		onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
		await updateUniversal(user, { locale: 'fr' });
		const madeAt = await laterBy(2 * hour, async () => {
			onMerge = () => offline;
			await updateUniversal(user, { privacy_zones: [] });
			return Date.now();
		});
		await laterBy(5 * hour, async () => {
			if (!slept) serverAheadMs = -5 * hour;
			onMerge = (_call, changes) => ({ data: { ...changes }, error: null });
			await loadSettings(user);
		});
		assert.deepEqual(sends.at(-1)?.p_changes, { privacy_zones: [] });
		assert.equal(sends.at(-1)?.p_certain, slept);
		if (slept) near(sends.at(-1)?.p_made_us ?? 0, madeAt);
	}
});

test('a waiting change the server did not take is said once and shown', async () => {
	let said = 0;
	const shown: unknown[] = [];
	onMerge = () => ({ data: { privacy_zones: ['theirs'] }, error: null });
	let left = 0;
	const leave = (changes: PrefsBag) =>
		cache.appendPending(user, deviceId, { id: `left-${left++}`, isDevice: false, changes });

	notApplied = ['time_zone'];
	leave({ time_zone: 'UTC' });
	await loadSettings(user);
	notApplied = ['privacy_zones'];
	leave({ privacy_zones: [] });
	const stopShowing = onSettingsReadAgain((s) => shown.push(s.universal.privacy_zones));
	const loaded = await loadSettings(user);
	stopShowing();
	assert.deepEqual(loaded.universal.privacy_zones, ['theirs']);
	assert.deepEqual(shown, [['theirs']]);

	let stop = onSettingsNotKept(() => said++);
	assert.equal(said, 1, 'the shell that listens later still hears of it, and not of a key nobody chose');
	stop();
	notApplied = [];
	await loadSettings(user);
	stop = onSettingsNotKept(() => said++);
	assert.equal(said, 1);

	stop();
	notApplied = ['privacy_zones'];
	leave({ privacy_zones: [] });
	await loadSettings(user);
	settings.dropUserCache(user);
	stop = onSettingsNotKept(() => said++);
	stop();
	assert.equal(said, 1, 'the next person is not told');
});
