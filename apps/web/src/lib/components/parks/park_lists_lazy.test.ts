// Guard-rail: the park lists draw each card's course lines only as the card
// nears the viewport, and every card's link is in the page from the start.
//
// `/parks` and Races & courses' Courses view list every park in the
// catalogue, and each card draws an SVG of its courses' preview lines (up to
// 60 points a course, twice for the casing). At several hundred parks that is
// tens of thousands of points drawn at once on a phone. The lines now wait
// for `nearViewport`; the link, name and facts do not, so find-in-page,
// screen readers, keyboard focus and § 2612's "every park link is in the DOM"
// keep working (decisions § 2733). Whether a far card really draws late
// needs a browser: park-lists-lazy.spec.ts scrolls to one.
//
// Invocation:
//   npx tsx --test src/lib/components/parks/park_lists_lazy.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

const web = resolve(import.meta.dirname, '..', '..', '..', '..');
const read = (...p: string[]) => readFileSync(resolve(web, 'src', ...p), 'utf-8');

test('a park card draws its lines only once it nears the viewport', () => {
	const card = read('lib', 'components', 'parks', 'ParkCard.svelte');
	assert.match(card, /import \{ nearViewport \} from '#lib\/util\/near_viewport\.ts'/);
	const thumb = card.match(/<span class="thumb"[^>]*>[\s\S]*?\{\/if\}\s*<\/span>/)?.[0];
	assert.ok(thumb, 'the card has a thumbnail box');
	assert.match(thumb, /\{@attach nearViewport\(\(\) => \(near = true\)\)\}/, 'the box watches for the viewport');
	assert.match(thumb, /aria-hidden="true"/, 'the drawing is decoration, so waiting hides nothing from a reader');
	const waits = thumb.indexOf('{#if !near}');
	const draws = thumb.indexOf('<ParkCourseLinesThumb');
	assert.ok(waits >= 0 && draws > waits, 'the lines are drawn only after the card is near');
	assert.match(card, /\.thumb \{[^}]*aspect-ratio: 2 \/ 1/, 'the empty box keeps its shape, so nothing moves when it draws');
});

test("the card's link and text never wait for the viewport", () => {
	const card = read('lib', 'components', 'parks', 'ParkCard.svelte');
	const markup = card.slice(card.indexOf('</script>'), card.indexOf('<style>'));
	const link = markup.indexOf('<a href=');
	const firstIf = markup.indexOf('{#if');
	assert.ok(link >= 0 && link < firstIf, 'the link opens before any conditional block');
	const text = markup.slice(markup.indexOf('<span class="park-text">'));
	assert.doesNotMatch(text, /\bnear\b/, 'the name and facts render whether or not the card is near');
});

test('both lists render a card for every park they show, cut only by the All preview or the Courses window', () => {
	const parks = read('routes', 'parks', '+page.svelte');
	assert.match(parks, /\{#each group\.parks as park \(park\.id\)\}\s*<li><ParkCard /);
	const races = read('routes', 'races', '+page.svelte');
	assert.match(races, /\{#each anyTimeParks as \{ park: list, awayM \} \(list\[0\]\.park\.id\)\}[\s\S]*?<ParkCard /);
	// The All view previews a few; the Courses view pages by 20 behind Load
	// more through the any_time_courses pair's window (decisions § 2985), so
	// a card exists for every park up to the count revealed, never a slice of
	// it chosen elsewhere.
	assert.match(
		races,
		/const anyTimeParks = \$derived\(allParks\.slice\(0, anyTimePreview \?\? courseWindow\.parks\)\)/,
		'the list is cut only by the All preview or the Courses window',
	);
	assert.match(races, /anyTimeWindow\(/, 'the Courses window comes from the shared any_time_courses rule');
});
