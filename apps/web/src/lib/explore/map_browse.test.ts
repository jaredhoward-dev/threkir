import assert from 'node:assert/strict';
import { test } from 'node:test';

import {
	ANY_FACETS,
	browseHref,
	canonicalLayers,
	DEFAULT_LAYERS,
	filtersBadgeCount,
	layerSummary,
	layersParam,
	locateAction,
	openCamera,
	parseFacets,
	parseLayers,
	sheetState,
	withLayer,
	type MapLayerId,
} from './map_browse.ts';

const LABELS: Record<MapLayerId, string> = {
	routes: 'Routes',
	parks: 'Park courses',
	races: 'Races',
	segments: 'Segments',
	heat: 'Heat',
};
const label = (id: MapLayerId) => LABELS[id];

test('parseLayers: absent is the defaults, none is empty, unknown names drop', () => {
	assert.deepEqual(parseLayers(null), [...DEFAULT_LAYERS]);
	assert.deepEqual(parseLayers('none'), []);
	assert.deepEqual(parseLayers('heat,routes,bogus,heat'), ['routes', 'heat']);
	assert.deepEqual(parseLayers('bogus'), [...DEFAULT_LAYERS]);
	assert.deepEqual(parseLayers(''), [...DEFAULT_LAYERS]);
	assert.deepEqual(parseLayers(null, ['parks']), ['parks']);
});

test('layersParam round-trips and leaves the defaults out of the URL', () => {
	assert.equal(layersParam(['parks', 'routes']), null);
	assert.equal(layersParam([]), 'none');
	assert.equal(layersParam(['races', 'parks']), 'parks,races');
	for (const on of [[], ['heat'], ['routes', 'parks', 'races', 'segments', 'heat']] as MapLayerId[][]) {
		assert.deepEqual(parseLayers(layersParam(on)), canonicalLayers(on));
	}
});

test('withLayer keeps the canonical order', () => {
	assert.deepEqual(withLayer(['heat'], 'routes', true), ['routes', 'heat']);
	assert.deepEqual(withLayer(['routes', 'heat'], 'routes', false), ['heat']);
	assert.deepEqual(withLayer(['routes'], 'routes', true), ['routes']);
});

test('layerSummary names the layers on, in order, or says nothing is shown', () => {
	assert.equal(layerSummary(['parks', 'routes'], label, 'Nothing shown'), 'Routes · Park courses');
	assert.equal(layerSummary([], label, 'Nothing shown'), 'Nothing shown');
	assert.equal(layerSummary(['heat'], label, 'x', '・'), 'Heat');
	assert.equal(layerSummary(['races', 'heat'], label, 'x', '・'), 'Races・Heat');
});

test('filtersBadgeCount counts the narrowed facets, never the layers', () => {
	assert.equal(filtersBadgeCount(ANY_FACETS), 0);
	assert.equal(filtersBadgeCount({ distance: 'short', surface: null }), 1);
	assert.equal(filtersBadgeCount({ distance: 'long', surface: 'trail' }), 2);
});

test('parseFacets ignores unknown values', () => {
	assert.deepEqual(parseFacets(new URLSearchParams('distance=medium&surface=trail')), {
		distance: 'medium',
		surface: 'trail',
	});
	assert.deepEqual(parseFacets(new URLSearchParams('distance=far&surface=lava')), ANY_FACETS);
});

test('browseHref writes only what differs from the defaults and keeps other params', () => {
	const base = { layers: DEFAULT_LAYERS, facets: ANY_FACETS, query: '', list: false };
	assert.equal(browseHref('/explore', new URLSearchParams(), base), '/explore');
	assert.equal(
		browseHref('/explore', new URLSearchParams('ref=x&layers=heat'), {
			...base,
			layers: ['parks', 'races'],
			facets: { distance: 'short', surface: 'road' },
			query: '  oak ',
			list: true,
		}),
		'/explore?ref=x&layers=parks%2Craces&distance=short&surface=road&q=oak&view=list',
	);
	assert.equal(browseHref('/explore', new URLSearchParams('view=list'), { ...base, layers: [] }), '/explore?layers=none');
});

test('openCamera: remembered, then here when granted, else fit', () => {
	assert.equal(openCamera({ remembered: true, locationGranted: true }), 'remembered');
	assert.equal(openCamera({ remembered: false, locationGranted: true }), 'here');
	assert.equal(openCamera({ remembered: false, locationGranted: false }), 'fit');
});

test('locateAction: a refusal or no geolocation says how, anything else locates', () => {
	assert.equal(locateAction('granted'), 'locate');
	assert.equal(locateAction('prompt'), 'locate');
	assert.equal(locateAction('denied'), 'refused');
	assert.equal(locateAction('unsupported'), 'unsupported');
});

test('sheetState: selected wins, then every-layer-off, then error, then empty', () => {
	const base = { selected: false, layersOn: 2, failed: false, loading: false, inView: 3 };
	assert.equal(sheetState({ ...base, selected: true, layersOn: 0 }), 'selected');
	assert.equal(sheetState({ ...base, layersOn: 0, failed: true }), 'nothing');
	assert.equal(sheetState({ ...base, failed: true }), 'error');
	assert.equal(sheetState({ ...base, inView: 0 }), 'empty');
	assert.equal(sheetState({ ...base, inView: 0, loading: true }), 'peek');
	assert.equal(sheetState(base), 'peek');
});
