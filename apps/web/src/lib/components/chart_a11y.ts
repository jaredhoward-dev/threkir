// What a screen reader is told about the drawn charts: a chart's summary, and
// the elevation chart's keyboard cursor. Mobile's `elevation_chart.dart` and
// `training_load_chart.dart` read the same summaries and step the same 20
// stops (#1374 A11Y-14).

import type { TrainingLoadPoint } from '#lib/training/training_load.ts';

/// Stops the elevation chart's keyboard cursor moves through, start to end.
export const ELEVATION_A11Y_STOPS = 20;

/// The stop a key moves the cursor to, or null when the key is not one the
/// cursor answers.
export function steppedStop(stop: number, key: string, stops: number = ELEVATION_A11Y_STOPS): number | null {
	switch (key) {
		case 'ArrowRight':
		case 'ArrowUp':
			return Math.min(stop + 1, stops);
		case 'ArrowLeft':
		case 'ArrowDown':
			return Math.max(stop - 1, 0);
		case 'Home':
			return 0;
		case 'End':
			return stops;
		default:
			return null;
	}
}

/// The track index and distance a fraction of the way along the chart reads,
/// the same rounding the pointer crosshair uses.
export function elevationAt(
	elevations: number[],
	totalDistance: number,
	fraction: number,
): { idx: number; ele: number; dist: number } {
	const f = Math.max(0, Math.min(1, fraction));
	const idx = Math.round(f * (elevations.length - 1));
	return { idx, ele: elevations[idx], dist: totalDistance * f };
}

/// Where each training-load line started and ended over the window, as the
/// placeholders of `trainingLoad.chartSummary`.
export function trainingLoadSummaryParams(
	points: TrainingLoadPoint[],
	fmtNum: (n: number) => string,
	fmtDate: (iso: string) => string,
): Record<string, string> {
	const a = points[0];
	const b = points[points.length - 1];
	return {
		ctlFrom: fmtNum(a.ctl),
		ctlTo: fmtNum(b.ctl),
		atlFrom: fmtNum(a.atl),
		atlTo: fmtNum(b.atl),
		tsbFrom: fmtNum(a.tsb),
		tsbTo: fmtNum(b.tsb),
		from: fmtDate(a.date),
		to: fmtDate(b.date),
	};
}
