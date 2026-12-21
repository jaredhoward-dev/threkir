/// The water counts this browser kept before water moved to the account
/// (decisions § 3121), read once so they can be sent to import_device_water.
/// Keys are `water_ml_<userId>_<waterDayKey>`; another account's keys, the
/// signed-out `anon` ones, zero counts and unreadable days are left out.

import { waterKeyDayToIso } from './diary_day.ts';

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

/// The flag a browser sets once its counts are on the account.
export function waterMovedKey(userId: string): string {
	return `water_moved_${userId}`;
}
