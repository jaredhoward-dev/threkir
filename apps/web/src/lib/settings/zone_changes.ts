/// Privacy zones travel as the new list and the list it was edited from, so
/// the server applies what the person did and a list edited from an old copy
/// erases no zone added elsewhere (decisions § 3695). Pure copy of
/// `private.privacy_zones_changed`; mirrors
/// `packages/api_client/lib/src/zone_changes.dart`.

export const ZONES_KEY = 'privacy_zones';

/// Sent and queued beside `privacy_zones`, never stored in a bag.
export const ZONES_FROM_KEY = 'privacy_zones_from';

const MIN_RADIUS_M = 100;

function zoneKey(zone: unknown): string {
	const z = zone as { lat?: unknown; lng?: unknown; radius_m?: unknown } | null;
	if (typeof z?.lat !== 'number' || typeof z.lng !== 'number') return JSON.stringify(zone);
	const radius = typeof z.radius_m === 'number' ? z.radius_m : MIN_RADIUS_M;
	return `${z.lat},${z.lng},${Math.max(radius, MIN_RADIUS_M)}`;
}

function listOf<T>(zones: readonly T[] | unknown): readonly T[] {
	return Array.isArray(zones) ? zones : [];
}

/// `held` with what was done to get from `from` to `next`.
export function zonesChanged<T>(held: readonly T[] | unknown, from: unknown, next: readonly T[] | unknown): T[] {
	const before = new Set(listOf(from).map(zoneKey));
	const after = new Set(listOf(next).map(zoneKey));
	const out = new Map<string, T>();
	for (const z of listOf<T>(held)) {
		const key = zoneKey(z);
		if (!out.has(key) && (!before.has(key) || after.has(key))) out.set(key, z);
	}
	for (const z of listOf<T>(next)) {
		const key = zoneKey(z);
		if (!out.has(key) && !before.has(key)) out.set(key, z);
	}
	return [...out.values()];
}

/// What is left of an older unsent zone change once a newer one is stored: a
/// zone the newer one removed is not added again, nor one it added removed. An
/// older list that does not say what it was edited from only adds its zones.
/// Null when nothing is left.
export function zonesLeft(
	older: Record<string, unknown>,
	newer: Record<string, unknown>,
): { [ZONES_KEY]: unknown[]; [ZONES_FROM_KEY]: unknown[] } | null {
	const before = new Set(listOf(newer[ZONES_FROM_KEY]).map(zoneKey));
	const after = new Set(listOf(newer[ZONES_KEY]).map(zoneKey));
	const next = listOf(older[ZONES_KEY]).filter((z) => !before.has(zoneKey(z)) || after.has(zoneKey(z)));
	const from = listOf(older[ZONES_FROM_KEY]).filter((z) => before.has(zoneKey(z)) || !after.has(zoneKey(z)));
	const nextKeys = new Set(next.map(zoneKey));
	const fromKeys = new Set(from.map(zoneKey));
	if (nextKeys.size === fromKeys.size && [...nextKeys].every((k) => fromKeys.has(k))) return null;
	return { [ZONES_KEY]: next, [ZONES_FROM_KEY]: from };
}
