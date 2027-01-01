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
	type PendingChange,
	type PrefsCache,
} from './settings_cache';
import {
	SIGNED_OUT,
	SettingsWriteError,
	drainQueue,
	pushOrQueue,
	pushWithoutRefusedHealthPrefs,
} from './settings_write';
import { settingsPing } from './settings_ping';
import { underSettingsLock } from './settings_lock';
import { settingsSaved } from './settings_refresh';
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

function recordSent(cache: PrefsCache, userId: string, deviceId: string, ids: string[]): void {
	for (const id of ids) markedHere.add(id);
	cache.markSent(userId, deviceId, ids);
}

let made = 0;

function newId(): string {
	const random = Math.floor(Math.random() * 0x100000000).toString(36);
	return `${Date.now().toString(36)}-${(made++).toString(36)}-${random}`;
}

/// The change takes its place in the queue before it is sent, so one still
/// waiting its turn when the tab closes is replayed by the next load.
function wait(cache: PrefsCache, userId: string, deviceId: string, isDevice: boolean, changes: PrefsBag): Waiting {
	const waiting: Waiting = { userId, change: { id: newId(), isDevice, changes: wireDelta(changes) } };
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

/// When the change was made, from its id, or NaN for an id of another form.
function madeAt(id: string | undefined): number {
	return /^[0-9a-z]+-[0-9a-z]+-[0-9a-z]+$/.test(id ?? '') ? parseInt(id ?? '', 36) : NaN;
}

/// Where this change stands in the queue, or, when its entry is missing, the
/// place it would have: ahead of what this tab still has to send (which is sent
/// in the order made) and of what another tab made later.
function placeIn(queue: readonly PendingChange[], { id }: Waiting['change']): number {
	const at = queue.findIndex((c) => c.id === id);
	if (at !== -1) return at;
	const next = queue.findIndex((c) => sending.has(c.id ?? '') || madeAt(c.id) > madeAt(id));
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
	const { id, isDevice } = waiting.change;
	cache.updatePending(userId, deviceId, (queue) => {
		if (queue.some((c) => c.id === id)) return queue;
		const at = placeIn(queue, waiting.change);
		return [...queue.slice(0, at), { id, isDevice, changes: left }, ...queue.slice(at)];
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
/// after the clear. Mirrors `withoutSupersededSettings` in
/// `packages/api_client/lib/src/settings_service.dart`.
export function withoutSuperseded(
	queue: readonly PendingChange[],
	isDevice: boolean,
	stored: PrefsBag,
): PendingChange[] {
	const kept: PendingChange[] = [];
	let clearedBefore = false;
	for (const entry of queue) {
		if (entry.isDevice !== isDevice) {
			kept.push(entry);
			continue;
		}
		const rest: PrefsBag = {};
		for (const [key, older] of Object.entries(entry.changes)) {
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
			kept.push(entry.id === undefined ? { isDevice, changes: rest } : { id: entry.id, isDevice, changes: rest });
		}
	}
	const newer = stored.run_goals;
	if (clearedBefore && isBag(newer)) {
		const again = Object.entries(newer).filter(([, goal]) => goal !== null && goal !== undefined);
		if (again.length > 0) {
			kept.push({ id: newId(), isDevice, changes: { run_goals: Object.fromEntries(again) } });
		}
	}
	return kept;
}

/// What is left of this change to send, read once the lock is held: null when
/// the record says another tab already sent it, and otherwise the queue's entry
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
		return [...withoutSuperseded(queue.slice(0, at), isDevice, sent), ...newer];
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

/// Rejects when the server refused the change (RLS, CHECK, expired JWT);
/// resolves — having queued the change for a later drain — when the
/// network is what failed. See `./settings_write` for why the two must
/// not be treated alike.
export async function updateUniversal(userId: string, changes: PrefsBag): Promise<PrefsBag> {
	const deviceId = getDeviceId();
	const cache = cacheFor(userId);

	const base = shownBag(cache, userId, deviceId, false);
	const merged = applyPrefsChanges(base, changes);
	saveChanged(cache, userId, deviceId, false, merged);

	// The change shows at once; its push waits for every earlier one.
	const waiting = wait(cache, userId, deviceId, false, changes);
	await inOrder(userId, async () => {
		// Dropped at a sign-out while it waited for its turn.
		if (!unsettled.includes(waiting)) return;
		const left = stillToSend(cache, userId, deviceId, waiting);
		if (left === null) return settle(waiting);
		await pushOrQueue({
			push: async () =>
				landed(cache, userId, deviceId, waiting, left, await pushUniversal(cache, userId, left)),
			// The change stays in the queue, verbatim, so a future
			// `loadSettings` drains it against a fresh server bag. Storing the
			// *changes* (not the merged result) means a concurrent write from
			// another device isn't clobbered on replay.
			queue: () => keepQueued(cache, userId, deviceId, waiting, left),
			rollback: () =>
				saveChanged(cache, userId, deviceId, false, undone(cache, userId, deviceId, waiting, base)),
		});
	});
	settingsSaved();
	settingsPing.announce();

	return merged;
}

export async function updateDevice(userId: string, changes: PrefsBag): Promise<PrefsBag> {
	const deviceId = getDeviceId();
	const cache = cacheFor(userId);

	const base = shownBag(cache, userId, deviceId, true);
	const merged = applyPrefsChanges(base, changes);
	saveChanged(cache, userId, deviceId, true, merged);

	const waiting = wait(cache, userId, deviceId, true, changes);
	await inOrder(userId, async () => {
		// Dropped at a sign-out while it waited for its turn.
		if (!unsettled.includes(waiting)) return;
		const left = stillToSend(cache, userId, deviceId, waiting);
		if (left === null) return settle(waiting);
		await pushOrQueue({
			push: async () =>
				landed(
					cache,
					userId,
					deviceId,
					waiting,
					left,
					await pushDevice(cache, userId, deviceId, left),
				),
			queue: () => keepQueued(cache, userId, deviceId, waiting, left),
			rollback: () =>
				saveChanged(cache, userId, deviceId, true, undone(cache, userId, deviceId, waiting, base)),
		});
	});
	settingsSaved();
	settingsPing.announce();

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
			reject(new SettingsWriteError({ error: { message: 'The settings write was not answered in time' } }));
		}, PUSH_LIMIT_MS);
	});
	const answered = async (): Promise<T> => {
		const { session, error } = await readSession().catch((e: unknown) => ({ session: null, error: dbError(e) }));
		if (error) throw new SettingsWriteError({ error: { message: error.message, code: SIGN_IN_UNREAD } });
		if (!session) throw new SettingsWriteError({ error: { message: 'Not signed in', code: SIGNED_OUT } });
		if (session.user.id !== userId) {
			throw new SettingsWriteError({ error: { message: 'Another account is signed in' } });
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

/// The merge runs server-side in one statement (`merge_my_settings`, issue
/// #1212). A read-merge-write here lost updates: two writers in flight —
/// the layout's `time_zone` sync, a page's `locale` stamp, the page's own
/// save — each read the bag before the other's write landed, and the later
/// write put the earlier one's key back. The RPC is also an upsert, so a
/// missing client-provisioned row is created rather than 0-row no-op'd
/// (#234).
async function pushUniversal(cache: PrefsCache, userId: string, changes: PrefsBag): Promise<boolean> {
	const res = await sendAs(userId, (authorization, signal) =>
		supabase
			.rpc('merge_my_settings', { p_changes: wireDelta(changes) })
			.setHeader('Authorization', authorization)
			.abortSignal(signal),
	);
	if (res.error) throw new SettingsWriteError(res);
	countLanding(userId);
	// Stamp the cache with the server's union, so a device with a stale
	// base picks up the other writers' keys, not just its own delta.
	const merged = asBag(res.data);
	if (!merged) return false;
	cache.writeUniversal(userId, merged);
	serverBags.set(userId, merged);
	return true;
}

async function pushDevice(
	cache: PrefsCache,
	userId: string,
	deviceId: string,
	changes: PrefsBag,
): Promise<boolean> {
	// The RPC upserts, so sending would create the row this browser must not have.
	if (!deviceIsSaved()) return false;
	// Same atomic merge as pushUniversal; the insert arm needs platform
	// (NOT NULL) + label, matching the auto-provision row.
	const res = await sendAs(userId, (authorization, signal) =>
		supabase
			.rpc('merge_my_device_settings', {
				p_device_id: deviceId,
				p_changes: wireDelta(changes),
				p_platform: detectPlatform(),
				p_label: deviceLabel(),
			})
			.setHeader('Authorization', authorization)
			.abortSignal(signal),
	);
	if (res.error) throw new SettingsWriteError(res);
	countLanding(bagKey(userId, deviceId, true));
	const merged = asBag(res.data);
	if (!merged) return false;
	cache.writeDevice(userId, deviceId, merged);
	serverBags.set(`${userId}/${deviceId}`, merged);
	return true;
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
			stored.map((c) => (c.id === undefined ? { ...c, id: newId() } : c)),
		);
	}
	const queue = toDrain(cache, userId, deviceId);
	if (queue.length === 0) return;
	const answered = { universal: false, device: false };
	const sent = new Set<string>();
	const unsent = await drainQueue(queue, async (change) => {
		let whole = true;
		if (change.isDevice) {
			if (await pushDevice(cache, userId, deviceId, change.changes)) answered.device = true;
		} else {
			await pushWithoutRefusedHealthPrefs(change.changes, async (c) => {
				whole = c === change.changes;
				if (await pushUniversal(cache, userId, c)) answered.universal = true;
			});
		}
		// Only what was stored in full: a tab still waiting on a change that was
		// refused sends it itself, and so can say it was refused.
		if (whole) recordSent(cache, userId, deviceId, [change.id ?? '']);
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
