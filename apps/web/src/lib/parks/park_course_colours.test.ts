import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { contrastRatio } from '../runs/source_badge';
import {
	MAP_ARROW_INK,
	MAP_ARROW_OUTLINE,
	MAP_OVERLAY_FLOOR,
	mapFinishColour,
	mapFinishZoneColour,
	mapOverlayOutline,
	mapPinnedLine,
	mapStartColour,
	mapStartZoneColour,
	mapTrackLine,
} from '../routes/basemap_contrast';
import { PARK_COURSE_LINE_COLOURS, courseSwatchEdge, parkCourseLineColour } from './park_course_colours';

const SRC = join(dirname(fileURLToPath(import.meta.url)), '..', '..');

// app.css declares the light marks once and the dark ones under the
// prefers-color-scheme block and again under [data-theme="dark"].
function kindBlocks(): string[][] {
	const css = readFileSync(join(SRC, 'app.css'), 'utf-8');
	const all = [...css.matchAll(/--kind-([1-6]):\s*(#[0-9A-Fa-f]{6});/g)].map((m) => m[2].toUpperCase());
	const blocks: string[][] = [];
	for (let i = 0; i < all.length; i += 6) blocks.push(all.slice(i, i + 6));
	return blocks;
}

test('the light lines are the light --kind marks', () => {
	assert.deepEqual([...PARK_COURSE_LINE_COLOURS.light].map((c) => c.toUpperCase()), kindBlocks()[0]);
});

test('the dark lines are the dark --kind marks, in both dark blocks', () => {
	const blocks = kindBlocks();
	assert.ok(blocks.length >= 3);
	for (const b of blocks.slice(1)) {
		assert.deepEqual([...PARK_COURSE_LINE_COLOURS.dark].map((c) => c.toUpperCase()), b);
	}
});

test('a seventh course takes the first colour again', () => {
	assert.equal(parkCourseLineColour(6, false), PARK_COURSE_LINE_COLOURS.light[0]);
	assert.equal(parkCourseLineColour(1, true), PARK_COURSE_LINE_COLOURS.dark[1]);
});

// The strip and the key follow the map style, the card under them the theme
// (decisions § 3418). `--color-surface`, `--color-bg` and
// `--color-bg-secondary`, light then dark, as app.css declares them.
function themeGrounds(): { light: string[]; dark: string[] } {
	const css = readFileSync(join(SRC, 'app.css'), 'utf-8');
	const of = (name: string) => [...css.matchAll(new RegExp(`--${name}:\\s*(#[0-9A-Fa-f]{6});`, 'g'))].map((m) => m[1]);
	const tokens = ['color-surface', 'color-bg', 'color-bg-secondary'].map(of);
	for (const t of tokens) assert.ok(t.length >= 3, 'each token is declared light once and dark twice');
	return { light: tokens.map((t) => t[0]), dark: tokens.map((t) => t[1]) };
}

const edgeColour = (dark: boolean) => courseSwatchEdge(dark).match(/#[0-9A-Fa-f]{6}/)![0];

test('with the theme and the map disagreeing, the swatch edge parts from the card and from every mark', () => {
	const grounds = themeGrounds();
	let graded = 0;
	for (const darkMap of [true, false]) {
		const edge = edgeColour(darkMap);
		for (const card of darkMap ? grounds.light : grounds.dark) {
			assert.ok(contrastRatio(edge, card) >= MAP_OVERLAY_FLOOR, `edge ${edge} on card ${card}`);
			graded++;
		}
		const marks = [
			...PARK_COURSE_LINE_COLOURS[darkMap ? 'dark' : 'light'],
			...[mapTrackLine, mapPinnedLine, mapStartColour, mapFinishColour, mapStartZoneColour, mapFinishZoneColour, mapOverlayOutline].map((f) => f(darkMap)),
		];
		for (const mark of marks) {
			assert.ok(contrastRatio(mark, edge) >= MAP_OVERLAY_FLOOR, `mark ${mark} on edge ${edge}`);
			graded++;
		}
		// The direction arrow is one ink and one outline on every map.
		assert.ok(Math.max(contrastRatio(MAP_ARROW_INK, edge), contrastRatio(MAP_ARROW_OUTLINE, edge)) >= MAP_OVERLAY_FLOOR);
	}
	assert.equal(graded, 2 * (3 + 13));
});

test('the map outline is not that edge: it is the card colour exactly when the two disagree', () => {
	const grounds = themeGrounds();
	for (const darkMap of [true, false]) {
		for (const card of darkMap ? grounds.light : grounds.dark) {
			assert.ok(contrastRatio(mapOverlayOutline(darkMap), card) < 1.5);
		}
	}
});

test('both strips on the park page and every mark in the key carry the edge', () => {
	const page = readFileSync(join(SRC, 'routes/parks/[region]/[park]/+page.svelte'), 'utf-8');
	const strips = page.match(/<span class="(?:preview-)?strip"[^>]*>/g) ?? [];
	assert.equal(strips.length, 2);
	for (const s of strips) assert.match(s, /style:box-shadow=\{courseSwatchEdge\(darkBasemap\)\}/);
	const key = readFileSync(join(SRC, 'lib/components/parks/ParkMapLegend.svelte'), 'utf-8');
	assert.match(key, /\.swatch \{[^}]*background: var\(--swatch-ground\);[^}]*box-shadow: var\(--swatch-edge\);/);
});
