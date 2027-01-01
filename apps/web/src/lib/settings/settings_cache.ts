/// localStorage-backed cache for the universal + per-device prefs
/// bags, mirroring the mobile [SharedPrefsSettingsCache]
/// (`apps/mobile_android/lib/settings_cache.dart`) and the
/// [SettingsCache] abstract from
/// `packages/api_client/lib/src/settings_service.dart`.
///
/// Web was network-only until now: every `loadSettings` round-tripped
/// to Supabase, every `updateUniversal` / `updateDevice` did a
/// read-merge-write. That meant the dashboard's Fitness card +
/// Intensity card sat empty under the smallest network blip, and an
/// offline edit was just lost. Mobile already shipped a write-through
/// cache + offline-drain queue (ADR §72) — this module brings web up
/// to parity so the per-key plumbing of the universal bag (HR zones,
/// resting / max HR, weekly goal, week start, preferred unit,
/// activity defaults, etc.) is offline-first too.
///
/// Keys are scoped by `userId` (and by `deviceId` for the device bag)
/// so a sign-out + sign-in as a different user on the same browser
/// can't read a prior user's bag. Pending writes are JSON-encoded so
/// adding a new key to the registry doesn't need a cache migration.

import type { Json } from '../database.types';
import type { PrefsBag } from './settings_overlay';
import { localStore } from '../core/browser_storage';
import { ZONES_FROM_KEY, ZONES_KEY, zonesChanged } from './zone_changes';

export interface PendingChange {
	isDevice: boolean;
	changes: PrefsBag;
	/// Names this entry so exactly it can be removed once it lands. Absent on
	/// an entry stored before changes were queued ahead of being sent.
	id?: string;
	stamp?: ChangeStamp;
}

/// What a change is ordered by besides the time in its id. `n` counts this
/// browser's changes along `line`, so between two of its own no clock is asked.
/// `ahead` is how far the server's clock was known to be ahead of this device's
/// when the change was made, and `heard` the last server time it had heard: a
/// different `ahead` at the time of sending means the clock was moved.
export interface ChangeStamp {
	line: string;
	n: number;
	ahead?: number;
	heard?: number;
}

/// When the change was made, in milliseconds on this device's clock, from its
/// id, or NaN for an id of another form.
export function madeAt(id: string | undefined): number {
	return /^[0-9a-z]+-[0-9a-z]+-[0-9a-z]+$/.test(id ?? '') ? parseInt(id ?? '', 36) : NaN;
}

export type QueueChange = (queue: PendingChange[]) => readonly PendingChange[];

/// The record is read only by a tab that still holds the change in memory, so
/// it has to outlast the changes waiting at once, not the session.
export const SENT_RECORD_MAX = 200;

function withSent(held: readonly string[], ids: readonly string[]): string[] {
	const added = new Set(ids);
	return [...held.filter((id) => !added.has(id)), ...added].slice(-SENT_RECORD_MAX);
}

function decodeIds(raw: string | null): string[] {
	if (!raw) return [];
	try {
		const decoded: unknown = JSON.parse(raw);
		return Array.isArray(decoded) ? decoded.filter((id): id is string => typeof id === 'string') : [];
	} catch {
		return [];
	}
}

function stored(change: PendingChange): PendingChange {
	const copy: PendingChange = { isDevice: change.isDevice, changes: { ...change.changes } };
	if (typeof change.id === 'string' && change.id !== '') copy.id = change.id;
	const stamp = change.stamp;
	if (stamp && typeof stamp.line === 'string' && Number.isFinite(stamp.n)) copy.stamp = { ...stamp };
	return copy;
}

/// Sync-read async-write interface so the SSR / test fallback can be
/// an in-memory Map and the production impl can be localStorage
/// (which is sync) without forcing every caller through a Promise.
export interface PrefsCache {
	readUniversal(userId: string): PrefsBag | null;
	readDevice(userId: string, deviceId: string): PrefsBag | null;
	writeUniversal(userId: string, prefs: PrefsBag): void;
	writeDevice(userId: string, deviceId: string, prefs: PrefsBag): void;
	readPending(userId: string, deviceId: string): PendingChange[];
	appendPending(userId: string, deviceId: string, change: PendingChange): void;
	clearPending(userId: string, deviceId: string): void;
	/// Replace the queue with `change` of it. An entry another tab adds in the
	/// meantime is not touched: it has a storage key of its own.
	updatePending(userId: string, deviceId: string, change: QueueChange): void;
	/// Ids of changes that need no send any more: the server stored them, or a
	/// newer stored change replaced every key they held. Oldest first.
	readSent(userId: string, deviceId: string): string[];
	/// `notApplied` names the keys of the change `ids` holds that the server kept
	/// another value for, so a tab still waiting on it can say so. A record that
	/// cannot hold them is not made: that tab then sends the change itself.
	markSent(userId: string, deviceId: string, ids: readonly string[], notApplied?: readonly string[]): void;
	readNotApplied(userId: string, deviceId: string, id: string): readonly string[];
	/// The line this browser's changes are numbered on, and the last number.
	readLine(userId: string, deviceId: string): ChangeLine | null;
	writeLine(userId: string, deviceId: string, line: ChangeLine): void;
	/// What was last known of the server's clock (`SettingsClock.state`).
	readClock(userId: string): unknown;
	writeClock(userId: string, state: unknown): void;
	dropUser(userId: string): void;
}

export type ChangeLine = Pick<ChangeStamp, 'line' | 'n'>;

const K_UNIVERSAL = 'settings_cache_universal_';
const K_DEVICE = 'settings_cache_device_';
const K_CHANGE = 'settings_cache_change_';
/// The whole queue under one key, as it was kept before each change had its
/// own. Only read, to move what it holds (`adopt`).
const K_PENDING = 'settings_cache_pending_';
const K_SENT = 'settings_cache_sent_';
const K_NOT_APPLIED = 'settings_cache_not_applied_';
const K_LINE = 'settings_cache_line_';
const K_CLOCK = 'settings_cache_clock_';

function universalKey(userId: string): string {
	return `${K_UNIVERSAL}${userId}`;
}

function deviceKey(userId: string, deviceId: string): string {
	return `${K_DEVICE}${userId}_${deviceId}`;
}

function pendingKey(userId: string, deviceId: string): string {
	return `${K_PENDING}${userId}_${deviceId}`;
}

function changePrefix(userId: string, deviceId: string): string {
	return `${K_CHANGE}${userId}_${deviceId}_`;
}

/// The last part of a change's storage key. Without an underscore, so a device
/// id that begins with another cannot claim its changes.
function changeName(id: string): string {
	return encodeURIComponent(id).replaceAll('_', '%5F');
}

let unnamed = 0;

/// One queued change as `localStorage` holds it. `place` orders the queue.
interface KeptChange {
	key: string;
	place: number;
	change: PendingChange;
}

function decodeChange(key: string, raw: string | null): KeptChange | null {
	const kept = decodeMap(raw);
	if (!kept || typeof kept.place !== 'number') return null;
	const [change] = entriesOf([kept]);
	return change ? { key, place: kept.place, change } : null;
}

/// The same text gives the same letters, so moving one old entry twice writes
/// one key.
function textMark(text: string): string {
	let h = 0;
	for (let i = 0; i < text.length; i++) h = (Math.imul(h, 31) + text.charCodeAt(i)) >>> 0;
	return h.toString(36);
}

function sentKey(userId: string, deviceId: string): string {
	return `${K_SENT}${userId}_${deviceId}`;
}

function notAppliedKey(userId: string, deviceId: string): string {
	return `${K_NOT_APPLIED}${userId}_${deviceId}`;
}

function withNotApplied(held: PrefsBag | null, ids: readonly string[], keys: readonly string[]): PrefsBag {
	const rest = Object.entries(held ?? {}).filter(([id]) => !ids.includes(id));
	return Object.fromEntries([...rest, ...ids.map((id) => [id, [...keys]] as const)].slice(-SENT_RECORD_MAX));
}

function keysOf(held: PrefsBag | null, id: string): string[] {
	const keys = held?.[id];
	return Array.isArray(keys) ? keys.map(String) : [];
}

function lineKey(userId: string, deviceId: string): string {
	return `${K_LINE}${userId}_${deviceId}`;
}

function decodeMap(raw: string | null): PrefsBag | null {
	if (!raw) return null;
	try {
		const decoded = JSON.parse(raw);
		if (decoded && typeof decoded === 'object' && !Array.isArray(decoded)) {
			return decoded as PrefsBag;
		}
	} catch {
		// Corrupt cached bag — drop it on read so a malformed write
		// from a prior session can't permanently brick the UI.
	}
	return null;
}

function decodeQueue(raw: string | null): PendingChange[] {
	if (!raw) return [];
	try {
		const decoded: unknown = JSON.parse(raw);
		return Array.isArray(decoded) ? entriesOf(decoded) : [];
	} catch {
		return [];
	}
}

function entriesOf(decoded: readonly unknown[]): PendingChange[] {
	return decoded
		.filter((e): e is PendingChange => {
			const entry = e as Partial<PendingChange> | null;
			return !!entry && typeof entry === 'object' && typeof entry.isDevice === 'boolean' && !!entry.changes;
		})
		.map(stored);
}

/// Production cache backed by `window.localStorage`. Storage
/// failures (quota, private-mode lockdown, security policy) are
/// swallowed — the cache is additive, never load-bearing. A failed
/// write just means the next read won't hit cache.
export class LocalStoragePrefsCache implements PrefsCache {
	private get store(): Storage | null {
		return localStore();
	}

	readUniversal(userId: string): PrefsBag | null {
		try {
			return decodeMap(this.store?.getItem(universalKey(userId)) ?? null);
		} catch {
			return null;
		}
	}

	readDevice(userId: string, deviceId: string): PrefsBag | null {
		try {
			return decodeMap(this.store?.getItem(deviceKey(userId, deviceId)) ?? null);
		} catch {
			return null;
		}
	}

	writeUniversal(userId: string, prefs: PrefsBag): void {
		try {
			this.store?.setItem(universalKey(userId), JSON.stringify(prefs));
		} catch {
			// quota / security — silent
		}
	}

	writeDevice(userId: string, deviceId: string, prefs: PrefsBag): void {
		try {
			this.store?.setItem(deviceKey(userId, deviceId), JSON.stringify(prefs));
		} catch {
			// silent
		}
	}

	readPending(userId: string, deviceId: string): PendingChange[] {
		return this.kept(userId, deviceId).map((k) => k.change);
	}

	appendPending(userId: string, deviceId: string, change: PendingChange): void {
		const last = this.kept(userId, deviceId).at(-1);
		this.keep(this.keyFor(userId, deviceId, change), (last?.place ?? 0) + 1, change);
	}

	clearPending(userId: string, deviceId: string): void {
		this.updatePending(userId, deviceId, () => []);
	}

	updatePending(userId: string, deviceId: string, change: QueueChange): void {
		const before = this.kept(userId, deviceId);
		const next = change(before.map((k) => k.change));
		const of = (c: PendingChange): KeptChange | undefined =>
			before.find((k) => (c.id === undefined ? k.change === c : k.change.id === c.id));
		const held = next.map(of);
		let wrote = true;
		let place = 0;
		next.forEach((c, i) => {
			const was = held[i];
			if (was && was.place > place) {
				place = was.place;
				if (JSON.stringify(stored(c)) !== JSON.stringify(was.change)) {
					wrote = this.keep(was.key, place, c) && wrote;
				}
				return;
			}
			const after = held.slice(i + 1).find((k) => k !== undefined && k.place > place);
			place = after ? (place + after.place) / 2 : place + 1;
			wrote = this.keep(was?.key ?? this.keyFor(userId, deviceId, c), place, c) && wrote;
		});
		// Written first: a tab closed in between leaves an entry twice, not none.
		for (const k of before) {
			if (held.includes(k) || (k.change.id === undefined && !wrote)) continue;
			this.drop(k.key);
		}
	}

	private keyFor(userId: string, deviceId: string, change: PendingChange): string {
		const name =
			change.id ?? `unnamed-${Date.now().toString(36)}-${unnamed++}-${Math.random().toString(36).slice(2)}`;
		return `${changePrefix(userId, deviceId)}${changeName(name)}`;
	}

	private keep(key: string, place: number, change: PendingChange): boolean {
		try {
			this.store?.setItem(key, JSON.stringify({ ...stored(change), place }));
			return true;
		} catch {
			return false;
		}
	}

	private drop(key: string): void {
		try {
			this.store?.removeItem(key);
		} catch {
			// silent
		}
	}

	/// The queue in order. Two tabs can give two changes the same place by
	/// appending at once; the ids, which begin with the time, then decide.
	private kept(userId: string, deviceId: string): KeptChange[] {
		const store = this.store;
		if (!store) return [];
		try {
			const prefix = changePrefix(userId, deviceId);
			const out: KeptChange[] = [];
			for (let i = 0; i < store.length; i++) {
				const key = store.key(i);
				if (!key?.startsWith(prefix) || key.slice(prefix.length).includes('_')) continue;
				const entry = decodeChange(key, store.getItem(key));
				if (entry) out.push(entry);
			}
			out.sort((a, b) => a.place - b.place || (a.key < b.key ? -1 : 1));
			return this.adopt(store, userId, deviceId, out);
		} catch {
			return [];
		}
	}

	/// `held` with what an earlier version, or a tab still running one, left
	/// under the one key, each moved to a key of its own: where the time in its
	/// id puts it, or ahead of everything when it has none. What could not be
	/// written stays under the one key as well.
	private adopt(store: Storage, userId: string, deviceId: string, held: KeptChange[]): KeptChange[] {
		const old = pendingKey(userId, deviceId);
		const raw = store.getItem(old);
		if (raw === null) return held;
		const prefix = changePrefix(userId, deviceId);
		const out = [...held];
		let from = 0;
		let wrote = true;
		decodeQueue(raw).forEach((change, i) => {
			const key = `${prefix}${changeName(change.id ?? `old-${i}-${textMark(JSON.stringify(change))}`)}`;
			const already = out.findIndex((k) => k.key === key);
			if (already !== -1) {
				from = Math.max(from, already + 1);
				return;
			}
			const made = madeAt(change.id);
			const later = made > 0 ? out.findIndex((k, j) => j >= from && madeAt(k.change.id) > made) : from;
			const at = later === -1 ? out.length : later;
			const before = out[at - 1]?.place ?? 0;
			const place = at < out.length ? (before + out[at].place) / 2 : before + 1;
			out.splice(at, 0, { key, place, change });
			from = at + 1;
			wrote = this.keep(key, place, change) && wrote;
		});
		if (wrote) this.drop(old);
		return out;
	}

	readLine(userId: string, deviceId: string): ChangeLine | null {
		try {
			const kept = decodeMap(this.store?.getItem(lineKey(userId, deviceId)) ?? null);
			return typeof kept?.line === 'string' && Number.isFinite(kept.n) ? { line: kept.line, n: Number(kept.n) } : null;
		} catch {
			return null;
		}
	}

	writeLine(userId: string, deviceId: string, line: ChangeLine): void {
		try {
			this.store?.setItem(lineKey(userId, deviceId), JSON.stringify(line));
		} catch {
			// silent
		}
	}

	readClock(userId: string): unknown {
		try {
			return decodeMap(this.store?.getItem(`${K_CLOCK}${userId}`) ?? null);
		} catch {
			return null;
		}
	}

	writeClock(userId: string, state: unknown): void {
		try {
			this.store?.setItem(`${K_CLOCK}${userId}`, JSON.stringify(state));
		} catch {
			// silent
		}
	}

	readSent(userId: string, deviceId: string): string[] {
		try {
			return decodeIds(this.store?.getItem(sentKey(userId, deviceId)) ?? null);
		} catch {
			return [];
		}
	}

	readNotApplied(userId: string, deviceId: string, id: string): readonly string[] {
		try {
			return keysOf(decodeMap(this.store?.getItem(notAppliedKey(userId, deviceId)) ?? null), id);
		} catch {
			return [];
		}
	}

	markSent(userId: string, deviceId: string, ids: readonly string[], notApplied: readonly string[] = []): void {
		if (ids.length === 0) return;
		try {
			if (notApplied.length > 0) {
				const key = notAppliedKey(userId, deviceId);
				const held = decodeMap(this.store?.getItem(key) ?? null);
				this.store?.setItem(key, JSON.stringify(withNotApplied(held, ids, notApplied)));
			}
			const next = withSent(this.readSent(userId, deviceId), ids);
			this.store?.setItem(sentKey(userId, deviceId), JSON.stringify(next));
		} catch {
			// silent
		}
	}

	dropUser(userId: string): void {
		const store = this.store;
		if (!store) return;
		try {
			const stale: string[] = [];
			// Boundary match matters: a `startsWith` sweep against
			// `settings_cache_universal_a` would also catch
			// `settings_cache_universal_ab`. Universal and clock are a
			// single key per user, so match exactly; the others always
			// carry a `_<deviceId>` suffix, so anchor on the trailing
			// underscore.
			const exact = [`${K_UNIVERSAL}${userId}`, `${K_CLOCK}${userId}`];
			const devicePrefix = `${K_DEVICE}${userId}_`;
			const pendingPrefix = `${K_PENDING}${userId}_`;
			const ownChanges = `${K_CHANGE}${userId}_`;
			const sentPrefix = `${K_SENT}${userId}_`;
			const linePrefix = `${K_LINE}${userId}_`;
			const notAppliedPrefix = `${K_NOT_APPLIED}${userId}_`;
			for (let i = 0; i < store.length; i++) {
				const k = store.key(i);
				if (!k) continue;
				const prefixes = [devicePrefix, pendingPrefix, ownChanges, sentPrefix, linePrefix, notAppliedPrefix];
				if (exact.includes(k) || prefixes.some((p) => k.startsWith(p))) {
					stale.push(k);
				}
			}
			for (const k of stale) store.removeItem(k);
		} catch {
			// silent
		}
	}
}

/// In-memory cache used in two paths: server-side rendering (no
/// `localStorage` global) and unit tests. Same contract as the
/// localStorage impl — `dropUser` only sweeps this user's entries.
export class InMemoryPrefsCache implements PrefsCache {
	private universal = new Map<string, PrefsBag>();
	private device = new Map<string, PrefsBag>();
	private pending = new Map<string, PendingChange[]>();
	private sent = new Map<string, string[]>();
	private notApplied = new Map<string, PrefsBag>();
	private lines = new Map<string, ChangeLine>();
	private clocks = new Map<string, unknown>();

	readLine(userId: string, deviceId: string): ChangeLine | null {
		return this.lines.get(lineKey(userId, deviceId)) ?? null;
	}

	writeLine(userId: string, deviceId: string, line: ChangeLine): void {
		this.lines.set(lineKey(userId, deviceId), { ...line });
	}

	readClock(userId: string): unknown {
		return this.clocks.get(userId) ?? null;
	}

	writeClock(userId: string, state: unknown): void {
		this.clocks.set(userId, state);
	}

	readUniversal(userId: string): PrefsBag | null {
		const v = this.universal.get(userId);
		return v ? { ...v } : null;
	}

	readDevice(userId: string, deviceId: string): PrefsBag | null {
		const v = this.device.get(deviceKey(userId, deviceId));
		return v ? { ...v } : null;
	}

	writeUniversal(userId: string, prefs: PrefsBag): void {
		this.universal.set(userId, { ...prefs });
	}

	writeDevice(userId: string, deviceId: string, prefs: PrefsBag): void {
		this.device.set(deviceKey(userId, deviceId), { ...prefs });
	}

	readPending(userId: string, deviceId: string): PendingChange[] {
		const q = this.pending.get(pendingKey(userId, deviceId));
		return q ? q.map(stored) : [];
	}

	appendPending(userId: string, deviceId: string, change: PendingChange): void {
		const key = pendingKey(userId, deviceId);
		const q = this.pending.get(key) ?? [];
		q.push(stored(change));
		this.pending.set(key, q);
	}

	clearPending(userId: string, deviceId: string): void {
		this.pending.delete(pendingKey(userId, deviceId));
	}

	updatePending(userId: string, deviceId: string, change: QueueChange): void {
		this.pending.set(pendingKey(userId, deviceId), change(this.readPending(userId, deviceId)).map(stored));
	}

	readSent(userId: string, deviceId: string): string[] {
		return [...(this.sent.get(sentKey(userId, deviceId)) ?? [])];
	}

	readNotApplied(userId: string, deviceId: string, id: string): readonly string[] {
		return keysOf(this.notApplied.get(notAppliedKey(userId, deviceId)) ?? null, id);
	}

	markSent(userId: string, deviceId: string, ids: readonly string[], notApplied: readonly string[] = []): void {
		if (notApplied.length > 0) {
			const key = notAppliedKey(userId, deviceId);
			this.notApplied.set(key, withNotApplied(this.notApplied.get(key) ?? null, ids, notApplied));
		}
		this.sent.set(sentKey(userId, deviceId), withSent(this.readSent(userId, deviceId), ids));
	}

	dropUser(userId: string): void {
		this.universal.delete(userId);
		// Device, pending + sent maps are keyed by the full
		// `<K_DEVICE>${userId}_${deviceId}` / `<K_PENDING>...` strings
		// produced by `deviceKey` / `pendingKey`. Anchor on the trailing
		// underscore so a sibling user whose id happens to be a prefix
		// (e.g. `'a'` vs `'ab'`) doesn't get swept.
		const devicePrefix = `${K_DEVICE}${userId}_`;
		const pendingPrefix = `${K_PENDING}${userId}_`;
		for (const k of Array.from(this.device.keys())) {
			if (k.startsWith(devicePrefix)) this.device.delete(k);
		}
		for (const k of Array.from(this.pending.keys())) {
			if (k.startsWith(pendingPrefix)) this.pending.delete(k);
		}
		const sentPrefix = `${K_SENT}${userId}_`;
		for (const k of Array.from(this.sent.keys())) {
			if (k.startsWith(sentPrefix)) this.sent.delete(k);
		}
		for (const k of Array.from(this.notApplied.keys())) {
			if (k.startsWith(`${K_NOT_APPLIED}${userId}_`)) this.notApplied.delete(k);
		}
		for (const k of Array.from(this.lines.keys())) {
			if (k.startsWith(`${K_LINE}${userId}_`)) this.lines.delete(k);
		}
		this.clocks.delete(userId);
	}
}

/// Declared here rather than in `training/run_goals.ts`, which reads it: the
/// root layout loads this module, and must not pull a training one in with it.
export const RUN_GOALS_KEY = 'run_goals';

/// Asks for a weekly distance goal and lets the server decide whether one is
/// already set (`merge_my_settings`, 20280308100200). Never stored.
export const NEW_WEEKLY_GOAL_KEY = 'new_weekly_goal';

/// `new_weekly_goal` over `bag`, as `private.apply_new_weekly_goal` does it.
export function applyNewWeeklyGoal(bag: PrefsBag, claim: unknown): PrefsBag {
	if (!isBag(claim)) return bag;
	const { id, distance_m: distance, entry, extras, moved_id: movedId, if_taken: ifTaken } = claim;
	if (typeof id !== 'string' || typeof distance !== 'number' || !(distance > 0) || !isBag(entry)) {
		return bag;
	}
	const held = bag[RUN_GOALS_KEY];
	const goals: PrefsBag = isBag(held) ? { ...held } : {};
	const extra = isBag(extras) ? extras : null;
	const figure = bag.weekly_mileage_goal_m;
	if (!(typeof figure === 'number' && figure > 0)) {
		const weekly = goals.weekly;
		if (isBag(weekly) && typeof movedId === 'string') goals[movedId] = weekly;
		delete goals[id];
		delete goals.weekly;
		if (extra !== null) goals.weekly = extra;
		return { ...bag, weekly_mileage_goal_m: Math.round(distance), [RUN_GOALS_KEY]: goals };
	}
	if (ifTaken === 'drop') {
		if (extra === null || goals.weekly !== undefined) return bag;
		return { ...bag, [RUN_GOALS_KEY]: { ...goals, weekly: extra } };
	}
	return { ...bag, [RUN_GOALS_KEY]: { ...goals, [id]: entry } };
}

function isBag(v: unknown): v is PrefsBag {
	return v !== null && typeof v === 'object' && !Array.isArray(v);
}

function mergeKeys(base: PrefsBag, changes: PrefsBag): PrefsBag {
	const merged: PrefsBag = { ...base };
	for (const [k, v] of Object.entries(changes)) {
		if (v === null || v === undefined) delete merged[k];
		else merged[k] = v;
	}
	return merged;
}

/// Pure merge helper. Mirrors the in-place loop in the prior
/// `settings.ts: updateUniversal` and the Dart
/// `SettingsService.applyPrefsChanges`. Keys whose `changes` value is
/// `null` or `undefined` are removed from the resulting bag; any
/// concrete value (including `0`, `''`, `false`) wins. Always returns
/// a fresh map so callers can store it without aliasing the input.
///
/// `run_goals` is the one key merged a level down, goal by goal under the same
/// rule, and `new_weekly_goal` is applied last, as `merge_my_settings` does
/// (decisions § 3112). `privacy_zones` sent with the list it was edited from
/// changes only the zones that were edited.
export function applyPrefsChanges(base: PrefsBag, changes: PrefsBag): PrefsBag {
	let merged: PrefsBag = { ...base };
	for (const [k, v] of Object.entries(changes)) {
		if (k === NEW_WEEKLY_GOAL_KEY || k === ZONES_FROM_KEY) continue;
		if (k === ZONES_KEY && Array.isArray(changes[ZONES_FROM_KEY])) {
			merged[k] = zonesChanged<Json>(merged[k], changes[ZONES_FROM_KEY], v);
			continue;
		}
		if (v === null || v === undefined) delete merged[k];
		else if (k === RUN_GOALS_KEY && isBag(v)) {
			const held = merged[k];
			merged[k] = mergeKeys(isBag(held) ? held : {}, v);
		} else merged[k] = v;
	}
	if (NEW_WEEKLY_GOAL_KEY in changes) merged = applyNewWeeklyGoal(merged, changes[NEW_WEEKLY_GOAL_KEY]);
	return merged;
}

/// Per-user drop counter. `dropUserCache` bumps it, so a handle taken
/// before a sign-out can tell that the user it was writing for has since
/// been dropped.
export class DropEpochs {
	private epochs = new Map<string, number>();

	current(userId: string): number {
		return this.epochs.get(userId) ?? 0;
	}

	bump(userId: string): void {
		this.epochs.set(userId, this.current(userId) + 1);
	}
}

/// Wraps [inner] so every write is discarded once [live] returns false.
/// A settings call still awaiting the network when the user signs out
/// would otherwise land its write after `dropUserCache` swept the keys,
/// leaving the signed-out user's bag (or queued edits) in this browser
/// for whoever signs in next. Reads pass through.
export function fenceWrites(inner: PrefsCache, live: () => boolean): PrefsCache {
	return {
		readUniversal: (userId) => inner.readUniversal(userId),
		readDevice: (userId, deviceId) => inner.readDevice(userId, deviceId),
		readPending: (userId, deviceId) => inner.readPending(userId, deviceId),
		writeUniversal: (userId, prefs) => {
			if (live()) inner.writeUniversal(userId, prefs);
		},
		writeDevice: (userId, deviceId, prefs) => {
			if (live()) inner.writeDevice(userId, deviceId, prefs);
		},
		appendPending: (userId, deviceId, change) => {
			if (live()) inner.appendPending(userId, deviceId, change);
		},
		clearPending: (userId, deviceId) => {
			if (live()) inner.clearPending(userId, deviceId);
		},
		updatePending: (userId, deviceId, change) => {
			if (live()) inner.updatePending(userId, deviceId, change);
		},
		readSent: (userId, deviceId) => inner.readSent(userId, deviceId),
		readNotApplied: (userId, deviceId, id) => inner.readNotApplied(userId, deviceId, id),
		markSent: (userId, deviceId, ids, notApplied) => {
			if (live()) inner.markSent(userId, deviceId, ids, notApplied);
		},
		readLine: (userId, deviceId) => inner.readLine(userId, deviceId),
		writeLine: (userId, deviceId, line) => {
			if (live()) inner.writeLine(userId, deviceId, line);
		},
		readClock: (userId) => inner.readClock(userId),
		writeClock: (userId, state) => {
			if (live()) inner.writeClock(userId, state);
		},
		dropUser: (userId) => inner.dropUser(userId),
	};
}
