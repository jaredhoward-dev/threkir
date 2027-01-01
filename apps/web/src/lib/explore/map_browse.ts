// The pure half of MapBrowsePage, the one template every browse map uses
// (issue #1558, owner decision 2026-12-05, "direction C"): which layers are
// on and how the URL carries them, the one-line summary the search bar shows,
// the Filters button's badge, where a map opens and what its locate button
// does. Pure, so the phone mirrors it: `apps/mobile_android/lib/map_browse.dart`,
// the `map_browse` parity pair.

import type { DiscoverFilter } from '#lib/core/data.ts';
import { compareFoldedNames } from '#lib/segments/catalogue_browse.ts';
import { haversineMetres } from '#lib/geo/haversine.ts';
import type { DistanceBucket, ExploreSort } from '#lib/routes/explore_viewport.ts';

export type MapLayerId = 'routes' | 'parks' | 'races' | 'events' | 'segments' | 'heat';

/** Every layer, in the order the Filters sheet lists them and the summary
 *  names them. */
export const MAP_LAYERS: readonly MapLayerId[] = ['routes', 'parks', 'races', 'events', 'segments', 'heat'];

/** What Explore shows when the URL names no layers. */
export const DEFAULT_LAYERS: readonly MapLayerId[] = ['routes', 'parks'];

/** The URL's word for "every layer off", so an empty map survives a reload
 *  rather than reopening on the defaults. */
export const NO_LAYERS = 'none';

function isLayer(s: string): s is MapLayerId {
	return (MAP_LAYERS as readonly string[]).includes(s);
}

/** Layers in the canonical order, each once. */
export function canonicalLayers(ids: Iterable<MapLayerId>): MapLayerId[] {
	const set = new Set(ids);
	return MAP_LAYERS.filter((id) => set.has(id));
}

/**
 * The layers a `?show=` value turns on. Absent means the defaults; `none`
 * means every layer off; unknown names are dropped, and a value naming no
 * known layer falls back to the defaults rather than an empty map nobody
 * asked for.
 */
export function parseLayers(raw: string | null, fallback: readonly MapLayerId[] = DEFAULT_LAYERS): MapLayerId[] {
	if (raw === null) return [...fallback];
	const trimmed = raw.trim();
	if (trimmed === NO_LAYERS) return [];
	const known = trimmed
		.split(',')
		.map((s) => s.trim())
		.filter(isLayer);
	return known.length === 0 ? [...fallback] : canonicalLayers(known);
}

/** The `?show=` value for a set of layers: null when it is the defaults,
 *  so the plain URL stays the plain page. */
export function layersParam(on: readonly MapLayerId[], fallback: readonly MapLayerId[] = DEFAULT_LAYERS): string | null {
	const ids = canonicalLayers(on);
	const base = canonicalLayers(fallback);
	if (ids.length === base.length && ids.every((id, i) => id === base[i])) return null;
	return ids.length === 0 ? NO_LAYERS : ids.join(',');
}

/** The layers with one switched on or off. */
export function withLayer(on: readonly MapLayerId[], id: MapLayerId, enabled: boolean): MapLayerId[] {
	const set = new Set(on);
	if (enabled) set.add(id);
	else set.delete(id);
	return canonicalLayers(set);
}

/**
 * The search bar's one line naming what is on ("Routes · Park courses"), or
 * `nothing` when every layer is off. `label` reads each layer's name from the
 * catalogue; `separator` is the catalogue's too.
 */
export function layerSummary(
	on: readonly MapLayerId[],
	label: (id: MapLayerId) => string,
	nothing: string,
	separator = ' · ',
): string {
	const ids = canonicalLayers(on);
	return ids.length === 0 ? nothing : ids.map(label).join(separator);
}

/** Which of the Heat layer's two sources it draws: everyone's public routes,
 *  or the signed-in reader's own runs ("Where you've run"). */
export type HeatSource = 'popular' | 'mine';

/** The page's own facets, the part of the Filters sheet below the layers. */
export interface MapFacets {
	distance: DistanceBucket;
	/** null for any surface. */
	surface: string | null;
	/** Which routes the Routes layer reads (the discovery RPC's `p_filter`). */
	lens: DiscoverFilter;
	heat: HeatSource;
	/** Club pins over the Heat layer, as the popular-routes heatmap had. */
	clubs: boolean;
}

export const ANY_FACETS: MapFacets = { distance: 'any', surface: null, lens: 'popular', heat: 'popular', clubs: false };

/**
 * The count on the Filters button: the facets that narrow what is shown away
 * from "any" (distance, surface, a lens other than Popular). The layers are
 * not counted, because the search bar already names them; nor are the heat
 * source and the club pins, which choose what to draw rather than narrow it.
 * A badge that counted those would read as "filters on" on a map nobody
 * narrowed.
 */
export function filtersBadgeCount(facets: MapFacets): number {
	return (facets.distance !== 'any' ? 1 : 0) + (facets.surface !== null ? 1 : 0) + (facets.lens !== 'popular' ? 1 : 0);
}

const DISTANCES: readonly DistanceBucket[] = ['any', 'short', 'medium', 'long', 'ultra'];
const SURFACES: readonly string[] = ['road', 'trail', 'mixed'];
export const LENSES: readonly DiscoverFilter[] = ['popular', 'official', 'featured', 'friends', 'hidden_gems'];

/** The facets a URL carries (`?distance=`, `?surface=`, `?route_lens=`, `?heat=`,
 *  `?clubs=`); anything unknown is the default. */
export function parseFacets(params: Pick<URLSearchParams, 'get'>): MapFacets {
	const d = params.get('distance');
	const s = params.get('surface');
	const l = params.get('route_lens');
	return {
		distance: d && (DISTANCES as readonly string[]).includes(d) ? (d as DistanceBucket) : 'any',
		surface: s && SURFACES.includes(s) ? s : null,
		lens: l && (LENSES as readonly string[]).includes(l) ? (l as DiscoverFilter) : 'popular',
		heat: params.get('heat') === 'mine' ? 'mine' : 'popular',
		clubs: params.get('clubs') === '1',
	};
}

/** A read of the runner's own on the map: their heat, their ticks, a list only
 *  they can see, and which routes they saved. */
export type OwnRead = 'heat' | 'ticks' | 'view' | 'routes';

/** The unread ones that what is switched on would show, in the order the note
 *  names them. */
export function unreadParts(
	on: readonly MapLayerId[],
	heat: MapFacets['heat'],
	unread: ReadonlySet<OwnRead>,
): OwnRead[] {
	const shown: Record<OwnRead, boolean> = {
		heat: on.includes('heat') && heat === 'mine',
		ticks: on.includes('parks'),
		view: on.includes('routes'),
		routes: on.includes('routes'),
	};
	return (Object.keys(shown) as OwnRead[]).filter((part) => shown[part] && unread.has(part));
}

/** The list's orders. Nearest is to the map's centre, so it needs no
 *  location grant. */
export const BROWSE_SORTS: readonly ExploreSort[] = ['nearest', 'most_run', 'name'];

export function parseSort(raw: string | null): ExploreSort {
	return raw && (BROWSE_SORTS as readonly string[]).includes(raw) ? (raw as ExploreSort) : 'nearest';
}

export interface SortableItem {
	id: string;
	name: string;
	lat: number;
	lng: number;
	/** Routes only; every other layer sorts after them under Most run. */
	runCount?: number;
}

/**
 * The list in the reader's order. Every branch ends on the folded name and
 * the id, so equal keys never swap between reads.
 */
export function sortBrowseItems<T extends SortableItem>(
	items: readonly T[],
	sort: ExploreSort,
	centre: { lat: number; lng: number } | null,
): T[] {
	const byName = (a: T, b: T) => compareFoldedNames(a.name, a.id, b.name, b.id);
	const out = [...items];
	if (sort === 'nearest' && centre) {
		const d = new Map(out.map((i) => [i, haversineMetres(centre.lat, centre.lng, i.lat, i.lng)]));
		return out.sort((a, b) => d.get(a)! - d.get(b)! || byName(a, b));
	}
	if (sort === 'most_run') return out.sort((a, b) => (b.runCount ?? -1) - (a.runCount ?? -1) || byName(a, b));
	return out.sort(byName);
}

/** What one routes read returns at most. A view holding that many shows
 *  "100+", since more may be there than came back. */
export const ROUTES_CAP = 100;

export function routesCapped(rows: number): boolean {
	return rows >= ROUTES_CAP;
}

/** The map's view in a link (`?at=lat,lng,zoom`), five decimals (about a metre). */
export interface MapAt {
	lat: number;
	lng: number;
	zoom: number;
}

export function mapAtParam(at: MapAt): string {
	const r = (n: number, d: number) => Number(n.toFixed(d));
	return `${r(at.lat, 5)},${r(at.lng, 5)},${r(at.zoom, 2)}`;
}

/** The view an `?at=` value names, or null when it is missing or not a place. */
export function parseMapAt(raw: string | null): MapAt | null {
	if (!raw) return null;
	const fields = raw.split(',').map((x) => x.trim());
	if (fields.length !== 3 || fields.some((x) => x === '')) return null;
	const parts = fields.map(Number);
	if (parts.some((n) => !Number.isFinite(n))) return null;
	const [lat, lng, zoom] = parts;
	if (Math.abs(lat) > 90 || Math.abs(lng) > 180 || zoom < 0 || zoom > 22) return null;
	return { lat, lng, zoom };
}

/** "Build a route here": the route builder opened at the map's view. */
export function buildRouteHref(at: MapAt): string {
	return `/routes/new?at=${encodeURIComponent(mapAtParam(at))}`;
}

/**
 * The page's URL for a state: the layers, the facets, the search, the list
 * view and its order, each left out when it is the default so a shared link is short.
 * Every other parameter the URL already holds is kept.
 */
export function browseHref(
	path: string,
	current: { toString(): string },
	state: { layers: readonly MapLayerId[]; facets: MapFacets; query: string; list: boolean; sort?: ExploreSort },
	fallback: readonly MapLayerId[] = DEFAULT_LAYERS,
): string {
	const p = new URLSearchParams(current.toString());
	const set = (key: string, value: string | null) => (value === null ? p.delete(key) : p.set(key, value));
	set('show', layersParam(state.layers, fallback));
	set('distance', state.facets.distance === 'any' ? null : state.facets.distance);
	set('surface', state.facets.surface);
	set('route_lens', state.facets.lens === 'popular' ? null : state.facets.lens);
	set('heat', state.facets.heat === 'popular' ? null : state.facets.heat);
	set('clubs', state.facets.clubs ? '1' : null);
	set('sort', !state.sort || state.sort === 'nearest' ? null : state.sort);
	const q = state.query.trim();
	set('q', q === '' ? null : q);
	set('view', state.list ? 'list' : null);
	const qs = p.toString();
	return qs ? `${path}?${qs}` : path;
}

/**
 * The Routes tab's view Explore is standing in for, or null when Explore was
 * opened as itself (the sidebar, a shared link). Only `under=routes` says so:
 * a reader who narrows the sidebar's Explore to one layer has not moved to the
 * Routes tab. Under it, Segments is the view while segments are the only
 * layer on; anything else is Routes.
 */
export function routesTabView(params: { get(name: string): string | null }, on: readonly MapLayerId[]): 'routes' | 'segments' | null {
	if (params.get('under') !== 'routes') return null;
	return on.length === 1 && on[0] === 'segments' ? 'segments' : 'routes';
}

/** Where a browse map opens. */
export type OpenCamera = 'remembered' | 'here' | 'fit';

/**
 * One opening for every browse map: the last view this browser kept, else
 * the reader's place when location is already granted (opening never asks),
 * else a frame round everything the map shows.
 */
export function openCamera(input: { remembered: boolean; locationGranted: boolean }): OpenCamera {
	if (input.remembered) return 'remembered';
	if (input.locationGranted) return 'here';
	return 'fit';
}

/** What a search another page handed the map does to its opening. */
export type SearchOpening = 'frame' | 'pick' | 'none';

/**
 * A search handed over with the page (a link's `?q=`) outranks the kept view
 * and the reader's place: the map opens framing the catalogue items it names,
 * or on the one it names. It answers once, when the catalogues have loaded,
 * and never for a search the reader typed here, a map the reader has moved,
 * or a search naming nothing in the catalogues, which opens as `openCamera` says.
 */
export function searchOpening(input: {
	handed: string;
	query: string;
	matches: number;
	touched: boolean;
	answered: boolean;
}): SearchOpening {
	const handed = input.handed.trim();
	if (input.answered || input.touched || handed === '' || input.query.trim() !== handed) return 'none';
	if (input.matches === 0) return 'none';
	return input.matches === 1 ? 'pick' : 'frame';
}

export type LocatePermission = 'granted' | 'prompt' | 'denied' | 'unsupported';

/**
 * What the round locate button does: read the place when the browser may
 * (asking first when it has not been asked), or say how to turn location on
 * when the reader refused it or the browser cannot locate at all.
 */
export function locateAction(permission: LocatePermission): 'locate' | 'refused' | 'unsupported' {
	if (permission === 'denied') return 'refused';
	if (permission === 'unsupported') return 'unsupported';
	return 'locate';
}

/** The zoom a locate goes in to; a closer view keeps its own. */
export const LOCATE_ZOOM = 12;

/** The browser as a locate reads it; `undefined` where there is none. */
export type LocateNavigator = {
	geolocation?: Pick<Geolocation, 'getCurrentPosition'>;
	permissions?: { query(descriptor: { name: 'geolocation' }): Promise<{ state: string }> };
};

/** What the browser says about location before it is asked. A browser that
 *  cannot say (no Permissions API, or one that throws on the name) may still
 *  ask, so it reads as `prompt`. */
export async function locatePermission(nav: LocateNavigator | undefined): Promise<LocatePermission> {
	if (!nav?.geolocation) return 'unsupported';
	try {
		const status = await nav.permissions?.query({ name: 'geolocation' });
		const state = status?.state;
		return state === 'granted' || state === 'denied' ? state : 'prompt';
	} catch {
		return 'prompt';
	}
}

export type LocateNote = 'mapBrowse.locationRefused' | 'mapBrowse.locationUnsupported' | 'mapBrowse.locationFailed';
/** `GeolocationPositionError.PERMISSION_DENIED`, which a test's stand-in error does not carry. */
const GEOLOCATION_PERMISSION_DENIED = 1;

/** A found place carries the browser's accuracy radius in metres (0 when it
 *  gave none), which the reader's-place dot draws as its ring. */
export type LocateResult =
	| { at: { lat: number; lng: number }; accuracyM: number; note?: undefined }
	| { at?: undefined; note: LocateNote };

/**
 * One locate for every map's Show my location: the reader's place, or the
 * message key of the note that says why not. A refusal already recorded
 * never asks again; it must be called from the reader's click, since a
 * browser that has not been asked prompts here.
 */
export async function locateReader(nav: LocateNavigator | undefined): Promise<LocateResult> {
	const action = locateAction(await locatePermission(nav));
	if (action === 'refused') return { note: 'mapBrowse.locationRefused' };
	const geolocation = nav?.geolocation;
	if (action === 'unsupported' || !geolocation) return { note: 'mapBrowse.locationUnsupported' };
	return new Promise((resolve) => {
		geolocation.getCurrentPosition(
			(pos) =>
				resolve({
					at: { lat: pos.coords.latitude, lng: pos.coords.longitude },
					accuracyM: Number.isFinite(pos.coords.accuracy) ? Math.max(0, pos.coords.accuracy) : 0,
				}),
			(err) =>
				resolve({
					note: err.code === GEOLOCATION_PERMISSION_DENIED ? 'mapBrowse.locationRefused' : 'mapBrowse.locationFailed',
				}),
			{ enableHighAccuracy: false, maximumAge: 60_000, timeout: 10_000 },
		);
	});
}

/** What the bottom sheet shows. A selected item wins over everything; a map
 *  with every layer off says so before it counts anything. */
export type SheetState = 'selected' | 'nothing' | 'error' | 'empty' | 'peek';

export function sheetState(input: {
	selected: boolean;
	layersOn: number;
	failed: boolean;
	loading: boolean;
	inView: number;
}): SheetState {
	if (input.selected) return 'selected';
	if (input.layersOn === 0) return 'nothing';
	if (input.failed) return 'error';
	if (!input.loading && input.inView === 0) return 'empty';
	return 'peek';
}
