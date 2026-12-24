// How search engines may treat every page route in `src/routes`.
//
// One table, keyed on the SvelteKit route id, so a new page has to be placed
// before CI passes: `route_registry.test.ts` reads the route tree and fails on
// a route this table does not name, and on an entry whose route is gone. The
// sitemap's fixed pages are read from the `indexed` rows (sitemap.ts), and the
// robots test proves every `disallowed` row is covered by a Disallow line while
// no `indexed` or `share` row is. Before this table the sitemap's fixed list
// was kept by hand and listed the signed-in /feed, and robots.txt left /admin,
// /messages, /gym and /live open (decisions § 2896).

export type SitemapFreq = 'daily' | 'weekly' | 'monthly';

export type RouteSeo =
	/** In the sitemap's `pages` child. A route with params names the source that enumerates it. */
	| { kind: 'indexed'; changefreq: SitemapFreq; priority: number; enumeratedBy?: 'learn' | 'landing' }
	/** A Lambda-rendered share page. Listed from the database, or deliberately not, per `listed`. */
	| { kind: 'share'; listed: boolean; reason: string }
	/** Reachable and crawlable, but not listed: a redirect, a canonical to a share twin, or thin. */
	| { kind: 'unlisted'; reason: string }
	/** Signed-in, personal or transient: robots.txt must disallow it. */
	| { kind: 'disallowed'; reason: string };

const signedIn: RouteSeo = { kind: 'disallowed', reason: 'signed-in surface' };
const emailLink: RouteSeo = { kind: 'disallowed', reason: 'one-time link from an email or invite' };

export const ROUTE_SEO: Readonly<Record<string, RouteSeo>> = {
	'/': { kind: 'indexed', changefreq: 'weekly', priority: 1.0 },
	'/explore': { kind: 'indexed', changefreq: 'daily', priority: 0.6 },
	'/segments': { kind: 'indexed', changefreq: 'weekly', priority: 0.6 },
	'/compare': { kind: 'indexed', changefreq: 'monthly', priority: 0.6 },
	'/guided': { kind: 'indexed', changefreq: 'monthly', priority: 0.5 },
	'/learn': { kind: 'indexed', changefreq: 'weekly', priority: 0.8, enumeratedBy: 'learn' },
	'/learn/[slug]': { kind: 'indexed', changefreq: 'monthly', priority: 0.7, enumeratedBy: 'learn' },
	'/learn/category/[category]': { kind: 'indexed', changefreq: 'weekly', priority: 0.6, enumeratedBy: 'learn' },
	'/running/[slug]': { kind: 'indexed', changefreq: 'monthly', priority: 0.7, enumeratedBy: 'landing' },
	'/privacy': { kind: 'indexed', changefreq: 'monthly', priority: 0.3 },
	'/terms': { kind: 'indexed', changefreq: 'monthly', priority: 0.3 },
	'/cookie-notice': { kind: 'indexed', changefreq: 'monthly', priority: 0.2 },
	'/health-data-notice': { kind: 'indexed', changefreq: 'monthly', priority: 0.2 },

	'/share/run/[id]': { kind: 'share', listed: true, reason: 'public runs' },
	'/share/route/[id]': { kind: 'share', listed: true, reason: 'public routes' },
	'/share/event/[id]': { kind: 'share', listed: true, reason: 'public club events; a posted group run is noindex and unlisted while unverified' },
	'/share/event/[id]/results': { kind: 'share', listed: false, reason: 'names finishers; reached from the event page' },
	'/share/club/[slug]': { kind: 'share', listed: true, reason: 'public clubs' },
	'/share/race/[id]': { kind: 'share', listed: true, reason: 'race calendar' },
	'/share/course/[region]/[park]/[course]': { kind: 'share', listed: true, reason: 'park courses' },
	'/share/profile/[id]': { kind: 'share', listed: false, reason: 'no crawlable directory of people' },
	'/share/session/[id]': { kind: 'share', listed: false, reason: 'no crawlable training-log directory' },
	'/share/workout/[id]': { kind: 'share', listed: false, reason: 'no crawlable training-log directory' },
	'/share/plan/[id]': { kind: 'share', listed: false, reason: 'behind the default-off public_plan_share gate' },
	'/share/challenge/[id]': { kind: 'share', listed: false, reason: 'no directory of who runs with whom (decisions § 2261)' },
	'/share/badge/[id]': { kind: 'share', listed: false, reason: 'a runner’s own badge; link-discoverable' },
	'/recap/share/[id]': { kind: 'share', listed: false, reason: 'a runner’s own recap; link-discoverable' },

	'/login': { kind: 'unlisted', reason: 'sign-in form' },
	'/delete-account': { kind: 'unlisted', reason: 'the Play Console delete-account URL; must stay reachable' },
	'/guided/[id]': { kind: 'unlisted', reason: 'CSR detail of the listed /guided index' },
	'/fundraisers/[id]': { kind: 'unlisted', reason: 'a person’s fundraiser; link-discoverable, not enumerated' },
	'/parks': { kind: 'unlisted', reason: 'redirects to /explore unless ?view=list' },
	'/collections': { kind: 'unlisted', reason: 'CSR; not in the sitemap yet (seo.md)' },
	'/collections/[slug]': { kind: 'unlisted', reason: 'CSR; not in the sitemap yet (seo.md)' },
	'/parks/[region]/[park]': { kind: 'unlisted', reason: 'CSR; not in the sitemap yet (seo.md)' },
	'/parks/[region]/[park]/[course]': { kind: 'unlisted', reason: 'canonical is its /share/course twin' },
	'/recap/[year]': { kind: 'unlisted', reason: 'personal; loads data only signed in' },
	'/recap/[year]/[month]': { kind: 'unlisted', reason: 'personal; loads data only signed in' },

	'/admin/club-verification': signedIn,
	'/admin/earnings': signedIn,
	'/admin/home-metrics': signedIn,
	'/admin/park-alerts': signedIn,
	'/admin/park-alerts/activity': signedIn,
	'/admin/reports': signedIn,
	'/admin/signal-quality': signedIn,
	'/auth/callback': emailLink,
	'/auth/confirm-age': signedIn,
	'/auth/reset': emailLink,
	'/challenges': signedIn,
	'/challenges/[id]': signedIn,
	'/challenges/join/[token]': emailLink,
	'/challenges/new': signedIn,
	'/clubs': signedIn,
	'/clubs/new': signedIn,
	'/clubs/join/[token]': emailLink,
	'/clubs/[slug]': { kind: 'disallowed', reason: 'shell only; its /share/club twin is the indexed page' },
	'/clubs/[slug]/events/[id]': { kind: 'disallowed', reason: 'shell only; its /share/event twin is the indexed page' },
	'/clubs/[slug]/events/[id]/board': signedIn,
	'/clubs/[slug]/events/new': signedIn,
	'/club-verification/confirm': emailLink,
	'/coach': signedIn,
	'/coaching': signedIn,
	'/coaching/accept/[token]': emailLink,
	'/coaching/athletes/[id]': signedIn,
	'/course-alerts/[id]': signedIn,
	'/dashboard': signedIn,
	'/dashboard/period/[type]/[date]': signedIn,
	'/dashboard/progress': signedIn,
	'/disputes': signedIn,
	'/events/[id]': { kind: 'disallowed', reason: 'forwards to the club event page; a posted group run renders here, its /share/event twin noindex' },
	'/feed': signedIn,
	'/follow-requests': signedIn,
	'/group-runs/new': signedIn,
	'/gym': signedIn,
	'/gym/exercise': signedIn,
	'/gym/[id]': signedIn,
	'/gym/records': signedIn,
	'/gym/routines': signedIn,
	'/gym/routines/[id]': signedIn,
	'/gym/routines/[id]/edit': signedIn,
	'/gym/routines/library': signedIn,
	'/gym/routines/library/[id]': signedIn,
	'/gym/routines/new': signedIn,
	'/gym/session/[routineId]': signedIn,
	'/help': { kind: 'disallowed', reason: 'signed-in help centre (decisions § 1866)' },
	'/help/[id]': { kind: 'disallowed', reason: 'signed-in help centre (decisions § 1866)' },
	'/help/search': { kind: 'disallowed', reason: 'signed-in help centre (decisions § 1866)' },
	'/history': signedIn,
	'/live/event/[id]/[instance]': { kind: 'disallowed', reason: 'a live position; transient' },
	'/live/[id]': { kind: 'disallowed', reason: 'a live position; transient' },
	'/live/overlay': { kind: 'disallowed', reason: 'stream overlay' },
	'/messages/coach': signedIn,
	'/messages/group/[id]': signedIn,
	'/messages/[[id]]': signedIn,
	'/notifications': signedIn,
	'/nutrition': signedIn,
	'/nutrition/[date]/[slot]': signedIn,
	'/nutrition/fuel': { kind: 'disallowed', reason: 'a Coach hand-off, noindex' },
	'/nutrition/log': signedIn,
	'/nutrition/plans/[id]': signedIn,
	'/nutrition/plans/new': signedIn,
	'/nutrition/targets': signedIn,
	'/oauth/consent': { kind: 'disallowed', reason: 'a one-time OAuth consent request (decisions § 3032)' },
	'/onboarding': signedIn,
	'/plans': signedIn,
	'/plans/[id]': signedIn,
	'/plans/[id]/workouts/[wid]': signedIn,
	'/plans/library': signedIn,
	'/plans/library/[id]': signedIn,
	'/plans/new': signedIn,
	'/plans/season': signedIn,
	'/races': signedIn,
	'/races/course-suggestions': signedIn,
	'/races/[id]': { kind: 'disallowed', reason: 'signed-in; its /share/race twin is the indexed page' },
	'/routes': signedIn,
	'/routes/heatmap': signedIn,
	'/routes/[id]': { kind: 'disallowed', reason: 'signed-in; its /share/route twin is the indexed page' },
	'/routes/[id]/roadbook': signedIn,
	'/routes/new': signedIn,
	'/runs': signedIn,
	'/runs/heatmap': signedIn,
	'/runs/[id]': { kind: 'disallowed', reason: 'signed-in; its /share/run twin is the indexed page' },
	'/runs/new': signedIn,
	'/safety/confirm': emailLink,
	'/segments/[id]': { kind: 'disallowed', reason: 'a leaderboard of named runners (decisions § 677)' },
	'/sessions': signedIn,
	'/sessions/[id]': signedIn,
	'/settings': signedIn,
	'/settings/account': signedIn,
	'/settings/account/data': signedIn,
	'/settings/account/deleted': signedIn,
	'/settings/account/waiting': signedIn,
	'/settings/body': signedIn,
	'/settings/devices': signedIn,
	'/settings/display': signedIn,
	'/settings/gear': signedIn,
	'/settings/integrations': signedIn,
	'/settings/licenses': signedIn,
	'/settings/notifications': signedIn,
	'/settings/payouts': signedIn,
	'/settings/preferences': signedIn,
	'/settings/privacy': signedIn,
	'/settings/recording': signedIn,
	'/settings/safety': signedIn,
	'/settings/shares': signedIn,
	'/settings/training': signedIn,
	'/settings/upgrade': signedIn,
	'/social': signedIn,
	'/u/[id]': { kind: 'disallowed', reason: 'no crawlable directory of people' },
};

/// The fixed, param-less pages the sitemap lists, in table order.
export function indexedStaticRoutes(): { path: string; changefreq: SitemapFreq; priority: number }[] {
	const out: { path: string; changefreq: SitemapFreq; priority: number }[] = [];
	for (const [path, seo] of Object.entries(ROUTE_SEO)) {
		if (seo.kind === 'indexed' && !seo.enumeratedBy) {
			out.push({ path, changefreq: seo.changefreq, priority: seo.priority });
		}
	}
	return out;
}
