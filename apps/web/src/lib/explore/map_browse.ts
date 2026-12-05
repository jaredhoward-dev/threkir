// The pure half of MapBrowsePage, the one template every browse map uses
// (issue #1558, owner decision 2026-12-05, "direction C"): which layers are
// on and how the URL carries them, the one-line summary the search bar shows,
// the Filters button's badge, where a map opens and what its locate button
// does. Pure, so the phone can mirror it: the intended Dart twin is
// apps/mobile_android/lib/map_browse.dart, registered as a parity pair once
// it exists.

import type { DistanceBucket } from '#lib/routes/explore_viewport.ts';

export type MapLayerId = 'routes' | 'parks' | 'races' | 'segments' | 'heat';

/** Every layer, in the order the Filters sheet lists them and the summary
 *  names them. */
export const MAP_LAYERS: readonly MapLayerId[] = ['routes', 'parks', 'races', 'segments', 'heat'];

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
 * The layers a `?layers=` value turns on. Absent means the defaults; `none`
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

/** The `?layers=` value for a set of layers: null when it is the defaults,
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

/** The page's own facets, the part of the Filters sheet below the layers. */
export interface MapFacets {
	distance: DistanceBucket;
	/** null for any surface. */
	surface: string | null;
}

export const ANY_FACETS: MapFacets = { distance: 'any', surface: null };

/**
 * The count on the Filters button: the facets narrowed away from "any". The
 * layers are not counted, because the search bar already names them; a badge
 * that counted them would read as "filters on" on a map nobody narrowed.
 */
export function filtersBadgeCount(facets: MapFacets): number {
	return (facets.distance !== 'any' ? 1 : 0) + (facets.surface !== null ? 1 : 0);
}

const DISTANCES: readonly DistanceBucket[] = ['any', 'short', 'medium', 'long', 'ultra'];
const SURFACES: readonly string[] = ['road', 'trail', 'mixed'];

/** The facets a URL carries (`?distance=`, `?surface=`); anything unknown is any. */
export function parseFacets(params: URLSearchParams): MapFacets {
	const d = params.get('distance');
	const s = params.get('surface');
	return {
		distance: d && (DISTANCES as readonly string[]).includes(d) ? (d as DistanceBucket) : 'any',
		surface: s && SURFACES.includes(s) ? s : null,
	};
}

/**
 * The page's URL for a state: the layers, the facets, the search and the
 * list view, each left out when it is the default so a shared link is short.
 * Every other parameter the URL already holds is kept.
 */
export function browseHref(
	path: string,
	current: URLSearchParams,
	state: { layers: readonly MapLayerId[]; facets: MapFacets; query: string; list: boolean },
	fallback: readonly MapLayerId[] = DEFAULT_LAYERS,
): string {
	const p = new URLSearchParams(current);
	const set = (key: string, value: string | null) => (value === null ? p.delete(key) : p.set(key, value));
	set('layers', layersParam(state.layers, fallback));
	set('distance', state.facets.distance === 'any' ? null : state.facets.distance);
	set('surface', state.facets.surface);
	const q = state.query.trim();
	set('q', q === '' ? null : q);
	set('view', state.list ? 'list' : null);
	const qs = p.toString();
	return qs ? `${path}?${qs}` : path;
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
