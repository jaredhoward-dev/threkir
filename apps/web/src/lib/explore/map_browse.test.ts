import assert from 'node:assert/strict';
import { readdirSync, readFileSync } from 'node:fs';
import { test } from 'node:test';

import {
	ANY_FACETS,
	browseHref,
	buildRouteHref,
	canonicalLayers,
	DEFAULT_LAYERS,
	filtersBadgeCount,
	layerSummary,
	layersParam,
	locateAction,
	locatePermission,
	locateReader,
	type LocateNavigator,
	mapAtParam,
	openCamera,
	parseFacets,
	parseLayers,
	parseMapAt,
	parseSort,
	ROUTES_CAP,
	routesCapped,
	routesTabView,
	searchOpening,
	sheetState,
	sortBrowseItems,
	withLayer,
	type MapLayerId,
	unreadParts,
} from './map_browse.ts';

const LABELS: Record<MapLayerId, string> = {
	routes: 'Routes',
	parks: 'Park courses',
	races: 'Races',
	events: 'Club events',
	segments: 'Segments',
	heat: 'Heat',
};
const label = (id: MapLayerId) => LABELS[id];

test('the Events layer is off by default and rides in ?show= after Races (issue #1596)', () => {
	assert.ok(!parseLayers(null).includes('events'));
	assert.deepEqual(parseLayers('events,races'), ['races', 'events']);
	assert.equal(layersParam(['routes', 'parks', 'events']), 'routes,parks,events');
});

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
	for (const on of [[], ['heat'], ['routes', 'parks', 'races', 'events', 'segments', 'heat']] as MapLayerId[][]) {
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

test('filtersBadgeCount counts the narrowing facets, never the layers, the heat source or club pins', () => {
	assert.equal(filtersBadgeCount(ANY_FACETS), 0);
	assert.equal(filtersBadgeCount({ ...ANY_FACETS, distance: 'short' }), 1);
	assert.equal(filtersBadgeCount({ ...ANY_FACETS, distance: 'long', surface: 'trail' }), 2);
	assert.equal(filtersBadgeCount({ ...ANY_FACETS, lens: 'featured' }), 1);
	assert.equal(filtersBadgeCount({ ...ANY_FACETS, heat: 'mine', clubs: true }), 0);
});

test('parseFacets reads every facet and ignores unknown values', () => {
	assert.deepEqual(parseFacets(new URLSearchParams('distance=medium&surface=trail&route_lens=hidden_gems&heat=mine&clubs=1')), {
		distance: 'medium',
		surface: 'trail',
		lens: 'hidden_gems',
		heat: 'mine',
		clubs: true,
	});
	assert.deepEqual(parseFacets(new URLSearchParams('distance=far&surface=lava&route_lens=secret&heat=all&clubs=yes')), ANY_FACETS);
});

test('unreadParts names every read that failed, and only those on the map', () => {
	const all = new Set(['heat', 'ticks', 'routes'] as const);
	assert.deepEqual(unreadParts(['parks', 'heat'], 'mine', all), ['heat', 'ticks']);
	assert.deepEqual(unreadParts(['parks', 'heat'], 'popular', all), ['ticks']);
	assert.deepEqual(unreadParts(['routes', 'parks'], 'mine', all), ['ticks', 'routes']);
	assert.deepEqual(unreadParts(['routes', 'parks'], 'mine', new Set(['routes'])), ['routes']);
	assert.deepEqual(unreadParts(['routes', 'parks'], 'mine', new Set(['view'])), ['view']);
	assert.deepEqual(unreadParts(['parks', 'heat'], 'mine', new Set(['ticks'])), ['ticks']);
	assert.deepEqual(unreadParts(['races', 'events', 'segments', 'heat'], 'popular', all), []);
	assert.deepEqual(unreadParts(['parks'], 'mine', new Set()), []);
});

test('browseHref writes only what differs from the defaults and keeps other params', () => {
	const base = { layers: DEFAULT_LAYERS, facets: ANY_FACETS, query: '', list: false };
	assert.equal(browseHref('/explore', new URLSearchParams(), base), '/explore');
	assert.equal(
		browseHref('/explore', new URLSearchParams('ref=x&show=heat'), {
			...base,
			layers: ['parks', 'races'],
			facets: { ...ANY_FACETS, distance: 'short', surface: 'road' },
			query: '  oak ',
			list: true,
		}),
		'/explore?ref=x&show=parks%2Craces&distance=short&surface=road&q=oak&view=list',
	);
	assert.equal(browseHref('/explore', new URLSearchParams('view=list'), { ...base, layers: [] }), '/explore?show=none');
	assert.equal(
		browseHref('/explore', new URLSearchParams('route_lens=official&sort=name'), {
			...base,
			layers: ['routes', 'heat'],
			facets: { ...ANY_FACETS, lens: 'featured', heat: 'mine', clubs: true },
			sort: 'most_run',
		}),
		'/explore?route_lens=featured&sort=most_run&show=routes%2Cheat&heat=mine&clubs=1',
	);
	assert.equal(browseHref('/explore', new URLSearchParams('sort=name&route_lens=friends'), { ...base, sort: 'nearest' }), '/explore');
});

test('parseSort: the three orders, nearest by default', () => {
	assert.equal(parseSort(null), 'nearest');
	assert.equal(parseSort('most_run'), 'most_run');
	assert.equal(parseSort('name'), 'name');
	assert.equal(parseSort('newest'), 'nearest');
});

test('sortBrowseItems: nearest to the centre, most run with other layers after, name; ties by name then id', () => {
	const items = [
		{ id: 'r1', name: 'Oak', lat: 0, lng: 0.2, runCount: 3 },
		{ id: 'p1', name: 'Birch Park', lat: 0, lng: 0.1 },
		{ id: 'r2', name: 'Ash', lat: 0, lng: 0.3, runCount: 9 },
		{ id: 'r3', name: 'ash', lat: 0, lng: 0.3, runCount: 9 },
	];
	const ids = (xs: { id: string }[]) => xs.map((x) => x.id);
	assert.deepEqual(ids(sortBrowseItems(items, 'nearest', { lat: 0, lng: 0 })), ['p1', 'r1', 'r2', 'r3']);
	assert.deepEqual(ids(sortBrowseItems(items, 'most_run', null)), ['r2', 'r3', 'r1', 'p1']);
	assert.deepEqual(ids(sortBrowseItems(items, 'name', null)), ['r2', 'r3', 'p1', 'r1']);
	// Nearest with no centre yet falls back to the name order.
	assert.deepEqual(ids(sortBrowseItems(items, 'nearest', null)), ['r2', 'r3', 'p1', 'r1']);
});

test('routesCapped: a read that came back full may have left some out', () => {
	assert.equal(routesCapped(ROUTES_CAP - 1), false);
	assert.equal(routesCapped(ROUTES_CAP), true);
});

test('parseMapAt and buildRouteHref round-trip a view; anything not a place is null', () => {
	const href = buildRouteHref({ lat: 36.4512345678, lng: -79.65, zoom: 12.3456 });
	assert.equal(href, '/routes/new?at=36.45123%2C-79.65%2C12.35');
	assert.deepEqual(parseMapAt(new URL(href, 'https://x').searchParams.get('at')), { lat: 36.45123, lng: -79.65, zoom: 12.35 });
	for (const bad of [null, '', '1,2', 'a,b,c', '91,0,3', '0,181,3', '0,0,30']) assert.equal(parseMapAt(bad), null);
});

test('openCamera: remembered, then here when granted, else fit', () => {
	assert.equal(openCamera({ remembered: true, locationGranted: true }), 'remembered');
	assert.equal(openCamera({ remembered: false, locationGranted: true }), 'here');
	assert.equal(openCamera({ remembered: false, locationGranted: false }), 'fit');
});

test('searchOpening: a handed search frames its matches or picks the one, once, and never after a typed search or a moved map', () => {
	const handed = { handed: ' pocahontas ', query: 'pocahontas', matches: 3, touched: false, answered: false };
	assert.equal(searchOpening(handed), 'frame');
	assert.equal(searchOpening({ ...handed, matches: 1 }), 'pick');
	assert.equal(searchOpening({ ...handed, matches: 0 }), 'none');
	assert.equal(searchOpening({ ...handed, handed: '  ', query: '' }), 'none');
	assert.equal(searchOpening({ ...handed, query: 'swift creek' }), 'none');
	assert.equal(searchOpening({ ...handed, touched: true }), 'none');
	assert.equal(searchOpening({ ...handed, answered: true }), 'none');
});

test('locateAction: a refusal or no geolocation says how, anything else locates', () => {
	assert.equal(locateAction('granted'), 'locate');
	assert.equal(locateAction('prompt'), 'locate');
	assert.equal(locateAction('denied'), 'refused');
	assert.equal(locateAction('unsupported'), 'unsupported');
});

function fakeNavigator(input: {
	state?: string | 'throws' | 'none';
	answer?: { lat: number; lng: number; accuracy?: number } | { code: number };
}): LocateNavigator & { asked: number } {
	const nav: LocateNavigator & { asked: number } = {
		asked: 0,
		geolocation: {
			getCurrentPosition(ok, fail) {
				nav.asked += 1;
				const a = input.answer ?? { code: 2 };
				if ('code' in a) fail?.({ code: a.code } as GeolocationPositionError);
				else ok({ coords: { latitude: a.lat, longitude: a.lng, accuracy: a.accuracy } } as GeolocationPosition);
			},
		},
	};
	if (input.state === 'throws') {
		nav.permissions = { query: () => Promise.reject(new TypeError('no such permission')) };
	} else if (input.state !== 'none') {
		const state = input.state ?? 'prompt';
		nav.permissions = { query: () => Promise.resolve({ state }) };
	}
	return nav;
}

test('locatePermission: no geolocation is unsupported, a browser that cannot say may still ask', async () => {
	assert.equal(await locatePermission(undefined), 'unsupported');
	assert.equal(await locatePermission({}), 'unsupported');
	assert.equal(await locatePermission(fakeNavigator({ state: 'granted' })), 'granted');
	assert.equal(await locatePermission(fakeNavigator({ state: 'denied' })), 'denied');
	assert.equal(await locatePermission(fakeNavigator({ state: 'prompt' })), 'prompt');
	assert.equal(await locatePermission(fakeNavigator({ state: 'none' })), 'prompt');
	assert.equal(await locatePermission(fakeNavigator({ state: 'throws' })), 'prompt');
	assert.equal(await locatePermission(fakeNavigator({ state: 'something-new' })), 'prompt');
});

test('locateReader: the place, or the note that says why not', async () => {
	assert.deepEqual(await locateReader(fakeNavigator({ answer: { lat: 37.5, lng: -77.5, accuracy: 18 } })), {
		at: { lat: 37.5, lng: -77.5 },
		accuracyM: 18,
	});
	// A browser that gives no accuracy (or a nonsense one) draws no ring.
	assert.deepEqual(await locateReader(fakeNavigator({ answer: { lat: 37.5, lng: -77.5 } })), {
		at: { lat: 37.5, lng: -77.5 },
		accuracyM: 0,
	});
	assert.deepEqual(await locateReader(undefined), { note: 'mapBrowse.locationUnsupported' });
	assert.deepEqual(await locateReader(fakeNavigator({ answer: { code: 1 } })), { note: 'mapBrowse.locationRefused' });
	assert.deepEqual(await locateReader(fakeNavigator({ answer: { code: 2 } })), { note: 'mapBrowse.locationFailed' });
	assert.deepEqual(await locateReader(fakeNavigator({ answer: { code: 3 } })), { note: 'mapBrowse.locationFailed' });
});

test('locateReader: a refusal already recorded never asks the browser again', async () => {
	const nav = fakeNavigator({ state: 'denied', answer: { lat: 1, lng: 2 } });
	assert.deepEqual(await locateReader(nav), { note: 'mapBrowse.locationRefused' });
	assert.equal(nav.asked, 0);
});

// Every Use my location says why it failed in the same words (decisions
// § 3493), which holds only while it goes through locateReader.
test('only the named files read the position without locateReader', () => {
	const own = [
		'src/lib/explore/map_browse.ts',
		'src/lib/routes/map_view_memory.ts',
	];
	const found = readdirSync('src', { recursive: true, encoding: 'utf8' })
		.map((f) => `src/${f.replaceAll('\\', '/')}`)
		.filter((f) => /\.(svelte|ts)$/.test(f) && !f.endsWith('.test.ts'))
		.filter((f) => /\.getCurrentPosition\(/.test(readFileSync(f, 'utf8')))
		.sort();
	assert.deepEqual(found, own);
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

test('parseMapAt: an empty field is not a place, even though Number("") is 0', () => {
	assert.equal(parseMapAt(',,'), null);
	assert.equal(parseMapAt('1,2,'), null);
	assert.deepEqual(parseMapAt(' 1 , 2 , 3 '), parseMapAt('1,2,3'));
});

test('mapAtParam: a coordinate that rounds to zero prints 0, never -0', () => {
	assert.equal(mapAtParam({ lat: -0.000001, lng: 0.000004, zoom: 12.004 }), '0,0,12');
	assert.equal(mapAtParam({ lat: -0, lng: 0, zoom: 0 }), '0,0,0');
});

test('routesTabView: only under=routes makes Explore a Routes tab view (issue #1642)', () => {
	const at = (qs: string) => new URLSearchParams(qs);
	assert.equal(routesTabView(at('show=routes'), ['routes']), null, 'the sidebar Explore narrowed to routes is still Explore');
	assert.equal(routesTabView(at('under=runs'), ['routes']), null);
	assert.equal(routesTabView(at('under=routes'), ['routes']), 'routes');
	assert.equal(routesTabView(at('under=routes'), ['segments']), 'segments');
	assert.equal(routesTabView(at('under=routes'), ['routes', 'segments']), 'routes', 'more than segments on is the Routes view');
	assert.equal(routesTabView(at('under=routes'), []), 'routes');
});

test('browseHref keeps under=routes through a rewrite, so the header survives a filter change', () => {
	const href = browseHref('/explore', new URLSearchParams('show=routes&under=routes'), {
		layers: ['segments'],
		facets: parseFacets(new URLSearchParams()),
		query: '',
		list: false,
	});
	assert.match(href, /under=routes/);
	assert.match(href, /show=segments/);
});
