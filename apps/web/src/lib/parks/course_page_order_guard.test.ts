import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

// WCAG 1.3.2 and 2.4.3 on the park course page: the order in the document is
// the order on screen, at a phone's width and from 72rem. The page used to
// write its blocks in the wide order and reorder them for a phone with
// `display: contents` and `order:`, which a keyboard and a screen reader do
// not follow: both met the map, the profile and the whole board before the
// facts and the actions. Each block is now a snippet, arranged once per
// width in the markup. This fails when an arrangement changes order, when a
// block is left out of one, or when the styles start reordering again.

const SRC = resolve(new URL('.', import.meta.url).pathname, '..', '..');
const page = readFileSync(resolve(SRC, 'routes/parks/[region]/[park]/[course]/+page.svelte'), 'utf-8');
const markup = page.slice(page.indexOf('</script>'), page.lastIndexOf('<style>'));
const style = page.slice(page.lastIndexOf('<style>'));

const PHONE = [
	'mapBlock',
	'summaryBlock',
	'boardCard',
	'endsBlock',
	'actionsBlock',
	'groupRunsBlock',
	'noticesBlock',
	'elevationBlock',
	'guideBlock',
	'boardBlock',
];
const WIDE_MAIN = ['mapBlock', 'elevationBlock', 'boardBlock'];
const WIDE_SIDE = ['summaryBlock', 'endsBlock', 'actionsBlock', 'groupRunsBlock', 'noticesBlock', 'guideBlock'];

function rendered(source: string): string[] {
	return [...source.matchAll(/\{@render (\w+)\(\)\}/g)].map((hit) => hit[1]);
}

function arrangements(): { wide: string; phone: string } {
	const start = markup.indexOf('{#if twoColumns}');
	assert.ok(start >= 0, 'the page must still choose its arrangement with {#if twoColumns}');
	const split = markup.indexOf('{:else}', start);
	const end = markup.indexOf('{/if}', split);
	assert.ok(split > start && end > split, 'the arrangement must be one {#if twoColumns} … {:else} … {/if}');
	return { wide: markup.slice(start, split), phone: markup.slice(split, end) };
}

test('park course page: a phone gets the blocks in the order a runner needs them', () => {
	assert.deepEqual(rendered(arrangements().phone), PHONE);
});

test('park course page: from 72rem each column keeps that order', () => {
	const { wide } = arrangements();
	const main = wide.indexOf('<div class="col-main">');
	const side = wide.indexOf('<div class="col-side">');
	assert.ok(main >= 0 && side > main, 'the map column comes first in the document, then the side column');
	assert.deepEqual(rendered(wide.slice(main, side)), WIDE_MAIN);
	assert.deepEqual(rendered(wide.slice(side)), WIDE_SIDE);
});

test('park course page: every block is in both arrangements and nowhere else', () => {
	const declared = [...markup.matchAll(/\{#snippet (\w+Block|boardCard)\(\)\}/g)].map((hit) => hit[1]);
	assert.deepEqual([...declared].sort(), [...PHONE].sort(), 'a new block must be placed in both arrangements');
	assert.equal(rendered(markup).length, PHONE.length + WIDE_MAIN.length + WIDE_SIDE.length);
	// The card that jumps to the board is the one block a wide screen drops:
	// the board is already in sight under the map there.
	assert.deepEqual(
		PHONE.filter((name) => !WIDE_MAIN.includes(name) && !WIDE_SIDE.includes(name)),
		['boardCard'],
	);
});

test('park course page: the styles never reorder what the markup arranged', () => {
	assert.doesNotMatch(style, /(^|[\s;{])order\s*:/, 'no `order:`; move the block in the markup instead');
	assert.doesNotMatch(style, /display:\s*contents/, 'no `display: contents` wrappers; arrange the blocks in the markup');
	assert.doesNotMatch(style, /(flex-direction|flex-flow):[^;]*reverse/, 'no reversed flex direction');
	assert.doesNotMatch(style, /grid-(row|column|area)\s*:/, 'no explicit grid placement; the document order places the blocks');
});

test('park course page: one reading of the breakpoint drives the markup and the styles', () => {
	assert.match(page, /new MediaQuery\('min-width: 72rem'\)/);
	assert.match(markup, /class=\{\['course-layout', \{ 'two-columns': twoColumns \}\]\}/);
	assert.doesNotMatch(style, /@media[^{]*72rem/, 'the two-column styles follow .two-columns, not a second media query');
});
