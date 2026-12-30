import type { PrivacyZone } from '../routes/privacy';

/// A stored zone has no id: it is its centre and radius. Removal names the
/// zone the person confirmed, never a position in a list that a later read
/// may have reordered. Null when that zone is no longer in the list.
export function withoutZone(zones: readonly PrivacyZone[], confirmed: PrivacyZone): PrivacyZone[] | null {
	const at = zones.findIndex(
		(z) => z.lat === confirmed.lat && z.lng === confirmed.lng && z.radius_m === confirmed.radius_m,
	);
	if (at === -1) return null;
	return zones.filter((_, i) => i !== at);
}
