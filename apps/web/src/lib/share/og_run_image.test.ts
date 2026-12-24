import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildRunOgSvg, buildSubline } from './og_run_image';
import { escapeHtml } from '../util/html_escape';
import { RUN_SOURCES } from '../runs/source_badge';
import { stripComments, stripSvelteComments } from '../core/strip_comments';

const HERE = dirname(fileURLToPath(import.meta.url));

// ---------------- buildRunOgSvg ----------------

test('buildRunOgSvg — emits a 1200x630 svg root', () => {
	const svg = buildRunOgSvg({});
	assert.match(svg, /<svg [^>]*viewBox="0 0 1200 630"/);
	assert.match(svg, /width="1200" height="630"/);
	assert.match(svg.trimEnd(), /<\/svg>$/);
});

test('buildRunOgSvg — renders the brand strap', () => {
	const svg = buildRunOgSvg({});
	assert.ok(svg.includes('Threkir'));
});

test('buildRunOgSvg — distance becomes the hero numeral', () => {
	const svg = buildRunOgSvg({ distance_m: 5000 });
	assert.ok(svg.includes('5.0 km'));
});

test('buildRunOgSvg — falls back to "Run" when distance is null', () => {
	const svg = buildRunOgSvg({});
	// The hero text element should carry the fallback string.
	assert.match(svg, /text-anchor="middle"[^>]*>Run</);
});

test('buildRunOgSvg — sub-line carries runner + date', () => {
	const svg = buildRunOgSvg({
		distance_m: 5000,
		started_at: '2026-05-11T00:00:00Z',
		displayName: 'Jared Howard',
	});
	assert.ok(svg.includes('by Jared Howard on 11 May 2026'));
});

// Issue #1693: a shared run names no other company. The run's `source` stays
// in the row; the preview picture and the shared page do not print it.
test('a run imported from another app renders no source label in the preview picture', () => {
	for (const source of RUN_SOURCES) {
		const run = { distance_m: 5000, started_at: '2026-05-11T00:00:00Z', source, displayName: 'Sam' };
		const svg = buildRunOgSvg(run);
		const texts = [...svg.matchAll(/<text[^>]*>([^<]*)<\/text>/g)].map((t) => t[1]);
		assert.deepEqual(texts, ['Threkir', '5.0 km', 'by Sam on 11 May 2026'], source);
	}
});

test('the preview renderer passes the run no source to draw', () => {
	const src = stripComments(readFileSync(resolve(HERE, 'og_run_png.ts'), 'utf8'));
	assert.doesNotMatch(src, /\bsource\b/);
});

test('a run imported from another app renders no source label on the shared page', () => {
	const view = stripSvelteComments(readFileSync(resolve(HERE, '../components/RunShareView.svelte'), 'utf8'));
	assert.doesNotMatch(view, /sourceLabel|sourceColor|sourceInk|source-badge/);
	const page = stripSvelteComments(
		readFileSync(resolve(HERE, '../../routes/share/run/[id]/+page.svelte'), 'utf8'),
	);
	assert.match(page, /<RunShareView\b/, 'the shared run page no longer renders RunShareView; move this pin');
	assert.doesNotMatch(page, /sourceLabel|sourceColor|sourceInk|source-badge/);
});

test('buildRunOgSvg — escapes the display name', () => {
	const svg = buildRunOgSvg({ distance_m: 5000, displayName: 'A&B' });
	assert.ok(svg.includes('by A&amp;B'));
});

// ---------------- buildSubline ----------------

test('buildSubline — by NAME on DATE when both present', () => {
	assert.equal(
		buildSubline({
			displayName: 'Jared',
			started_at: '2026-05-11T00:00:00Z',
		}),
		'by Jared on 11 May 2026',
	);
});

test('buildSubline — by NAME alone when no date', () => {
	assert.equal(buildSubline({ displayName: 'Jared' }), 'by Jared');
});

test('buildSubline — date alone when no display name', () => {
	assert.equal(
		buildSubline({ started_at: '2026-05-11T00:00:00Z' }),
		'11 May 2026',
	);
});

test('buildSubline — empty string when both absent', () => {
	assert.equal(buildSubline({}), '');
});

test('buildSubline — whitespace-only display name is treated as absent', () => {
	assert.equal(
		buildSubline({
			displayName: '   ',
			started_at: '2026-05-11T00:00:00Z',
		}),
		'11 May 2026',
	);
});

// ---------------- escapeHtml ----------------

test('escapeHtml — escapes the five reserved characters', () => {
	assert.equal(escapeHtml(`a<b>&c"d'e`), 'a&lt;b&gt;&amp;c&quot;d&#39;e');
});
