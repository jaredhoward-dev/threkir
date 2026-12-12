// Explore's layers drawn over the parks map (issue #1558): a clustered pin
// source per point layer (routes, races, segments, and the Heat layer's club
// pins), the selected item's line, and the Heat layer's two sources (the
// popular-routes heat, or the reader's own runs with their tracks close in). Park courses are the parks map's own markers;
// this draws everything else on the same map, so there is one camera, one
// attribution and one set of gestures. MapLibre-bound, so it is exercised by
// the Explore Playwright specs rather than a unit test; the choices it draws
// from (which layers, which colour) are the pure parts in map_browse.ts and
// basemap_contrast.ts.

import type * as GeoJSON from 'geojson';
import type * as maplibregl from 'maplibre-gl';
import {
	MAP_HEAT_OPACITY,
	mapHeatRamp,
	mapLabelInk,
	mapLayerColour,
	mapOverlayOutline,
	mapTrackLine,
} from '#lib/routes/basemap_contrast.ts';
import { MAX_CELL_WEIGHT } from '#lib/routes/run_heatmap.ts';
import type { MapLayerId } from './map_browse.ts';
import type { PersonalHeat } from './personal_heat.ts';

/** Club pins are part of the Heat layer, so they wear its colour. */
export type PinLayer = Extract<MapLayerId, 'routes' | 'races' | 'events' | 'segments'> | 'clubs';
export const PIN_LAYERS: readonly PinLayer[] = ['routes', 'races', 'events', 'segments', 'clubs'];

export function pinColour(layer: PinLayer | 'parks', dark: boolean): string {
	return mapLayerColour(layer === 'clubs' ? 'heat' : layer, dark);
}

export interface OverlayPin {
	id: string;
	lat: number;
	lng: number;
}

export interface OverlayHit {
	layer: PinLayer;
	id: string;
}

/** A cluster this small opens as a "Which one?" list; a bigger one zooms in. */
const PICK_CLUSTER_MAX = 6;
const HEAT = 'explore-heat';
const MINE_HEAT = 'explore-mine-heat';
const MINE_LINES = 'explore-mine-lines';
const LINE = 'explore-selected-line';
/** Close in, the reader's own heat fades into their tracks. */
const FADE_MIN = 13;
const FADE_MAX = 15.5;

const src = (l: PinLayer) => `explore-${l}`;
const pinLayer = (l: PinLayer) => `explore-${l}-pin`;
const hitLayer = (l: PinLayer) => `explore-${l}-hit`;
const clusterLayer = (l: PinLayer) => `explore-${l}-cluster`;
const countLayer = (l: PinLayer) => `explore-${l}-count`;

function points(pins: readonly OverlayPin[]): GeoJSON.FeatureCollection {
	return {
		type: 'FeatureCollection',
		features: pins.map((p) => ({
			type: 'Feature',
			properties: { id: p.id },
			geometry: { type: 'Point', coordinates: [p.lng, p.lat] },
		})),
	};
}

function line(coords: readonly [number, number][]): GeoJSON.FeatureCollection {
	return {
		type: 'FeatureCollection',
		features:
			coords.length > 1
				? [{ type: 'Feature', properties: {}, geometry: { type: 'LineString', coordinates: [...coords] } }]
				: [],
	};
}

export class ExploreOverlays {
	#map: maplibregl.Map;
	#dark: boolean;
	#selected: OverlayHit | null = null;

	constructor(map: maplibregl.Map, dark: boolean, onpick: (hits: OverlayHit[]) => void) {
		this.#map = map;
		this.#dark = dark;
		const ramp = mapHeatRamp(dark);
		map.addSource(HEAT, { type: 'geojson', data: points([]) });
		map.addLayer({
			id: HEAT,
			type: 'heatmap',
			source: HEAT,
			layout: { visibility: 'none' },
			paint: {
				'heatmap-radius': ['interpolate', ['linear'], ['zoom'], 9, 4, 12, 8, 15, 14, 18, 20],
				'heatmap-intensity': ['interpolate', ['linear'], ['zoom'], 9, 0.6, 15, 1.4],
				'heatmap-color': [
					'interpolate',
					['linear'],
					['heatmap-density'],
					0,
					'rgba(0,0,0,0)',
					0.25,
					ramp[0],
					0.5,
					ramp[1],
					0.75,
					ramp[2],
					1,
					ramp[3],
				],
				'heatmap-opacity': MAP_HEAT_OPACITY,
			},
		});
		map.addSource(MINE_HEAT, { type: 'geojson', data: points([]) });
		map.addLayer({
			id: MINE_HEAT,
			type: 'heatmap',
			source: MINE_HEAT,
			layout: { visibility: 'none' },
			paint: {
				'heatmap-weight': ['interpolate', ['linear'], ['get', 'weight'], 0, 0, MAX_CELL_WEIGHT, 1],
				'heatmap-radius': ['interpolate', ['linear'], ['zoom'], 6, 3, 11, 7, 14, 12, 17, 18],
				'heatmap-intensity': ['interpolate', ['linear'], ['zoom'], 6, 0.5, 14, 1.3],
				'heatmap-color': [
					'interpolate',
					['linear'],
					['heatmap-density'],
					0,
					'rgba(0,0,0,0)',
					0.2,
					ramp[0],
					0.4,
					ramp[1],
					0.6,
					ramp[2],
					1,
					ramp[3],
				],
				'heatmap-opacity': ['interpolate', ['linear'], ['zoom'], FADE_MIN, MAP_HEAT_OPACITY, FADE_MAX, 0],
			},
		});
		map.addSource(MINE_LINES, { type: 'geojson', data: { type: 'FeatureCollection', features: [] } });
		map.addLayer({
			id: MINE_LINES,
			type: 'line',
			source: MINE_LINES,
			layout: { visibility: 'none', 'line-join': 'round', 'line-cap': 'round' },
			paint: {
				'line-color': mapTrackLine(dark),
				'line-width': ['interpolate', ['linear'], ['zoom'], 12, 1.5, 16, 3, 18, 4],
				'line-opacity': ['interpolate', ['linear'], ['zoom'], FADE_MIN, 0, FADE_MAX, MAP_HEAT_OPACITY],
			},
		});
		map.addSource(LINE, { type: 'geojson', data: line([]) });
		map.addLayer({
			id: LINE,
			type: 'line',
			source: LINE,
			layout: { 'line-cap': 'round', 'line-join': 'round' },
			paint: { 'line-color': mapLayerColour('routes', dark), 'line-width': 5 },
		});
		for (const l of PIN_LAYERS) {
			const colour = pinColour(l, dark);
			map.addSource(src(l), { type: 'geojson', data: points([]), cluster: true, clusterRadius: 40, clusterMaxZoom: 14 });
			map.addLayer({
				id: clusterLayer(l),
				type: 'circle',
				source: src(l),
				filter: ['has', 'point_count'],
				paint: {
					'circle-color': colour,
					'circle-opacity': 0.92,
					'circle-stroke-color': mapOverlayOutline(dark),
					'circle-stroke-width': 2,
					'circle-radius': ['step', ['get', 'point_count'], 16, 10, 20, 25, 24],
				},
			});
			map.addLayer({
				id: countLayer(l),
				type: 'symbol',
				source: src(l),
				filter: ['has', 'point_count'],
				layout: { 'text-field': ['get', 'point_count_abbreviated'], 'text-font': ['Noto Sans Regular'], 'text-size': 13 },
				paint: { 'text-color': mapLabelInk(dark) },
			});
			map.addLayer({
				id: pinLayer(l),
				type: 'circle',
				source: src(l),
				filter: ['!', ['has', 'point_count']],
				paint: {
					'circle-color': colour,
					'circle-radius': 8,
					'circle-stroke-color': mapOverlayOutline(dark),
					'circle-stroke-width': 2,
				},
			});
			// The visible dot is 16 px; this invisible ring is the 44 px finger target.
			map.addLayer({
				id: hitLayer(l),
				type: 'circle',
				source: src(l),
				filter: ['!', ['has', 'point_count']],
				paint: { 'circle-radius': 22, 'circle-opacity': 0, 'circle-stroke-width': 0 },
			});
			for (const id of [hitLayer(l), clusterLayer(l)]) {
				map.on('mouseenter', id, () => (map.getCanvas().style.cursor = 'pointer'));
				map.on('mouseleave', id, () => (map.getCanvas().style.cursor = ''));
			}
		}
		map.on('click', (e) => {
			// A park marker is a DOM element over the canvas; its own click
			// opens the park, so the map must not read it as a tap on nothing.
			const target = (e.originalEvent as MouseEvent | undefined)?.target;
			if (target instanceof Element && target.closest('.maplibregl-marker')) return;
			void this.#tap(e.point, onpick);
		});
	}

	async #tap(point: maplibregl.PointLike, onpick: (hits: OverlayHit[]) => void) {
		const map = this.#map;
		const visible = PIN_LAYERS.filter((l) => map.getLayoutProperty(pinLayer(l), 'visibility') !== 'none');
		const layers = visible.flatMap((l) => [clusterLayer(l), hitLayer(l)]);
		const hits = layers.length ? map.queryRenderedFeatures(point, { layers }) : [];
		const cluster = hits.find((f) => f.layer.id.endsWith('-cluster'));
		if (cluster) {
			const l = PIN_LAYERS.find((x) => clusterLayer(x) === cluster.layer.id)!;
			const source = map.getSource(src(l)) as maplibregl.GeoJSONSource | undefined;
			const clusterId = cluster.properties?.cluster_id as number | undefined;
			const count = (cluster.properties?.point_count as number | undefined) ?? 0;
			if (!source || clusterId == null) return;
			try {
				if (count <= PICK_CLUSTER_MAX) {
					const leaves = await source.getClusterLeaves(clusterId, PICK_CLUSTER_MAX, 0);
					onpick(leaves.map((f) => ({ layer: l, id: f.properties?.id as string })).filter((h) => !!h.id));
				} else {
					const zoom = await source.getClusterExpansionZoom(clusterId);
					map.easeTo({ center: (cluster.geometry as GeoJSON.Point).coordinates as [number, number], zoom });
				}
			} catch (err) {
				console.warn('explore cluster lookup failed', err);
			}
			return;
		}
		const seen = new Set<string>();
		const out: OverlayHit[] = [];
		for (const f of hits) {
			const l = PIN_LAYERS.find((x) => hitLayer(x) === f.layer.id);
			const id = f.properties?.id as string | undefined;
			if (!l || !id || seen.has(`${l}:${id}`)) continue;
			seen.add(`${l}:${id}`);
			out.push({ layer: l, id });
		}
		onpick(out);
	}

	setPins(layer: PinLayer, pins: readonly OverlayPin[], visible: boolean) {
		(this.#map.getSource(src(layer)) as maplibregl.GeoJSONSource | undefined)?.setData(points(visible ? pins : []));
		for (const id of [clusterLayer(layer), countLayer(layer), pinLayer(layer), hitLayer(layer)]) {
			this.#map.setLayoutProperty(id, 'visibility', visible ? 'visible' : 'none');
		}
	}

	setHeat(pins: readonly OverlayPin[], visible: boolean) {
		(this.#map.getSource(HEAT) as maplibregl.GeoJSONSource | undefined)?.setData(points(visible ? pins : []));
		this.#map.setLayoutProperty(HEAT, 'visibility', visible ? 'visible' : 'none');
	}

	/** The reader's own runs; null clears them. */
	setMineHeat(mine: PersonalHeat | null, visible: boolean) {
		const empty = { type: 'FeatureCollection' as const, features: [] };
		(this.#map.getSource(MINE_HEAT) as maplibregl.GeoJSONSource | undefined)?.setData(visible && mine ? mine.heat : empty);
		(this.#map.getSource(MINE_LINES) as maplibregl.GeoJSONSource | undefined)?.setData(visible && mine ? mine.lines : empty);
		for (const id of [MINE_HEAT, MINE_LINES]) this.#map.setLayoutProperty(id, 'visibility', visible ? 'visible' : 'none');
	}

	/** The selected item stands out; the line is its route or segment. */
	select(hit: OverlayHit | null, coords: readonly [number, number][] = []) {
		this.#selected = hit;
		const sel = hit?.id ?? '';
		for (const l of PIN_LAYERS) {
			const isSel: maplibregl.ExpressionSpecification = ['==', ['get', 'id'], hit?.layer === l ? sel : ''];
			this.#map.setPaintProperty(pinLayer(l), 'circle-radius', ['case', isSel, 11, 8]);
			this.#map.setPaintProperty(pinLayer(l), 'circle-stroke-width', ['case', isSel, 3, 2]);
		}
		this.#map.setPaintProperty(LINE, 'line-color', pinColour(hit?.layer ?? 'routes', this.#dark));
		(this.#map.getSource(LINE) as maplibregl.GeoJSONSource | undefined)?.setData(line(coords));
	}

	get selected(): OverlayHit | null {
		return this.#selected;
	}
}
