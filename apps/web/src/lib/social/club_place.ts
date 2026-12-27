import type { PlaceLookupOutcome } from '../routes/geocoding_math.ts';

/// The point a new club is stored at, or `'unavailable'` when the lookup
/// itself failed and the organiser has to say what to do about it. A place
/// with no match, or too short to look up, is a club with no point: the label
/// is free text and need not be on a map.
export function clubPointFrom(outcome: PlaceLookupOutcome): string | undefined | 'unavailable' {
	if (outcome.status === 'unavailable') return 'unavailable';
	const place = outcome.status === 'ok' ? outcome.place : null;
	return place ? `SRID=4326;POINT(${place.center.lng} ${place.center.lat})` : undefined;
}

/// Whether a club search answered with its name and label matches only, its
/// area half lost: the place could not be looked up, or it was found and the
/// search that would have used it failed. The phone's rule is the same
/// (`SocialService.searchClubs`).
export function clubAreaSearchLost(outcome: PlaceLookupOutcome, searchFailed: boolean): boolean {
	if (outcome.status === 'unavailable') return true;
	return searchFailed && outcome.status === 'ok' && outcome.place !== null;
}
