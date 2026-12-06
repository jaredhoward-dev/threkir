// "Where you've run", Explore's personal Heat (issue #1558): the signed-in
// runner's own GPS tracks as a heat grid and, close in, the tracks
// themselves. Read once per visit from the runner's own runs (RLS scopes
// them), newest first, at most MAX_TRACKS tracks so a long history stays a
// bounded download. The grid and the lines are the pure run_heatmap.ts.

import type * as GeoJSON from 'geojson';
import { fetchRuns, fetchTrackByPath } from '#lib/core/data.ts';
import { toLinePoint } from '#lib/runs/track_line.ts';
import { buildHeatCells, heatBounds, toHeatGeoJSON, toTrackLinesGeoJSON } from '#lib/routes/run_heatmap.ts';
import type { TrackPoint } from '#lib/types.ts';

const MAX_TRACKS = 250;
const DOWNLOAD_CONCURRENCY = 6;

export interface PersonalHeat {
	heat: GeoJSON.FeatureCollection<GeoJSON.Point, { weight: number }>;
	lines: GeoJSON.FeatureCollection<GeoJSON.LineString>;
	/** [[west, south], [east, north]] round every cell, or null with none. */
	bounds: [[number, number], [number, number]] | null;
	/** Runs drawn, for the sheet's note. */
	runs: number;
}

export async function loadPersonalHeat(onprogress?: (done: number, total: number) => void): Promise<PersonalHeat> {
	const runs = await fetchRuns({ throwOnError: true });
	const paths = runs
		.map((r) => (r as { track_url?: string | null }).track_url)
		.filter((p): p is string => typeof p === 'string' && p.length > 0)
		.slice(0, MAX_TRACKS);
	const tracks: TrackPoint[][] = [];
	let cursor = 0;
	async function worker() {
		while (cursor < paths.length) {
			const path = paths[cursor++];
			try {
				const t = (await fetchTrackByPath(path)) as TrackPoint[];
				if (Array.isArray(t) && t.length > 0) tracks.push(t);
			} catch (e) {
				console.warn('personal heat: track download failed', e);
			}
			onprogress?.(tracks.length, paths.length);
		}
	}
	await Promise.all(Array.from({ length: Math.min(DOWNLOAD_CONCURRENCY, paths.length) }, () => worker()));
	const lines = tracks.map((t) => t.map(toLinePoint));
	const cells = buildHeatCells(lines);
	return {
		heat: toHeatGeoJSON(cells),
		lines: toTrackLinesGeoJSON(lines),
		bounds: heatBounds(cells),
		runs: tracks.length,
	};
}
