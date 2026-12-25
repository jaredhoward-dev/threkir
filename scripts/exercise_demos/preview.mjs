#!/usr/bin/env node
// Draws a contact sheet of one movement's frames as a static SVG, for looking
// at poses while authoring them (docs/features/exercise_demos.md § Authoring).
//
//   node scripts/exercise_demos/preview.mjs <movement.json> <out.svg> [frames]
//
// Then `magick <out.svg> <out.png>` and look at the PNG. The sheet uses fixed
// light-theme colours; the app takes its colours from the theme.

import { readFileSync, writeFileSync } from 'node:fs';

import {
	DEMO_VIEW_HEIGHT,
	DEMO_VIEW_WIDTH,
	demoDrawing,
	demoPoseAt,
} from '../../apps/web/src/lib/exercise_demos/pose.ts';

const COLOURS = { ink: '#1f2430', muted: '#9aa1ad', accent: '#d9480f', surface: '#ffffff' };

const [, , source, out, framesArg] = process.argv;
if (!source || !out) {
	console.error('usage: preview.mjs <movement.json> <out.svg> [frames]');
	process.exit(2);
}

/** @type {import('../../apps/web/src/lib/exercise_demos/pose.ts').DemoMovement} */
const movement = JSON.parse(readFileSync(source, 'utf8'));
const frames = Math.max(1, Number(framesArg ?? 8));
const columns = Math.min(frames, 4);
const rows = Math.ceil(frames / columns);

/** @param {number} n */
const r = (n) => Math.round(n * 10) / 10;

/** @param {import('../../apps/web/src/lib/exercise_demos/pose.ts').DemoStroke} s */
const line = (s) =>
	`<path d="M${r(s.from[0])} ${r(s.from[1])} L${r(s.to[0])} ${r(s.to[1])}" stroke="${COLOURS[s.tone]}" stroke-width="${s.width}"/>`;

const cells = [];
for (let i = 0; i < frames; i++) {
	const t = i / frames;
	const d = demoDrawing(movement, demoPoseAt(movement, t));
	const x = (i % columns) * DEMO_VIEW_WIDTH;
	const y = Math.floor(i / columns) * DEMO_VIEW_HEIGHT;
	cells.push(
		`<g transform="translate(${x} ${y})">`,
		`<rect width="${DEMO_VIEW_WIDTH}" height="${DEMO_VIEW_HEIGHT}" fill="${COLOURS.surface}" stroke="#d0d4da"/>`,
		...d.backdropRects.map(
			(b) => `<rect x="${b.x}" y="${b.y}" width="${b.w}" height="${b.h}" stroke="${COLOURS.muted}" stroke-width="3"/>`,
		),
		...d.backdrop.map(line),
		...d.behind.map(line),
		...d.body.map(line),
		`<circle cx="${r(d.head.centre[0])}" cy="${r(d.head.centre[1])}" r="${d.head.radius}" fill="${COLOURS.surface}" stroke="${COLOURS.ink}" stroke-width="${d.head.width}"/>`,
		`<text x="8" y="16" font-family="sans-serif" font-size="11" fill="${COLOURS.muted}" stroke="none">t=${t.toFixed(2)}</text>`,
		'</g>',
	);
}

writeFileSync(
	out,
	[
		`<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${columns * DEMO_VIEW_WIDTH} ${rows * DEMO_VIEW_HEIGHT}" width="${columns * DEMO_VIEW_WIDTH}" height="${rows * DEMO_VIEW_HEIGHT}" fill="none" stroke-linecap="round" stroke-linejoin="round">`,
		...cells,
		'</svg>',
		'',
	].join('\n'),
);
console.log(`${out}: ${frames} frames of ${movement.id}`);
