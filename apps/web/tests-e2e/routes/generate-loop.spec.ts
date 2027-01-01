import { expect, test } from '../fixtures/test';
import type { MockRoute } from '../fixtures/mock-route';
import type { Page, Route } from '@playwright/test';

import { USER_A } from '../fixtures/users';

/**
 * /routes/new — Generate-by-distance feature.
 *
 * The full feature: pick a start, set a target distance, click Generate, get
 * back a loop from a single POST to /api/routes/generate (graph-cycle sidecar
 * first, then round_trip fallback) — a {coordinates, distanceM} shape the
 * builder renders directly — see the scaffolding collapse to 4 anchors, end up
 * with a routed loop the user can Save. Driving every step from canvas pixel
 * clicks is too brittle
 * (MapTiler projection depends on style + zoom + viewport), so these
 * specs invoke the public API via the dev-only `window.__routeBuilder`
 * hook that /routes/new+page.svelte exposes in import.meta.env.DEV.
 *
 * Loop generation (no distinct end pin) goes server-side: the builder POSTs
 * to /api/routes/generate, which tries the graph_cycle sidecar FIRST (the v3
 * graph-cycle generator) and falls back to GraphHopper round_trip, then renders
 * the returned polyline directly. The client sees one {coordinates, distanceM}
 * shape regardless of which engine served it, so we mock that endpoint per test
 * with the shape the engine-under-test would emit. When the endpoint is
 * unavailable (501 unconfigured / 5xx down) the builder falls back to the
 * in-browser OSRM heuristic — exercised by its own test and still used for the
 * point-to-point case (distinct end), which neither loop engine covers.
 *
 * Every OSRM call is mocked to return a deterministic straight-line
 * polyline between the requested coords with the haversine distance.
 * The assertions pin: total polyline length is near the target, the
 * first/last point matches the user's start (loop closure), the
 * post-collapse waypoint count is ≤ 4, and the parent's `routed` flag
 * flips true so Save enables.
 */

// Richmond, VA suburb — the coordinate the user actually exercises.
const FIELD_START = { lat: 37.6519, lng: -77.3611 };

// Match the client OSRM heuristic's calls by PATH, not host. Every OSRM
// call now rides the same-origin /api/routes/osrm proxy (issue #198), and
// the proxy mirrors OSRM's own path shape, so this regex intercepts the
// request in-browser before it ever reaches the dev server.
const OSRM_ROUTE = /\/route\/v1\/foot\//;

/** Three cases replace the beforeEach generator stub with a deliberately slow one. */
const REPLACED_BY_SLOW_STUB =
	"the beforeEach stub is unrouted and replaced by this case's own slow 503";

const TARGETS = [
	{ label: '3.1 mi (5 km)', m: 5000, toleranceM: 1500 },
	{ label: '5 km', m: 5000, toleranceM: 1500 },
	{ label: '10 km', m: 10000, toleranceM: 2500 },
	{ label: 'half marathon', m: 21100, toleranceM: 4500 },
];

/**
 * Mock every OSRM /route/v1/foot call with a straight-line GeoJSON
 * polyline between the requested coords. Returns `code: 'Ok'` so the
 * route builder treats every segment as a successful snap.
 */
async function mockOsrmStraightLines(mockRoute: MockRoute, page: Page) {
	await mockRoute(page, OSRM_ROUTE, async (route: Route) => {
		const url = route.request().url();
		const match = url.match(/\/foot\/([^?]+)/);
		if (!match) {
			await route.fulfill({ status: 400, contentType: 'application/json', body: '{}' });
			return;
		}
		const coords = match[1]
			.split(';')
			.map((p) => p.split(',').map(Number) as [number, number]);
		let distance = 0;
		for (let i = 1; i < coords.length; i++) {
			distance += haversineM(
				{ lng: coords[i - 1][0], lat: coords[i - 1][1] },
				{ lng: coords[i][0], lat: coords[i][1] },
			);
		}
		await route.fulfill({
			status: 200,
			contentType: 'application/json',
			body: JSON.stringify({
				code: 'Ok',
				routes: [
					{
						geometry: { type: 'LineString', coordinates: coords },
						distance,
					},
				],
				waypoints: coords.map((c) => ({ location: c })),
			}),
		});
	});
}

/**
 * Mock the Open-Meteo elevation API that `recalculateRoute` hits
 * once per successful generation. The runtime call has no client-
 * side timeout, so in a network-isolated CI runner the fetch can
 * hang and pin generateLoop's promise — that's how the route-builder
 * audit landed this in the page-stuck-on-"Calculating route…" state.
 * Returns the right number of zero elevations for the requested
 * coords so the post-call interpolation step doesn't crash on a
 * length mismatch.
 */
async function mockOpenMeteoElevation(page: Page) {
	await page.route('https://api.open-meteo.com/v1/elevation**', async (route: Route) => {
		const url = new URL(route.request().url());
		// `latitude` is a comma-joined list; count by comma + 1, with
		// a sane minimum so an unexpectedly-empty param doesn't return
		// `elevation: []` and crash the interpolation.
		const lat = url.searchParams.get('latitude') ?? '';
		const n = Math.max(1, lat.split(',').filter(Boolean).length);
		await route.fulfill({
			status: 200,
			contentType: 'application/json',
			body: JSON.stringify({ elevation: new Array(n).fill(0) }),
		});
	});
}

/**
 * A closed circular loop of perimeter ≈ targetM, starting and ending exactly
 * at `start` — the shape GraphHopper round_trip returns (loop anchored at the
 * start point). Centre is offset north by the radius so `start` is the
 * southernmost point on the circle.
 */
function loopPolyline(
	start: { lat: number; lng: number },
	targetM: number,
	n = 24,
): [number, number][] {
	const r = targetM / (2 * Math.PI);
	const rDeg = r / 111320;
	const cosLat = Math.cos((start.lat * Math.PI) / 180);
	const centerLat = start.lat + rDeg;
	const pts: [number, number][] = [];
	for (let i = 0; i <= n; i++) {
		const a = -Math.PI / 2 + (i / n) * 2 * Math.PI;
		pts.push([start.lng + (Math.cos(a) * rDeg) / cosLat, centerLat + Math.sin(a) * rDeg]);
	}
	// Pin the seam exactly to the start (round_trip starts + ends there).
	pts[0] = [start.lng, start.lat];
	pts[pts.length - 1] = [start.lng, start.lat];
	return pts;
}

/**
 * A real polygonal loop — the shape the graph_cycle sidecar (the v3 generator)
 * returns: a clean cycle traced on the actual foot graph, anchored at the start,
 * NOT a smooth circle. Built as a regular K-gon (default triangle) whose
 * perimeter ≈ targetM, with the first vertex pinned to `start`. Distinct from
 * `loopPolyline` (a 24-gon ≈ circle = the round_trip fallback shape) so the two
 * server paths render visibly different geometry.
 */
function graphCycleLoopPolyline(
	start: { lat: number; lng: number },
	targetM: number,
	k = 3,
): [number, number][] {
	// Regular K-gon side s has perimeter k·s; its circumradius is
	// s / (2·sin(π/k)). Solve for the circumradius that gives perimeter targetM.
	const side = targetM / k;
	const circumradiusM = side / (2 * Math.sin(Math.PI / k));
	const rDeg = circumradiusM / 111320;
	const cosLat = Math.cos((start.lat * Math.PI) / 180);
	// Centre offset so the first vertex lands exactly on `start` (the generator
	// anchors the loop at the start). First vertex due north of centre.
	const centerLat = start.lat - rDeg;
	const pts: [number, number][] = [];
	for (let i = 0; i <= k; i++) {
		const a = -Math.PI / 2 + (i / k) * 2 * Math.PI;
		pts.push([start.lng + (Math.cos(a) * rDeg) / cosLat, centerLat + Math.sin(a) * rDeg]);
	}
	pts[0] = [start.lng, start.lat];
	pts[pts.length - 1] = [start.lng, start.lat];
	return pts;
}

/**
 * Mock the server-side generate endpoint with a real polygonal loop — what the
 * client sees when the graph_cycle sidecar finds a clean cycle on the foot graph
 * (the dense/medium-start happy path). The traced loop has non-trivial enclosed
 * area, unlike the round_trip out-and-back.
 */
async function mockGenerateGraphCycleLoop(mockRoute: MockRoute, page: Page) {
	await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
		const body = route.request().postDataJSON() as {
			start: { lat: number; lng: number };
			targetDistanceM: number;
		};
		const coordinates = graphCycleLoopPolyline(body.start, body.targetDistanceM);
		let distanceM = 0;
		for (let i = 1; i < coordinates.length; i++) {
			distanceM += haversineM(
				{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
				{ lng: coordinates[i][0], lat: coordinates[i][1] },
			);
		}
		await route.fulfill({
			status: 200,
			contentType: 'application/json',
			body: JSON.stringify({ coordinates, distanceM }),
		});
	});
}

/**
 * Twice-mounted enclosed-area metric (shoelace on a local equirectangular
 * projection, m²) — the same isoperimetric primitive `select.ts#enclosedAreaM2`
 * scores candidates with server-side. Used here to assert the graph-cycle path
 * yields a real loop (non-zero area) and the degenerate fallback yields a
 * near-collinear spur (≈ zero area), without importing server code into the
 * browser context.
 */
function enclosedAreaM2(coords: [number, number][]): number {
	if (coords.length < 4) return 0;
	const lat0 = coords[0][1];
	const mPerDegLat = 111320;
	const mPerDegLng = 111320 * Math.cos((lat0 * Math.PI) / 180);
	let area = 0;
	for (let i = 0; i < coords.length; i++) {
		const [lng1, lat1] = coords[i];
		const [lng2, lat2] = coords[(i + 1) % coords.length];
		area += lng1 * mPerDegLng * (lat2 * mPerDegLat) - lng2 * mPerDegLng * (lat1 * mPerDegLat);
	}
	return Math.abs(area) / 2;
}

/**
 * Mock the server-side generate endpoint with a round_trip-shaped loop near
 * the requested target. Intercepts the POST before it reaches the dev server,
 * so the test is independent of whether GraphHopper is configured.
 */
async function mockGenerateLoop(mockRoute: MockRoute, page: Page) {
	await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
		const body = route.request().postDataJSON() as {
			start: { lat: number; lng: number };
			targetDistanceM: number;
		};
		const coordinates = loopPolyline(body.start, body.targetDistanceM);
		let distanceM = 0;
		for (let i = 1; i < coordinates.length; i++) {
			distanceM += haversineM(
				{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
				{ lng: coordinates[i][0], lat: coordinates[i][1] },
			);
		}
		await route.fulfill({
			status: 200,
			contentType: 'application/json',
			body: JSON.stringify({ coordinates, distanceM }),
		});
	});
}

function haversineM(
	a: { lng: number; lat: number },
	b: { lng: number; lat: number },
): number {
	const R = 6371000;
	const toRad = (d: number) => (d * Math.PI) / 180;
	const dLat = toRad(b.lat - a.lat);
	const dLng = toRad(b.lng - a.lng);
	const sinLat = Math.sin(dLat / 2);
	const sinLng = Math.sin(dLng / 2);
	const h =
		sinLat * sinLat +
		Math.cos(toRad(a.lat)) * Math.cos(toRad(b.lat)) * sinLng * sinLng;
	return R * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
}

/**
 * Wait until /routes/new has mounted the builder + the test hook is
 * live on window. Re-evaluates on a short interval so we don't race
 * the $effect that exposes it.
 */
async function waitForBuilderHook(page: Page) {
	await page.waitForFunction(
		() => typeof (window as unknown as { __routeBuilder?: unknown }).__routeBuilder === 'object',
		null,
		{ timeout: 15_000 },
	);
}

/** Pin the page-level start point without a map click (see `__routeBuilderPage`). */
async function setStartViaHook(page: Page, start: { lat: number; lng: number }) {
	await page.evaluate(
		({ s }) => {
			(
				window as unknown as {
					__routeBuilderPage: { setStartPoint: (p: { lat: number; lng: number }) => void };
				}
			).__routeBuilderPage.setStartPoint(s);
		},
		{ s: start },
	);
}

async function generateLoopViaHook(
	page: Page,
	args: {
		targetDistanceM: number;
		start: { lat: number; lng: number };
		end?: { lat: number; lng: number };
	},
): Promise<{
	ok: boolean;
	coordinates: [number, number][];
	waypoints: { lat: number; lng: number }[];
	totalDistanceM: number;
}> {
	return page.evaluate(
		async ({ targetDistanceM, start, end }) => {
			const hook = (
				window as unknown as {
					__routeBuilder: {
						generateLoop: (
							t: number,
							s?: { lat: number; lng: number },
							e?: { lat: number; lng: number },
						) => Promise<boolean>;
						getRouteData: () => {
							waypoints: { lat: number; lng: number }[];
							coordinates: [number, number][];
							elevations: number[];
						};
					};
				}
			).__routeBuilder;
			const ok = await hook.generateLoop(targetDistanceM, start, end);
			const data = hook.getRouteData();
			// Inline haversine sum — keep the spec self-contained.
			let total = 0;
			const R = 6371000;
			const toRad = (d: number) => (d * Math.PI) / 180;
			for (let i = 1; i < data.coordinates.length; i++) {
				const a = data.coordinates[i - 1];
				const b = data.coordinates[i];
				const dLat = toRad(b[1] - a[1]);
				const dLng = toRad(b[0] - a[0]);
				const sl = Math.sin(dLat / 2);
				const sg = Math.sin(dLng / 2);
				const h =
					sl * sl + Math.cos(toRad(a[1])) * Math.cos(toRad(b[1])) * sg * sg;
				total += R * 2 * Math.atan2(Math.sqrt(h), Math.sqrt(1 - h));
			}
			return {
				ok,
				coordinates: data.coordinates,
				waypoints: data.waypoints,
				totalDistanceM: total,
			};
		},
		args,
	);
}

test.describe('/routes/new — generate-loop (mocked OSRM)', () => {
	test.use({ storageState: USER_A.storageStatePath });

	test.beforeEach(async ({ page, mockRoute }) => {
		await mockGenerateLoop(mockRoute, page);
		// The OSRM stub is NOT installed here: `/api/routes/generate` answers the
		// whole route, so only the two cases that drive the client's OSRM
		// fallback ever reach it, and a stub the other 28 never invoke says
		// nothing about whether its pattern still matches.
		await mockOpenMeteoElevation(page);
		await page.goto('/routes/new');
		await expect(page.locator('.maplibregl-map')).toBeVisible({ timeout: 10_000 });
		await waitForBuilderHook(page);
	});

	for (const target of TARGETS) {
		test(`loop @ ${target.label} from (${FIELD_START.lat}, ${FIELD_START.lng}) — distance, closure, anchor count`, async ({
			page,
		}) => {
			const result = await generateLoopViaHook(page, {
				targetDistanceM: target.m,
				start: FIELD_START,
			});

			expect(result.ok).toBe(true);
			expect(result.coordinates.length).toBeGreaterThan(1);

			// Distance lands within tolerance. Wider than the production ±15%
			// acceptance band because the builder collapses the loop to ≤4 anchors
			// and re-routes them through the straight-line OSRM mock, whose chord
			// total under-runs the mocked 24-gon's arc-length perimeter — a 20-30%
			// spread absorbs that re-trace while still guarding the target distance.
			expect(result.totalDistanceM).toBeGreaterThan(target.m - target.toleranceM);
			expect(result.totalDistanceM).toBeLessThan(target.m + target.toleranceM);

			// Polyline starts at the user's coord (selectLoopAnchors
			// pins waypoints[0] to the user-supplied start exactly,
			// and recalculateRoute's per-segment geometry preserves
			// the first point of the first segment).
			const first = result.coordinates[0];
			expect(first[1]).toBeCloseTo(FIELD_START.lat, 4);
			expect(first[0]).toBeCloseTo(FIELD_START.lng, 4);

			// Polyline ENDS at the user's coord too — a true loop.
			const last = result.coordinates[result.coordinates.length - 1];
			expect(last[1]).toBeCloseTo(FIELD_START.lat, 4);
			expect(last[0]).toBeCloseTo(FIELD_START.lng, 4);

			// Post-collapse: scaffolding is gone, ≤ 4 anchors remain.
			expect(result.waypoints.length).toBeLessThanOrEqual(4);
			expect(result.waypoints.length).toBeGreaterThanOrEqual(2);

			// First + last anchors are exactly the user's coord — the
			// collapse preserves the visible green pin location.
			expect(result.waypoints[0].lat).toBe(FIELD_START.lat);
			expect(result.waypoints[0].lng).toBe(FIELD_START.lng);
			expect(result.waypoints[result.waypoints.length - 1].lat).toBe(FIELD_START.lat);
			expect(result.waypoints[result.waypoints.length - 1].lng).toBe(FIELD_START.lng);
		});
	}

	test('falls back to the OSRM heuristic when the generate endpoint is unavailable', async ({
		page,
		mockRoute,
	}) => {
		// 501 = GraphHopper unconfigured (local dev / a degraded prod). The
		// builder must still produce a loop via the in-browser OSRM heuristic
		// rather than erroring — generate-by-distance survives an engine
		// outage. The OSRM straight-line mock is what the fallback lands on.
		await mockOsrmStraightLines(mockRoute, page);
		mockRoute.neverFires(
			'**/api/routes/generate',
			"the beforeEach stub is unrouted and replaced by this case's own 501",
		);
		await page.unroute('**/api/routes/generate');
		await page.route('**/api/routes/generate', (route) =>
			route.fulfill({
				status: 501,
				contentType: 'application/json',
				body: JSON.stringify({ error: 'route generation is not configured' }),
			}),
		);

		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
		});

		expect(result.ok).toBe(true);
		expect(result.coordinates.length).toBeGreaterThan(1);
		expect(result.waypoints.length).toBeLessThanOrEqual(4);
		// Loop closure preserved by the fallback path too.
		const first = result.coordinates[0];
		expect(first[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(first[0]).toBeCloseTo(FIELD_START.lng, 4);
		const last = result.coordinates[result.coordinates.length - 1];
		expect(last[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(last[0]).toBeCloseTo(FIELD_START.lng, 4);
	});

	test('graph-cycle path: clean foot-graph loop renders as a real loop near target', async ({
		page,
		mockRoute
	}) => {
		// When the graph_cycle sidecar is configured the server tries it FIRST and
		// returns the clean cycle it traced on the real foot graph. The builder must
		// render that as a closed loop near the target with the same post-collapse
		// anchor shape as the round_trip path — and it must be a REAL loop
		// (non-trivial enclosed area), not an out-and-back.
		await page.unroute('**/api/routes/generate');
		await mockGenerateGraphCycleLoop(mockRoute, page);

		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
		});

		expect(result.ok).toBe(true);
		expect(result.coordinates.length).toBeGreaterThan(1);

		// Distance lands near target. Same ±1500 m band the circle-shaped TARGETS
		// tests use: the builder collapses the returned loop to ≤4 anchors and
		// re-routes them through the straight-line OSRM mock, so the rendered
		// chord total under-runs the K-gon perimeter — a band wider than the
		// production ±15% absorbs the mock's straight-line re-trace while still
		// pinning the loop to the requested 5 km.
		expect(result.totalDistanceM).toBeGreaterThan(5000 - 1500);
		expect(result.totalDistanceM).toBeLessThan(5000 + 1500);

		// Loop closure: first + last coordinate are the user's start.
		const first = result.coordinates[0];
		expect(first[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(first[0]).toBeCloseTo(FIELD_START.lng, 4);
		const last = result.coordinates[result.coordinates.length - 1];
		expect(last[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(last[0]).toBeCloseTo(FIELD_START.lng, 4);

		// Post-collapse anchor shape matches the round_trip path (≤ 4).
		expect(result.waypoints.length).toBeLessThanOrEqual(4);
		expect(result.waypoints.length).toBeGreaterThanOrEqual(2);

		// It is a genuine loop: the rendered polyline encloses real area, the
		// defining difference from an out-and-back. A ~3.6 km re-traced triangle
		// still encloses hundreds of thousands of m²; a spur encloses ~0. The
		// floor sits well below the loop area and well above spur noise.
		expect(enclosedAreaM2(result.coordinates)).toBeGreaterThan(300_000);
	});

	test('loop-poor: graph-cycle falls through to the round_trip loop', async ({
		page,
		mockRoute
	}) => {
		// Server-side, a loop-poor start makes the graph_cycle sidecar return
		// found:false (no clean cycle on the foot graph), and the handler falls
		// through to the round_trip out-and-back. The client sees a single 200
		// either way — what changes is the SHAPE. Mock the endpoint to emit the
		// round_trip circle (the fall-through result) and assert the builder still
		// renders a closed loop near target. The server-side null→round_trip
		// decision itself is unit-pinned in graph_cycle.test.ts ("falls back to
		// round_trip when graph-cycle is loop-poor").
		await page.unroute('**/api/routes/generate');
		await mockGenerateLoop(mockRoute, page);

		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
		});

		expect(result.ok).toBe(true);
		// Same ±1500 m re-trace band as the graph-cycle test above (and the TARGETS
		// circle tests) — the collapse + straight-line re-route shrinks the
		// rendered loop below the mocked perimeter.
		expect(result.totalDistanceM).toBeGreaterThan(5000 - 1500);
		expect(result.totalDistanceM).toBeLessThan(5000 + 1500);

		const first = result.coordinates[0];
		expect(first[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(first[0]).toBeCloseTo(FIELD_START.lng, 4);
		const last = result.coordinates[result.coordinates.length - 1];
		expect(last[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(last[0]).toBeCloseTo(FIELD_START.lng, 4);
		expect(result.waypoints.length).toBeLessThanOrEqual(4);
	});

	test('loop-poor shortfall: offers the achievable distance and applies it on click', async ({
		page,
		mockRoute
	}) => {
		// Simulate a road network that can't form a loop at the target: return a
		// loop ~22% short, below the ±15% accept band. The warning must carry an
		// actionable "use the achievable distance" button (not a dead-end), and
		// clicking it aligns the target to the drawn route + clears the warning.
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM * 0.78);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ coordinates, distanceM }),
			});
		});

		// Open the distance panel so the Generate button (its label carries the
		// current target) is visible to assert the applied change against.
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		const genBtn = page.getByRole('button', { name: /Generate .* loop/i });
		const targetBefore = ((await genBtn.textContent()) ?? '').trim();

		const result = await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		expect(result.ok).toBe(true);

		// Shortfall warning + the actionable button both appear.
		const banner = page.locator('.routing-error.routing-warning').first();
		await expect(banner).toBeVisible({ timeout: 5_000 });
		await expect(banner).toContainText(/shorter than/i);
		const useBtn = page.getByRole('button', { name: /instead/i });
		await expect(useBtn).toBeVisible();

		// Applying it clears the warning + action and re-targets to the
		// achievable distance (the Generate-button label changes).
		await useBtn.click();
		await expect(banner).toBeHidden();
		await expect(useBtn).toBeHidden();
		await expect(genBtn).not.toHaveText(targetBefore);
	});

	test('loop-poor 3-way choice: surfaces the best-loop-near-you option + generates it on click', async ({
		page,
		mockRoute
	}) => {
		// The durable loop-poor UX: when the server can only manage an out-and-back
		// at the target but the graph search found a larger genuinely clean loop
		// nearby, the response carries `largestLoopM`. The banner must offer all
		// three choices — generate that real loop, accept the achievable distance,
		// or try a different start — and clicking the first must re-run generation
		// at the largest-loop distance.
		const LARGEST_M = 8000;
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			// The first (5 km) request is loop-poor → a 22%-short out-and-back +
			// the 8 km largest-clean. The re-run at 8 km returns a clean loop AT
			// target (no largestLoopM), so the banner clears.
			const isLargestRun = Math.abs(body.targetDistanceM - LARGEST_M) < 1;
			const drawnM = isLargestRun ? body.targetDistanceM : body.targetDistanceM * 0.78;
			const coordinates = loopPolyline(body.start, drawnM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			const payload: Record<string, unknown> = { coordinates, distanceM };
			if (!isLargestRun) payload.largestLoopM = LARGEST_M;
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify(payload),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		const result = await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		expect(result.ok).toBe(true);

		const banner = page.locator('.routing-error.routing-warning').first();
		await expect(banner).toBeVisible({ timeout: 5_000 });
		// All three choices present.
		const bestLoopBtn = page.getByRole('button', { name: /Best loop near you/i });
		await expect(bestLoopBtn).toBeVisible();
		await expect(page.getByRole('button', { name: /instead/i })).toBeVisible();
		await expect(page.getByRole('button', { name: /different start/i })).toBeVisible();

		// Clicking "Best loop near you" re-generates at the largest-loop distance.
		await bestLoopBtn.click();
		// The re-run lands in-band (8 km loop at 8 km), so the shortfall banner clears.
		await expect(banner).toBeHidden({ timeout: 5_000 });
		// The Generate button now carries the retargeted ~8 km distance.
		const genBtn = page.getByRole('button', { name: /Generate .* (loop|route)/i });
		const label = (await genBtn.textContent()) ?? '';
		const mm = label.match(/([\d.]+)\s*(mi|km)/);
		expect(mm, `Generate label "${label}" should carry a distance`).not.toBeNull();
		const retargeted = parseFloat(mm![1]);
		const expectedDisplay = mm![2] === 'mi' ? LARGEST_M / 1609.344 : LARGEST_M / 1000;
		expect(Math.abs(retargeted - expectedDisplay)).toBeLessThan(0.3);
	});

	test('over-target shortfall: warns "longer than" + the action retargets upward', async ({
		page,
		mockRoute
	}) => {
		// Mirror of the "shorter than" shortfall, for the opposite branch:
		// a road network that overshoots. Return a loop 40% LONGER than the
		// target (well outside the ±15% accept band). The warning must read
		// "longer than" and the actionable button must retarget UP to the
		// achievable distance.
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM * 1.4);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ coordinates, distanceM }),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		const result = await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		expect(result.ok).toBe(true);
		// Sanity: the rendered loop really is over target so "longer" is correct.
		expect(result.totalDistanceM).toBeGreaterThan(5000 * 1.15);

		const banner = page.locator('.routing-error.routing-warning').first();
		await expect(banner).toBeVisible({ timeout: 5_000 });
		await expect(banner).toContainText(/longer than/i);

		const useBtn = page.getByRole('button', { name: /instead/i });
		await expect(useBtn).toBeVisible();
		await useBtn.click();
		await expect(banner).toBeHidden();
		await expect(useBtn).toBeHidden();
	});

	test('shortfall action retargets to the ACHIEVED distance (numeric, not just "changed")', async ({
		page,
		mockRoute
	}) => {
		// The existing shortfall test only asserts the Generate label
		// changed. Pin the math: after "use X instead", the new target must
		// equal the drawn route's distance (the sidebar stat) — that's the
		// entire point of the affordance. A unit/rounding bug (km vs metres,
		// mi vs km) would surface as a large mismatch here.
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM * 0.72);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ coordinates, distanceM }),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });

		// The drawn-route distance shown in the sidebar stat (user's unit).
		const statValue = page.locator('.builder-stat-value').first();
		const statLabel = page.locator('.builder-stat-label').first();
		const drawn = parseFloat((await statValue.textContent()) ?? '0');
		const unit = ((await statLabel.textContent()) ?? '').trim();

		await page.getByRole('button', { name: /instead/i }).click();

		// The Generate button label now carries the retargeted distance.
		const genBtn = page.getByRole('button', { name: /Generate .* (loop|route)/i });
		const label = (await genBtn.textContent()) ?? '';
		const m = label.match(/([\d.]+)\s*(mi|km)/);
		expect(m, `Generate label "${label}" should carry a distance`).not.toBeNull();
		const retargeted = parseFloat(m![1]);
		expect(m![2]).toBe(unit);
		// New target == drawn distance, within the 100 m quantization +
		// 1-decimal display rounding of the retarget (≈ 0.15 of either unit).
		expect(Math.abs(retargeted - drawn)).toBeLessThan(0.15);
	});

	test('dismissing the shortfall banner clears it WITHOUT changing the target', async ({
		page,
		mockRoute
	}) => {
		// The banner's X (dismiss) must drop both the warning and the
		// shortfall action, but — unlike "use X instead" — leave the
		// target untouched so the user can re-Generate at the same distance.
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM * 0.72);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ coordinates, distanceM }),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		const genBtn = page.getByRole('button', { name: /Generate .* (loop|route)/i });
		const targetBefore = ((await genBtn.textContent()) ?? '').trim();

		await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		const banner = page.locator('.routing-error.routing-warning').first();
		await expect(banner).toBeVisible({ timeout: 5_000 });

		// Dismiss via the X — NOT the "use X instead" action.
		await page.getByRole('button', { name: /dismiss/i }).click();
		await expect(banner).toBeHidden();
		await expect(page.getByRole('button', { name: /instead/i })).toBeHidden();
		// Target is unchanged.
		await expect(genBtn).toHaveText(targetBefore);
	});

	test('Generate button label switches from "loop" to "route" once an end point is set', async ({
		page,
		mockRoute,
	}) => {
		mockRoute.neverFires('**/api/routes/generate', 'the case reads the button copy and never presses it');
		// handleGenerateLoop passes the page's endPoint through to the
		// builder; the button copy must follow — "Generate X loop" with no
		// end (round-trip), "Generate X route" once a distinct end is set
		// (point-to-point). Drive page state via the dev hook.
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await expect(page.getByRole('button', { name: /Generate .* loop/i })).toBeVisible();

		await page.evaluate(() => {
			(
				window as unknown as {
					__routeBuilderPage: {
						setEndPoint: (p: { lat: number; lng: number } | null) => void;
					};
				}
			).__routeBuilderPage.setEndPoint({ lat: 37.69, lng: -77.36 });
		});

		await expect(page.getByRole('button', { name: /Generate .* route/i })).toBeVisible();
		await expect(page.getByRole('button', { name: /Generate .* loop/i })).toHaveCount(0);
	});

	test('endAt within NEAR_POINT_M of start collapses to a true loop (close == start)', async ({
		page,
	}) => {
		// ~11m offset — well within the NEAR_POINT_M=50 shortcut.
		const nearEnd = { lat: FIELD_START.lat - 0.0001, lng: FIELD_START.lng };
		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
			end: nearEnd,
		});

		expect(result.ok).toBe(true);
		const last = result.coordinates[result.coordinates.length - 1];
		// Pins exactly at start, NOT at the slightly-offset endAt.
		expect(last[1]).toBe(FIELD_START.lat);
		expect(last[0]).toBe(FIELD_START.lng);
	});

	test('sequential generates from the same start do not trample state', async ({ page }) => {
		// Reproducer for a class of bug the audit chased: a previous
		// run's waypoints/markers/polyline leaking into the next call.
		const a = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
		});
		expect(a.ok).toBe(true);
		const aDistance = a.totalDistanceM;
		const aWaypointCount = a.waypoints.length;

		const b = await generateLoopViaHook(page, {
			targetDistanceM: 10000,
			start: FIELD_START,
		});
		expect(b.ok).toBe(true);
		// Second generate produces a longer route (target doubled);
		// confirms it actually re-ran rather than returning stale.
		expect(b.totalDistanceM).toBeGreaterThan(aDistance);
		// Anchor count: same shape (≤ 4), not accumulated.
		expect(b.waypoints.length).toBeLessThanOrEqual(4);
		expect(b.waypoints.length).toBeGreaterThanOrEqual(aWaypointCount - 1); // tolerant
	});

	test('save button enables after a successful generate', async ({ page }) => {
		await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		// Provide a name so canSave's `routeName.trim().length > 0`
		// half of the gate is satisfied.
		await page.evaluate(() => {
			// The Save button is gated by both `routed` (from generate)
			// and `routeName`. Open the save modal to surface the name
			// field, fill it, then assert.
		});
		// Save button without name is disabled because the modal hasn't
		// been opened — but the in-toolbar Save Route button gates on
		// `routed` only via canSave's `routed &&`. Routed flipped true
		// when the generate awaited resolved with ok=true.
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled({
			timeout: 5_000,
		});
	});

	test('sidebar distance stat reflects the generated route distance', async ({ page }) => {
		// The sidebar's "X.XX mi/km" stat reads from coordinates via
		// emitUpdate → onupdate callback. After generate, the value
		// should match the polyline's haversine sum in the user's
		// preferred unit. Read the unit label rather than assuming km
		// — USER_A's seed is mile-mode and the spec needs to work
		// across both preferences.
		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
		});
		const statValue = page.locator('.builder-stat-value').first();
		const statLabel = page.locator('.builder-stat-label').first();
		const shown = parseFloat((await statValue.textContent()) ?? '0');
		const unit = ((await statLabel.textContent()) ?? '').trim();
		const expected =
			unit === 'mi' ? result.totalDistanceM / 1609.344 : result.totalDistanceM / 1000;
		// 5% tolerance absorbs the 2-decimal rounding in toFixed(2).
		expect(Math.abs(shown - expected)).toBeLessThan(expected * 0.05);
	});

	test('point-to-point: distant endAt keeps the polyline ending at endAt, not start', async ({
		page,
		mockRoute,
	}) => {
		// A point-to-point request is routed in-browser through OSRM, never
		// through the loop generator.
		await mockOsrmStraightLines(mockRoute, page);
		mockRoute.neverFires(
			'**/api/routes/generate',
			'a point-to-point request never reaches the loop generator',
		);
		// 5km north of start — well outside NEAR_POINT_M.
		const distantEnd = { lat: FIELD_START.lat + 0.045, lng: FIELD_START.lng };
		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
			end: distantEnd,
		});

		expect(result.ok).toBe(true);
		// First point pinned to start, last point pinned to endAt.
		const first = result.coordinates[0];
		expect(first[1]).toBeCloseTo(FIELD_START.lat, 4);
		expect(first[0]).toBeCloseTo(FIELD_START.lng, 4);
		const last = result.coordinates[result.coordinates.length - 1];
		expect(last[1]).toBeCloseTo(distantEnd.lat, 4);
		expect(last[0]).toBeCloseTo(distantEnd.lng, 4);
	});

	test('undo after a generated loop pops the closing pin AND the last interior pin', async ({
		page,
	}) => {
		// undoWaypoint has a loop-aware branch: when the popped waypoint was
		// the closing pin (≈ the start), the remaining sequence is a half-
		// loop that wouldn't route sensibly, so it pops one more. Pin that
		// two-for-one behaviour (Ctrl+Z right after Generate).
		const r = await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		expect(r.ok).toBe(true);
		const n = r.waypoints.length;
		expect(n).toBeGreaterThanOrEqual(3);

		await page.locator('.toolbar-group .btn', { hasText: 'Undo' }).click();

		const wp = await page.evaluate(
			() =>
				(
					window as unknown as {
						__routeBuilder: { getRouteData: () => { waypoints: { lat: number; lng: number }[] } };
					}
				).__routeBuilder.getRouteData().waypoints,
		);
		// First pop removes the closing pin; because it sat on the start and
		// >= 2 waypoints remain, a second pop fires → n - 2.
		expect(wp.length).toBe(n - 2);
	});

	test('out & back on a generated LOOP reverses direction without doubling the pins', async ({
		page,
	}) => {
		// outAndBack has two branches. The non-loop branch appends the
		// reversed interior (point-to-point doubles); the LOOP branch (start
		// ≈ end, the generate-loop shape) instead reverses the interior in
		// place, so the pin count is UNCHANGED. The builder.spec covers the
		// doubling branch; this pins the loop branch.
		const r = await generateLoopViaHook(page, { targetDistanceM: 5000, start: FIELD_START });
		expect(r.ok).toBe(true);
		const n = r.waypoints.length;
		expect(n).toBeGreaterThanOrEqual(3);

		await page.locator('.toolbar-group .btn', { hasText: 'Out & back' }).click();

		const wp = await page.evaluate(
			() =>
				(
					window as unknown as {
						__routeBuilder: { getRouteData: () => { waypoints: { lat: number; lng: number }[] } };
					}
				).__routeBuilder.getRouteData().waypoints,
		);
		// Reversed in place — same count, still a closed loop.
		expect(wp.length).toBe(n);
		expect(wp[wp.length - 1].lat).toBeCloseTo(wp[0].lat, 9);
		expect(wp[wp.length - 1].lng).toBeCloseTo(wp[0].lng, 9);
	});

	test('rejects invalid targetDistanceM (NaN, 0, negative, absurd)', async ({ page, mockRoute }) => {
		mockRoute.neverFires('**/api/routes/generate', 'every input is refused before the request is built');
		// Drive the public API with each invalid input and assert
		// generateLoop returns false without mutating the route.
		const cases = [Number.NaN, 0, -1000, Number.POSITIVE_INFINITY, 1_000_001];
		for (const target of cases) {
			const result = await page.evaluate(
				async ({ t, s }) => {
					const hook = (
						window as unknown as {
							__routeBuilder: {
								generateLoop: (
									t: number,
									s?: { lat: number; lng: number },
								) => Promise<boolean>;
								getRouteData: () => { coordinates: [number, number][] };
							};
						}
					).__routeBuilder;
					const ok = await hook.generateLoop(t, s);
					return { ok, len: hook.getRouteData().coordinates.length };
				},
				{ t: target, s: FIELD_START },
			);
			expect(result.ok, `target ${target} should be rejected`).toBe(false);
		}
	});

	test('rejects pre-zoom call when no start is provided', async ({ page, mockRoute }) => {
		mockRoute.neverFires('**/api/routes/generate', 'the pan-first refusal happens before the request is built');
		// generateLoop called with NO start AND zoom < 6 must refuse
		// with the pan-first message. Default map zoom on /routes/new
		// is 2 (geolocation denied in test) — well below 6.
		const result = await page.evaluate(async () => {
			const hook = (
				window as unknown as {
					__routeBuilder: { generateLoop: (t: number) => Promise<boolean> };
				}
			).__routeBuilder;
			return await hook.generateLoop(5000);
		});
		expect(result).toBe(false);
		const banner = page.locator('.routing-error').first();
		await expect(banner).toBeVisible({ timeout: 5_000 });
		await expect(banner).toContainText(/Pan to your area|pick a start/i);
	});

	test('Cancel mid-generation aborts the in-flight batch', async ({ page, mockRoute }) => {
		mockRoute.neverFires('**/api/routes/generate', REPLACED_BY_SLOW_STUB);
		// Loop generation goes to the server endpoint first; make it slow so
		// the request is in flight long enough to cancel. The post-fetch
		// routeVersion guard in generateLoopFromServer bails the moment the
		// cancel lands.
		await page.unroute('**/api/routes/generate');
		await page.route('**/api/routes/generate', async (route) => {
			await new Promise((r) => setTimeout(r, 3000));
			await route.fulfill({ status: 503, body: '{}' });
		});

		// Kick off generate (don't await — we want to cancel mid-flight).
		const generatePromise = page.evaluate(({ s }) => {
			const hook = (
				window as unknown as {
					__routeBuilder: {
						generateLoop: (
							t: number,
							s?: { lat: number; lng: number },
						) => Promise<boolean>;
					};
				}
			).__routeBuilder;
			return hook.generateLoop(5000, s);
		}, { s: FIELD_START });

		// Give the iteration a moment to enter the first OSRM await.
		await page.waitForTimeout(500);

		// Bump routeVersion via cancelGeneration().
		await page.evaluate(() => {
			(
				window as unknown as {
					__routeBuilder: { cancelGeneration: () => void };
				}
			).__routeBuilder.cancelGeneration();
		});

		const ok = await generatePromise;
		expect(ok).toBe(false);
	});

	test('Cancel restores pre-generate waypoints (no scaffolding left behind)', async ({
		page,
		mockRoute,
	}) => {
		mockRoute.neverFires('**/api/routes/generate', REPLACED_BY_SLOW_STUB);
		// Pre-state for this test: drop two manual waypoints first via
		// the test hook (calling addWaypoint), then generate. Cancel
		// mid-iteration. The restore in generateLoop's finally should
		// repopulate the two manual waypoints, NOT leave the 8
		// scaffolding pins (mostly invisible due to display:none).
		await page.unroute('**/api/routes/generate');
		await page.route('**/api/routes/generate', async (route) => {
			await new Promise((r) => setTimeout(r, 3000));
			await route.fulfill({ status: 503, body: '{}' });
		});

		// Drop two manual waypoints via the hook.
		await page.evaluate(({ a, b }) => {
			const hook = (
				window as unknown as {
					__routeBuilder: {
						addWaypoint: (p: { lat: number; lng: number }) => void;
					};
				}
			).__routeBuilder;
			hook.addWaypoint(a);
			hook.addWaypoint(b);
		}, {
			a: { lat: FIELD_START.lat, lng: FIELD_START.lng },
			b: { lat: FIELD_START.lat + 0.01, lng: FIELD_START.lng + 0.01 },
		});

		const before = await page.evaluate(() => {
			return (
				window as unknown as {
					__routeBuilder: { getRouteData: () => { waypoints: unknown[] } };
				}
			).__routeBuilder.getRouteData().waypoints.length;
		});
		expect(before).toBe(2);

		// Kick off generate (don't await — cancel mid-flight).
		const generatePromise = page.evaluate(({ s }) => {
			return (
				window as unknown as {
					__routeBuilder: {
						generateLoop: (
							t: number,
							s?: { lat: number; lng: number },
						) => Promise<boolean>;
					};
				}
			).__routeBuilder.generateLoop(5000, s);
		}, { s: FIELD_START });

		await page.waitForTimeout(500);

		// Cancel mid-batch.
		await page.evaluate(() => {
			(
				window as unknown as {
					__routeBuilder: { cancelGeneration: () => void };
				}
			).__routeBuilder.cancelGeneration();
		});

		const ok = await generatePromise;
		expect(ok).toBe(false);

		// Pre-state restored: still the two manual waypoints, not the
		// 8 scaffolding entries the iteration set.
		const after = await page.evaluate(() => {
			return (
				window as unknown as {
					__routeBuilder: { getRouteData: () => { waypoints: unknown[] } };
				}
			).__routeBuilder.getRouteData().waypoints.length;
		});
		expect(after).toBe(2);
	});

	test('Action buttons stay disabled mid-generation (Save / GPX / KML)', async ({
		page,
		mockRoute,
	}) => {
		mockRoute.neverFires('**/api/routes/generate', REPLACED_BY_SLOW_STUB);
		// While the server generate call is in flight (builderBusy=true), the
		// parent must keep Save / GPX / KML disabled so the user can't save a
		// route whose generation hasn't landed yet.
		await page.unroute('**/api/routes/generate');
		await page.route('**/api/routes/generate', async (route) => {
			await new Promise((r) => setTimeout(r, 2000));
			await route.fulfill({ status: 503, body: '{}' });
		});

		// Start generate, don't await.
		const generatePromise = page.evaluate(({ s }) => {
			return (
				window as unknown as {
					__routeBuilder: {
						generateLoop: (
							t: number,
							s?: { lat: number; lng: number },
						) => Promise<boolean>;
					};
				}
			).__routeBuilder.generateLoop(5000, s);
		}, { s: FIELD_START });

		// Wait for the busy state to land — the spinner is the most
		// reliable signal (Cancel button only lives inside the
		// distance-target panel which our hook-driven call never
		// opened).
		await expect(page.locator('.routing-indicator')).toBeVisible({ timeout: 5_000 });
		await expect(page.getByTestId('route-builder-status').locator('.routing-indicator')).toBeVisible();
		await expect(page.locator('.map-area .routing-indicator')).toHaveCount(0);

		// All action buttons should be disabled while builderBusy=true.
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeDisabled();
		await expect(page.getByRole('button', { name: 'GPX', exact: true })).toBeDisabled();
		await expect(page.getByRole('button', { name: 'KML', exact: true })).toBeDisabled();

		// Cancel via the hook (the button is hidden because the panel
		// isn't open in this flow).
		await page.evaluate(() => {
			(
				window as unknown as {
					__routeBuilder: { cancelGeneration: () => void };
				}
			).__routeBuilder.cancelGeneration();
		});
		await generatePromise;
	});

	test('hard failure: server + OSRM 503 → "Couldn\'t generate" error, no route, save disabled', async ({
		page,
		mockRoute,
	}) => {
		mockRoute.neverFires(
			'**/api/routes/generate',
			"the beforeEach stub is unrouted and replaced by this case's own 503",
		);
		// Server generation down AND the OSRM fallback also failing — the
		// builder must surface its generation-specific error, not silently
		// ship an empty route.
		await page.unroute('**/api/routes/generate');
		await page.route('**/api/routes/generate', (route) => route.fulfill({ status: 503, body: '{}' }));
		await page.route(OSRM_ROUTE, (route) =>
			route.fulfill({ status: 503, body: '{}' }),
		);

		const result = await generateLoopViaHook(page, {
			targetDistanceM: 5000,
			start: FIELD_START,
		});

		expect(result.ok).toBe(false);
		expect(result.coordinates.length).toBe(0);

		const banner = page.locator('.routing-error').first();
		await expect(banner).toBeVisible({ timeout: 10_000 });
		await expect(banner).toContainText(/Couldn't generate/i);

		await expect(page.getByRole('button', { name: /Save Route/ })).toBeDisabled();
	});

	test('the route-preference control is single-choice and sends the chosen preference', async ({
		page,
		mockRoute
	}) => {
		// The four choices are mutually exclusive on the wire, so the control is
		// a radio group rather than three checkboxes: "No preference" sends no
		// `preference` field at all, and each other choice sends exactly its own
		// token. Capture every POST body off the mock to assert the wiring.
		const requests: Array<{ preference?: string }> = [];
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
				preference?: string;
			};
			requests.push(body);
			const coordinates = loopPolyline(body.start, body.targetDistanceM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify(
					body.preference
						? { coordinates, distanceM, preferenceApplied: body.preference }
						: { coordinates, distanceM },
				),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);

		const none = page.getByTestId('route-pref-none');
		const quiet = page.getByTestId('route-pref-quiet');
		const scenic = page.getByTestId('route-pref-scenic');
		const culDeSac = page.getByTestId('route-pref-cul-de-sac');
		for (const radio of [none, quiet, scenic, culDeSac]) {
			await expect(radio).toBeVisible();
		}
		await expect(none).toBeChecked();
		await expect(quiet).not.toBeChecked();

		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const save = page.getByRole('button', { name: /Save Route/ });
		await expect(save).toBeDisabled();

		// Default: the request omits the preference field entirely. Save flipping
		// enabled is the proof the generation completed, so the absent
		// not-applied note below is a real observation and not a race.
		await generate.click();
		await expect.poll(() => requests.length).toBe(1);
		expect(requests[0].preference).toBeUndefined();
		await expect(save).toBeEnabled();
		await expect(page.getByTestId('route-pref-not-applied')).toHaveText('');

		// Each choice sends its own token, and picking one clears the last.
		const cases = [
			[quiet, 'quiet'],
			[scenic, 'scenic'],
			[culDeSac, 'cul_de_sac'],
		] as const;
		for (const [radio, token] of cases) {
			await radio.check();
			await expect(radio).toBeChecked();
			await expect(none).not.toBeChecked();
			const before = requests.length;
			await generate.click();
			await expect.poll(() => requests.length).toBe(before + 1);
			expect(requests[before].preference).toBe(token);
		}

		// Back to no preference: the field is dropped again, not left behind.
		await none.check();
		const before = requests.length;
		await generate.click();
		await expect.poll(() => requests.length).toBe(before + 1);
		expect(requests[before].preference).toBeUndefined();
	});

	test('a preference the server did not apply is reported, and an absent field counts as not applied', async ({
		page,
		mockRoute
	}) => {
		// `preferenceApplied` is additive on the 200 body: a deployment that
		// predates it sends nothing at all, which must read as "not applied"
		// rather than as a silently honoured ask.
		let echoPreference = true;
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
				preference?: string;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify(
					echoPreference && body.preference
						? { coordinates, distanceM, preferenceApplied: body.preference }
						: { coordinates, distanceM },
				),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);

		const note = page.getByTestId('route-pref-not-applied');
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const save = page.getByRole('button', { name: /Save Route/ });

		// The region is permanently mounted and only its text changes
		// (decisions § 736), so these assert on the message, not on presence.
		// Honoured: the server names the preference back, so the page says
		// nothing. Save going enabled proves the round trip finished.
		await expect(save).toBeDisabled();
		await page.getByTestId('route-pref-scenic').check();
		await generate.click();
		await expect(save).toBeEnabled();
		await expect(note).toHaveText('');

		// Same ask, a body carrying no `preferenceApplied` — the loop came back
		// without the preference and the page has to say so.
		echoPreference = false;
		await generate.click();
		await expect(note).toContainText(/without your preference/i);

		// And it clears again once an ask IS honoured: a stale note is a false
		// accusation, which is the direction of this failure that misleads.
		echoPreference = true;
		await generate.click();
		await expect(note).toHaveText('');
	});

	test('a preference the server answers with a DIFFERENT token counts as not applied', async ({
		page,
		mockRoute
	}) => {
		// The engines deploy separately from this bundle, so the body can name a
		// preference this request never carried. Agreement with the ask is what
		// the page reports — a bare echo would let a wrong answer read as a
		// honoured one.
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({ coordinates, distanceM, preferenceApplied: 'quiet' }),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-scenic').check();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled();
		await expect(page.getByTestId('route-pref-not-applied')).toContainText(
			/without your preference/i,
		);
	});

	test('quiet streets lists each busy-road crossing, and the streets the runner allowed', async ({
		page,
		mockRoute
	}) => {
		const requests: Array<{ preference?: string; allowedStreets?: string[] }> = [];
		let crossings: unknown[] = [
			{ point: [0, 0], roadName: 'High Street', roadClass: 'secondary', control: 'signal' },
			{ point: [0, 0], control: 'none_mapped' },
		];
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
				preference?: string;
				allowedStreets?: string[];
			};
			requests.push(body);
			const coordinates = loopPolyline(body.start, body.targetDistanceM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					coordinates,
					distanceM,
					preferenceApplied: body.preference,
					crossings,
					...(body.allowedStreets && {
						allowedStreetsUsed: body.allowedStreets.slice(0, 1),
						allowedStreetsNotFound: body.allowedStreets.slice(1),
					}),
				}),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);

		// The allow control belongs to quiet streets alone.
		await expect(page.getByTestId('route-allow-streets')).toHaveCount(0);
		const strict = page.getByTestId('route-pref-quiet-strict');
		await expect(page.getByText('Quiet streets', { exact: true })).toBeVisible();
		await strict.check();
		await expect(page.getByTestId('route-pref-quiet')).not.toBeChecked();
		await expect(page.getByTestId('route-allow-streets')).toBeVisible();

		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const save = page.getByRole('button', { name: /Save Route/ });
		const outcome = page.getByTestId('route-strict-outcome');

		// No street named: the field is left off the request entirely.
		await generate.click();
		await expect(save).toBeEnabled();
		expect(requests[0].preference).toBe('quiet_strict');
		expect(requests[0].allowedStreets).toBeUndefined();
		const items = page.getByTestId('route-crossings').getByRole('listitem');
		await expect(items).toHaveCount(2);
		await expect(items.nth(0)).toHaveText('High Street: traffic signal');
		await expect(items.nth(1)).toHaveText(
			'Unnamed road: no signal, stop sign or marked crossing on the map',
		);
		await expect(page.getByTestId('route-pref-not-applied')).toHaveText('');

		// Up to three streets; a blank or repeated name adds nothing.
		const input = page.getByTestId('route-allow-street-input');
		const add = page.getByTestId('route-allow-street-add');
		for (const name of ['  Main Street ', 'main street', '   ', 'Nowhere Lane', 'Oak Avenue']) {
			await input.fill(name);
			await add.click();
		}
		const allowed = page.getByTestId('route-allowed-streets').getByRole('listitem');
		await expect(allowed).toHaveCount(3);
		await expect(input).toBeDisabled();
		await page.getByRole('button', { name: 'Stop allowing Oak Avenue' }).click();
		await expect(allowed).toHaveCount(2);
		await expect(input).toBeEnabled();

		crossings = [];
		await generate.click();
		await expect.poll(() => requests.length).toBe(2);
		expect(requests[1].allowedStreets).toEqual(['Main Street', 'Nowhere Lane']);
		await expect(page.getByTestId('route-crossings-none')).toHaveText(
			'This loop does not cross a busy road.',
		);
		await expect(page.getByTestId('route-allowed-used')).toContainText('Main Street');
		await expect(page.getByTestId('route-allowed-not-found')).toContainText('Nowhere Lane');

		// Another preference sends neither the list nor shows a crossings panel.
		await page.getByTestId('route-pref-quiet').check();
		await generate.click();
		await expect.poll(() => requests.length).toBe(3);
		expect(requests[2].preference).toBe('quiet');
		expect(requests[2].allowedStreets).toBeUndefined();
		await expect(outcome).toHaveText('');
	});

	test('the crossings of a quiet loop are marked on the map with the letters of the list, by mouse and by keyboard', async ({
		page,
		mockRoute
	}) => {
		const high = { lat: FIELD_START.lat + 0.002, lng: FIELD_START.lng + 0.002 };
		const mill = { lat: FIELD_START.lat + 0.004, lng: FIELD_START.lng - 0.002 };
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					coordinates: loopPolyline(body.start, body.targetDistanceM),
					distanceM: body.targetDistanceM,
					preferenceApplied: 'quiet_strict',
					crossings: [
						{ point: [high.lng, high.lat], roadName: 'High Street', control: 'signal' },
						{ point: [mill.lng, mill.lat], roadName: 'Mill Road', control: 'marked' },
					],
				}),
			});
		});
		const centre = () =>
			page.evaluate(() =>
				(
					window as unknown as {
						__routeBuilder: { getMapCenter: () => { lat: number; lng: number } };
					}
				).__routeBuilder.getMapCenter(),
			);

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-quiet-strict').check();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();

		const marks = page.getByTestId('route-crossing-marker');
		await expect(marks).toHaveCount(2);
		await expect(marks).toHaveText(['A', 'B']);
		const markB = page.getByRole('button', { name: 'B. Mill Road: marked crossing' });
		const list = page.getByTestId('route-crossings');
		await expect(list).toHaveCSS('list-style-type', 'upper-alpha');
		const rowA = list.getByRole('button', { name: 'High Street: traffic signal' });
		const rowB = list.getByRole('button', { name: 'Mill Road: marked crossing' });

		// A line takes the map to its mark.
		await rowB.click();
		await expect(rowB).toHaveAttribute('aria-current', 'true');
		await expect.poll(async () => Math.abs((await centre()).lat - mill.lat)).toBeLessThan(0.0005);
		await expect(markB).toHaveClass(/crossing-marker-selected/);

		// A mark takes the reader to its line, and is not a new waypoint: that
		// would withdraw the list.
		await rowA.click();
		await expect.poll(async () => Math.abs((await centre()).lat - high.lat)).toBeLessThan(0.0005);
		await page.getByRole('button', { name: 'A. High Street: traffic signal' }).click();
		await expect(rowA).toBeFocused();
		await expect(list).toBeVisible();

		// The same from the keyboard; a mark out of view comes into it.
		await markB.focus();
		await expect(markB).toBeInViewport();
		await page.keyboard.press('Enter');
		await expect(rowB).toBeFocused();
		await expect(rowB).toHaveAttribute('aria-current', 'true');

		// The marks go when the list does.
		await page.evaluate((p) => {
			(
				window as unknown as {
					__routeBuilder: { addWaypoint: (p: { lat: number; lng: number }) => void };
				}
			).__routeBuilder.addWaypoint(p);
		}, { lat: FIELD_START.lat + 0.01, lng: FIELD_START.lng + 0.01 });
		await expect(list).toHaveCount(0);
		await expect(marks).toHaveCount(0);
	});

	test('editing the line withdraws the crossings list and the shorter-loop offer', async ({
		page,
		mockRoute
	}) => {
		// Both describe the line the generator drew. Once the runner changes the
		// line they would be claims about a route that is no longer on the map.
		let served = true;
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			const coordinates = loopPolyline(body.start, body.targetDistanceM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			const shorterM = 3000;
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify(
					served
						? { coordinates, distanceM, preferenceApplied: 'quiet_strict', crossings: [] }
						: {
								coordinates,
								distanceM,
								strictFallbackReason: 'distance',
								largestQuietLoop: {
									coordinates: loopPolyline(body.start, shorterM),
									distanceM: shorterM,
									shortfallM: body.targetDistanceM - shorterM,
									crossings: [],
								},
							},
				),
			});
		});
		const editLine = () =>
			page.evaluate((p) => {
				(
					window as unknown as {
						__routeBuilder: { addWaypoint: (p: { lat: number; lng: number }) => void };
					}
				).__routeBuilder.addWaypoint(p);
			}, { lat: FIELD_START.lat + 0.01, lng: FIELD_START.lng + 0.01 });

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-quiet-strict').check();
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const outcome = page.getByTestId('route-strict-outcome');

		await generate.click();
		await expect(page.getByTestId('route-crossings-none')).toBeVisible();
		await editLine();
		await expect(outcome).toHaveText('');

		served = false;
		await generate.click();
		await expect(page.getByTestId('route-shorter-quiet-loop')).toBeVisible();
		await editLine();
		await expect(page.getByTestId('route-shorter-quiet-loop')).toHaveCount(0);
		await expect(outcome).toHaveText('');

		// The same after the shorter loop is taken: its crossings go with it.
		await generate.click();
		await page.getByTestId('route-shorter-quiet-loop').click();
		await expect(page.getByTestId('route-crossings-none')).toBeVisible();
		await editLine();
		await expect(outcome).toHaveText('');
	});

	test('quiet streets that could not be kept names the rule and offers the shorter quiet loop', async ({
		page,
		mockRoute
	}) => {
		const requests: Array<{ preference?: string; targetDistanceM: number }> = [];
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
				preference?: string;
			};
			requests.push(body);
			const coordinates = loopPolyline(body.start, body.targetDistanceM);
			let distanceM = 0;
			for (let i = 1; i < coordinates.length; i++) {
				distanceM += haversineM(
					{ lng: coordinates[i - 1][0], lat: coordinates[i - 1][1] },
					{ lng: coordinates[i][0], lat: coordinates[i][1] },
				);
			}
			// The ask is too long for the quiet network: a loop comes back that
			// made no strict promise, beside a shorter one that keeps it.
			const shorterM = 3000;
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					coordinates,
					distanceM,
					strictFallbackReason: 'distance',
					quietNetworkM: 4200,
					largestQuietLoop: {
						coordinates: loopPolyline(body.start, shorterM),
						distanceM: shorterM,
						shortfallM: body.targetDistanceM - shorterM,
						crossings: [
							{ point: [0, 0], roadName: 'Mill Road', roadClass: 'tertiary', control: 'marked' },
						],
					},
				}),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-quiet-strict').check();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();

		const notKept = page.getByTestId('route-strict-not-kept');
		await expect(notKept).toContainText('No quiet-streets loop was made.');
		await expect(notKept).toContainText('No quiet-streets loop comes close to this distance.');
		await expect(notKept).toContainText('The route shown may run along busy roads.');
		await expect(page.getByTestId('route-quiet-network')).toContainText('of quiet streets');
		await expect(page.getByTestId('route-crossings')).toHaveCount(0);
		await expect(page.getByTestId('route-crossings-none')).toHaveCount(0);

		// The offered loop is drawn from the coordinates already sent: no second
		// request, and its own crossings replace the warning.
		await page.getByTestId('route-shorter-quiet-loop').click();
		await expect(notKept).toHaveCount(0);
		await expect(page.getByTestId('route-crossings').getByRole('listitem')).toHaveText([
			'Mill Road: marked crossing',
		]);
		await expect(page.getByTestId('route-crossings')).toBeFocused();
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled();
		expect(requests.length).toBe(1);
	});

	test('quiet streets the service had no loop for still draws a route, says why, and offers the shorter loop', async ({
		page,
		mockRoute
	}) => {
		// The endpoint's own 422: no loop of this length from either engine, with
		// the strict answer beside the error. The browser draws the route.
		await mockOsrmStraightLines(mockRoute, page);
		const requests: unknown[] = [];
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			requests.push(body);
			const shorterM = 3000;
			await route.fulfill({
				status: 422,
				contentType: 'application/json',
				body: JSON.stringify({
					error: 'no usable route',
					strictFallbackReason: 'crossing_cap',
					quietNetworkM: 9000,
					quietNetworkCapped: true,
					largestQuietLoop: {
						coordinates: loopPolyline(body.start, shorterM),
						distanceM: shorterM,
						shortfallM: body.targetDistanceM - shorterM,
						crossings: [],
						padding: null,
					},
				}),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-quiet-strict').check();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();

		const notKept = page.getByTestId('route-strict-not-kept');
		await expect(notKept).toContainText('No quiet-streets loop was made.');
		await expect(notKept).toContainText(
			'A loop of this distance would cross busy roads more than twice.',
		);
		await expect(notKept).toContainText('The route shown may run along busy roads.');
		await expect(page.getByTestId('route-quiet-network')).toContainText('At least');
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled();

		await page.getByTestId('route-shorter-quiet-loop').click();
		await expect(notKept).toHaveCount(0);
		await expect(page.getByTestId('route-crossings-none')).toBeVisible();
		await expect(page.getByTestId('route-strict-padded')).toHaveText(
			'This loop runs out and back along dead-end streets to make up the distance.',
		);
		expect(requests.length).toBe(1);
	});

	test('quiet streets says what it does not know: crossings, padding and the allowed streets', async ({
		page,
		mockRoute
	}) => {
		let report: Record<string, unknown> = { padding: null };
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
			};
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					coordinates: loopPolyline(body.start, body.targetDistanceM),
					distanceM: body.targetDistanceM,
					preferenceApplied: 'quiet_strict',
					...report,
				}),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-quiet-strict').check();
		await page.getByTestId('route-allow-street-input').fill('Main Street');
		await page.getByTestId('route-allow-street-add').click();
		const generate = page.getByRole('button', { name: /Generate .* loop/i });

		// No crossings list and neither allowed-streets field in the answer.
		await generate.click();
		await expect(page.getByTestId('route-crossings-unknown')).toHaveText(
			'The crossings on this loop could not be listed.',
		);
		await expect(page.getByTestId('route-crossings-none')).toHaveCount(0);
		await expect(page.getByTestId('route-strict-padded')).toHaveText(
			'This loop runs out and back along dead-end streets to make up the distance.',
		);
		await expect(page.getByTestId('route-allowed-unreported')).toHaveText(
			'The streets you allowed could not be taken into account.',
		);

		// Both lists present and empty: the street was found and not needed.
		report = { crossings: [], allowedStreetsUsed: [], allowedStreetsNotFound: [] };
		await generate.click();
		await expect(page.getByTestId('route-allowed-not-needed')).toHaveText(
			'This loop did not need the streets you allowed.',
		);
		await expect(page.getByTestId('route-allowed-unreported')).toHaveCount(0);
		await expect(page.getByTestId('route-strict-padded')).toHaveCount(0);
		await expect(page.getByTestId('route-strict-dead-ends')).toHaveCount(0);
		await expect(page.getByTestId('route-strict-run-twice')).toHaveCount(0);

		// The number of dead ends takes the place of the general sentence.
		report = { crossings: [], padding: null, turnArounds: 2, runOnceShare: 0.5, distanceM: 5000 };
		await generate.click();
		await expect(page.getByTestId('route-strict-dead-ends')).toHaveText(
			'This loop runs to the end of 2 dead-end streets and back.',
		);
		await expect(page.getByTestId('route-strict-run-twice')).toHaveText(
			/^You run (1\.25 km|1,367 yd) of street twice\.$/,
		);
		await expect(page.getByTestId('route-strict-padded')).toHaveCount(0);

		// 50 m run twice is the odd corner, so it is not mentioned.
		report = { crossings: [], turnArounds: 1, runOnceShare: 0.98, distanceM: 5000 };
		await generate.click();
		await expect(page.getByTestId('route-strict-dead-ends')).toHaveText(
			'This loop runs to the end of 1 dead-end street and back.',
		);
		await expect(page.getByTestId('route-strict-run-twice')).toHaveCount(0);
	});

	test('asking the assistant for quiet streets only sets that choice, and a start with no such loop says so', async ({
		page,
		mockRoute
	}) => {
		await mockRoute(page, '**/api/coach/route-request', async (route: Route) => {
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					constraints: {
						distanceM: 5000,
						shape: 'loop',
						surface: 'road',
						avoidHighways: true,
						preference: 'quiet_strict',
						assumptions: [],
					},
				}),
			});
		});
		const preferences: Array<string | undefined> = [];
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as {
				start: { lat: number; lng: number };
				targetDistanceM: number;
				preference?: string;
			};
			preferences.push(body.preference);
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					coordinates: loopPolyline(body.start, body.targetDistanceM),
					distanceM: body.targetDistanceM,
					strictFallbackReason: 'start_not_quiet',
				}),
			});
		});

		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await page
			.getByPlaceholder(/a flat 10k loop avoiding main roads/i)
			.fill('a 5k loop on quiet streets only, never on a busy road');
		await page.getByRole('button', { name: /^Fill$/i }).click();
		await expect(page.locator('.ai-request-applied')).toContainText('Quiet streets');
		// "Quiet streets" and "Quiet roads" read alike, so it says what was chosen.
		await expect(page.locator('.ai-request-applied')).toContainText('Never runs along a busy road.');
		await expect(page.getByTestId('route-pref-quiet-strict')).toBeChecked();
		await expect(page.getByTestId('route-allow-streets')).toBeVisible();

		await setStartViaHook(page, FIELD_START);
		await page.getByRole('button', { name: /Generate .* loop/i }).click();
		const notKept = page.getByTestId('route-strict-not-kept');
		await expect(notKept).toContainText('No quiet-streets loop was made.');
		await expect(notKept).toContainText('The route shown may run along busy roads.');
		expect(preferences).toEqual(['quiet_strict']);
	});

	test('quiet streets with a separate end point says it works for loops only, and asks nothing', async ({
		page,
		mockRoute
	}) => {
		mockRoute.neverFires(
			'**/api/routes/generate',
			'a route to a separate end point is drawn in the browser, never asked of the server',
		);
		await mockOsrmStraightLines(mockRoute, page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.evaluate(() => {
			(
				window as unknown as {
					__routeBuilderPage: { setEndPoint: (p: { lat: number; lng: number } | null) => void };
				}
			).__routeBuilderPage.setEndPoint({ lat: 37.66, lng: -77.35 });
		});
		await page.getByTestId('route-pref-quiet-strict').check();
		await page.getByRole('button', { name: /Generate .* route/i }).click();
		await expect(page.getByTestId('route-strict-not-kept')).toContainText(
			'Quiet streets works for loops only, not for a route with a separate end point.',
		);
		await expect(page.getByTestId('route-shorter-quiet-loop')).toHaveCount(0);
	});

	/** Holds every position asked for until `land` answers the oldest one. */
	async function holdLocation(page: Page) {
		await page.evaluate(() => {
			const w = window as unknown as { __asks: [PositionCallback, PositionErrorCallback | null | undefined][] };
			w.__asks = [];
			navigator.permissions.query = async () => ({ state: 'prompt' }) as PermissionStatus;
			navigator.geolocation.getCurrentPosition = (ok, err) => void w.__asks.push([ok, err]);
		});
	}

	async function land(page: Page, at: { lat: number; lng: number } | null) {
		await page.waitForFunction(() => (window as unknown as { __asks: unknown[] }).__asks.length > 0);
		await page.evaluate((point) => {
			const [ok, err] = (
				window as unknown as { __asks: [PositionCallback, PositionErrorCallback | null | undefined][] }
			).__asks.shift()!;
			if (point) {
				ok({
					coords: { latitude: point.lat, longitude: point.lng, accuracy: 10 },
					timestamp: Date.now(),
				} as GeolocationPosition);
			} else {
				err?.({ code: 2, message: 'unavailable' } as GeolocationPositionError);
			}
		}, at);
	}

	test('Generate pressed while the start is being located waits, then draws the loop from there', async ({ page }) => {
		const asked: { lat: number; lng: number }[] = [];
		page.on('request', (req) => {
			if (req.method() === 'POST' && req.url().includes('/api/routes/generate')) {
				asked.push((req.postDataJSON() as { start: { lat: number; lng: number } }).start);
			}
		});
		await holdLocation(page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await page.getByRole('button', { name: 'Use my location for start' }).click();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();

		const waiting = page.getByTestId('route-generate-waiting');
		await expect(waiting).toHaveText('Waiting for your location. The route is generated once it arrives.');
		await expect(page.getByRole('button', { name: /Cancel generating/ })).toBeVisible();
		expect(asked).toEqual([]);

		await land(page, FIELD_START);
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled({ timeout: 15_000 });
		await expect(waiting).toHaveText('');
		await expect(page.locator('.point-set').first()).toHaveText('My location');
		expect(asked).toHaveLength(1);
		expect(asked[0].lat).toBeCloseTo(FIELD_START.lat, 6);
		expect(asked[0].lng).toBeCloseTo(FIELD_START.lng, 6);
	});

	test('a waiting Generate asks for nothing when it is cancelled, the start is chosen another way or no position comes', async ({
		page,
		mockRoute,
	}) => {
		mockRoute.neverFires('**/api/routes/generate', 'every wait here ends without a generation');
		await holdLocation(page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		const locate = page.getByRole('button', { name: 'Use my location for start' });
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const waiting = page.getByTestId('route-generate-waiting');

		await locate.click();
		await generate.click();
		await expect(waiting).not.toHaveText('');
		await land(page, null);
		await expect(page.locator('.toast.toast-error')).toBeVisible();
		await expect(generate).toBeVisible();
		await expect(waiting).toHaveText('');

		await locate.click();
		await generate.click();
		await page.getByRole('button', { name: 'Pick start on map' }).click();
		await expect(generate).toBeVisible();
		await land(page, FIELD_START);
		await expect(page.locator('.point-unset').first()).toBeVisible();

		await locate.click();
		await generate.click();
		await page.getByRole('button', { name: /Cancel generating/ }).click();
		await expect(generate).toBeVisible();
		// The position is still used for the start; only the generation is off.
		await land(page, FIELD_START);
		await expect(page.locator('.point-set').first()).toHaveText('My location');
		await expect(generate).toBeVisible();
	});

	test('a waiting Generate is dropped when the runner goes on drawing, so the loop never replaces their line', async ({
		page,
		mockRoute,
	}) => {
		mockRoute.neverFires('**/api/routes/generate', 'the runner drew on, so nothing is generated');
		await holdLocation(page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await page.getByRole('button', { name: 'Use my location for start' }).click();
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		await generate.click();
		await expect(page.getByTestId('route-generate-waiting')).not.toHaveText('');

		await page.getByRole('button', { name: 'Add point' }).first().click();
		await expect(page.getByTestId('route-generate-waiting')).toHaveText('');
		await land(page, FIELD_START);
		await expect(page.locator('.point-set').first()).toHaveText('My location');
		await expect(generate).toBeVisible();
	});

	/** The generator, with every answer held until the test lets it go. */
	async function holdGenerator(mockRoute: MockRoute, page: Page) {
		await page.unroute('**/api/routes/generate');
		const asked: { start: { lat: number; lng: number }; targetDistanceM: number }[] = [];
		const answers: (() => void)[] = [];
		const dropped: string[] = [];
		page.on('requestfailed', (req) => {
			if (req.url().includes('/api/routes/generate')) dropped.push(req.failure()?.errorText ?? '');
		});
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as (typeof asked)[number];
			asked.push(body);
			await new Promise<void>((answer) => answers.push(answer));
			await route
				.fulfill({
					status: 200,
					contentType: 'application/json',
					body: JSON.stringify({
						coordinates: loopPolyline(body.start, body.targetDistanceM),
						distanceM: body.targetDistanceM,
					}),
				})
				// The page has dropped this request; there is nobody to answer.
				.catch(() => {});
		});
		return { asked, dropped, answer: (i: number) => answers[i]() };
	}

	const STOPPED = 'Stopped, because you changed what you asked for. Generate again for a new route.';
	const OTHER_START = { lat: 37.6719, lng: -77.3911 };

	function drawnLine(page: Page): Promise<[number, number][]> {
		return page.evaluate(() =>
			(
				window as unknown as {
					__routeBuilder: { getRouteData: () => { coordinates: [number, number][] } };
				}
			).__routeBuilder.getRouteData().coordinates,
		);
	}

	test('a start chosen while a loop is being generated stops it, and the next loop starts there', async ({
		page,
		mockRoute,
	}) => {
		const generator = await holdGenerator(mockRoute, page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		await generate.click();
		await expect.poll(() => generator.asked.length).toBe(1);

		await page.getByLabel('Start latitude').fill(String(OTHER_START.lat));
		await page.getByLabel('Start longitude').fill(String(OTHER_START.lng));
		await page.getByRole('button', { name: 'Set start' }).click();

		await expect(page.getByTestId('route-generate-waiting')).toHaveText(STOPPED);
		await expect(generate).toBeVisible();
		await expect.poll(() => generator.dropped).toEqual(['net::ERR_ABORTED']);
		generator.answer(0);
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeDisabled();
		expect(await drawnLine(page)).toEqual([]);

		await generate.click();
		await expect(page.getByTestId('route-generate-waiting')).toHaveText('');
		await expect.poll(() => generator.asked.length).toBe(2);
		expect(generator.asked[1].start).toEqual(OTHER_START);
		generator.answer(1);
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled({ timeout: 15_000 });
		const line = await drawnLine(page);
		expect(line[0][1]).toBeCloseTo(OTHER_START.lat, 6);
		expect(line[0][0]).toBeCloseTo(OTHER_START.lng, 6);
	});

	test('the distance, the preference and the end each stop a loop asked for without them', async ({
		page,
		mockRoute,
	}) => {
		const generator = await holdGenerator(mockRoute, page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		const generate = page.getByRole('button', { name: /Generate .* (loop|route)/ });
		const cancel = page.getByRole('button', { name: /Cancel generating/ });
		const note = page.getByTestId('route-generate-waiting');
		const changes = [
			() => page.getByRole('button', { name: '10k', exact: true }).click(),
			() => page.getByRole('radio').nth(1).check(),
			() =>
				page.evaluate((p) => {
					(
						window as unknown as {
							__routeBuilderPage: { setEndPoint: (p: { lat: number; lng: number }) => void };
						}
					).__routeBuilderPage.setEndPoint(p);
				}, OTHER_START),
		];
		for (const [i, change] of changes.entries()) {
			await generate.click();
			await expect(cancel).toBeVisible();
			await expect(note).toHaveText('');
			await expect.poll(() => generator.asked.length).toBe(i + 1);
			await change();
			await expect(note).toHaveText(STOPPED);
			await expect(generate).toBeVisible();
			generator.answer(i);
		}
		expect(await drawnLine(page)).toEqual([]);
	});

	test('Cancel frees the page at once, keeps the focus and says nothing about a change', async ({
		page,
		mockRoute,
	}) => {
		const generator = await holdGenerator(mockRoute, page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		const generate = page.getByRole('button', { name: /Generate .* loop/i });

		await generate.click();
		const cancel = page.getByRole('button', { name: /Cancel generating/ });
		await expect(cancel).toBeFocused();
		// The second click of a double click must not cancel the first.
		await cancel.dispatchEvent('click', { detail: 2 });
		await expect(cancel).toBeVisible();
		await expect.poll(() => generator.asked.length).toBe(1);

		await page.keyboard.press('Enter');
		await expect(generate).toBeFocused();
		await expect(page.locator('.routing-indicator')).toHaveCount(0);
		await expect(page.getByTestId('route-generate-waiting')).toHaveText('');

		// Pressed again at once, the new run is not ended by the old one.
		await page.keyboard.press('Enter');
		await expect.poll(() => generator.asked.length).toBe(2);
		generator.answer(0);
		await expect(cancel).toBeVisible();
		generator.answer(1);
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled({ timeout: 15_000 });
	});

	test('clearing the route while a loop is being generated keeps it cleared', async ({ page, mockRoute }) => {
		const generator = await holdGenerator(mockRoute, page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByRole('button', { name: 'Add point' }).first().click();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();
		await expect.poll(() => generator.asked.length).toBe(1);

		await page.keyboard.press('Escape');
		await expect(page.getByRole('button', { name: /Generate .* loop/i })).toBeVisible();
		generator.answer(0);
		const points = await page.evaluate(
			() =>
				(
					window as unknown as { __routeBuilder: { getRouteData: () => { waypoints: unknown[] } } }
				).__routeBuilder.getRouteData().waypoints.length,
		);
		expect(points).toBe(0);
	});

	/** Answers every ask at once, with [extra] beside a loop [drawn] times as long as asked. */
	async function answerWith(mockRoute: MockRoute, page: Page, extra: Record<string, unknown>, drawn = 1) {
		const asked: { start: { lat: number; lng: number }; targetDistanceM: number }[] = [];
		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', async (route: Route) => {
			const body = route.request().postDataJSON() as (typeof asked)[number];
			asked.push(body);
			await route.fulfill({
				status: 200,
				contentType: 'application/json',
				body: JSON.stringify({
					coordinates: loopPolyline(body.start, body.targetDistanceM * drawn),
					distanceM: body.targetDistanceM * drawn,
					...extra,
				}),
			});
		});
		return asked;
	}

	test('a shorter quiet loop on offer goes when another start is chosen', async ({ page, mockRoute }) => {
		await answerWith(mockRoute, page, {
			strictFallbackReason: 'distance',
			largestQuietLoop: {
				coordinates: loopPolyline(FIELD_START, 3000),
				distanceM: 3000,
				shortfallM: 2000,
				crossings: [],
			},
		});
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByTestId('route-pref-quiet-strict').check();
		await page.getByRole('button', { name: /Generate .* loop/i }).click();
		const offer = page.getByTestId('route-shorter-quiet-loop');
		await expect(offer).toBeVisible();
		const line = await drawnLine(page);

		await setStartViaHook(page, OTHER_START);
		await expect(offer).toHaveCount(0);
		await expect(page.getByTestId('route-strict-outcome')).toHaveText('');
		expect(await drawnLine(page)).toEqual(line);
	});

	test('the offers made for a distance go when a choice changes, and still work when taken', async ({
		page,
		mockRoute,
	}) => {
		const asked = await answerWith(mockRoute, page, { largestLoopM: 8000 }, 0.7);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const notice = page.getByTestId('route-builder-status').locator('.routing-error');
		const largest = page.getByRole('button', { name: /Best loop near you/i });

		await generate.click();
		await expect(largest).toBeVisible();
		await setStartViaHook(page, OTHER_START);
		await expect(notice).toHaveCount(0);
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled();

		await generate.click();
		await expect(largest).toBeVisible();
		await largest.click();
		await expect.poll(() => asked.length).toBe(3);
		expect(asked[2].targetDistanceM).toBe(8000);
		expect(asked[2].start).toEqual(OTHER_START);
		await expect(largest).toBeVisible();

		await page.getByRole('button', { name: /instead/i }).click();
		await expect(notice).toHaveCount(0);
		await expect(page.getByRole('button', { name: /Save Route/ })).toBeEnabled();
	});

	for (const [how, stop] of [
		['Cancel', (page: Page) => page.getByRole('button', { name: /Cancel generating/ }).click()],
		['a changed choice', (page: Page) => setStartViaHook(page, OTHER_START)],
	] as const) {
		test(`${how} puts the earlier loop back as it was, and asks no router for it`, async ({
			page,
			mockRoute,
		}) => {
			await answerWith(mockRoute, page, {
				preferenceApplied: 'quiet_strict',
				padding: null,
				crossings: [{ point: [-77.3611, 37.6519], roadName: 'Mill Road', roadClass: 'tertiary', control: 'marked' }],
			});
			await page.getByRole('button', { name: /Generate a route by distance/ }).click();
			await setStartViaHook(page, FIELD_START);
			await page.getByTestId('route-pref-quiet-strict').check();
			const generate = page.getByRole('button', { name: /Generate .* loop/i });
			await generate.click();
			const crossings = page.getByTestId('route-crossings').getByRole('listitem');
			await expect(crossings).toHaveText(['Mill Road: marked crossing']);
			const save = page.getByRole('button', { name: /Save Route/ });
			await expect(save).toBeEnabled();
			const drawn = () =>
				page.evaluate(() =>
					(
						window as unknown as { __routeBuilder: { getRouteData: () => unknown } }
					).__routeBuilder.getRouteData(),
				);
			const before = await drawn();
			const stats = await page.locator('.builder-stat-value').allTextContents();
			expect(stats.length).toBeGreaterThan(1);

			const generator = await holdGenerator(mockRoute, page);
			await generate.click();
			await expect.poll(() => generator.asked.length).toBe(1);
			await expect(crossings).toHaveCount(0);
			const lookups: string[] = [];
			page.on('request', (req) => {
				if (/\/v1\/foot\/|\/v1\/elevation/.test(req.url())) lookups.push(req.url());
			});
			await stop(page);

			await expect(generate).toBeVisible();
			await expect(crossings).toHaveText(['Mill Road: marked crossing']);
			await expect(save).toBeEnabled();
			// Longer than the wait before a changed line is routed again.
			await page.waitForTimeout(500);
			expect(await drawn()).toEqual(before);
			expect(await page.locator('.builder-stat-value').allTextContents()).toEqual(stats);
			expect(lookups).toEqual([]);
			generator.answer(0);
		});
	}

	test('a generation that fails says so and leaves the earlier loop on the map', async ({ page, mockRoute }) => {
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		await generate.click();
		const save = page.getByRole('button', { name: /Save Route/ });
		await expect(save).toBeEnabled();
		const line = await drawnLine(page);
		expect(line.length).toBeGreaterThan(2);

		await page.unroute('**/api/routes/generate');
		await mockRoute(page, '**/api/routes/generate', (route: Route) => route.fulfill({ status: 503, body: '{}' }));
		await mockRoute(page, OSRM_ROUTE, (route: Route) => route.fulfill({ status: 503, body: '{}' }));
		await generate.click();
		await expect(page.getByTestId('route-builder-alert')).not.toHaveText('', { timeout: 15_000 });
		await expect(save).toBeEnabled();
		expect(await drawnLine(page)).toEqual(line);

		// The message named the old distance.
		await page.getByRole('button', { name: '10k', exact: true }).click();
		await expect(page.getByTestId('route-builder-alert')).toHaveText('');
		await expect(save).toBeEnabled();
	});

	test('the surface only says what is saved: changing it keeps the line and the loop on its way', async ({
		page,
		mockRoute,
	}) => {
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		const generate = page.getByRole('button', { name: /Generate .* loop/i });
		const save = page.getByRole('button', { name: /Save Route/ });
		await generate.click();
		await expect(save).toBeEnabled();
		const line = await drawnLine(page);
		const trail = page.locator('.mode-btn', { hasText: 'Trail' });
		const road = page.locator('.mode-btn', { hasText: 'Road' });

		await trail.click();
		await expect(trail).toHaveClass(/active/);
		expect(await drawnLine(page)).toEqual(line);
		await expect(save).toBeEnabled();

		const generator = await holdGenerator(mockRoute, page);
		await page.getByRole('button', { name: '10k', exact: true }).click();
		await generate.click();
		await expect.poll(() => generator.asked.length).toBe(1);
		await road.click();
		await expect(road).toHaveClass(/active/);
		await expect(page.getByTestId('route-generate-waiting')).toHaveText('');
		expect(await drawnLine(page)).toEqual(line);
		generator.answer(0);
		await expect(save).toBeEnabled({ timeout: 15_000 });
		expect(await drawnLine(page)).not.toEqual(line);
		expect(generator.dropped).toEqual([]);
	});

	test('the note about a stopped generation is read out when the distance panel was closed', async ({
		page,
		mockRoute,
	}) => {
		const generator = await holdGenerator(mockRoute, page);
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();
		await setStartViaHook(page, FIELD_START);
		await page.getByRole('button', { name: /Generate .* loop/i }).click();
		await expect.poll(() => generator.asked.length).toBe(1);
		await page.getByRole('button', { name: /Hide distance/i }).click();
		await expect(page.locator('.target-panel')).toHaveCount(0);

		const region = await page.getByTestId('route-generate-waiting').elementHandle({ timeout: 5_000 });
		await setStartViaHook(page, OTHER_START);
		await expect(page.getByTestId('route-generate-waiting')).toHaveText(STOPPED);
		// The region that was already on the page, not a new one born with text.
		expect(await region!.evaluate((el) => el.isConnected && el.textContent!.trim())).toBe(STOPPED);
		await expect(page.locator('.target-panel')).toBeVisible();
		generator.answer(0);
	});

	test('keyboard coordinate entry sets the start point without a map tap (WCAG 2.1.1)', async ({
		page,
		mockRoute
	}) => {
		mockRoute.neverFires('**/api/routes/generate', 'setting a start point asks the generator for nothing');
		// audit-findings 2026-05-30 High [accessibility]: picking a start
		// was pointer-only. A keyboard user types lat/lng + Set start.
		await page.getByRole('button', { name: /Generate a route by distance/ }).click();

		await page.getByLabel('Start latitude').fill(String(FIELD_START.lat));
		await page.getByLabel('Start longitude').fill(String(FIELD_START.lng));
		await page.getByRole('button', { name: 'Set start' }).click();

		// The start label now reflects the typed coordinate (no map click).
		await expect(page.locator('.point-set').first()).toContainText('37.6519, -77.3611');

		// Invalid input surfaces an accessible error instead of setting a point.
		await page.getByLabel('End latitude').fill('999');
		await page.getByLabel('End longitude').fill('0');
		await page.getByRole('button', { name: 'Set end' }).click();
		await expect(page.locator('.coord-error[role="alert"]')).toBeVisible();
	});
});
