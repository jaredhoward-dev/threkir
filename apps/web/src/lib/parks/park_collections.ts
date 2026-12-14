import { haversineMetres } from '#lib/geo/haversine.ts';
import type { PlaceBias } from '#lib/routes/geocoding_math.ts';
import { coursePlaceBias, placesNearCourses } from './course_place_search.ts';

/// A collection's membership and progress on the client (issue #1586 S4,
/// decisions § 2901). What a collection ticks is a park UNIT, not a `parks`
/// row (§ 2890): the rows that share a `unit_key` are one entry on the
/// checklist, named by `unit_name` when a row of a multi-area unit carries
/// one, else by the row's own name. A unit none of whose parks has an open
/// course is listed but leaves the total, so a closed unit neither blocks the
/// checklist nor leaves it short by a unit nobody can run.

export type CollectionUnitRow = {
	collection_id: string | null;
	collection_slug: string | null;
	unit_key: string | null;
	park_id: string | null;
	has_open_course: boolean | null;
};

export type CollectionTickRow = {
	collection_id: string;
	unit_key: string;
	done_at: string;
	park_id: string;
};

/** A row of `park_ticks()`: a park the reader has done (decisions § 2986). */
export type ParkTickRow = {
	park_id: string;
	done_at: string;
};

export type UnitPark = {
	id: string;
	name: string;
	slug: string;
	region_code: string;
	unit_name: string | null;
	centroid_lat: number | null;
	centroid_lng: number | null;
};

export type ChecklistUnit = {
	unitKey: string;
	name: string;
	parks: UnitPark[];
	hasOpenCourse: boolean;
	/** The tick's time; null when the unit is not done. */
	doneAt: string | null;
	/** The park the tick was earned in; the first park otherwise. */
	linkPark: UnitPark | null;
};

export type CollectionProgress = { done: number; total: number };

/** The units of one collection, in the order of the parks given. */
export function checklistUnits(
	collectionId: string,
	units: readonly CollectionUnitRow[],
	parks: readonly UnitPark[],
	ticks: readonly CollectionTickRow[] = [],
): ChecklistUnit[] {
	const parkById = new Map(parks.map((p) => [p.id, p]));
	const tickByUnit = new Map<string, CollectionTickRow>();
	for (const t of ticks) {
		if (t.collection_id !== collectionId) continue;
		const prev = tickByUnit.get(t.unit_key);
		if (!prev || t.done_at < prev.done_at) tickByUnit.set(t.unit_key, t);
	}
	const out = new Map<string, ChecklistUnit>();
	for (const u of units) {
		if (u.collection_id !== collectionId || !u.unit_key || !u.park_id) continue;
		const park = parkById.get(u.park_id);
		if (!park) continue;
		let unit = out.get(u.unit_key);
		if (!unit) {
			unit = { unitKey: u.unit_key, name: park.unit_name ?? park.name, parks: [], hasOpenCourse: false, doneAt: null, linkPark: null };
			out.set(u.unit_key, unit);
		}
		unit.parks.push(park);
		if (park.unit_name) unit.name = park.unit_name;
		unit.hasOpenCourse ||= u.has_open_course === true;
	}
	for (const unit of out.values()) {
		const tick = tickByUnit.get(unit.unitKey);
		unit.doneAt = tick?.done_at ?? null;
		unit.linkPark = (tick && parkById.get(tick.park_id)) || unit.parks[0] || null;
	}
	return [...out.values()].sort((a, b) => {
		const x = a.name.toLowerCase();
		const y = b.name.toLowerCase();
		return x < y ? -1 : x > y ? 1 : 0;
	});
}

/** Done over the units that count: a unit with no open course is outside the total unless already done. */
export function collectionProgress(units: readonly ChecklistUnit[]): CollectionProgress {
	let done = 0;
	let total = 0;
	for (const u of units) {
		if (u.doneAt) {
			done += 1;
			total += 1;
		} else if (u.hasOpenCourse) total += 1;
	}
	return { done, total };
}

/** Progress from the raw rows, without naming parks: the list page and the strip. */
export function progressFromRows(
	collectionId: string,
	units: readonly CollectionUnitRow[],
	ticks: readonly CollectionTickRow[],
): CollectionProgress {
	const open = new Map<string, boolean>();
	for (const u of units) {
		if (u.collection_id !== collectionId || !u.unit_key) continue;
		open.set(u.unit_key, (open.get(u.unit_key) ?? false) || u.has_open_course === true);
	}
	const done = new Set<string>();
	for (const t of ticks) if (t.collection_id === collectionId && open.has(t.unit_key)) done.add(t.unit_key);
	let total = done.size;
	for (const [key, isOpen] of open) if (isOpen && !done.has(key)) total += 1;
	return { done: done.size, total };
}

export type PartOfLine = { slug: string; title: string; progress: CollectionProgress };

/** The collections a park is a member of, each with the reader's progress: the "Part of" line. */
export function partOfCollections(
	parkId: string,
	collections: readonly { id: string; slug: string; title: string }[],
	units: readonly CollectionUnitRow[],
	ticks: readonly CollectionTickRow[],
): PartOfLine[] {
	const memberOf = new Set(units.filter((u) => u.park_id === parkId).map((u) => u.collection_id));
	return collections
		.filter((c) => memberOf.has(c.id))
		.map((c) => ({ slug: c.slug, title: c.title, progress: progressFromRows(c.id, units, ticks) }));
}

/**
 * The parks the reader has done, for the tick on a park card, list row or pin:
 * the rows of `park_ticks()`, a park with a course time that counts on the
 * boards whether or not any collection holds it (decisions § 2986).
 */
export function tickedParkIds(ticks: readonly ParkTickRow[]): Set<string> {
	return new Set(ticks.map((t) => t.park_id));
}

export const NEAR_YOU_RADII_KM = [25, 50, 100, 200] as const;
export const NEAR_YOU_DEFAULT_RADIUS_KM = 50;
export type NearYouRadiusKm = (typeof NEAR_YOU_RADII_KM)[number];

export type NearPark<P extends UnitPark> = { park: P; distanceM: number };

/** Parks within the radius of a place, nearest first; a park without a centroid is never near. */
export function parksNear<P extends UnitPark>(
	parks: readonly P[],
	place: { lat: number; lng: number },
	radiusKm: number,
): NearPark<P>[] {
	const limit = radiusKm * 1000;
	const out: NearPark<P>[] = [];
	for (const park of parks) {
		if (park.centroid_lat == null || park.centroid_lng == null) continue;
		const d = haversineMetres(place.lat, place.lng, park.centroid_lat, park.centroid_lng);
		if (d <= limit) out.push({ park, distanceM: d });
	}
	return out.sort((a, b) => a.distanceM - b.distanceM);
}

/** Where the catalogue's parks are, for ranking and filtering looked-up places. */
export function parkPoints(parks: readonly UnitPark[]): { lat: number; lng: number }[] {
	const out: { lat: number; lng: number }[] = [];
	for (const park of parks) {
		if (park.centroid_lat == null || park.centroid_lng == null) continue;
		out.push({ lat: park.centroid_lat, lng: park.centroid_lng });
	}
	return out;
}

/**
 * How far a looked-up place may be from the nearest park and still be
 * offered: the largest radius the list can be widened to. A place further
 * than that would be offered as "Parks near …" and then list nothing at any
 * radius.
 */
export const NEAR_YOU_PLACE_REACH_M = Math.max(...NEAR_YOU_RADII_KM) * 1000;

/**
 * The places Parks near you offers for a search: the looked-up places that
 * have a park within the largest radius, in the provider's order (the Courses
 * view's rule, decisions § 2591, with this list's own reach). The place
 * picked is kept in the page only, so nothing about it is stored (issue #1586
 * S4).
 */
export function nearYouPlaces<P extends { lat: number; lng: number; name: string }>(
	places: readonly P[],
	parks: readonly UnitPark[],
): P[] {
	return placesNearCourses(places, parkPoints(parks), NEAR_YOU_PLACE_REACH_M);
}

/** The bias Parks near you looks places up with: the parks' countries and centre. */
export function nearYouPlaceBias(parks: readonly UnitPark[], locale?: string | null): PlaceBias {
	return coursePlaceBias(
		parks.map((p) => p.region_code),
		parkPoints(parks),
		locale,
	);
}
