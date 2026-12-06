import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { ELEVATION_A11Y_STOPS, elevationAt, steppedStop, trainingLoadSummaryParams } from './chart_a11y.ts';
import { en } from '../i18n/locales/en';
import { interpolate } from '../i18n/interpolate';
import type { TrainingLoadPoint } from '../training/training_load.ts';

const here = dirname(fileURLToPath(import.meta.url));
const read = (name: string) => readFileSync(resolve(here, name), 'utf-8');

// #1374 A11Y-14: the elevation and training-load charts were a name and no
// value: "Elevation profile, image". A screen reader now hears what each
// chart draws, and the elevation chart's cursor answers the keyboard.

test('the arrow keys step the cursor one stop and stop at either end', () => {
	assert.equal(steppedStop(0, 'ArrowRight'), 1);
	assert.equal(steppedStop(0, 'ArrowUp'), 1);
	assert.equal(steppedStop(5, 'ArrowLeft'), 4);
	assert.equal(steppedStop(5, 'ArrowDown'), 4);
	assert.equal(steppedStop(0, 'ArrowLeft'), 0);
	assert.equal(steppedStop(ELEVATION_A11Y_STOPS, 'ArrowRight'), ELEVATION_A11Y_STOPS);
	assert.equal(steppedStop(7, 'Home'), 0);
	assert.equal(steppedStop(7, 'End'), ELEVATION_A11Y_STOPS);
	assert.equal(steppedStop(7, 'Tab'), null, 'Tab still leaves the chart');
});

test('a stop reads the point the crosshair would draw there', () => {
	const eles = [100, 120, 140, 160, 150];
	assert.deepEqual(elevationAt(eles, 4000, 0), { idx: 0, ele: 100, dist: 0 });
	assert.deepEqual(elevationAt(eles, 4000, 0.5), { idx: 2, ele: 140, dist: 2000 });
	assert.deepEqual(elevationAt(eles, 4000, 1), { idx: 4, ele: 150, dist: 4000 });
	assert.deepEqual(elevationAt(eles, 4000, 1.5), { idx: 4, ele: 150, dist: 4000 });
});

test('the training-load summary says where each line started and ended', () => {
	const p = (date: string, ctl: number, atl: number, tsb: number): TrainingLoadPoint => ({
		date,
		stress: 0,
		runStress: 0,
		liftStress: 0,
		ctl,
		atl,
		tsb,
	});
	const params = trainingLoadSummaryParams(
		[p('2026-09-01', 30.4, 40, -9.6), p('2026-09-15', 35, 50, -15), p('2026-10-01', 42.6, 55.2, -12.4)],
		(n) => String(Math.round(n)),
		(iso) => iso.slice(5),
	);
	assert.equal(
		interpolate(en['trainingLoad.chartSummary'], params, 'en'),
		'Fitness 30 to 43, fatigue 40 to 55, form -10 to -12, 09-01 to 10-01',
	);
});

test('the elevation summary carries the page\'s climb, or leaves it out', () => {
	const base = { distance: '5.0 km', min: '100 m', max: '160 m' };
	assert.equal(
		interpolate(en['elevationProfile.summary'], { ...base, gain: '75 m' }, 'en'),
		'Elevation over 5.0 km: lowest 100 m, highest 160 m, 75 m climbed',
	);
	assert.equal(
		interpolate(en['elevationProfile.summaryNoGain'], base, 'en'),
		'Elevation over 5.0 km: lowest 100 m, highest 160 m',
	);
});

test('each chart describes itself by its summary, and the elevation chart is a slider', () => {
	const elev = read('ElevationProfile.svelte');
	const svg = elev.match(/<svg[\s\S]*?>/)?.[0] ?? '';
	assert.match(svg, /role=\{canStep \? 'slider' : 'img'\}/);
	assert.match(svg, /tabindex=\{canStep \? 0 : undefined\}/);
	assert.match(svg, /aria-describedby=\{canStep \? `\$\{uid\}-summary` : undefined\}/);
	assert.match(svg, /aria-valuetext=/);
	assert.match(svg, /onkeydown=\{handleKeydown\}/);
	assert.match(elev, /id="\{uid\}-summary"[^>]*>\{summary\}</);

	const load = read('TrainingLoadChart.svelte');
	const loadSvg = load.match(/<svg[\s\S]*?>/)?.[0] ?? '';
	assert.match(loadSvg, /aria-describedby="\{uid\}-summary"/);
	assert.match(load, /id="\{uid\}-summary"[^>]*>\{summary\}</);
	assert.match(load, /t\('trainingLoad\.chartSummary'/);
});
