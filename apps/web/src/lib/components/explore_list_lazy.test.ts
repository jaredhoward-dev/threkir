// Guard-rail: the explore list draws a card's thumbnail only as the card nears
// the viewport, and renders every card's name and stats at once.
//
// `/segments`' list holds every catalogue segment in the map's view, and each
// card drew an SVG of its 60-point preview at once: at 1,500 segments that is
// about 90,000 points drawn together on a phone browser, the shape § 2733
// fixed on the park lists. The card is shared with the routes explorer, so the
// wait lives in the card, not in each page (decisions § 2756).
//
// Invocation:
//   npx tsx --test src/lib/components/explore_list_lazy.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const web = resolve(import.meta.dirname, '..', '..', '..');
const read = (...p: string[]) => readFileSync(resolve(web, 'src', ...p), 'utf-8');

test('an explore list card draws its thumbnail only once it nears the viewport', () => {
	const card = read('lib', 'components', 'ExploreListCard.svelte');
	assert.match(card, /import \{ nearViewport \} from '#lib\/util\/near_viewport\.ts'/);
	const thumb = card.match(/<span class="thumb"[^>]*>[\s\S]*?<\/span>/)?.[0];
	assert.ok(thumb, 'the card has a thumbnail box');
	assert.match(thumb, /use:nearViewport=\{\(\) => \(near = true\)\}/, 'the box watches for the viewport');
	assert.match(thumb, /aria-hidden="true"/, 'the drawing is decoration, so waiting hides nothing from a reader');
	assert.match(thumb, /\{#if near\}\{@render thumbnail\(\)\}\{\/if\}/, 'the thumbnail renders only once near');
	assert.match(card, /\.thumb \{[^}]*width: 4\.75rem;[^}]*height: 4\.75rem;/, 'the empty box keeps its size, so nothing moves when it draws');
});

test("an explore list card's name and stats never wait for the viewport", () => {
	const card = read('lib', 'components', 'ExploreListCard.svelte');
	const body = card.slice(card.indexOf('<span class="body">'), card.indexOf('<style>'));
	assert.ok(body.length > 0, 'the card has a text body');
	assert.doesNotMatch(body, /\bnear\b/, 'the text renders whether or not the card is near');
});

test('the segments list renders a card for every segment it lists, through the shared card', () => {
	const page = read('routes', 'segments', '+page.svelte');
	assert.match(page, /\{#each listed as s \(s\.id\)\}\s*<li>\s*<ExploreListCard/);
	assert.doesNotMatch(page, /listed\.slice\(/, 'the list is not windowed');
});
