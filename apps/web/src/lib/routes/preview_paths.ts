import type { LinePointSource } from '../runs/track_line';
import { previewPolyline } from './static_map';
import { projectTrack, type Projected } from './track_projection';

/// Every line an SVG thumbnail draws, simplified to the static map's
/// [previewPolyline] before it is projected, and all of them fitted into one
/// shared frame so lines keep their places relative to each other. Lines
/// under two points are dropped.
///
/// A thumbnail is a card-sized box in a list whose length grows with the
/// reader's runs or the park catalogue. Projecting the stored geometry as-is
/// wrote one path segment per GPS fix — 3,600 an hour of running, twice per
/// card for the casing — and the /parks grid drew 82,360 points for the
/// catalogue's 48 parks, 6,599 once simplified. A box ~200 px wide shows no
/// more than the 60-point line the static image already draws.
export function previewPaths(
	lines: readonly (readonly LinePointSource[])[],
	vbW: number,
	vbH: number,
	pad: number,
): Projected[][] {
	const simplified = lines.filter((l) => l.length >= 2).map((l) => previewPolyline([...l]));
	const projected = projectTrack(simplified.flat(), vbW, vbH, pad);
	if (projected.length === 0) return [];
	const out: Projected[][] = [];
	let at = 0;
	for (const line of simplified) {
		out.push(projected.slice(at, at + line.length));
		at += line.length;
	}
	return out;
}
