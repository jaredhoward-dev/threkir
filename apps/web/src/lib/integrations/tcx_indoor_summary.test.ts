// A treadmill TCX carries no positions, so a Garmin export's run is totalled
// from its laps (issue #1638). This pins the totals on plain nodes; whole TCX
// files are read in strava_archive_xml_members.test.ts, through the DOMParser
// xml_test_dom.ts supplies, and a whole Garmin zip in a browser in
// tests-e2e/settings/garmin-treadmill-import.spec.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { tcxIndoorSummary } from './import';

type Node = {
	localName: string;
	textContent: string | null;
	children?: Node[];
	getAttribute?(name: string): string | null;
};

const el = (localName: string, children: Node[] = [], attrs: Record<string, string> = {}): Node => ({
	localName,
	textContent: null,
	children,
	getAttribute: (n) => attrs[n] ?? null,
});
const text = (localName: string, value: string): Node => ({ localName, textContent: value, children: [] });
const point = (metres: number) => el('Trackpoint', [text('Time', 'x'), text('DistanceMeters', String(metres))]);

test('a treadmill activity is totalled from its laps', () => {
	const activity = el(
		'Activity',
		[
			text('Id', '2026-11-02T07:00:00.000Z'),
			el('Lap', [text('TotalTimeSeconds', '600.4'), text('DistanceMeters', '1800')], {
				StartTime: '2026-11-02T07:00:00.000Z',
			}),
			el('Lap', [text('TotalTimeSeconds', '599.8'), text('DistanceMeters', '1750.5')]),
		],
		{ Sport: 'Running' },
	);
	assert.deepEqual(tcxIndoorSummary(activity), {
		sport: 'Running',
		startedAt: '2026-11-02T07:00:00.000Z',
		durationS: 1200,
		distanceM: 3550.5,
	});
});

test('a lap without a total is measured by its furthest trackpoint', () => {
	const activity = el('Activity', [
		el('Lap', [text('TotalTimeSeconds', '90'), el('Track', [point(0), point(120), point(250.5)])], {
			StartTime: '2026-11-03T06:30:00Z',
		}),
	]);
	const s = tcxIndoorSummary(activity);
	assert.equal(s.distanceM, 250.5);
	assert.equal(s.durationS, 90);
	assert.equal(s.startedAt, '2026-11-03T06:30:00Z', 'no <Id>: the first lap starts it');
	assert.equal(s.sport, null);
});

test('an unreadable figure counts as none, never as a negative', () => {
	const activity = el('Activity', [
		text('Id', 'not a date'),
		el('Lap', [text('TotalTimeSeconds', 'abc'), text('DistanceMeters', '-5'), el('Track', [point(40)])]),
	]);
	const s = tcxIndoorSummary(activity);
	assert.equal(s.durationS, 0);
	assert.equal(s.distanceM, 40);
	assert.equal(s.startedAt, null);
});
