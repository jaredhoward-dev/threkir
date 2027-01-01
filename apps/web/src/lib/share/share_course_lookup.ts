/// Single source of truth for the public park-course fetch shape.
/// Used by both:
///   - apps/web/src/routes/share/course/[region]/[park]/[course]/+page.ts
///     (dev-server SSR).
///   - the production entity-SSR Lambda that owns /share/course/*.
///
/// Keyed by `<region>/<park>/<course>` — the same three slugs as the in-app
/// /parks/[region]/[park]/[course] URL — so the indexable URL reads like the
/// place it names. `parks`, `park_courses` and `global_segments` all grant
/// select to anon (migration 20271115002383), and RLS hides an inactive park,
/// its courses and a pulled segment, which the inner joins below turn into a
/// clean not-found.
///
/// Nothing about a runner is read here. The boards are signed-in only, and a
/// list of named runners is the people-directory objection that keeps
/// profiles out of the index (seo.md), so the crawler surface is the course.
///
/// The park's collections ride along (issue #1586 S4): `park_collections` and
/// the `park_collection_units` view grant select to anon (migration
/// 20280128100000), so the line names the lists and their size, never a
/// reader's ticks, which are owner-only.

import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import { thrownMessage } from '../core/supabase_error';
import { parseSharedUse, regionCodeFromSlug, type SharedUse } from '../parks/park_courses';
import { parseRouteGuide, type RouteGuide } from '../parks/route_guide';
import { parseWalkIn, type CourseWalkIn } from '../parks/walk_in';
import { TABLES } from '../core/schema';
import { queryChunked } from '../social/feed_merge';
import { partOfCollections, type CollectionUnitRow } from '../parks/park_collections';
import { emptyAnswers, type SharedLookupState } from './share_lookup_result';

export interface SharedCoursePoint {
	lat: number;
	lng: number;
	ele: number | null;
}

/** A collection the course's park is a member of, with how many units it counts. */
export interface SharedCourseCollection {
	slug: string;
	title: string;
	units: number;
}

export interface SharedCourse {
	slug: string;
	course_shape: string;
	status: string;
	status_note: string | null;
	geometry_source: string;
	difficulty: string | null;
	/** Laps of the loop in one timed effort; null when laps do not apply. */
	laps: number | null;
	/** The source credit, verbatim (`park_courses.attribution`, decisions § 2438). */
	attribution: string | null;
	/** The route guide, or null when there is none or it cannot be read (`parseRouteGuide`). */
	route_guide: RouteGuide | null;
	/** The day the guide was checked on the ground (YYYY-MM-DD); null while it is a draft. */
	route_guide_checked_at: string | null;
	/** When an organised group uses the paths (`parseSharedUse`); null for none. */
	shared_use: SharedUse | null;
	/** The walk from where a runner arrives to the start line (`parseWalkIn`); null for none. */
	walk_in: CourseWalkIn | null;
	segment: {
		name: string;
		description: string | null;
		distance_m: number;
		elevation_m: number | null;
		surface: string | null;
		waypoints: SharedCoursePoint[];
		/** The centres of the stored start and finish lines, the points the course page gives; null without one. */
		start_gate: { lat: number; lng: number } | null;
		end_gate: { lat: number; lng: number } | null;
	};
	park: {
		/** The park's id; empty when the row carried none, which reads no collections. */
		id: string;
		slug: string;
		name: string;
		region_code: string;
		country_code: string;
		agency: string;
		website_url: string | null;
	};
	/** The collections the park is in, in their sort order; empty when none or unreadable. */
	collections: SharedCourseCollection[];
}

export interface SharedCourseLookup extends SharedLookupState {
	course: SharedCourse | null;
}

export interface SharedCourseLookupConfig {
	supabaseUrl: string;
	supabaseAnonKey: string;
}

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;

/// `us-va/fixture-state-park/lake-loop` → its three parts, or null when the
/// key is not three well-formed slugs. A malformed key is a quiet not-found
/// that never reaches PostgREST, like the uuid-keyed lookups' `isEntityId`.
export function parseCourseKey(
	key: string,
): { regionCode: string; region: string; park: string; course: string } | null {
	const parts = key.split('/');
	if (parts.length !== 3) return null;
	const [region, park, course] = parts;
	if (!SLUG.test(park) || !SLUG.test(course) || park.length > 80 || course.length > 80) {
		return null;
	}
	if (region !== region.toLowerCase()) return null;
	const regionCode = regionCodeFromSlug(region);
	if (!regionCode) return null;
	return { regionCode, region, park, course };
}

/// The path segment after `/share/course/` for a course.
export function courseShareKey(regionCode: string, parkSlug: string, courseSlug: string): string {
	return `${regionCode.toLowerCase()}/${parkSlug}/${courseSlug}`;
}

function readPoints(raw: unknown): SharedCoursePoint[] {
	if (!Array.isArray(raw)) return [];
	const out: SharedCoursePoint[] = [];
	for (const p of raw) {
		if (p === null || typeof p !== 'object') continue;
		const { lat, lng, ele } = p as { lat?: unknown; lng?: unknown; ele?: unknown };
		if (typeof lat !== 'number' || typeof lng !== 'number') continue;
		if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;
		out.push({ lat, lng, ele: typeof ele === 'number' && Number.isFinite(ele) ? ele : null });
	}
	return out;
}

function readGate(lat: unknown, lng: unknown): { lat: number; lng: number } | null {
	if (typeof lat !== 'number' || typeof lng !== 'number') return null;
	return Number.isFinite(lat) && Number.isFinite(lng) ? { lat, lng } : null;
}

const { missing, unread } = emptyAnswers<SharedCourseLookup>({ course: null });

export async function lookupSharedCourse(
	key: string,
	config: SharedCourseLookupConfig | null,
): Promise<SharedCourseLookup> {
	if (!config?.supabaseUrl || !config?.supabaseAnonKey) {
		return missing;
	}
	const parsed = parseCourseKey(key);
	if (!parsed) return missing;
	try {
		const supabase = createClient(config.supabaseUrl, config.supabaseAnonKey, {
			auth: { persistSession: false },
		});
		const { data, error } = await supabase
			.from(TABLES.park_courses)
			.select(
				'slug, course_shape, status, status_note, geometry_source, difficulty, laps, attribution, ' +
					'route_guide, route_guide_checked_at, shared_use, walk_in, ' +
					'global_segments!inner(name, description, distance_m, elevation_m, surface, waypoints, ' +
					'start_gate_lat, start_gate_lng, end_gate_lat, end_gate_lng), ' +
					'parks!inner(id, slug, name, region_code, country_code, agency, website_url)',
			)
			.eq('slug', parsed.course)
			.eq('parks.slug', parsed.park)
			.eq('parks.region_code', parsed.regionCode)
			.maybeSingle();
		if (error) {
			console.error('[share-course] upstream_unreachable');
			return unread;
		}
		if (!data) return missing;
		const r = data as unknown as Record<string, unknown>;
		const seg = r.global_segments as Record<string, unknown> | null;
		const park = r.parks as Record<string, unknown> | null;
		if (!seg || !park) return missing;
		const parkId = typeof park.id === 'string' ? park.id : '';
		const collections = parkId ? await lookupParkCollections(supabase, parkId) : [];
		return {
			course: {
				slug: r.slug as string,
				course_shape: r.course_shape as string,
				status: r.status as string,
				status_note: (r.status_note as string | null) ?? null,
				geometry_source: r.geometry_source as string,
				difficulty: (r.difficulty as string | null) ?? null,
				laps: typeof r.laps === 'number' && Number.isInteger(r.laps) && r.laps >= 1 ? r.laps : null,
				attribution:
					typeof r.attribution === 'string' && r.attribution.trim() ? r.attribution.trim() : null,
				route_guide: parseRouteGuide(r.route_guide),
				route_guide_checked_at:
					typeof r.route_guide_checked_at === 'string' && /^\d{4}-\d{2}-\d{2}$/.test(r.route_guide_checked_at)
						? r.route_guide_checked_at
						: null,
				shared_use: parseSharedUse(r.shared_use),
				walk_in: parseWalkIn(r.walk_in),
				segment: {
					name: (seg.name as string) ?? '',
					description: (seg.description as string | null) ?? null,
					distance_m: Number(seg.distance_m) || 0,
					elevation_m: seg.elevation_m == null ? null : Number(seg.elevation_m),
					surface: (seg.surface as string | null) ?? null,
					waypoints: readPoints(seg.waypoints),
					start_gate: readGate(seg.start_gate_lat, seg.start_gate_lng),
					end_gate: readGate(seg.end_gate_lat, seg.end_gate_lng),
				},
				park: {
					id: parkId,
					slug: park.slug as string,
					name: (park.name as string) ?? '',
					region_code: park.region_code as string,
					country_code: park.country_code as string,
					agency: park.agency as string,
					website_url: (park.website_url as string | null) ?? null,
				},
				collections,
			},
			unread: false,
		};
	} catch (err) {
		console.error('[share-course] upstream_unreachable', thrownMessage(err));
		return unread;
	}
}

/// The collections a park is in, each with its unit count, from the raw rows:
/// `partOfCollections` with no ticks, so the count is the checklist's total
/// as a signed-out reader sees it on the park page.
export function sharedCourseCollections(
	parkId: string,
	collections: readonly { id: string; slug: string; title: string }[],
	units: readonly CollectionUnitRow[],
): SharedCourseCollection[] {
	return partOfCollections(parkId, collections, units, []).map((line) => ({
		slug: line.slug,
		title: line.title,
		units: line.progress.total,
	}));
}

/// The park's collections: its own membership rows first, then those
/// collections and all their members for the counts. An auxiliary read: a
/// failure leaves the line out and the course still renders, under its own
/// log tag so it does not page as the course lookup's alarm does.
async function lookupParkCollections(
	supabase: SupabaseClient,
	parkId: string,
): Promise<SharedCourseCollection[]> {
	try {
		const own = await supabase.from('park_collection_units').select('collection_id').eq('park_id', parkId);
		if (own.error) {
			console.error('[share-course] collections_unreadable');
			return [];
		}
		const ids = [
			...new Set(
				((own.data ?? []) as { collection_id: unknown }[])
					.map((r) => r.collection_id)
					.filter((id): id is string => typeof id === 'string'),
			),
		];
		if (ids.length === 0) return [];
		// Chunked like every other id list: the park's own membership rows
		// give the ids, and nothing upstream caps how many lists one park is in.
		const [cols, units] = await Promise.all([
			queryChunked(ids, (part) =>
				supabase.from(TABLES.park_collections).select('id, slug, title, sort_order').in('id', part),
			),
			queryChunked(ids, (part) =>
				supabase
					.from('park_collection_units')
					.select('collection_id, collection_slug, unit_key, park_id, has_open_course')
					.in('collection_id', part),
			),
		]);
		if (cols.error || units.error) {
			console.error('[share-course] collections_unreadable');
			return [];
		}
		// Ordered here, not by the query: each chunk is ordered only within itself.
		const ordered = ((cols.data ?? []) as { id: string; slug: string; title: string; sort_order: number }[])
			.slice()
			.sort((a, b) => a.sort_order - b.sort_order || (a.title < b.title ? -1 : a.title > b.title ? 1 : 0));
		return sharedCourseCollections(
			parkId,
			ordered,
			(units.data ?? []) as CollectionUnitRow[],
		);
	} catch (err) {
		console.error('[share-course] collections_unreadable', thrownMessage(err));
		return [];
	}
}
