import type { PlaceLookupOutcome } from '../routes/geocoding_math.ts';

/// The point a club is stored at, or `'unavailable'` when the lookup
/// itself failed or ran out of time (`aborted`: nothing else stops it) and the
/// organiser has to say what to do about it. A place
/// with no match, or too short to look up, is a club with no point: the label
/// is free text and need not be on a map.
export function clubPointFrom(outcome: PlaceLookupOutcome): string | undefined | 'unavailable' {
	if (outcome.status === 'unavailable' || outcome.status === 'aborted') return 'unavailable';
	const place = outcome.status === 'ok' ? outcome.place : null;
	return place ? `SRID=4326;POINT(${place.center.lng} ${place.center.lat})` : undefined;
}

/// What a saved club form writes for the location. The name and the point go
/// together or not at all, so a point never outlives the place it stands for.
export type ClubPlaceFields =
	| { location_label: string | null; location_point: string | null }
	| Record<string, never>;

/// The location columns to write for the `typed` place, or `'unavailable'`
/// when the organiser has to say whether to go on without a point. `saved` is
/// the name the club already has (null for a new one). A name left alone keeps
/// its point and is not looked up, unless the club has none: then this save
/// tries for one, and says nothing if it does not get it. The phone's
/// `clubPlaceFields` is the same rule (decisions § 3445).
export async function clubPlaceFields(place: {
	typed: string;
	saved: string | null | undefined;
	withoutPlace: boolean;
	lacksPoint: () => Promise<boolean>;
	lookup: (label: string) => Promise<PlaceLookupOutcome>;
}): Promise<ClubPlaceFields | 'unavailable'> {
	const label = place.typed.trim();
	const untouched = label === (place.saved ?? '').trim();
	if (untouched && (!label || !(await place.lacksPoint()))) return {};
	const point = label && !place.withoutPlace ? clubPointFrom(await place.lookup(label)) : undefined;
	if (untouched) {
		return point && point !== 'unavailable' ? { location_label: label, location_point: point } : {};
	}
	if (point === 'unavailable') return point;
	return { location_label: label || null, location_point: point ?? null };
}

/// Whether a club search answered with its name and label matches only, its
/// area half lost: the place could not be looked up, or it was found and the
/// search that would have used it failed. The phone's rule is the same
/// (`SocialService.searchClubs`).
export function clubAreaSearchLost(outcome: PlaceLookupOutcome, searchFailed: boolean): boolean {
	if (outcome.status === 'unavailable') return true;
	return searchFailed && outcome.status === 'ok' && outcome.place !== null;
}
