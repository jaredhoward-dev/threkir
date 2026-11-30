// USGS 3DEP elevations for `fetch_snapshot.mjs`, many points per request.
//
// The Elevation Point Query Service (EPQS) answers one point per request and
// takes 10-17 s a point, so a park of a few thousand nodes took hours. EPQS
// reads the same 3DEP mosaic as the 3DEP Elevation ImageServer, whose
// `getSamples` operation takes a multipoint geometry and answers every point
// in one request. Sampled with nearest-neighbour interpolation (the operation's
// default, spelled out here), its values are the ones EPQS returns, to the
// float.
//
// Service limits (from `3DEPElevation/ImageServer?f=pjson` and the ArcGIS REST
// "Get Samples" reference): `maxRecordCount` is 2000, and the reference warns
// the sample count "cannot exceed the limit of the image service (the default
// is 1,000, which is an approximate limit)", so a batch stays well under both.
// A point the mosaic has no data for (outside 3DEP coverage) gets no sample
// at all in the answer; samples carry the input index as `locationId`.
// Every such point is asked of EPQS on its own, which answers -1000000 when
// it has no data either; that stops the run with an error naming the point.

export const GET_SAMPLES = 'https://elevation.nationalmap.gov/arcgis/rest/services/3DEPElevation/ImageServer/getSamples';
export const EPQS = 'https://epqs.nationalmap.gov/v1/json';
/** Points per `getSamples` request: under the service's limits, see above. */
export const GET_SAMPLES_BATCH = 500;

/**
 * Metres to one decimal, as every committed snapshot holds them.
 *
 * @param {number} value
 */
export function roundElevation(value) {
	return Math.round(value * 10) / 10;
}

/**
 * EPQS answers -1000000 for a point outside its coverage.
 *
 * @param {number} value
 */
function usable(value) {
	return Number.isFinite(value) && value >= -500;
}

/**
 * The `getSamples` POST for `points`, in WGS84 longitude/latitude.
 *
 * @param {Array<{ lat: number, lon: number }>} points
 * @returns {{ url: string, init: RequestInit }}
 */
export function getSamplesRequest(points) {
	const body = new URLSearchParams({
		geometry: JSON.stringify({ points: points.map((p) => [p.lon, p.lat]), spatialReference: { wkid: 4326 } }),
		geometryType: 'esriGeometryMultipoint',
		returnFirstValueOnly: 'true',
		interpolation: 'RSP_NearestNeighbor',
		f: 'json',
	});
	return {
		url: GET_SAMPLES,
		init: { method: 'POST', body: body.toString(), headers: { 'Content-Type': 'application/x-www-form-urlencoded' } },
	};
}

/**
 * Each point's raw elevation from a `getSamples` answer, by input index, or
 * null where the service had no data for it.
 *
 * @param {any} body
 * @param {number} count the number of points asked for
 * @returns {Array<number | null>}
 */
export function parseSamples(body, count) {
	if (body?.error) throw new Error(`getSamples -> ${JSON.stringify(body.error)}`);
	if (!Array.isArray(body?.samples)) throw new Error(`getSamples -> no samples in ${JSON.stringify(body).slice(0, 200)}`);
	/** @type {Array<number | null>} */
	const values = Array.from({ length: count }, () => null);
	for (const sample of body.samples) {
		const i = sample?.locationId;
		if (!Number.isInteger(i) || i < 0 || i >= count) continue;
		// One value per point with returnFirstValueOnly; anything else is no data.
		const value = typeof sample.value === 'string' && /^-?[\d.]+$/.test(sample.value.trim()) ? Number(sample.value) : NaN;
		if (usable(value)) values[i] = value;
	}
	return values;
}

/**
 * One point from EPQS, rounded.
 *
 * @param {(url: string, init?: RequestInit) => Promise<any>} getJson
 * @param {number} lat @param {number} lon
 */
export async function epqsElevation(getJson, lat, lon) {
	const body = await getJson(`${EPQS}?x=${lon}&y=${lat}&wkid=4326&units=Meters&includeDate=false`);
	const value = Number(body?.value);
	if (!usable(value)) {
		throw new Error(`no USGS elevation at ${lat},${lon} (got ${JSON.stringify(body?.value)})`);
	}
	return roundElevation(value);
}

/**
 * A batch fetcher for `fillElevations`: one `getSamples` request for the
 * batch, then EPQS for any point it had no data for.
 *
 * @param {{ getJson: (url: string, init?: RequestInit) => Promise<any>, onFallback?: (point: { lat: number, lon: number }) => void }} opts
 * @returns {(points: Array<{ lat: number, lon: number }>) => Promise<number[]>}
 */
export function threeDepFetcher({ getJson, onFallback = () => {} }) {
	return async (points) => {
		const { url, init } = getSamplesRequest(points);
		const raw = parseSamples(await getJson(url, init), points.length);
		/** @type {number[]} */
		const out = [];
		for (const [i, value] of raw.entries()) {
			if (value === null) {
				onFallback(points[i]);
				out.push(await epqsElevation(getJson, points[i].lat, points[i].lon));
			} else {
				out.push(roundElevation(value));
			}
		}
		return out;
	};
}
