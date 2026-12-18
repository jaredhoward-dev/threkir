import assert from 'node:assert/strict';
import { test } from 'node:test';

import { ANY_FACETS, browseHref, routesTabView, type MapFacets, type MapLayerId } from './map_browse.ts';
import {
	EXPLORE_ROUTES,
	legacyMapRedirect,
	POPULAR_ROUTES,
	ROUTES_TAB_EXPLORE_ROUTES,
	ROUTES_TAB_EXPLORE_SEGMENTS,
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

test('Explore routes opens Explore with Routes on, keeping the list and the search', () => {
	assert.equal(go('/routes', 'tab=explore'), '/explore?show=routes');
	assert.equal(go('/routes', 'tab=explore&view=list'), '/explore?show=routes&view=list');
	assert.equal(go('/routes', 'tab=explore&q=oak'), '/explore?show=routes&q=oak');
	assert.equal(EXPLORE_ROUTES, '/explore?show=routes');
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
