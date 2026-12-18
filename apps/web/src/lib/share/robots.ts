/// The body of the prerendered /robots.txt (`src/routes/robots.txt/+server.ts`).
///
/// It is built rather than served from `static/` because the `Sitemap:` line
/// must be an absolute URL (RFC 9309 § 2.4, sitemaps.org § "Specifying the
/// Sitemap location in your robots.txt file"), and the origin is
/// `PUBLIC_SITE_URL` folded through `siteOrigin` — the same base every
/// sitemap `<loc>` is built on, so robots.txt and the sitemap cannot name two
/// different hosts.

import { normaliseBase } from './sitemap';

/// Paths every crawler is kept out of. The authenticated surfaces bounce an
/// anonymous visitor to /login, so disallowing them costs nothing and trims
/// crawl budget. /help and /nutrition are readable signed out (in-app help; the
/// fuelling planner a Coach hands off to) but carry `noindex`; the indexable
/// guides are /learn.
// Prefixes, so one line covers a section. `route_registry.test.ts` proves the
// list against the route tree both ways: every `disallowed` route falls under
// a line, and no `indexed` page or listed share page does. `/segments/` and
// `/u/` keep their slash because `/segments` is an indexed page and `/u`
// would also match any future `/u…` section.
export const ROBOTS_DISALLOW = [
	'/admin',
	'/api/',
	'/auth',
	'/challenges',
	'/club-verification',
	'/clubs',
	'/coach',
	'/course-alerts',
	'/dashboard',
	'/disputes',
	'/events',
	'/feed',
	'/follow-requests',
	'/group-runs',
	'/gym',
	'/help',
	'/history',
	'/live',
	'/messages',
	'/notifications',
	'/nutrition',
	'/oauth',
	'/onboarding',
	'/plans',
	'/races',
	'/routes',
	'/runs',
	'/safety',
	'/segments/',
	'/sessions',
	'/settings',
	'/social',
	'/u/',
] as const;

export function buildRobotsTxt(origin: string): string {
	const lines = [
		'User-agent: *',
		'Allow: /',
		...ROBOTS_DISALLOW.map((path) => `Disallow: ${path}`),
		'',
		`Sitemap: ${normaliseBase(origin)}/sitemap.xml`,
	];
	return lines.join('\n') + '\n';
}

export const ROBOTS_HEADERS = {
	'content-type': 'text/plain; charset=utf-8',
	'cache-control': 'public, max-age=3600',
};
