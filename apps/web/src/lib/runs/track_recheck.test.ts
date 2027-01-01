// npx tsx --test src/lib/runs/track_recheck.test.ts
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { stripSvelteComments } from '../core/strip_comments.ts';
import { recheckTrack, trackMayHaveMoved, type RunTrackFigures } from './track_recheck.ts';

const figures: RunTrackFigures = {
	started_at: '2026-04-15T07:30:00+00:00',
	duration_s: 1500,
	distance_m: 5000,
	track_url: 'u/r.json.gz',
};
const shown = { ...figures, title: 'Morning', track: [1, 2, 3] as number[] | null };
const cropped = { ...figures, distance_m: 4000, duration_s: 1200 };

const check = (now: RunTrackFigures | null | Error, fresh: typeof shown | null | Error = null, trackUnread = false) => {
	let read = 0;
	return recheckTrack(shown, {
		figures: async () => {
			if (now instanceof Error) throw now;
			return now;
		},
		run: async () => {
			read++;
			if (fresh instanceof Error) throw fresh;
			return { run: fresh, error: null, trackUnread };
		},
	}).then((found) => ({ ...found, read }));
};

test('a run that has not moved keeps its track, and the track is not read again', async () => {
	const same = { ...figures, started_at: '2026-04-15T07:30:00.400Z', duration_s: 1501, distance_m: 5009 };
	assert.deepEqual(await check(same), { check: 'unchanged', run: shown, read: 0 });
});

test('no answer, or no such run, is not a change', async () => {
	assert.equal((await check(new Error('offline'))).check, 'unchanged');
	assert.equal((await check(null)).check, 'unchanged');
});

test('a run whose map is gone has no track to act on', async () => {
	const now = { ...figures, track_url: null };
	const found = await check(now, { ...shown, ...now, track: null });
	assert.equal(found.check, 'held_back');
	assert.equal(found.run.track, null);
});

test("a cropped run is acted on with the account's track", async () => {
	const fresh = { ...shown, ...cropped, track: [7, 8] };
	const found = await check(cropped, fresh);
	assert.equal(found.check, 'replaced');
	assert.equal(found.run, fresh);
});

test('a moved run whose track is gone loses the old one', async () => {
	for (const fresh of [null, { ...shown, ...cropped, track: null }]) {
		const found = await check(cropped, fresh);
		assert.equal(found.check, 'held_back');
		assert.equal(found.run.track, null);
		assert.equal(found.run.distance_m, 4000);
		assert.equal(found.run.title, 'Morning');
	}
});

test('a moved run that cannot be read stays as shown, so the next tap asks again', async () => {
	assert.deepEqual(await check(cropped, new Error('offline')), { check: 'unread', run: shown, read: 1 });
	const failed = await check(cropped, { ...shown, ...cropped, track: null }, true);
	assert.deepEqual(failed, { check: 'unread', run: shown, read: 1 });
});

test('each figure counts', () => {
	assert.equal(trackMayHaveMoved(figures, { ...figures, started_at: '2026-04-15T07:30:01Z' }), true);
	assert.equal(trackMayHaveMoved(figures, { ...figures, duration_s: 1502 }), true);
	assert.equal(trackMayHaveMoved(figures, { ...figures, distance_m: 4989 }), true);
});

/// Everything in the run page that reads the track's points, and why it may
/// without asking the account first: it draws, counts or asks the server about
/// them here. What is not listed has to ask, so a new export, share or upload
/// fails this test until it does.
const ON_THE_PAGE = new Set([
	// The first load: suggests a route from the track it has just read.
	'onMount',
	// The words of a dialog that sends no track.
	'requestMakePublic',
	// Whether there is a line to offer an action on. Each action asks for itself.
	'runActions',
	'courseTime',
	// Figures and charts.
	'movingSeconds', 'altitude', 'elevationTrack', 'realElevationGain', 'gradeAdjustedPace', '$effect: run?.hr_series_url',
	'bpmTimedSamples', 'hasMapTrack', 'canReplay', 'profileAltitudeTrack', 'elevationSamples', 'elevations',
	'scrubPreviewLngLat', 'splits', 'pacing', 'splitGapPaces', 'phaseReview',
	// Lines the template hands on; who takes them is listed below.
	'baseTrack', 'ownReplay', 'shareCardLine', 'shareMap', 'videoTrack',
]);
const COMPONENTS_ON_THE_PAGE = new Set(['RunMap', 'RunRaceResult', 'RunRaceRetime', 'RunSegmentEfforts', 'RouteHistory']);
/// Each asks as its file is about to go, through the prop named.
const COMPONENTS_THAT_SEND = new Map([
	['RunShareImageDialog', /\sunchanged=\{async \(\) => \(await recheckRunTrack\(\)\) === 'unchanged'\}/],
	['CoursePreviewButton', /\svideoUnchanged=\{ownVideoCheck\}/],
]);
const TRACK = /\brun[!?]?\.track\b|\b(?:baseTrack|shareCardLine|ownReplay|altitude|elevationTrack|profileAltitudeTrack|videoTrack)\b/;

function trackReaders(page: string): { unchecked: string[]; seen: Set<string> } {
	const blanked = stripSvelteComments(page);
	const end = blanked.indexOf('\n</script>');
	const script = blanked.slice(0, end);
	const seen = new Set<string>();
	const unchecked: string[] = [];
	for (const statement of script.split(/\n(?=\t[^\s})\]])/)) {
		if (!TRACK.test(statement) || /await (?:recheckRunTrack|trackToTake)\(\)/.test(statement)) continue;
		if (/^\tasync function recheckRunTrack\(/.test(statement)) continue;
		const effect = /^\t\$effect\([\s\S]*?(run\?\.\w+)/.exec(statement);
		const name = effect
			? `$effect: ${effect[1]}`
			: (/^\t(?:async )?(?:function|let|const) (\w+)/.exec(statement)?.[1] ?? /^\t(\w+)/.exec(statement)?.[1] ?? statement);
		seen.add(name);
		if (!ON_THE_PAGE.has(name)) unchecked.push(name);
	}
	const template = blanked.slice(end, blanked.indexOf('\n<style'));
	for (const [, name, props] of template.matchAll(
		/<([A-Za-z][\w:]*)((?:[^<>{}"']|"[^"]*"|=>|\{(?:[^{}]|\{(?:[^{}]|\{[^{}]*\})*\})*\})*)>/g,
	)) {
		if (!TRACK.test(props)) continue;
		seen.add(name);
		const asks = COMPONENTS_THAT_SEND.get(name);
		if (COMPONENTS_ON_THE_PAGE.has(name)) continue;
		if (!asks?.test(props)) unchecked.push(name);
	}
	return { unchecked, seen };
}

const read = (path: string) => readFileSync(resolve(import.meta.dirname, path), 'utf-8');

test('everything in the run page that takes the track off it asks first', () => {
	const page = read('../../routes/runs/[id]/+page.svelte');
	const { unchecked, seen } = trackReaders(page);
	assert.deepEqual(unchecked, []);
	const stale = [...ON_THE_PAGE, ...COMPONENTS_ON_THE_PAGE, ...COMPONENTS_THAT_SEND.keys()].filter((n) => !seen.has(n));
	assert.deepEqual(stale, [], 'listed, and no longer reading the track');
});

test('the scan finds a new user of the track it was not told of', () => {
	const page = (script: string, template = '') => `<script>\n${script}\n</script>\n${template}\n<style>`;
	assert.deepEqual(trackReaders(page('\tasync function copyGpx() {\n\t\tcopy(run.track);\n\t}')).unchecked, ['copyGpx']);
	assert.deepEqual(trackReaders(page('\tconst send = () => upload(baseTrack);')).unchecked, ['send']);
	assert.deepEqual(trackReaders(page('', '<Exporter line={shareCardLine} />')).unchecked, ['Exporter']);
	assert.deepEqual(trackReaders(page('', '<CoursePreviewButton points={ownReplay.points} />')).unchecked, ['CoursePreviewButton']);
});

test('an image and a video ask as they are about to go', () => {
	const dialog = read('../components/RunShareImageDialog.svelte');
	const deliver = dialog.slice(dialog.indexOf('async function deliver('));
	const asks = deliver.indexOf('await unchanged()');
	assert.ok(asks > 0 && asks < deliver.indexOf('new File('));
	assert.match(dialog, /preview\?\.key === key && drawnLine === forLine/, 'another line is drawn again');
	const preview = read('../components/CoursePreview3D.svelte');
	const save = preview.slice(preview.indexOf('async function saveVideo('));
	const videoAsks = save.indexOf('await sendVideo(videoUnchanged, {');
	assert.ok(videoAsks > 0 && videoAsks < save.indexOf('deliverVideo('));
	assert.match(read('../components/CoursePreviewButton.svelte'), /\n\t\t\t\{videoUnchanged\}\n/);
});

test('a second tap while Save as route or the GPX export is asking is dropped', () => {
	const page = read('../../routes/runs/[id]/+page.svelte');
	assert.match(page, /async function trackToTake\(\)[^{]*\{\n\t\tif \(askingForTrack\) return false;\n\t\taskingForTrack = true;/);
	assert.match(page, /run: \(\) => readWithin\(fetchRunById\(shown\.id\)\),/, 'and the asking ends');
});
