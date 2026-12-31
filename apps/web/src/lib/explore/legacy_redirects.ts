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

export type RouteBackTarget = 'mine' | 'explore';
/** The page the back link lands on, which is what it says after the arrow. */
export type RouteBackPlace = 'routes' | 'explore';
export interface RouteBack {
	href: string;
	target: RouteBackTarget;
	place: RouteBackPlace;
}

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
 * Where a route page's back link goes. `from` and `under` are read as an
 * allow-list and never copied into the link: every result is one of three
 * fixed paths. The referrer covers a route opened from Explore by a link
 * that carries no `from`, and counts only from this origin. Explore under the
 * Routes tab is the Routes page, so that is its `place`.
 */
export function routeBackLink(
	params: { get(name: string): string | null },
	referrer: string,
	origin: string,
): RouteBack {
	let under: string | null = null;
	if (params.get('from') === 'explore') {
		under = params.get('under');
	} else {
		const ref = sameOriginReferrer(referrer, origin);
		if (ref === null || ref.pathname !== '/explore') return { href: '/routes', target: 'mine', place: 'routes' };
		under = ref.searchParams.get('under');
	}
	return under === 'routes'
		? { href: ROUTES_TAB_EXPLORE_ROUTES, target: 'explore', place: 'routes' }
		: { href: EXPLORE_ROUTES, target: 'explore', place: 'explore' };
}

/**
 * Whether a click on the back link can go back in history instead of
 * navigating, which keeps the search, filters and open card a fresh visit to
 * `back.href` drops. True only when the history entry behind the route page
 * is the Explore view the link names: `departure` is the in-app address the
 * reader left to open the route (`nav_departure.ts`), path plus search. The
 * referrer is never asked, and the link's own href is unchanged.
 */
export function routeBackPops(back: RouteBack, departure: string | null | undefined): boolean {
	if (back.target !== 'explore' || !departure || !departure.startsWith('/') || departure.startsWith('//')) return false;
	let left: URL;
	try {
		left = new URL(departure, 'https://app.invalid');
	} catch {
		return false;
	}
	if (left.origin !== 'https://app.invalid' || left.pathname !== '/explore') return false;
	return (left.searchParams.get('under') === 'routes') === (back.href === ROUTES_TAB_EXPLORE_ROUTES);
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
