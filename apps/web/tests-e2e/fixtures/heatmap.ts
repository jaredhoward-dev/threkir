import type { Page } from '@playwright/test';

/**
 * The only way an e2e spec moves the Explore map's camera (`/explore`, which
 * took over `/routes/heatmap`, `/runs/heatmap` and the routes explorer in
 * issue #1558).
 *
 * A spec that sleeps a fixed time and then moves the camera races the page:
 * the view read after a move is debounced and then awaits the bbox RPCs, so
 * reading pins or counts on `moveend` reads the previous view's data. Issue
 * #1196 was this race on the old heatmap, where the click landed on a cluster
 * at the page's own framing zoom instead of the target. These helpers open
 * the map on a remembered camera (so the page never frames itself under the
 * spec), wait for the view read each move owes, and only then hand back.
 * `heatmap_camera_guard.test.ts` keeps every spec on them.
 */

/** Explore's MapLibre layer ids for the pins drawn over the canvas. */
export type ExploreLayer =
	| 'explore-routes-pin'
	| 'explore-routes-cluster'
	| 'explore-races-pin'
	| 'explore-segments-pin'
	| 'explore-clubs-pin';

/** Explore's remembered camera (`ParksMap`'s `memoryKey`), "lat,lng,zoom". */
export const EXPLORE_VIEW_KEY = 'explore_map_last_view';

type MapHandle = {
	jumpTo: (o: { center: [number, number]; zoom: number }) => void;
	project: (lngLat: [number, number]) => { x: number; y: number };
	getContainer: () => HTMLElement;
	loaded: () => boolean;
	isMoving: () => boolean;
	queryRenderedFeatures: (
		point: [number, number],
		opts?: { layers?: string[] },
	) => Array<{ properties?: { id?: string }; geometry: { coordinates: unknown } }>;
};
type ExploreHooks = { __exploreMap?: MapHandle; __exploreSettled?: () => boolean };

const VIEW_READ =
	/\/rest\/v1\/rpc\/(discoverable_routes_in_bbox|upcoming_races_in_bbox|heatmap_points_in_bbox|clubs_in_bbox)\b/;

/**
 * Whether the layers an Explore URL shows read anything per view. Park
 * courses and Segments are catalogues read once; "Where you've run" reads the
 * runner's own runs, not the view.
 */
function readsTheView(url: string): boolean {
	const params = new URL(url, 'http://e2e.invalid').searchParams;
	const show = params.get('show');
	const on = show === null ? ['routes', 'parks'] : show.split(',').map((s) => s.trim());
	if (on.includes('routes') || on.includes('races')) return true;
	if (!on.includes('heat')) return false;
	return params.get('heat') !== 'mine' || params.get('clubs') === '1';
}

function viewRead(page: Page, url: string): Promise<unknown> {
	if (!readsTheView(url)) return Promise.resolve();
	return page.waitForResponse((r) => VIEW_READ.test(r.url()), { timeout: 15_000 });
}

/** Wait until the map is loaded and still, and no read is in flight. */
export async function waitForExploreSettled(page: Page) {
	await page.waitForFunction(
		() => {
			const w = window as unknown as ExploreHooks;
			const m = w.__exploreMap;
			return !!m && !!w.__exploreSettled?.() && m.loaded() && !m.isMoving();
		},
		undefined,
		{ timeout: 15_000 },
	);
}

/**
 * Open `url` (an `/explore` URL) with the camera at `center` (lng, lat) and
 * `zoom`, and wait until the first view read has landed. The camera is the
 * map's remembered view, so the page opens there and never frames itself.
 * The remembered view is set on every load of this page, a reload included.
 */
export async function openExploreAt(page: Page, url: string, center: [number, number], zoom: number) {
	await page.addInitScript(
		([key, value]) => localStorage.setItem(key, value),
		[EXPLORE_VIEW_KEY, `${center[1]},${center[0]},${zoom}`] as const,
	);
	const read = viewRead(page, url);
	await page.goto(url);
	await read;
	await waitForExploreSettled(page);
}

/**
 * Jump the camera to `center` once the page is settled, then wait until that
 * move's own view read has landed (a camera already there is left alone). `jumpTo`, not an animated move: there is
 * nothing to watch, and an animation is one more thing for the next action to
 * race.
 */
export async function jumpAndSettle(page: Page, center: [number, number], zoom: number) {
	await waitForExploreSettled(page);
	const there = await page.evaluate(
		([lng, lat, z]) => {
			const m = (window as unknown as { __exploreMap: { getCenter: () => { lng: number; lat: number }; getZoom: () => number } })
				.__exploreMap;
			const c = m.getCenter();
			return Math.abs(c.lng - lng) < 1e-6 && Math.abs(c.lat - lat) < 1e-6 && Math.abs(m.getZoom() - z) < 1e-6;
		},
		[center[0], center[1], zoom] as const,
	);
	// Already there (opened on this camera): no move, so no read is owed.
	if (there) return;
	const read = viewRead(page, page.url());
	await page.evaluate(
		([lng, lat, z]) => {
			(window as unknown as ExploreHooks).__exploreMap!.jumpTo({ center: [lng, lat], zoom: z });
		},
		[center[0], center[1], zoom] as const,
	);
	await read;
	await waitForExploreSettled(page);
}

/**
 * Put the camera on `target` at `zoom` and return its viewport pixel once a
 * feature of `layer` is rendered exactly there, on the settled camera. The
 * caller drives a real pointer event at it: Explore's click handler reads the
 * features under the pointer, which a synthetic event does not reach.
 * `single` additionally requires exactly one feature id under the point, for
 * a click that must open one card rather than the "Which one?" list.
 */
export async function settleOnFeature(
	page: Page,
	target: [number, number],
	zoom: number,
	layer: ExploreLayer,
	{ single = false }: { single?: boolean } = {},
) {
	await jumpAndSettle(page, target, zoom);
	const handle = await page.waitForFunction(
		({ lng, lat, layer, single }) => {
			const w = window as unknown as ExploreHooks;
			const m = w.__exploreMap;
			if (!m || !w.__exploreSettled?.() || !m.loaded() || m.isMoving()) return null;
			const pt = m.project([lng, lat]);
			const hits = m.queryRenderedFeatures([pt.x, pt.y], { layers: [layer] });
			const onTarget = hits.some((h) => {
				const [x, y] = h.geometry.coordinates as [number, number];
				return Math.abs(x - lng) < 1e-4 && Math.abs(y - lat) < 1e-4;
			});
			if (!onTarget) return null;
			if (single && new Set(hits.map((h) => h.properties?.id)).size !== 1) return null;
			const rect = m.getContainer().getBoundingClientRect();
			return { x: rect.left + pt.x, y: rect.top + pt.y };
		},
		{ lng: target[0], lat: target[1], layer, single },
		{ timeout: 15_000 },
	);
	return (await handle.jsonValue()) as { x: number; y: number };
}
