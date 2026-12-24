/// The Forest Service source (issue #1647, decisions § 3277): the national
/// Recreation Opportunities layer, one point per recreation area with the
/// `openstatus` the forest's own website shows. No key. It knows sites (a
/// day-use area, a trailhead, a campground), never a trail section.
///
/// A park is read by its centroid: one query for the areas within `NEAR_DEG`
/// of it. An area marked `closed` or `temporarily closed` becomes an alert in
/// this side's own words (the layer's `restrictions` text is not copied), and
/// goes through the shared matching (./lib.ts) like an NPS alert. One rule is
/// the source's own: when the closed area is the park's own site (its name is
/// in the park's name, "Bolar Mountain Recreation Area" for "Lake Moomaw
/// (Bolar Mountain)"), every course the alert did not already match is flagged
/// `park_wide`, because the place the courses start from is marked closed.
/// Every flag is for review; nothing here closes a course.
///
/// Fail-closed: an answer that is not the layer's feature list, an ArcGIS
/// error body (which arrives with HTTP 200) or a truncated list fails the
/// park, and a failed park records nothing.

import { UPSTREAM_TIMEOUT_MS } from '../_shared/upstream_deadline.ts';
import { type CourseFlag, flagsForPark, normalise, type NpsAlert, type SweepCourse, URL_MAX } from './lib.ts';
import type { ClosureSource, ParkRead, SourceIo, SourceRead } from './source.ts';

export const USFS_REC_AREAS_URL =
  'https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_RecreationOpportunities_01/MapServer/0/query';

/// Half the side of the box read round a park's centroid, in degrees (about
/// 11 km north to south).
export const NEAR_DEG = 0.1;

export const USFS_REQUEST_GAP_MS = 1_000;

export const USFS_CATEGORY = 'Site status';

const CLOSED = new Set(['closed', 'temporarily closed']);
const NOT_AN_ALERT = new Set(['open', 'none']);

export interface UsfsPark {
  park_id: string;
  name: string;
  centroid_lat: number;
  centroid_lng: number;
  courses: SweepCourse[];
}

export interface RecArea {
  id: number;
  name: string;
  status: string;
  seasonStart: string | null;
  seasonEnd: string | null;
  url: string | null;
}

export function usfsParks(rows: unknown): UsfsPark[] {
  if (!Array.isArray(rows)) return [];
  const out: UsfsPark[] = [];
  for (const raw of rows) {
    if (!raw || typeof raw !== 'object') continue;
    const r = raw as Record<string, unknown>;
    if (typeof r.park_id !== 'string' || typeof r.name !== 'string' || !Array.isArray(r.courses)) continue;
    if (typeof r.centroid_lat !== 'number' || typeof r.centroid_lng !== 'number') continue;
    if (!Number.isFinite(r.centroid_lat) || !Number.isFinite(r.centroid_lng)) continue;
    out.push({
      park_id: r.park_id,
      name: r.name,
      centroid_lat: r.centroid_lat,
      centroid_lng: r.centroid_lng,
      courses: r.courses as SweepCourse[],
    });
  }
  return out;
}

export function alertId(recAreaId: number): string {
  return `usfs-recarea-${recAreaId}`;
}

export function recAreasUrl(lat: number, lng: number): string {
  const u = new URL(USFS_REC_AREAS_URL);
  const box = [lng - NEAR_DEG, lat - NEAR_DEG, lng + NEAR_DEG, lat + NEAR_DEG].map((n) => n.toFixed(5)).join(',');
  u.searchParams.set('where', '1=1');
  u.searchParams.set('geometry', box);
  u.searchParams.set('geometryType', 'esriGeometryEnvelope');
  u.searchParams.set('inSR', '4326');
  u.searchParams.set('spatialRel', 'esriSpatialRelIntersects');
  u.searchParams.set('outFields', 'recareaid,recareaname,openstatus,open_season_start,open_season_end,recareaurl');
  u.searchParams.set('returnGeometry', 'false');
  u.searchParams.set('f', 'json');
  return u.toString();
}

const text = (v: unknown): string | null => (typeof v === 'string' && v.trim().length > 0 ? v.trim() : null);

/// The layer's answer `{ features: [{ attributes }] }`. Null for anything
/// else, for the `{ error }` body ArcGIS sends with HTTP 200, and for a list
/// the server cut short. `seen` holds the id of every area that is closed or
/// whose status this side cannot read, so only an area the layer plainly
/// marks open (or gives no status) counts as a closure that is over. `listed`
/// is how many areas the answer held and `unusable` how many of them had no
/// integer `recareaid` (a missing, renamed or string id: the layer declares
/// an integer, so a string is a changed layer, not an id). An answer with no
/// area, or with any area this side cannot identify, says nothing about any
/// closure being over: the unidentified area may be the closed one.
export function parseRecAreas(
  payload: unknown,
): { areas: RecArea[]; seen: string[]; listed: number; unusable: number } | null {
  if (!payload || typeof payload !== 'object') return null;
  const p = payload as Record<string, unknown>;
  if ('error' in p || !Array.isArray(p.features) || p.exceededTransferLimit === true) return null;
  const areas: RecArea[] = [];
  const seen: string[] = [];
  let unusable = 0;
  for (const raw of p.features) {
    const a = (raw as { attributes?: unknown } | null)?.attributes;
    if (!a || typeof a !== 'object') return null;
    const f = a as Record<string, unknown>;
    if (typeof f.recareaid !== 'number' || !Number.isInteger(f.recareaid)) {
      unusable++;
      continue;
    }
    const status = text(f.openstatus)?.toLowerCase() ?? null;
    if (status !== null && NOT_AN_ALERT.has(status)) continue;
    seen.push(alertId(f.recareaid));
    const name = text(f.recareaname);
    if (status === null || !CLOSED.has(status) || name === null) continue;
    const url = text(f.recareaurl);
    areas.push({
      id: f.recareaid,
      name: name.replace(/\s+/g, ' '),
      status,
      seasonStart: text(f.open_season_start),
      seasonEnd: text(f.open_season_end),
      url: url !== null && /^https:\/\/www\.fs\.usda\.gov\/\S+$/.test(url) && url.length <= URL_MAX ? url : null,
    });
  }
  return { areas, seen, listed: p.features.length, unusable };
}

export function siteAlert(area: RecArea): NpsAlert {
  const season = area.seasonStart === null
    ? ''
    : area.seasonEnd === null
    ? `Open season as listed: ${area.seasonStart}.`
    : `Open season as listed: ${area.seasonStart} to ${area.seasonEnd}.`;
  return {
    id: alertId(area.id),
    parkCode: 'usfs',
    title: `${area.name}: marked ${area.status} by the Forest Service`,
    description: season,
    category: USFS_CATEGORY,
    url: area.url,
  };
}

const SITE_KIND =
  / (recreation area and campground|recreation area|day use area|picnic area|campground|trailhead|recreation site)$/;

/// Whether a recreation area is the park's own site: its name, without the
/// words that say what kind of site it is, stands whole in the park's name and
/// is two words or more.
export function isParkSite(areaName: string, parkName: string): boolean {
  const core = normalise(areaName).trimEnd().replace(SITE_KIND, '').trim();
  if (core.split(' ').length < 2) return false;
  return normalise(parkName).includes(` ${core} `);
}

export function usfsFlags(park: UsfsPark, areas: readonly RecArea[]): CourseFlag[] {
  const out: CourseFlag[] = [];
  for (const area of areas) {
    const alert = siteAlert(area);
    const matched = flagsForPark([alert], park.courses);
    out.push(...matched);
    if (!isParkSite(area.name, park.name)) continue;
    const flagged = new Set(matched.map((f) => f.course_id));
    for (const course of park.courses) {
      if (flagged.has(course.id)) continue;
      out.push({
        course_id: course.id,
        alert_id: alert.id,
        category: alert.category,
        title: alert.title,
        description: alert.description,
        url: alert.url,
        match: 'park_wide',
        matched_trail: null,
        matched_text: null,
      });
    }
  }
  return out;
}

async function readPark(park: UsfsPark, io: SourceIo): Promise<ParkRead | null> {
  const signal = AbortSignal.any([io.budget, AbortSignal.timeout(io.upstreamTimeoutMs ?? UPSTREAM_TIMEOUT_MS)]);
  let res: Response;
  try {
    res = await io.fetch(recAreasUrl(park.centroid_lat, park.centroid_lng), { headers: { Accept: 'application/json' }, signal });
  } catch (err) {
    console.error('park-closures-sweep: Forest Service layer unreachable', { name: (err as Error)?.name ?? 'error' });
    return null;
  }
  if (!res.ok) {
    res.body?.cancel().catch(() => {});
    console.error('park-closures-sweep: Forest Service layer answered', { status: res.status });
    return null;
  }
  let payload: unknown;
  try {
    payload = await res.json();
  } catch (err) {
    console.error('park-closures-sweep: Forest Service body unreadable', { name: (err as Error)?.name ?? 'error' });
    return null;
  }
  const parsed = parseRecAreas(payload);
  if (parsed === null) {
    console.error('park-closures-sweep: Forest Service body is not a recreation-area list');
    return null;
  }
  return {
    park_id: park.park_id,
    flags: usfsFlags(park, parsed.areas),
    seen: parsed.seen,
    complete: parsed.listed > 0 && parsed.unusable === 0,
    alerts: parsed.areas.map(siteAlert).map(({ id, title, description, category }) => ({ id, title, description, category })),
  };
}

export const usfsSites: ClosureSource<UsfsPark> = {
  key: 'usfs',
  targets: (db) => db.rpc('park_usfs_sweep_targets'),
  parks: usfsParks,
  async read(parks, io): Promise<SourceRead> {
    const out: SourceRead = { reads: [], failedParks: 0, requests: 0 };
    for (const [i, park] of parks.entries()) {
      if (i > 0) await io.sleep(USFS_REQUEST_GAP_MS);
      if (io.budget.aborted) {
        out.failedParks += parks.length - i;
        break;
      }
      out.requests++;
      const read = await readPark(park, io);
      if (read === null) out.failedParks++;
      else out.reads.push(read);
    }
    return out;
  },
};
