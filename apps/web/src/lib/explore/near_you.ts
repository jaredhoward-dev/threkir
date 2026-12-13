/// The Near you section's row choice and meta lines (issue #1596). One side of
/// a TS/Dart parity pair: same order rule, same cases.

import type { HappeningNearKind, HappeningNearRow } from '#lib/core/data.ts';
import { regionSlug } from '#lib/parks/park_courses.ts';
import { isKnownTimeZone } from '#lib/social/zoned_time.ts';

export type NearYouKind = Exclude<HappeningNearKind, 'fallback'>;

const HAPPENING_NEAR_KINDS: readonly string[] = ['event', 'club', 'race', 'park_course', 'route', 'fallback'];

/// The read boundary for `happening_near`: a row of a kind this client does not
/// know is dropped, and a `details` that is not a plain object becomes `{}`.
export function narrowHappeningNearRows(data: unknown): HappeningNearRow[] {
	const rows: HappeningNearRow[] = [];
	for (const r of (data ?? []) as HappeningNearRow[]) {
		if (!HAPPENING_NEAR_KINDS.includes(r.kind)) continue;
		const details =
			r.details && typeof r.details === 'object' && !Array.isArray(r.details) ? { ...r.details } : {};
		rows.push({ ...r, details });
	}
	return rows;
}

export const NEAR_YOU_KIND_ORDER: readonly NearYouKind[] = ['event', 'club', 'race', 'park_course', 'route'];

function kindRank(kind: HappeningNearKind): number {
	const i = NEAR_YOU_KIND_ORDER.indexOf(kind as NearYouKind);
	return i === -1 ? NEAR_YOU_KIND_ORDER.length : i;
}

/// The rows the section lists: each kind's nearest row first, in kind order,
/// then the nearest of what is left until `limit`. A fallback row is never
/// listed.
export function pickNearYouRows(rows: readonly HappeningNearRow[], limit = 5): HappeningNearRow[] {
	const real = rows.filter((r) => r.kind !== 'fallback' && !r.fallback);
	const firsts: HappeningNearRow[] = [];
	for (const kind of NEAR_YOU_KIND_ORDER) {
		const first = real.find((r) => r.kind === kind);
		if (first) firsts.push(first);
	}
	const rest = real
		.filter((r) => !firsts.includes(r))
		.sort(
			(a, b) =>
				(a.distance_m ?? Infinity) - (b.distance_m ?? Infinity) ||
				kindRank(a.kind) - kindRank(b.kind) ||
				((a.id ?? '') < (b.id ?? '') ? -1 : (a.id ?? '') > (b.id ?? '') ? 1 : 0),
		);
	return [...firsts, ...rest].slice(0, Math.max(0, limit));
}

export function hasNearYouFallback(rows: readonly HappeningNearRow[]): boolean {
	return rows.some((r) => r.kind === 'fallback' || r.fallback);
}

const DAY_MS = 86_400_000;

/// The instant a row counts from when it is a candidate for the week row, else
/// null: an event from `now` to under 7 days ahead whose club the runner is
/// not in, or a race dated from today (UTC) through 6 days on, which counts
/// from 00:00 UTC of its date.
function weekInstant(row: HappeningNearRow, now: number, memberClubIds: ReadonlySet<string>): number | null {
	if (row.fallback) return null;
	if (row.kind === 'event') {
		const club = text(row.details.club_id);
		if (club && memberClubIds.has(club)) return null;
		const t = row.starts_at ? Date.parse(row.starts_at) : NaN;
		return Number.isFinite(t) && t >= now && t < now + 7 * DAY_MS ? t : null;
	}
	if (row.kind === 'race') {
		const date = text(row.details.race_date);
		if (!date || !/^\d{4}-\d{2}-\d{2}$/.test(date)) return null;
		const t = Date.parse(`${date}T00:00:00Z`);
		// V8 reads 2026-02-31 as 3 March; a date that is not on the calendar is no date.
		if (!Number.isFinite(t) || new Date(t).toISOString().slice(0, 10) !== date) return null;
		const today = Math.floor(now / DAY_MS) * DAY_MS;
		return t >= today && t <= today + 6 * DAY_MS ? t : null;
	}
	return null;
}

/// The one row an established runner's Home shows as "This week near you":
/// the soonest candidate, an event before a race on the same instant, then
/// the lower id by code unit. Null when nothing qualifies.
export function pickThisWeekNearYou(
	rows: readonly HappeningNearRow[],
	now: Date,
	memberClubIds: Iterable<string>,
): HappeningNearRow | null {
	const mine = new Set(memberClubIds);
	const at = now.getTime();
	let best: { row: HappeningNearRow; t: number } | null = null;
	for (const row of rows) {
		const t = weekInstant(row, at, mine);
		if (t == null) continue;
		if (
			best == null ||
			t < best.t ||
			(t === best.t &&
				(kindRank(row.kind) < kindRank(best.row.kind) ||
					(row.kind === best.row.kind && (row.id ?? '') < (best.row.id ?? ''))))
		) {
			best = { row, t };
		}
	}
	return best?.row ?? null;
}

/// One piece of a row's meta line, before translation and unit formatting.
export type NearYouMetaPart =
	| { type: 'kind'; kind: 'club' | 'race' | 'park_course' | 'route' }
	| { type: 'club_name'; name: string }
	| { type: 'starts'; at: string; timeZone: string | null }
	| { type: 'members'; count: number }
	| { type: 'race_date'; date: string }
	| { type: 'length'; metres: number }
	| { type: 'any_time' }
	| { type: 'away'; metres: number };

function text(v: unknown): string | null {
	return typeof v === 'string' && v.trim() !== '' ? v : null;
}

function positive(v: unknown): number | null {
	return typeof v === 'number' && Number.isFinite(v) && v > 0 ? v : null;
}

/// The parts of a row's meta line in reading order; a part whose value the
/// row lacks is left out. Empty for a fallback row.
export function nearYouMetaParts(row: HappeningNearRow): NearYouMetaPart[] {
	const d = row.details;
	const parts: NearYouMetaPart[] = [];
	switch (row.kind) {
		case 'event': {
			const club = text(d.club_name);
			if (club) parts.push({ type: 'club_name', name: club });
			if (row.starts_at) parts.push({ type: 'starts', at: row.starts_at, timeZone: text(d.timezone) });
			break;
		}
		case 'club': {
			parts.push({ type: 'kind', kind: 'club' });
			if (typeof d.member_count === 'number' && d.member_count >= 0) {
				parts.push({ type: 'members', count: d.member_count });
			}
			break;
		}
		case 'race': {
			parts.push({ type: 'kind', kind: 'race' });
			const date = text(d.race_date);
			if (date) parts.push({ type: 'race_date', date });
			const metres = positive(d.distance_m);
			if (metres != null) parts.push({ type: 'length', metres });
			break;
		}
		case 'park_course':
			parts.push({ type: 'kind', kind: 'park_course' }, { type: 'any_time' });
			break;
		case 'route': {
			parts.push({ type: 'kind', kind: 'route' });
			const metres = positive(d.distance_m);
			if (metres != null) parts.push({ type: 'length', metres });
			break;
		}
		case 'fallback':
			return [];
	}
	if (row.distance_m != null && Number.isFinite(row.distance_m)) {
		parts.push({ type: 'away', metres: row.distance_m });
	}
	return parts;
}

/// The zone an event row's start is shown in: its own when the platform knows
/// the name, else undefined, which `Intl` reads as the device's zone.
export function nearYouStartZone(timeZone: string | null): string | undefined {
	return isKnownTimeZone(timeZone) ? timeZone : undefined;
}

/// The existing page a row opens. A park course whose park region is unknown
/// opens Explore, which lists it.
export function nearYouHref(row: HappeningNearRow): string {
	const d = row.details;
	switch (row.kind) {
		case 'event': {
			const club = text(d.club_slug);
			return club && row.id ? `/clubs/${club}/events/${row.id}` : '/explore';
		}
		case 'club': {
			const slug = text(d.slug);
			return slug ? `/clubs/${slug}` : '/clubs';
		}
		case 'race':
			return row.id ? `/races/${row.id}` : '/races';
		case 'park_course': {
			const region = text(d.park_region_code);
			const park = text(d.park_slug);
			const course = text(d.course_slug);
			return region && park && course ? `/parks/${regionSlug(region)}/${park}/${course}` : '/explore';
		}
		case 'route':
			return row.id ? `/routes/${row.id}` : '/routes';
		case 'fallback':
			return '/explore';
	}
}
