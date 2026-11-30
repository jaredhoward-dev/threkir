import test from 'node:test';
import assert from 'node:assert/strict';

import { EPQS, GET_SAMPLES, GET_SAMPLES_BATCH, getSamplesRequest, parseSamples, roundElevation, threeDepFetcher } from './elevation_3dep.mjs';

const points = [
	{ lat: 37.4183996, lon: -77.246975 },
	{ lat: 37.4202621, lon: -77.2512844 },
	{ lat: 36.5, lon: -70 },
];

/** A getSamples answer as the service sends it: values as strings, keyed by locationId. */
function samples(/** @type {Array<[number, string]>} */ entries) {
	return { samples: entries.map(([locationId, value]) => ({ locationId, value, rasterId: 29837, resolution: 1, location: {} })) };
}

test('the request is a WGS84 multipoint, nearest-neighbour, first value only, POSTed as a form', () => {
	const { url, init } = getSamplesRequest(points);
	assert.equal(url, GET_SAMPLES);
	assert.equal(init.method, 'POST');
	const form = new URLSearchParams(String(init.body));
	assert.deepEqual(JSON.parse(String(form.get('geometry'))), {
		points: [[-77.246975, 37.4183996], [-77.2512844, 37.4202621], [-70, 36.5]],
		spatialReference: { wkid: 4326 },
	});
	assert.equal(form.get('geometryType'), 'esriGeometryMultipoint');
	assert.equal(form.get('interpolation'), 'RSP_NearestNeighbor');
	assert.equal(form.get('returnFirstValueOnly'), 'true');
	assert.equal(form.get('f'), 'json');
});

test('the batch size stays under the service limits', () => {
	assert.ok(GET_SAMPLES_BATCH <= 1000);
});

test('samples are placed by locationId, not answer order; a missing or NoData point is null', () => {
	const body = samples([
		[1, '38.425189972'],
		[0, '31.322616577'],
	]);
	assert.deepEqual(parseSamples(body, 3), [31.322616577, 38.425189972, null]);
	assert.deepEqual(parseSamples(samples([[0, 'NoData'], [1, '-1000000'], [2, '12.5']]), 3), [null, null, 12.5]);
	assert.deepEqual(parseSamples(samples([[7, '1'], [-1, '1']]), 1), [null]);
});

test('an ArcGIS error body or an answer without samples stops the batch', () => {
	assert.throws(() => parseSamples({ error: { code: 500, message: 'Error performing getSamples' } }, 1), /getSamples -> .*500/);
	assert.throws(() => parseSamples({}, 1), /no samples/);
});

test('values are rounded to 0.1 m exactly as the EPQS path rounded them', () => {
	assert.equal(roundElevation(31.322616577), 31.3);
	assert.equal(roundElevation(35.95), 36);
	assert.equal(roundElevation(-1.25), -1.2);
});

test('a point getSamples has no data for is asked of EPQS on its own', async () => {
	/** @type {string[]} */
	const urls = [];
	/** @type {Array<{ lat: number, lon: number }>} */
	const fellBack = [];
	const fetchBatch = threeDepFetcher({
		getJson: async (url) => {
			urls.push(url);
			if (url === GET_SAMPLES) return samples([[0, '31.322616577'], [2, '5.04']]);
			return { value: '38.425189972' };
		},
		onFallback: (p) => fellBack.push(p),
	});
	assert.deepEqual(await fetchBatch(points), [31.3, 38.4, 5]);
	assert.equal(urls.length, 2);
	assert.equal(urls[1], `${EPQS}?x=-77.2512844&y=37.4202621&wkid=4326&units=Meters&includeDate=false`);
	assert.deepEqual(fellBack, [points[1]]);
});

test('a point neither service covers stops the run, naming the point', async () => {
	const fetchBatch = threeDepFetcher({
		getJson: async (url) => (url === GET_SAMPLES ? samples([]) : { value: -1000000 }),
	});
	await assert.rejects(fetchBatch([points[2]]), /no USGS elevation at 36.5,-70 \(got -1000000\)/);
});
