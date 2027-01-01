import { readSession } from '../core/session';
import { supabase } from '../core/supabase';
import { SIGN_IN_UNREAD, dbError } from '../core/supabase_error';
import { deviceIdentity, deviceIsSaved, getDeviceId } from './device_identity';
import {
	effective,
	effectivePreferredUnit,
	knownEffective,
	type LoadedSettings,
	type PrefsBag,
} from './settings_overlay';
import {
	DropEpochs,
	InMemoryPrefsCache,
	LocalStoragePrefsCache,
	applyPrefsChanges,
	fenceWrites,
	madeAt,
	type ChangeLine,
	type ChangeStamp,
	type PendingChange,
	type PrefsCache,
} from './settings_cache';
import {
	SIGNED_OUT,
	SettingsNotAppliedError,
	SettingsWriteError,
	drainQueue,
	pushOrQueue,
	pushWithoutRefusedHealthPrefs,
} from './settings_write';
import { forgetSettingsNotKept, settingsNotKept } from './settings_not_kept';
import { CLOCK_SAME_US, SettingsClock } from './settings_clock';
import { settingsPing } from './settings_ping';
import { ZONES_FROM_KEY, ZONES_KEY, zonesLeft } from './zone_changes';
import { underSettingsLock } from './settings_lock';
import { settingsMoment, settingsSaved, tellSettingsReadAgain } from './settings_refresh';
import type { JsonObject } from '../types';

/// Typed accessor for `user_settings` + `user_device_settings`.
///
/// The DB stores two opaque jsonb bags; this module is the only place that
/// knows how to merge them. Effective lookup order is:
///
///   1. device override (`user_device_settings.prefs`)
///   2. universal value (`user_settings.prefs`)
///   3. fallback supplied by the caller
///
/// Known keys are registered in `docs/backend/settings.md`. The pure overlay
/// helpers (`effective`, `LoadedSettings`, `PrefsBag`) live in
/// `./settings_overlay`; the offline-first cache primitive lives in
/// `./settings_cache`. Both are re-exported below so existing
/// `import { loadSettings, effective } from '#lib/settings/settings.ts'` callers
/// keep working unchanged.

export { effective, effectivePreferredUnit, knownEffective };
export { deviceIsSaved, getDeviceId };
export type { LoadedSettings, PrefsBag };

/// Module-level cache. `localStorage` when this browser keeps its device
/// id, in-memory when it does not (SSR / prerender, a private window,
/// blocked site data), so a page without storage still reads back what it
/// just saved. Chosen on first use, not at import. Exposed for tests via
/// `__setCacheForTests`.
const savedCache: PrefsCache = new LocalStoragePrefsCache();
const pageCache: PrefsCache = new InMemoryPrefsCache();
let cacheOverride: PrefsCache | null = null;

function activeCache(): PrefsCache {
	return cacheOverride ?? (deviceIsSaved() ? savedCache : pageCache);
}

/** @internal — test seam */
export function __setCacheForTests(next: PrefsCache): void {
	cacheOverride = next;
}

/** @internal — test seam */
export function __resetCacheForTests(): void {
	cacheOverride = null;
}

/// Drop every cached entry for [userId]. Wired into the auth store's
/// `logout()` so a subsequent sign-in as a different user on the same
/// browser can't read the previous user's bag.
export function dropUserCache(userId: string): void {
	dropEpochs.bump(userId);
	// A change still waiting its turn goes with the queue it was in.
	for (const waiting of unsettled.filter((w) => w.userId === userId)) settle(waiting);
	for (const key of [...serverBags.keys()]) {
		if (key === userId || key.startsWith(`${userId}/`)) serverBags.delete(key);
	}
	lines.delete(userId);
	forgetSettingsNotKept();
	savedCache.dropUser(userId);
	pageCache.dropUser(userId);
	cacheOverride?.dropUser(userId);
}

const dropEpochs = new DropEpochs();

/// Every push, a write's or the queue drain's, runs after the one before it
/// has settled, so the server receives changes in the order they were made
/// and whatever is in the queue when a write lands is older than that write.
///
/// Inside this tab that is the chain below. Between tabs of one browser, which
/// share the queue, each turn also holds the user's Web Locks lock, so a tab
/// that loads while another tab's change is in flight waits for it instead of
/// replaying it (decisions § 3647). Whoever holds the lock holds up every tab,
/// so each send under it ends within `PUSH_LIMIT_MS`.
let pushes: Promise<void> = Promise.resolve();

function inOrder<T>(userId: string, task: () => Promise<T>): Promise<T> {
	const run = pushes.then(() => underSettingsLock(userId, task));
	pushes = run.then(
		() => undefined,
		() => undefined,
	);
	return run;
}

/// How long one send may take, sign-in read included.
export const PUSH_LIMIT_MS = 10_000;

/// How long a load waits for the queue to be sent, its turn at the lock
/// included. The send goes on after it, and the bags returned already show
/// what is queued.
export const DRAIN_WAIT_MS = 3_000;

/// Changes written to the cache whose push has not settled yet.
interface Waiting {
	userId: string;
	change: PendingChange & { id: string };
}
const unsettled: Waiting[] = [];

/// Ids of queue entries this page wrote ahead of a push that has not settled:
/// the drain leaves them to their own push. Empty after a reload, so
/// everything a closed tab left in the queue is drained.
const sending = new Set<string>();

/// Pushes the server answered, per bag (`bagKey`), so `loadSettings` can tell
/// that a bag it read may be older than the one a push handed back.
const landings = new Map<string, number>();

function countLanding(key: string): void {
	landings.set(key, (landings.get(key) ?? 0) + 1);
}

/// Ids this tab put in the sent record; any other id there is another tab's.
const markedHere = new Set<string>();

function recordSent(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	ids: string[],
	lost: readonly string[] = [],
): void {
	for (const id of ids) markedHere.add(id);
	cache.markSent(userId, deviceId, ids, lost);
}

let made = 0;
let lastMade = 0;

/// This device's time for a change made now, later than the one before it even
/// within one millisecond. A clock that was moved back is followed.
function nextMade(): number {
	const now = Date.now();
	lastMade = now <= lastMade && lastMade - now < 1000 ? lastMade + 1 : now;
	return lastMade;
}

/// The id holds when the change was made (`madeAt`), which is what the server
/// orders it by, so an id given to an entry that had none says 0: older than
/// anything dated.
function newId(at: number = nextMade()): string {
	const random = Math.floor(Math.random() * 0x100000000).toString(36);
	return `${at.toString(36)}-${(made++).toString(36)}-${random}`;
}

const serverClock = new SettingsClock();

/// The last number this page took, per user. The cache holds the one every tab
/// shares; this is for a cache that keeps nothing.
const lines = new Map<string, ChangeLine>();

/// A reading of a clock nobody can move, taken as each change of this page is
/// made. It stops while the computer sleeps, so the wall clock may gain on it
/// innocently; nothing but a moved clock makes it lose.
const steady = new Map<string, number>();

/// How much more time passed on this device's clock than by the steady one
/// since a moment, in microseconds.
function gained(wallMs: number, steadyMs: number): number {
	return (Date.now() - wallMs - (performance.now() - steadyMs)) * 1000;
}

/// Both clocks when the server last answered this page.
let heardAt: { wall: number; steady: number } | null = null;

function hearClock(clockUs: unknown, sentMs: number): void {
	const received = Date.now();
	serverClock.hear(clockUs, sentMs, received);
	heardAt = { wall: received, steady: performance.now() };
}

function nextStamp(cache: PrefsCache, userId: string, deviceId: string): ChangeStamp {
	serverClock.restore(cache.readClock(userId));
	const mine = lines.get(userId);
	const held = cache.readLine(userId, deviceId) ?? mine ?? { line: Math.random().toString(36).slice(2), n: 0 };
	let next: ChangeLine = { line: held.line, n: Math.max(held.n, mine?.line === held.line ? mine.n : 0) + 1 };
	cache.writeLine(userId, deviceId, next);
	// Storage that refuses the number would let another tab overtake this one on
	// the same line, so this page then counts on a line of its own.
	if (cache.readLine(userId, deviceId)?.n !== next.n && mine?.line !== held.line) {
		next = { line: Math.random().toString(36).slice(2), n: 1 };
	}
	lines.set(userId, next);
	// A clock put back since the server was heard no longer differs from it by
	// what is known. One that gained is most often a computer that slept: what is
	// known is kept, and counts only if it still holds when the change is sent
	// (`dated`; the server answers a send whose clock is off with its own).
	const putBack = heardAt !== null && gained(heardAt.wall, heardAt.steady) < -CLOCK_SAME_US;
	const clock = putBack ? null : serverClock.state;
	return { ...next, ...(clock && { ahead: serverClock.ahead ?? 0, heard: clock.heard }) };
}

/// A line the server knows further than this browser has counted: the browser
/// was put back to an earlier state (a restored profile), so its next numbers
/// read as old ones. It goes on counting under a new name, and a change made
/// under the old one is then ordered by its time.
const renamed = new Map<string, string>();

function stampAfterRestore(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	stamp: ChangeStamp,
	known: unknown,
): ChangeStamp | null {
	const held = cache.readLine(userId, deviceId);
	const mine = lines.get(userId);
	if (!renamed.has(stamp.line)) {
		const counted = [held, mine].map((l) => (l?.line === stamp.line ? l.n : stamp.n));
		if (!(Number(known) > Math.max(...counted))) return null;
		const line = Math.random().toString(36).slice(2);
		renamed.set(stamp.line, line);
		const under = <T extends ChangeLine>(l: T): T => (l.line === stamp.line ? { ...l, line } : l);
		if (held) cache.writeLine(userId, deviceId, under(held));
		if (mine) lines.set(userId, under(mine));
		cache.updatePending(userId, deviceId, (queue) =>
			queue.map((c) => (c.stamp ? { ...c, stamp: under(c.stamp) } : c)),
		);
	}
	return { ...stamp, line: renamed.get(stamp.line) ?? stamp.line };
}

/// When the change was made on the server's clock, and whether that is known.
/// It is when the clock was not moved between the making and now: the
/// difference from the server's is what it was then, or this page saw both
/// moments and as much time passed by the steady clock. Otherwise it is a
/// guess, no earlier than the last the server was heard before it.
function dated({ id, stamp }: PendingChange): { madeUs: number; certain: boolean } {
	const at = madeAt(id);
	const ahead = serverClock.ahead;
	if (!(at > 0) || ahead === null) return { madeUs: 0, certain: false };
	const madeUs = serverClock.at(at) ?? 0;
	const then = steady.get(id ?? '');
	const gain = then === undefined ? null : gained(at, then);
	const certain =
		gain !== null && gain <= CLOCK_SAME_US
			? gain >= -CLOCK_SAME_US
			: stamp?.ahead !== undefined && Math.abs(stamp.ahead - ahead) <= CLOCK_SAME_US;
	return { madeUs: certain ? madeUs : Math.max(madeUs, stamp?.heard ?? 0), certain };
}

/// The change takes its place in the queue before it is sent, so one still
/// waiting its turn when the tab closes is replayed by the next load.
function wait(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean, changes: PrefsBag): Waiting {
	const stamp = nextStamp(cache, userId, deviceId);
	const waiting: Waiting = { userId, change: { id: newId(), isDevice, changes: wireDelta(changes), stamp } };
	steady.set(waiting.change.id, performance.now());
	unsettled.push(waiting);
	sending.add(waiting.change.id);
	cache.appendPending(userId, deviceId, waiting.change);
	return waiting;
}

function settle(waiting: Waiting): void {
	sending.delete(waiting.change.id);
	const at = unsettled.indexOf(waiting);
	if (at === -1) return;
	unsettled.splice(at, 1);
}

/// Whether `a` was made after `b`, by this browser's numbers when they share a
/// line and otherwise by the times in their ids.
function madeAfter(a: PendingChange, b: PendingChange): boolean {
	if (a.stamp && a.stamp.line === b.stamp?.line) return a.stamp.n > b.stamp.n;
	return madeAt(a.id) > madeAt(b.id);
}

/// Where this change stands in the queue, or, when its entry is missing, the
/// place it would have: ahead of what this tab still has to send (which is sent
/// in the order made) and of what another tab made later.
function placeIn(queue: readonly PendingChange[], change: Waiting['change']): number {
	const at = queue.findIndex((c) => c.id === change.id);
	if (at !== -1) return at;
	const next = queue.findIndex((c) => sending.has(c.id ?? '') || madeAfter(c, change));
	return next === -1 ? queue.length : next;
}

function dropQueued(cache: PrefsCache, userId: string, deviceId: string, ids: ReadonlySet<string>): void {
	if (ids.size === 0) return;
	cache.updatePending(userId, deviceId, (queue) => queue.filter((c) => c.id === undefined || !ids.has(c.id)));
}

/// The send did not reach the server. The change is normally still in the queue
/// from before it was sent; one another tab's write overwrote goes back.
function keepQueued(cache: PrefsCache, userId: string, deviceId: string, waiting: Waiting, left: PrefsBag): void {
	settle(waiting);
	cache.updatePending(userId, deviceId, (queue) => {
		if (queue.some((c) => c.id === waiting.change.id)) return queue;
		const at = placeIn(queue, waiting.change);
		return [...queue.slice(0, at), { ...waiting.change, changes: left }, ...queue.slice(at)];
	});
}

/// The bags as the server last returned them, universal under the user id and
/// a device's under `<user id>/<device id>`: what a refused change is undone to.
const serverBags = new Map<string, PrefsBag>();

function bagKey(userId: string, deviceId: string, isDevice: boolean): string {
	return isDevice ? `${userId}/${deviceId}` : userId;
}

/// `bag` as the server returned it, with this browser's changes the server
/// does not hold yet (queued, or waiting their turn) applied in order.
function withUnsent(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	bag: PrefsBag,
	isDevice: boolean,
): PrefsBag {
	let out = bag;
	const sent = new Set(cache.readSent(userId, deviceId));
	const queue = cache.readPending(userId, deviceId).filter((c) => !sent.has(c.id ?? ''));
	const queued = new Set(queue.map((c) => c.id));
	const waiting = unsettled
		.filter((w) => w.userId === userId && !queued.has(w.change.id))
		.map((w) => w.change);
	for (const change of [...queue, ...waiting]) {
		if (change.isDevice === isDevice) out = applyPrefsChanges(out, change.changes);
	}
	return out;
}

function savedBag(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean): PrefsBag | null {
	return isDevice ? cache.readDevice(userId, deviceId) : cache.readUniversal(userId);
}

function saveBag(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean, bag: PrefsBag): void {
	if (isDevice) cache.writeDevice(userId, deviceId, bag);
	else cache.writeUniversal(userId, bag);
}

/// The bag to show: the saved copy, or with none the server's last answer, or
/// nothing at all, with this browser's unsent changes on top.
function shownBag(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean): PrefsBag {
	return (
		savedBag(cache, userId, deviceId, isDevice) ??
		withUnsent(cache, userId, deviceId, serverBags.get(bagKey(userId, deviceId, isDevice)) ?? {}, isDevice)
	);
}

/// Saves a bag this browser changed. One built on nothing but its own changes
/// is not saved, because read back it would pass for the account's: those
/// changes come back from the queue. A browser with no device row has no other
/// home for its device bag.
function saveChanged(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean, bag: PrefsBag): void {
	if (
		savedBag(cache, userId, deviceId, isDevice) === null &&
		!serverBags.has(bagKey(userId, deviceId, isDevice)) &&
		!(isDevice && !deviceIsSaved())
	) {
		return;
	}
	saveBag(cache, userId, deviceId, isDevice, bag);
}

/// The saved copy came from the server: it holds a key that is not merely
/// queued here, or nothing is queued for that bag. The phone's `_bagKnown`
/// (`packages/api_client/lib/src/settings_service.dart`) is the same rule.
function savedFromServer(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean): boolean {
	const saved = savedBag(cache, userId, deviceId, isDevice);
	if (saved === null) return false;
	const queued = new Set(
		cache
			.readPending(userId, deviceId)
			.filter((c) => c.isDevice === isDevice)
			.flatMap((c) => Object.keys(c.changes)),
	);
	return queued.size === 0 || Object.keys(saved).some((k) => !queued.has(k));
}

/// Both bags as they stand, marked when the universal one is not the account's.
function loadedBags(cache: PrefsCache, userId: string, deviceId: string): LoadedSettings {
	return {
		universal: shownBag(cache, userId, deviceId, false),
		device: shownBag(cache, userId, deviceId, true),
		...(serverBags.has(userId) || savedFromServer(cache, userId, deviceId, false)
			? {}
			: { universalUnknown: true as const }),
	};
}

function isBag(value: unknown): value is PrefsBag {
	return value != null && typeof value === 'object' && !Array.isArray(value);
}

/// `queue` without what a write of `stored` to one bag has just replaced on
/// the server: replaying the older value on the next load would put it back.
/// Every entry in `queue` must be older than that write, which `inOrder`
/// guarantees. An entry left with no key is dropped. `run_goals` is merged a
/// level down, so a stored goal replaces only the same goal id in an older
/// entry, and `new_weekly_goal` is kept because the server decides what it
/// becomes. An older entry that clears the whole `run_goals` key cannot be
/// trimmed to spare the newer goals, so it is kept and the stored goals are
/// queued again behind it: the replay clears, then puts back what was written
/// after the clear, dated as the change that stored them (`by`). Privacy zones
/// stored as an edit of a list leave an older edit what they did not undo
/// (`zonesLeft`). Mirrors
/// `withoutSupersededSettings` in `packages/api_client/lib/src/settings_service.dart`.
export function withoutSuperseded(
	queue: readonly PendingChange[],
	isDevice: boolean,
	stored: PrefsBag,
	by?: Pick<PendingChange, 'id' | 'stamp'>,
): PendingChange[] {
	const kept: PendingChange[] = [];
	let clearedBefore = false;
	for (const entry of queue) {
		if (entry.isDevice !== isDevice) {
			kept.push(entry);
			continue;
		}
		const rest: PrefsBag = {};
		const zones = ZONES_KEY in entry.changes && ZONES_KEY in stored;
		if (zones && Array.isArray(stored[ZONES_FROM_KEY])) Object.assign(rest, zonesLeft(entry.changes, stored));
		for (const [key, older] of Object.entries(entry.changes)) {
			if (zones && (key === ZONES_KEY || key === ZONES_FROM_KEY)) continue;
			if (key === 'new_weekly_goal' || !(key in stored)) {
				rest[key] = older;
				continue;
			}
			const newer = stored[key];
			if (key !== 'run_goals' || !isBag(newer)) continue;
			if (!isBag(older)) {
				rest[key] = older;
				clearedBefore = true;
				continue;
			}
			const goals = Object.entries(older).filter(([id]) => !(id in newer));
			if (goals.length > 0) rest[key] = Object.fromEntries(goals);
		}
		if (Object.keys(rest).length > 0) {
			kept.push({ ...entry, changes: rest });
		}
	}
	const newer = stored.run_goals;
	if (clearedBefore && isBag(newer)) {
		const again = Object.entries(newer).filter(([, goal]) => goal !== null && goal !== undefined);
		if (again.length > 0) {
			const id = newId(madeAt(by?.id) || undefined);
			const then = steady.get(by?.id ?? '');
			if (then !== undefined) steady.set(id, then);
			const stamp = by?.stamp && { stamp: by.stamp };
			kept.push({ id, isDevice, changes: { run_goals: Object.fromEntries(again) }, ...stamp });
		}
	}
	return kept;
}

/// What is left of this change to send, read once the lock is held: null when
/// the record says another tab already sent it (`readNotApplied` then has what
/// the server did not take), and otherwise the queue's entry
/// as it stands, which a later change landing from another tab may have trimmed
/// of the keys it replaced. An entry that is missing without a record was lost,
/// not sent (storage refused it, or a tab's write crossed another's), so the
/// change goes out from memory.
function stillToSend(cache: PrefsCache, userId: string, deviceId: string, waiting: Waiting): PrefsBag | null {
	const { id, changes } = waiting.change;
	if (cache.readSent(userId, deviceId).includes(id)) return null;
	return cache.readPending(userId, deviceId).find((c) => c.id === id)?.changes ?? changes;
}

/// A write of `sent` has landed: older queued values it replaced are dropped,
/// and the bag the server answered with gets back what the server does not
/// hold yet.
function landed(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	waiting: Waiting,
	sent: PrefsBag,
	stamped: boolean,
): void {
	settle(waiting);
	const { id, isDevice } = waiting.change;
	const without = (queue: readonly PendingChange[]): PendingChange[] => {
		const at = placeIn(queue, waiting.change);
		// Everything ahead of this change in the queue was made before it.
		const newer = queue.slice(at).filter((c) => c.id !== id);
		return [...withoutSuperseded(queue.slice(0, at), isDevice, sent, waiting.change), ...newer];
	};
	// Recorded before the entries go, so no tab can find one missing and unsent.
	const queue = cache.readPending(userId, deviceId);
	const kept = new Set(without(queue).map((c) => c.id));
	const replaced = queue.flatMap((c) => (c.id === undefined || kept.has(c.id) ? [] : [c.id]));
	recordSent(cache, userId, deviceId, [...new Set([...replaced, id])]);
	cache.updatePending(userId, deviceId, without);
	if (!stamped) return;
	if (isDevice) {
		const bag = cache.readDevice(userId, deviceId) ?? {};
		cache.writeDevice(userId, deviceId, withUnsent(cache, userId, deviceId, bag, true));
	} else {
		const bag = cache.readUniversal(userId) ?? {};
		cache.writeUniversal(userId, withUnsent(cache, userId, deviceId, bag, false));
	}
}

/// The bag without a change the server refused: the server's last answer with
/// the unsent changes on top, or `base` when the server has not answered yet.
function undone(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	waiting: Waiting,
	base: PrefsBag,
): PrefsBag {
	settle(waiting);
	dropQueued(cache, userId, deviceId, new Set([waiting.change.id]));
	const isDevice = waiting.change.isDevice;
	const server = serverBags.get(bagKey(userId, deviceId, isDevice));
	// With no answer from the server yet, the bag from before this change
	// stands in for it; changes made since are still waiting and go back on.
	return withUnsent(cache, userId, deviceId, server ?? base, isDevice);
}

/// The cache as one settings call sees it: once `dropUserCache(userId)`
/// has run, every write through this handle is discarded, so a fetch or
/// push still in flight at sign-out cannot put the bag back.
function cacheFor(userId: string): PrefsCache {
	const taken = dropEpochs.current(userId);
	return fenceWrites(activeCache(), () => dropEpochs.current(userId) === taken);
}

/// Synchronous cache peek. Returns the cached bags (or, on a cold cache,
/// only what is queued here) without touching the network. Useful for surfaces
/// that want to render bag-backed widgets before the `loadSettings`
/// promise resolves — e.g. the dashboard's Fitness / Intensity cards.
///
/// The hot path on a returning user gives accurate values immediately;
/// the cold path sets `universalUnknown`, and `effective<T>` falls through
/// to the caller's fallback. The trailing `loadSettings(...)` call
/// reconciles with the server.
export function peekCachedSettings(userId: string): LoadedSettings {
	const cache = activeCache();
	return loadedBags(cache, userId, getDeviceId());
}

export async function loadSettings(userId: string): Promise<LoadedSettings> {
	const { id: deviceId, saved: deviceSaved } = deviceIdentity();
	const cache = cacheFor(userId);
	const answered = (isDevice: boolean): number => landings.get(bagKey(userId, deviceId, isDevice)) ?? 0;
	const answeredBefore = { universal: answered(false), device: answered(true) };
	const sentBefore = new Set(cache.readSent(userId, deviceId));

	// Always attempt the server fetch so external mutations (mobile
	// edit, another tab, service-role write) are visible. The cache is
	// the offline-availability fallback: when the network fails we
	// return cached bags rather than throwing, so a signed-in offline
	// visit still gets a usable Settings + Dashboard. Writes use the
	// cache directly (write-through + pending queue in `updateUniversal`
	// / `updateDevice`), so an offline edit is never lost — it just
	// doesn't show up cross-device until the queue drains.
	try {
		const [universalRes, deviceRes] = await Promise.all([
			supabase.from('user_settings').select('prefs').eq('user_id', userId).maybeSingle(),
			// A browser that cannot keep its device id has no row to read
			// and gets none written: its overrides live in this page only.
			deviceSaved
				? supabase
						.from('user_device_settings')
						.select('prefs')
						.eq('user_id', userId)
						.eq('device_id', deviceId)
						.maybeSingle()
				: null,
		]);

		// Distinguish "row absent" (data: null, error: null) from
		// "network failed / RLS denied" (data: null, error: !=null).
		// supabase-js .maybeSingle() does NOT throw on transport
		// errors — it captures them in `error` and returns
		// `data: null`. Without this guard a route.abort or a
		// transient 5xx would look identical to "first sign-in,
		// auto-provision empty row", and the cache would be
		// overwritten with `{}` on every offline reload.
		if (universalRes.error || deviceRes?.error) {
			throw dbError(universalRes.error ?? deviceRes?.error);
		}

		// Auto-provision empty rows on first access so later UPDATEs
		// don't race on insert. Only fires when the read succeeded
		// AND returned no row — i.e. a true first-load, not a network
		// blip. Idempotent upsert (ON CONFLICT DO NOTHING via
		// ignoreDuplicates) rather than a bare insert: concurrent
		// loadSettings() calls (the layout + the page both load on a
		// cold paint) otherwise race select→insert and the loser 409s.
		// ignoreDuplicates preserves the "never overwrite existing prefs"
		// intent — an existing row is left untouched.
		if (!universalRes.data) {
			const provRes = await supabase
				.from('user_settings')
				.upsert({ user_id: userId, prefs: {} }, { onConflict: 'user_id', ignoreDuplicates: true });
			// Error-checked (#234): a silently failed provision used to leave
			// the 0-row update hole open. Throwing routes to the cache path.
			if (provRes.error) throw dbError(provRes.error);
		}
		if (deviceRes && !deviceRes.data) {
			const provRes = await supabase.from('user_device_settings').upsert(
				{
					user_id: userId,
					device_id: deviceId,
					platform: detectPlatform(),
					label: deviceLabel(),
					prefs: {},
				},
				{ onConflict: 'user_id,device_id', ignoreDuplicates: true },
			);
			if (provRes.error) throw dbError(provRes.error);
		}

		const universal: PrefsBag = (universalRes.data?.prefs as PrefsBag | null) ?? {};
		const device: PrefsBag = (deviceRes?.data?.prefs as PrefsBag | null) ?? {};

		// A change made while these reads were out goes on top of what they
		// returned. Only a push of the same bag answered meanwhile, here or in
		// another tab, sets that bag's read aside: it handed back a newer one.
		const sentElsewhere = cache
			.readSent(userId, deviceId)
			.some((id) => !sentBefore.has(id) && !markedHere.has(id));
		const take = (isDevice: boolean, before: number, bag: PrefsBag): void => {
			if (answered(isDevice) !== before) return;
			if (sentElsewhere && savedFromServer(cache, userId, deviceId, isDevice)) return;
			serverBags.set(bagKey(userId, deviceId, isDevice), bag);
			saveBag(cache, userId, deviceId, isDevice, withUnsent(cache, userId, deviceId, bag, isDevice));
		};
		take(false, answeredBefore.universal, universal);
		if (deviceRes) take(true, answeredBefore.device, device);
		if (toDrain(cache, userId, deviceId).length > 0) {
			await atMost(
				DRAIN_WAIT_MS,
				inOrder(userId, () => drainPending(cache, userId, deviceId)),
			);
		}

		// Read back: a change made offline has just been sent, or is still
		// queued, and the rows read above hold neither.
		return loadedBags(cache, userId, deviceId);
	} catch {
		// Network unreachable. Use cached bags so `effective<T>` lookups
		// resolve to the user's actual settings instead of falling
		// through to defaults that don't match reality. Cold-cache +
		// offline returns what is queued here, marked `universalUnknown`.
		return { ...loadedBags(cache, userId, deviceId), fromCache: true };
	}
}

/// The cache holds the server's values by now. Open settings pages are given
/// them, and the caller hears that what it saved is not what is stored.
function tellNotApplied(userId: string, keys: readonly string[]): never {
	tellSettingsReadAgain(peekCachedSettings(userId), settingsMoment());
	throw new SettingsNotAppliedError(keys);
}

/// Rejects when the server refused the change (RLS, CHECK, expired JWT), and
/// with `SettingsNotAppliedError` when it kept another value for a key of it;
/// resolves — having queued the change for a later drain and called
/// `onQueued` — when the network is what failed. See `./settings_write` for why the two must
/// not be treated alike.
export async function updateUniversal(
	userId: string,
	changes: PrefsBag,
	onQueued?: () => void,
): Promise<PrefsBag> {
	const deviceId = getDeviceId();
	const cache = cacheFor(userId);

	const base = shownBag(cache, userId, deviceId, false);
	const merged = applyPrefsChanges(base, changes);
	saveChanged(cache, userId, deviceId, false, merged);

	// The change shows at once; its push waits for every earlier one.
	const waiting = wait(cache, userId, deviceId, false, changes);
	let lost: readonly string[] = [];
	await inOrder(userId, async () => {
		// Dropped at a sign-out while it waited for its turn.
		if (!unsettled.includes(waiting)) return;
		const left = stillToSend(cache, userId, deviceId, waiting);
		if (left === null) {
			lost = cache.readNotApplied(userId, deviceId, waiting.change.id);
			return settle(waiting);
		}
		await pushOrQueue({
			push: async () => {
				const answer = await pushUniversal(cache, userId, deviceId, waiting.change, left);
				lost = answer.lost;
				landed(cache, userId, deviceId, waiting, left, answer.stamped);
			},
			// The change stays in the queue, verbatim, so a future
			// `loadSettings` drains it against a fresh server bag. Storing the
			// *changes* (not the merged result) means a concurrent write from
			// another device isn't clobbered on replay.
			queue: () => {
				keepQueued(cache, userId, deviceId, waiting, left);
				onQueued?.();
			},
			rollback: () =>
				saveChanged(cache, userId, deviceId, false, undone(cache, userId, deviceId, waiting, base)),
		});
	});
	settingsSaved();
	settingsPing.announce();
	if (lost.length > 0) tellNotApplied(userId, lost);

	return merged;
}

export async function updateDevice(userId: string, changes: PrefsBag): Promise<PrefsBag> {
	const deviceId = getDeviceId();
	const cache = cacheFor(userId);

	const base = shownBag(cache, userId, deviceId, true);
	const merged = applyPrefsChanges(base, changes);
	saveChanged(cache, userId, deviceId, true, merged);

	const waiting = wait(cache, userId, deviceId, true, changes);
	let lost: readonly string[] = [];
	await inOrder(userId, async () => {
		// Dropped at a sign-out while it waited for its turn.
		if (!unsettled.includes(waiting)) return;
		const left = stillToSend(cache, userId, deviceId, waiting);
		if (left === null) {
			lost = cache.readNotApplied(userId, deviceId, waiting.change.id);
			return settle(waiting);
		}
		await pushOrQueue({
			push: async () => {
				const answer = await pushDevice(cache, userId, deviceId, waiting.change, left);
				lost = answer.lost;
				landed(cache, userId, deviceId, waiting, left, answer.stamped);
			},
			queue: () => keepQueued(cache, userId, deviceId, waiting, left),
			rollback: () =>
				saveChanged(cache, userId, deviceId, true, undone(cache, userId, deviceId, waiting, base)),
		});
	});
	settingsSaved();
	settingsPing.announce();
	if (lost.length > 0) tellNotApplied(userId, lost);

	return merged;
}

/// The delta as the merge RPCs read it: a key whose value is null is removed.
/// `applyPrefsChanges` treats `undefined` the same way, but JSON drops an
/// undefined key on the wire, so it is spelled as null here.
function wireDelta(changes: PrefsBag): JsonObject {
	const out: JsonObject = {};
	for (const [k, v] of Object.entries(changes)) out[k] = v === undefined ? null : v;
	return out;
}

function asBag(value: unknown): PrefsBag | null {
	return value != null && typeof value === 'object' && !Array.isArray(value) ? (value as PrefsBag) : null;
}

/// Resolves with `work`, or after `ms` while `work` goes on.
async function atMost(ms: number, work: Promise<unknown>): Promise<void> {
	let timer: ReturnType<typeof setTimeout> | undefined;
	const waited = new Promise<void>((resolve) => {
		timer = setTimeout(resolve, ms);
	});
	try {
		await Promise.race([work, waited]);
	} finally {
		clearTimeout(timer);
	}
}

/// One send as `userId`, which ends within `PUSH_LIMIT_MS`: a request that
/// never answers would keep the lock, and with it every tab's settings. Past
/// the limit it is aborted and counts as not sent, and an answer that comes
/// after all is not read, so it cannot put an older bag over a newer one. The
/// merge RPCs act on whoever's token they carry, so the token is read here and
/// sent only when it is this user's.
async function sendAs<T>(
	userId: string,
	send: (authorization: string, signal: AbortSignal) => PromiseLike<T>,
): Promise<T> {
	const limit = new AbortController();
	let timer: ReturnType<typeof setTimeout> | undefined;
	const late = new Promise<never>((_resolve, reject) => {
		timer = setTimeout(() => {
			limit.abort();
			reject(new SettingsWriteError({ error: { message: 'settings_write_unanswered' } }));
		}, PUSH_LIMIT_MS);
	});
	const answered = async (): Promise<T> => {
		const { session, error } = await readSession().catch((e: unknown) => ({ session: null, error: dbError(e) }));
		if (error) throw new SettingsWriteError({ error: { message: error.message, code: SIGN_IN_UNREAD } });
		if (!session) throw new SettingsWriteError({ error: { message: 'Not signed in', code: SIGNED_OUT } });
		if (session.user.id !== userId) {
			throw new SettingsWriteError({ error: { message: 'settings_account_changed' } });
		}
		limit.signal.throwIfAborted();
		return send(`Bearer ${session.access_token}`, limit.signal);
	};
	try {
		return await Promise.race([answered(), late]);
	} finally {
		clearTimeout(timer);
	}
}

/// How many times one send may be answered "your clock is wrong" before it is
/// left queued for a later load.
const CLOCK_TRIES = 3;

/// How long a send may spend on reading the clock again when the answers are
/// slow, out of `PUSH_LIMIT_MS`.
const CLOCK_READ_MS = 4_000;

interface MergeAnswer {
	data: unknown;
	error: { message: string; code?: string } | null;
	status?: number;
	unsent?: boolean;
	lost?: readonly string[];
}

interface MergeTimes {
	p_change_id: string;
	p_made_us: number;
	p_sent_us: number;
	p_certain: boolean;
	p_line?: string;
	p_n?: number;
}

/// Reads the server's clock until it is known closely, or the time for that is
/// up. Answers with the refusal when there was one and no reading is known.
async function readClock(authorization: string, signal: AbortSignal): Promise<MergeAnswer | null> {
	const until = performance.now() + CLOCK_READ_MS;
	for (let reads = 0; reads < CLOCK_TRIES && serverClock.wide && performance.now() < until; reads++) {
		const asked = Date.now();
		const read = await supabase.rpc('settings_clock_us').setHeader('Authorization', authorization).abortSignal(signal);
		signal.throwIfAborted();
		if (read.error) return serverClock.state ? null : { ...read, unsent: true };
		hearClock(read.data, asked);
	}
	return null;
}

/// One merge, dated by the server's clock (decisions § 3695). A change
/// the server already holds a newer value for is not applied there, and the bag
/// it answers with says so. An answer without a bag means our idea of the clock
/// was off and nothing was applied: the answer corrects it and the send is made
/// again. Resolves with the bag as `data`.
async function mergeInOrder(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	change: PendingChange & { id: string },
	changes: PrefsBag,
	merge: (p_changes: ReturnType<typeof wireDelta>, times: MergeTimes, authorization: string, signal: AbortSignal) => PromiseLike<MergeAnswer>,
	answeredAs: string = change.id,
): Promise<MergeAnswer> {
	return sendAs(userId, async (authorization, signal) => {
		serverClock.restore(cache.readClock(userId));
		let { stamp } = change;
		let asked = changes;
		let id = answeredAs;
		let kept: string[] = [];
		for (let tries = 1; tries <= CLOCK_TRIES; tries++) {
			signal.throwIfAborted();
			const refused = await readClock(authorization, signal);
			if (refused) return refused;
			const { madeUs, certain } = dated(change);
			const sent = Date.now();
			const sentUs = serverClock.at(sent);
			if (sentUs === null) break;
			const times: MergeTimes = {
				p_change_id: id,
				p_made_us: madeUs,
				p_sent_us: sentUs,
				p_certain: certain,
				...(stamp && { p_line: stamp.line, p_n: stamp.n }),
			};
			const res = await merge(wireDelta(asked), times, authorization, signal);
			if (res.error) return res;
			const answer = asBag(res.data);
			hearClock(answer?.clock_us, sent);
			cache.writeClock(userId, serverClock.state);
			if (answer && 'prefs' in answer) {
				const lost = Array.isArray(answer.not_applied) ? answer.not_applied.map(String) : [];
				// Zones are not ordered by number, so another line changes nothing.
				const again = lost.filter((key) => key !== ZONES_KEY && key in asked);
				const moved =
					stamp && again.length > 0 && id === answeredAs
						? stampAfterRestore(cache, userId, deviceId, stamp, answer.line_n)
						: null;
				if (!moved) return { ...res, data: answer.prefs, lost: [...kept, ...lost] };
				kept = lost.filter((key) => !again.includes(key));
				asked = Object.fromEntries(again.map((key) => [key, asked[key]]));
				stamp = moved;
				id = `${answeredAs}/line`;
				tries = 0;
			}
		}
		// Nothing was stored, and nothing is wrong with the change: it stays queued.
		return { data: null, error: { message: 'settings_clock_unread' } };
	});
}

/// `stamped` says the cache now holds the server's bag, and `lost` names the
/// keys of the change that bag holds another value for.
interface Pushed {
	stamped: boolean;
	lost: readonly string[];
}

/// The merge runs server-side in one statement (`merge_my_settings_in_order`,
/// issue #1212). A read-merge-write here lost updates: two writers in flight —
/// the layout's `time_zone` sync, a page's `locale` stamp, the page's own
/// save — each read the bag before the other's write landed, and the later
/// write put the earlier one's key back. The RPC is also an upsert, so a
/// missing client-provisioned row is created rather than 0-row no-op'd
/// (#234).
async function pushUniversal(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	change: PendingChange & { id: string },
	changes: PrefsBag,
	answeredAs?: string,
): Promise<Pushed> {
	const res = await mergeInOrder(
		cache,
		userId,
		deviceId,
		change,
		changes,
		(p_changes, times, authorization, signal) =>
			supabase
				.rpc('merge_my_settings_in_order', { p_changes, ...times })
				.setHeader('Authorization', authorization)
				.abortSignal(signal),
		answeredAs,
	);
	if (res.error) throw new SettingsWriteError(res);
	countLanding(userId);
	// Stamp the cache with the server's union, so a device with a stale
	// base picks up the other writers' keys, not just its own delta.
	const merged = asBag(res.data);
	if (!merged) return { stamped: false, lost: [] };
	cache.writeUniversal(userId, merged);
	serverBags.set(userId, merged);
	return { stamped: true, lost: res.lost ?? [] };
}

async function pushDevice(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	change: PendingChange & { id: string },
	changes: PrefsBag,
): Promise<Pushed> {
	// The RPC upserts, so sending would create the row this browser must not have.
	if (!deviceIsSaved()) return { stamped: false, lost: [] };
	// Same atomic merge as pushUniversal; the insert arm needs platform
	// (NOT NULL) + label, matching the auto-provision row.
	const res = await mergeInOrder(cache, userId, deviceId, change, changes, (p_changes, times, authorization, signal) =>
		supabase
			.rpc('merge_my_device_settings_in_order', {
				p_device_id: deviceId,
				p_changes,
				p_platform: detectPlatform(),
				p_label: deviceLabel(),
				...times,
			})
			.setHeader('Authorization', authorization)
			.abortSignal(signal),
	);
	if (res.error) throw new SettingsWriteError(res);
	countLanding(bagKey(userId, deviceId, true));
	const merged = asBag(res.data);
	if (!merged) return { stamped: false, lost: [] };
	cache.writeDevice(userId, deviceId, merged);
	serverBags.set(`${userId}/${deviceId}`, merged);
	return { stamped: true, lost: res.lost ?? [] };
}

/// What a drain would act on: every entry but the ones this page is about to
/// send itself.
function toDrain(cache: PrefsCache, userId: string, deviceId: string): PendingChange[] {
	return cache.readPending(userId, deviceId).filter((c) => !sending.has(c.id ?? ''));
}

async function drainPending(cache: PrefsCache, userId: string, deviceId: string): Promise<void> {
	// An entry another tab's write put back after it was sent is not sent twice.
	dropQueued(cache, userId, deviceId, new Set(cache.readSent(userId, deviceId)));
	// Ids given here must be the ones the next read finds.
	if (cache.readPending(userId, deviceId).some((c) => c.id === undefined)) {
		cache.updatePending(userId, deviceId, (stored) =>
			stored.map((c) => (c.id === undefined ? { ...c, id: newId(0) } : c)),
		);
	}
	const queue = toDrain(cache, userId, deviceId);
	if (queue.length === 0) return;
	const answered = { universal: false, device: false };
	const sent = new Set<string>();
	const notKept = new Set<string>();
	const unsent = await drainQueue(queue, async (change) => {
		let whole = true;
		const named = { ...change, id: change.id ?? newId(0) };
		let lost: readonly string[] = [];
		if (change.isDevice) {
			const answer = await pushDevice(cache, userId, deviceId, named, change.changes);
			if (answer.stamped) answered.device = true;
			lost = answer.lost;
		} else {
			await pushWithoutRefusedHealthPrefs(change.changes, async (c) => {
				whole = c === change.changes;
				// Another id for the part sent without the refused values: the whole
				// change, sent by a tab still waiting on it, must be refused too.
				const answer = await pushUniversal(cache, userId, deviceId, named, c, whole ? named.id : `${named.id}/rest`);
				if (answer.stamped) answered.universal = true;
				lost = answer.lost;
			});
		}
		// Only what was stored in full: a tab still waiting on a change that was
		// refused sends it itself, and so can say it was refused.
		if (whole) recordSent(cache, userId, deviceId, [change.id ?? ''], lost);
		for (const key of lost) notKept.add(key);
		sent.add(change.id ?? '');
	});
	const left = new Set(unsent.map((c) => c.id));
	dropQueued(cache, userId, deviceId, new Set(queue.map((c) => c.id ?? '').filter((id) => !left.has(id))));
	for (const change of queue) {
		if (left.has(change.id) || sent.has(change.id ?? '')) continue;
		answered[change.isDevice ? 'device' : 'universal'] = true;
	}
	// The server's answer to a send lacks what is still unsent, and the bag on
	// screen still holds what the server refused.
	if (answered.device) {
		const bag = serverBags.get(`${userId}/${deviceId}`) ?? cache.readDevice(userId, deviceId) ?? {};
		cache.writeDevice(userId, deviceId, withUnsent(cache, userId, deviceId, bag, true));
	}
	if (answered.universal) {
		const bag = serverBags.get(userId) ?? cache.readUniversal(userId) ?? {};
		cache.writeUniversal(userId, withUnsent(cache, userId, deviceId, bag, false));
	}
	// Signed out while it was being sent: the next person is not told.
	if (notKept.size > 0 && cache.readUniversal(userId) !== null) {
		tellSettingsReadAgain(peekCachedSettings(userId), settingsMoment());
		settingsNotKept([...notKept]);
	}
}

export function detectPlatform(): string {
	if (typeof navigator === 'undefined') return 'web';
	const ua = navigator.userAgent.toLowerCase();
	if (ua.includes('android')) return 'web-android';
	if (ua.includes('iphone') || ua.includes('ipad')) return 'web-ios';
	if (ua.includes('mac')) return 'web-mac';
	if (ua.includes('windows')) return 'web-windows';
	if (ua.includes('linux')) return 'web-linux';
	return 'web';
}

export function deviceLabel(): string {
	if (typeof navigator === 'undefined') return 'Web';
	// Best-effort readable label — shown in the per-device list. Falls
	// back to a short UA fragment if the UA is unparseable.
	const ua = navigator.userAgent;
	const match = ua.match(/\(([^)]+)\)/);
	return match ? match[1].split(';')[0].trim() : 'Web';
}

// Re-exported so dependent callers (sign-out hook, tests) don't have
// to import from two modules.
export type { PendingChange };
