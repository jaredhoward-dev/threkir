// The map pages Explore replaced (issue #1558), and where each now opens:
// Explore with the layers and facets that page showed. Pages that are indexed
// or are lists stay: the `/segments` catalogue (in the sitemap), the parks
// list (`/parks?view=list`), the region, park, course and route pages.
//
// Read by page loads, which must not reach the message catalogues
// (area_catalogues.test.ts), so the URLs are spelled out here rather than
// built by map_browse.ts's browseHref; legacy_redirects.test.ts pins that
// they are the URLs browseHref writes.

/** Explore with Routes on, opened as itself (the sidebar, a Learn page). */
export const EXPLORE_ROUTES = '/explore?show=routes';

/**
 * Explore as the Routes tab's own views (issue #1642): `under=routes` keeps
 * the run surface's header and tabs above the list and the map on a wide
 * screen, so Mine is one click away and Routes and Segments are one page.
 */
export const UNDER_ROUTES = 'under=routes';
export const ROUTES_TAB_EXPLORE_ROUTES = `/explore?show=routes&${UNDER_ROUTES}`;
export const ROUTES_TAB_EXPLORE_SEGMENTS = `/explore?show=segments&${UNDER_ROUTES}`;

/**
 * A route page opened from Explore. `from=explore` says where the reader came
 * from; `under=routes` is added only when that Explore was the Routes tab's
 * view, so the route page can name the same page browser Back returns to.
 */
export function routeHrefFromExplore(routeId: string, exploreParams: { get(name: string): string | null }): string {
	const href = `/routes/${routeId}?from=explore`;
	return exploreParams.get('under') === 'routes' ? `${href}&${UNDER_ROUTES}` : href;
}

/** What the back link says after the arrow: the page it lands on, or plain Back. */
export type RouteBackPlace = 'routes' | 'explore' | 'previous';
export const ROUTE_BACK_KEY = {
	routes: 'routeDetail.backRoutes',
	explore: 'routeDetail.backExplore',
	previous: 'common.back',
} as const satisfies Record<RouteBackPlace, string>;

function sameOriginReferrer(referrer: string, origin: string): URL | null {
	if (!referrer) return null;
	try {
		const url = new URL(referrer);
		return url.origin === origin ? url : null;
	} catch {
		return null;
	}
}

/**
 * Where a route page's back link goes when the app has no record of the page
 * before it: a cold open, a new tab, a shared link. `from` and `under` are
 * read as an allow-list and never copied into the link: every result is one
 * of three fixed paths. The referrer covers a new tab opened by a link that
 * carries no `from`, and counts only from this origin. A reader who came from
 * a page in the app gets that page instead (`referrer_back.svelte.ts`).
 */
export function routeBackLink(
	params: { get(name: string): string | null },
	referrer: string,
	origin: string,
): string {
	let under: string | null = null;
	if (params.get('from') === 'explore') {
		under = params.get('under');
	} else {
		const ref = sameOriginReferrer(referrer, origin);
		if (ref === null || ref.pathname !== '/explore') return '/routes';
		under = ref.searchParams.get('under');
	}
	return under === 'routes' ? ROUTES_TAB_EXPLORE_ROUTES : EXPLORE_ROUTES;
}

/**
 * The name of the page an in-app `href` lands on. Explore under the Routes
 * tab is the Routes page, header and tabs, whichever of its views is open.
 */
export function routeBackPlace(href: string): RouteBackPlace {
	const [path, search = ''] = href.split('?');
	if (path === '/routes') return 'routes';
	if (path !== '/explore') return 'previous';
	return new URLSearchParams(search).get('under') === 'routes' ? 'routes' : 'explore';
}

/** The popular-routes heatmap: route pins, races, the heat and club pins. */
export const POPULAR_ROUTES = '/explore?show=routes%2Craces%2Cheat&clubs=1';

/** The runner's own heatmap: Heat as where you've run. */
export const WHERE_YOU_RAN = '/explore?show=heat&heat=mine';

function carry(base: string, from: URLSearchParams): string {
	const p = new URLSearchParams(base.slice(base.indexOf('?') + 1));
	const q = from.get('q')?.trim();
	if (q) p.set('q', q);
	if (from.get('view') === 'list') p.set('view', 'list');
	return `/explore?${p.toString()}`;
}

/** The Explore URL an old map page's URL now opens, or null when it stays. */
export function legacyMapRedirect(pathname: string, params: URLSearchParams): string | null {
	switch (pathname) {
		case '/routes': {
			const tab = params.get('tab');
			if (tab === 'explore') return carry(ROUTES_TAB_EXPLORE_ROUTES, params);
			if (tab === 'heatmap') return POPULAR_ROUTES;
			return null;
		}
		case '/routes/heatmap':
			return POPULAR_ROUTES;
		case '/runs/heatmap':
			return WHERE_YOU_RAN;
		case '/parks':
			return params.get('view') === 'list' ? null : carry('/explore?show=parks', params);
		default:
			return null;
	}
}
