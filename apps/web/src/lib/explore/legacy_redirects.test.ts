import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { test } from 'node:test';

import { ANY_FACETS, browseHref, routesTabView, type MapFacets, type MapLayerId } from './map_browse.ts';
import {
	EXPLORE_ROUTES,
	legacyMapRedirect,
	POPULAR_ROUTES,
	ROUTES_TAB_EXPLORE_ROUTES,
	ROUTES_TAB_EXPLORE_SEGMENTS,
	routeBackLink,
	routeBackPops,
	routeHrefFromExplore,
	WHERE_YOU_RAN,
} from './legacy_redirects.ts';

const written = (layers: MapLayerId[], facets: Partial<MapFacets> = {}) =>
	browseHref('/explore', new URLSearchParams(), { layers, facets: { ...ANY_FACETS, ...facets }, query: '', list: false });

test('the spelled-out URLs are the ones browseHref writes', () => {
	assert.equal(EXPLORE_ROUTES, written(['routes']));
	assert.equal(POPULAR_ROUTES, written(['routes', 'races', 'heat'], { clubs: true }));
	assert.equal(WHERE_YOU_RAN, written(['heat'], { heat: 'mine' }));
});

const go = (path: string, qs = '') => legacyMapRedirect(path, new URLSearchParams(qs));

test("the Routes tab's old Explore URL opens Explore's routes view under the Routes tab, keeping the list and the search", () => {
	assert.equal(go('/routes', 'tab=explore'), ROUTES_TAB_EXPLORE_ROUTES);
	assert.equal(go('/routes', 'tab=explore'), '/explore?show=routes&under=routes');
	assert.equal(go('/routes', 'tab=explore&view=list'), '/explore?show=routes&under=routes&view=list');
	assert.equal(go('/routes', 'tab=explore&q=oak'), '/explore?show=routes&under=routes&q=oak');
	assert.equal(EXPLORE_ROUTES, '/explore?show=routes');
});

test("the old Explore URL lands on the view the Routes tab's own Explore link opens", () => {
	for (const qs of ['tab=explore', 'tab=explore&view=list', 'tab=explore&q=oak']) {
		const to = go('/routes', qs);
		assert.ok(to);
		const params = new URLSearchParams(to.split('?')[1]);
		assert.equal(routesTabView(params, ['routes']), 'routes');
		assert.equal(params.get('show'), 'routes');
	}
});

test('the old Explore URL copies nothing but the search and the list view', () => {
	assert.equal(
		go('/routes', 'tab=explore&under=segments&show=heat&from=https://example.test'),
		'/explore?show=routes&under=routes',
	);
});

test('My routes stays', () => {
	assert.equal(go('/routes'), null);
	assert.equal(go('/routes', 'tab=mine'), null);
});

test('the popular-routes heatmap opens routes, races, heat and club pins', () => {
	assert.equal(POPULAR_ROUTES, '/explore?show=routes%2Craces%2Cheat&clubs=1');
	assert.equal(go('/routes/heatmap'), POPULAR_ROUTES);
	assert.equal(go('/routes', 'tab=heatmap'), POPULAR_ROUTES);
});

test("the run heatmap opens Heat as where you've run", () => {
	assert.equal(go('/runs/heatmap'), '/explore?show=heat&heat=mine');
	assert.equal(WHERE_YOU_RAN, '/explore?show=heat&heat=mine');
});

test('the parks map opens Park courses with its search; the parks list stays', () => {
	assert.equal(go('/parks'), '/explore?show=parks');
	assert.equal(go('/parks', 'q=pocahontas'), '/explore?show=parks&q=pocahontas');
	assert.equal(go('/parks', 'view=list'), null);
	assert.equal(go('/parks', 'view=list&q=x'), null);
});

test('indexed and detail pages stay', () => {
	for (const path of ['/segments', '/parks/us-va', '/parks/us-va/pocahontas', '/routes/abc', '/segments/abc', '/explore']) {
		assert.equal(go(path), null, path);
	}
});

test('the Routes tab opens Explore under its own header (issue #1642)', () => {
	assert.equal(ROUTES_TAB_EXPLORE_ROUTES, '/explore?show=routes&under=routes');
	assert.equal(ROUTES_TAB_EXPLORE_SEGMENTS, '/explore?show=segments&under=routes');
	assert.equal(routesTabView(new URLSearchParams(ROUTES_TAB_EXPLORE_ROUTES.split('?')[1]), ['routes']), 'routes');
	assert.equal(routesTabView(new URLSearchParams(ROUTES_TAB_EXPLORE_SEGMENTS.split('?')[1]), ['segments']), 'segments');
});

const ORIGIN = 'https://threkir.test';
const back = (qs: string, referrer = '') => routeBackLink(new URLSearchParams(qs), referrer, ORIGIN);
const MINE = { href: '/routes', target: 'mine', place: 'routes' } as const;
const PLAIN = { href: '/explore?show=routes', target: 'explore', place: 'explore' } as const;
const UNDER = { href: '/explore?show=routes&under=routes', target: 'explore', place: 'routes' } as const;

test('a route opened from plain Explore carries only from=explore', () => {
	assert.equal(routeHrefFromExplore('abc', new URLSearchParams('show=routes')), '/routes/abc?from=explore');
	assert.equal(routeHrefFromExplore('abc', new URLSearchParams('')), '/routes/abc?from=explore');
});

test('a route opened from Explore under the Routes tab says so', () => {
	assert.equal(
		routeHrefFromExplore('abc', new URLSearchParams('show=routes&under=routes&q=oak')),
		'/routes/abc?from=explore&under=routes',
	);
});

test('only under=routes is carried onto the route link, never the value itself', () => {
	for (const under of ['clubs', 'Routes', '', '//evil.example', 'routes&from=x']) {
		const href = routeHrefFromExplore('abc', new URLSearchParams({ show: 'routes', under }));
		assert.equal(href, '/routes/abc?from=explore', under);
	}
});

test('the route link and the back link round-trip to the Explore the reader left', () => {
	for (const [explore, want] of [
		['show=routes', PLAIN],
		['show=routes&under=routes', UNDER],
		['show=routes%2Csegments&under=routes&view=list', UNDER],
	] as const) {
		const href = routeHrefFromExplore('abc', new URLSearchParams(explore));
		assert.deepEqual(back(href.split('?')[1]), want, explore);
	}
});

test('a route opened with no from goes back to My routes', () => {
	assert.deepEqual(back(''), MINE);
	assert.deepEqual(back('under=routes'), MINE, 'under alone is not an origin');
});

test('from=explore goes back to plain Explore, as it always has', () => {
	assert.deepEqual(back('from=explore'), PLAIN);
});

test('from=explore&under=routes goes back to Explore under the Routes header', () => {
	assert.deepEqual(back('from=explore&under=routes'), UNDER);
	assert.deepEqual(back('under=routes&from=explore'), UNDER);
});

test('a stale or hand-edited from falls back to My routes', () => {
	for (const from of ['heatmap', 'Explore', 'explore ', '', '/explore', 'https://evil.example', '//evil.example', 'javascript:alert(1)']) {
		assert.deepEqual(back(new URLSearchParams({ from, under: 'routes' }).toString()), MINE, from);
	}
});

test('a stale or hand-edited under falls back to plain Explore', () => {
	for (const under of ['clubs', 'Routes', '', '/admin', 'https://evil.example', '//evil.example', 'routes/../x']) {
		assert.deepEqual(back(new URLSearchParams({ from: 'explore', under }).toString()), PLAIN, under);
	}
});

test('no from or under value can produce a link outside the three fixed paths', () => {
	const allowed = new Set(['/routes', '/explore?show=routes', '/explore?show=routes&under=routes']);
	const hostile = ['explore', 'routes', 'https://evil.example/explore', '//evil.example', '/\\evil.example', 'javascript:alert(1)', '%2F%2Fevil.example', '../../settings'];
	for (const from of hostile) {
		for (const under of hostile) {
			const { href } = back(new URLSearchParams({ from, under }).toString(), `https://evil.example/explore?under=${under}`);
			assert.ok(allowed.has(href), `${from} / ${under} -> ${href}`);
		}
	}
});

test('the referrer stands in when the link carried no from', () => {
	assert.deepEqual(back('', `${ORIGIN}/explore?show=routes`), PLAIN);
	assert.deepEqual(back('', `${ORIGIN}/explore?show=routes&under=routes`), UNDER);
	assert.deepEqual(back('', `${ORIGIN}/routes`), MINE);
	assert.deepEqual(back('', `${ORIGIN}/explorer`), MINE);
});

test('an explicit from wins over the referrer', () => {
	assert.deepEqual(back('from=explore', `${ORIGIN}/explore?show=routes&under=routes`), PLAIN);
});

test("another site's referrer is never read", () => {
	assert.deepEqual(back('', 'https://evil.example/explore?under=routes'), MINE);
	assert.deepEqual(back('', 'not a url'), MINE);
	assert.deepEqual(back('', '/explore?under=routes'), MINE);
});

test('the back link is named for the page it lands on: Routes under the Routes tab, Explore otherwise', () => {
	assert.equal(back('from=explore&under=routes').place, 'routes');
	assert.equal(back('from=explore').place, 'explore');
	assert.equal(back('').place, 'routes');
	assert.equal(back('', `${ORIGIN}/explore?show=routes&under=routes`).place, 'routes');
	assert.equal(back('', `${ORIGIN}/explore?show=routes`).place, 'explore');
});

test('the back link goes back in history only when the entry behind it is the Explore view it names', () => {
	assert.equal(routeBackPops(PLAIN, '/explore?show=routes&q=oak&view=list'), true);
	assert.equal(routeBackPops(PLAIN, '/explore'), true);
	assert.equal(routeBackPops(UNDER, '/explore?show=routes%2Csegments&under=routes&q=oak'), true);
	assert.equal(routeBackPops(UNDER, '/explore?show=routes'), false, 'plain Explore is not the Routes tab view');
	assert.equal(routeBackPops(PLAIN, '/explore?show=routes&under=routes'), false);
	assert.equal(routeBackPops(PLAIN, '/explore?under=clubs'), true, 'any other under is plain Explore');
});

test('the back link stays a plain link from anywhere else, and with no recorded departure', () => {
	for (const departure of [null, undefined, '', '/routes', '/routes?tab=explore', '/explore/x', '/explorer', '/parks?view=list']) {
		assert.equal(routeBackPops(PLAIN, departure), false, String(departure));
		assert.equal(routeBackPops(UNDER, departure), false, String(departure));
	}
	assert.equal(routeBackPops(MINE, '/explore?show=routes'), false, 'My routes is never popped to');
	assert.equal(routeBackPops(MINE, '/routes'), false);
});

test('a departure that is not an in-app path never pops', () => {
	for (const departure of [
		'https://example.com/explore?show=routes',
		'//example.com/explore',
		'explore?show=routes',
		'/\\example.com/explore',
		'javascript:alert(1)',
	]) {
		assert.equal(routeBackPops(PLAIN, departure), false, departure);
	}
});

test('the route page pops only on routeBackPops\' answer, from the app\'s own departure record', () => {
	const src = readFileSync(new URL('../../routes/routes/[id]/+page.svelte', import.meta.url), 'utf8');
	assert.match(src, /backPops = routeBackPops\(back, lastDeparture\(\)\)/);
	assert.doesNotMatch(src, /routeBackPops\([^)]*referrer/, 'the referrer never decides a history pop');
	assert.match(src, /<a href=\{backHref\} class="back-link panel-back" onclick=\{onBackClick\}/, 'the link keeps its href');
	assert.match(src, /if \(!backPops \|\| e\.defaultPrevented \|\| e\.button !== 0 \|\| e\.metaKey \|\| e\.ctrlKey \|\| e\.shiftKey \|\| e\.altKey\) return;/);
	assert.match(src, /replace: true, reset: false, state: page\.state \}/, 'a replaced entry keeps the saved answer');
});
