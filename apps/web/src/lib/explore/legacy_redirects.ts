// The map pages Explore replaced (issue #1558), and where each now opens:
// Explore with the layers and facets that page showed. Pages that are indexed
// or are lists stay: the `/segments` catalogue (in the sitemap), the parks
// list (`/parks?view=list`), the region, park, course and route pages.
//
// Read by page loads, which must not reach the message catalogues
// (area_catalogues.test.ts), so the URLs are spelled out here rather than
// built by map_browse.ts's browseHref; legacy_redirects.test.ts pins that
// they are the URLs browseHref writes.

/** Routes' Explore view, for links that used to name `/routes?tab=explore`. */
export const EXPLORE_ROUTES = '/explore?show=routes';

/**
 * Explore as the Routes tab's own views (issue #1642): `under=routes` keeps
 * the run surface's header and tabs above the list and the map on a wide
 * screen, so Mine is one click away and Routes and Segments are one page.
 */
export const UNDER_ROUTES = 'under=routes';
export const ROUTES_TAB_EXPLORE_ROUTES = `/explore?show=routes&${UNDER_ROUTES}`;
export const ROUTES_TAB_EXPLORE_SEGMENTS = `/explore?show=segments&${UNDER_ROUTES}`;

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
			if (tab === 'explore') return carry(EXPLORE_ROUTES, params);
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
