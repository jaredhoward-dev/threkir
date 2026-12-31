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

import type { PrefsBag } from './settings_overlay';
import { localStore } from '../core/browser_storage';

export interface PendingChange {
	isDevice: boolean;
	changes: PrefsBag;
	/// Names this entry so exactly it can be removed once it lands. Absent on
	/// an entry stored before changes were queued ahead of being sent.
	id?: string;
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
	/// Replace the queue with `change` of it, in one write. `change` runs again
	/// when another tab appended in the meantime, so it must not have effects.
	updatePending(userId: string, deviceId: string, change: QueueChange): void;
	/// Ids of changes that need no send any more: the server stored them, or a
	/// newer stored change replaced every key they held. Oldest first.
	readSent(userId: string, deviceId: string): string[];
	markSent(userId: string, deviceId: string, ids: readonly string[]): void;
	dropUser(userId: string): void;
}

const K_UNIVERSAL = 'settings_cache_universal_';
const K_DEVICE = 'settings_cache_device_';
const K_PENDING = 'settings_cache_pending_';
const K_SENT = 'settings_cache_sent_';

/// How often a rewrite starts over because another tab wrote the queue while
/// it was being computed, before it writes anyway.
const REWRITE_TRIES = 5;

function universalKey(userId: string): string {
	return `${K_UNIVERSAL}${userId}`;
}

function deviceKey(userId: string, deviceId: string): string {
	return `${K_DEVICE}${userId}_${deviceId}`;
}

function pendingKey(userId: string, deviceId: string): string {
	return `${K_PENDING}${userId}_${deviceId}`;
}

function sentKey(userId: string, deviceId: string): string {
	return `${K_SENT}${userId}_${deviceId}`;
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
		const decoded = JSON.parse(raw);
		if (!Array.isArray(decoded)) return [];
		return decoded
			.filter(
				(e): e is PendingChange =>
					!!e && typeof e === 'object' && typeof e.isDevice === 'boolean' && !!e.changes,
			)
			.map(stored);
	} catch {
		return [];
	}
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
		try {
			return decodeQueue(this.store?.getItem(pendingKey(userId, deviceId)) ?? null);
		} catch {
			return [];
		}
	}

	appendPending(userId: string, deviceId: string, change: PendingChange): void {
		try {
			const queue = this.readPending(userId, deviceId);
			queue.push(stored(change));
			this.store?.setItem(pendingKey(userId, deviceId), JSON.stringify(queue));
		} catch {
			// silent
		}
	}

	clearPending(userId: string, deviceId: string): void {
		try {
			this.store?.removeItem(pendingKey(userId, deviceId));
		} catch {
			// silent
		}
	}

	updatePending(userId: string, deviceId: string, change: QueueChange): void {
		const store = this.store;
		if (!store) return;
		const key = pendingKey(userId, deviceId);
		try {
			let raw = store.getItem(key);
			for (let tries = 1; ; tries++) {
				const next = JSON.stringify(change(decodeQueue(raw)).map(stored));
				const now = store.getItem(key);
				if (now !== raw && tries < REWRITE_TRIES) {
					raw = now;
					continue;
				}
				if (next === '[]') store.removeItem(key);
				else if (next !== now) store.setItem(key, next);
				return;
			}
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

	markSent(userId: string, deviceId: string, ids: readonly string[]): void {
		if (ids.length === 0) return;
		try {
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
			// `settings_cache_universal_ab`. Universal is a single
			// key per user, so match exactly; device, pending + sent always
			// carry a `_<deviceId>` suffix, so anchor on the trailing
			// underscore.
			const exactUniversal = `${K_UNIVERSAL}${userId}`;
			const devicePrefix = `${K_DEVICE}${userId}_`;
			const pendingPrefix = `${K_PENDING}${userId}_`;
			const sentPrefix = `${K_SENT}${userId}_`;
			for (let i = 0; i < store.length; i++) {
				const k = store.key(i);
				if (!k) continue;
				if (k === exactUniversal || [devicePrefix, pendingPrefix, sentPrefix].some((p) => k.startsWith(p))) {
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

	markSent(userId: string, deviceId: string, ids: readonly string[]): void {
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
/// (decisions § 3112).
export function applyPrefsChanges(base: PrefsBag, changes: PrefsBag): PrefsBag {
	let merged: PrefsBag = { ...base };
	for (const [k, v] of Object.entries(changes)) {
		if (k === NEW_WEEKLY_GOAL_KEY) continue;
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
		markSent: (userId, deviceId, ids) => {
			if (live()) inner.markSent(userId, deviceId, ids);
		},
		dropUser: (userId) => inner.dropUser(userId),
	};
}
