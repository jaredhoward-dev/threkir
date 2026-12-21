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

/// Where a signed-in browser remembers the last count the account answered
/// for each day, so a failed read shows that rather than a false 0.
export function waterSeenKey(userId: string): string {
	return `water_seen_${userId}`;
}

/// Parses the remembered counts; anything unreadable reads as none.
export function readWaterSeen(raw: string | null): Record<string, number> {
	if (!raw) return {};
	try {
		const parsed: unknown = JSON.parse(raw);
		if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) return {};
		const out: Record<string, number> = {};
		for (const [day, ml] of Object.entries(parsed)) {
			if (typeof ml === 'number' && Number.isFinite(ml) && ml >= 0) out[day] = ml;
		}
		return out;
	} catch {
		return {};
	}
}

/// The remembered counts with `day` set to `ml`, keeping only the newest
/// `keep` days.
export function rememberWater(
	seen: Record<string, number>,
	day: string,
	ml: number,
	keep = 31,
): Record<string, number> {
	const next = { ...seen, [day]: ml };
	const days = Object.keys(next).sort().reverse().slice(0, keep);
	return Object.fromEntries(days.map((d) => [d, next[d]]));
}
