// "Where you've run", Explore's personal Heat (issue #1558): the signed-in
// runner's own GPS tracks as a heat grid and, close in, the tracks
// themselves. Read once per visit from the runner's own runs (RLS scopes
// them): the newest MAX_TRACKS that have a track, chosen by the server, so a
// long history is one narrow request and a bounded download. The grid and the
// lines are the pure run_heatmap.ts.

import type * as GeoJSON from 'geojson';
import { fetchRunsWithTrack, fetchTrackByPath } from '#lib/core/data.ts';
import { currentSession } from '#lib/core/session.ts';
import { toLinePoint } from '#lib/runs/track_line.ts';
import {
	buildHeatCells,
	heatBounds,
	newestTrackPaths,
	toHeatGeoJSON,
	toTrackLinesGeoJSON,
} from '#lib/routes/run_heatmap.ts';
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
	// Public runs answer a visitor, so an unread sign-in would read as no runs.
	await currentSession();
	const paths = newestTrackPaths(await fetchRunsWithTrack(MAX_TRACKS), MAX_TRACKS);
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
