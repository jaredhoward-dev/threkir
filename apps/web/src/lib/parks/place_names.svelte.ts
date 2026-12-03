import { m } from '#lib/i18n/store.svelte.ts';
import { regionName } from './park_courses.ts';
import type { CensusRegion, PlaceLevel } from './park_map.ts';

const CENSUS_REGION_NAMES: Record<CensusRegion, () => string> = {
	northeast: () => m('parks.place.northeast'),
	midwest: () => m('parks.place.midwest'),
	south: () => m('parks.place.south'),
	west: () => m('parks.place.west'),
};

/**
 * The name the parks map gives a place of `groupByPlace` and `summarisePlaces`:
 * a country, a US census region or a state. Null for an area or a park, which
 * the map names by its count or its own name.
 */
export function placeName(level: PlaceLevel, key: string | null): string | null {
	if (key === null) return null;
	if (level === 'country') return key === 'US' ? m('parks.place.US') : key;
	if (level === 'censusRegion') return CENSUS_REGION_NAMES[key as CensusRegion]?.() ?? key;
	if (level === 'region') return regionName(key);
	return null;
}
