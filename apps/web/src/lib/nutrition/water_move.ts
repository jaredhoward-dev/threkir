/// The water counts this browser kept before water moved to the account
/// (decisions § 3121), read so they can be sent to import_device_water.
/// Keys are `water_ml_<userId>_<waterDayKey>`; another account's keys, the
/// signed-out `anon` ones, zero counts and unreadable days are left out.

import { waterKeyDayToIso } from './diary_day.ts';
import { waterQueueKey } from './water_days.ts';

export interface DeviceWater {
	/// Padded `YYYY-MM-DD` day to millilitres.
	days: Record<string, number>;
	/// Every key of this account's to remove once the account holds them.
	keys: string[];
}

export function deviceWaterFor(userId: string, entries: Iterable<[string, string | null]>): DeviceWater {
	const prefix = `water_ml_${userId}_`;
	const days: Record<string, number> = {};
	const keys: string[] = [];
	for (const [key, value] of entries) {
		if (!key.startsWith(prefix)) continue;
		keys.push(key);
		const iso = waterKeyDayToIso(key.slice(prefix.length));
		const ml = Math.round(Number(value));
		if (iso === null || !Number.isFinite(ml) || ml <= 0) continue;
		days[iso] = Math.max(days[iso] ?? 0, Math.min(ml, 20000));
	}
	return { days, keys };
}

type WaterStore = Pick<Storage, 'length' | 'key' | 'getItem' | 'removeItem'>;

/// Sends this browser's own counts to the account, then removes them. The keys
/// themselves say whether there is anything to move, with no "already moved"
/// flag: a tab still running an older version writes new ones after the first
/// move. A failed import throws with every key kept, and a key rewritten while
/// the import was out is kept for the next visit.
export async function moveDeviceWater(
	store: WaterStore,
	userId: string,
	importDays: (days: Record<string, number>) => Promise<unknown>,
): Promise<void> {
	const entries: [string, string | null][] = [];
	for (let i = 0; i < store.length; i++) {
		const key = store.key(i);
		if (key !== null) entries.push([key, store.getItem(key)]);
	}
	const { days, keys } = deviceWaterFor(userId, entries);
	if (keys.length === 0) return;
	if (Object.keys(days).length > 0) await importDays(days);
	const sent = new Map(entries);
	for (const key of keys) {
		if (store.getItem(key) === sent.get(key)) store.removeItem(key);
	}
}

/// Removes everything this browser holds of the account's water, once the
/// account is deleted and nothing can be sent to it any more.
export function forgetDeviceWater(store: WaterStore, userId: string): void {
	const keys: string[] = [];
	for (let i = 0; i < store.length; i++) {
		const key = store.key(i);
		if (key !== null && (key === waterQueueKey(userId) || key.startsWith(`water_ml_${userId}_`))) keys.push(key);
	}
	for (const key of keys) store.removeItem(key);
}
