import type { PageLoad } from './$types';
import { PUBLIC_SITE_URL } from '$app/env/public';
import { siteOrigin } from '#lib/core/site_url.ts';

export const load: PageLoad = () => ({ siteUrl: siteOrigin(PUBLIC_SITE_URL) });

// Static legal text: no session, no locale, no data read, so the page is
// written to build/health-data-notice.html with its title, description, canonical and
// body, and a crawler or a reader without JavaScript gets the document
// rather than the empty SPA shell. Signed in, the layout keeps the server's
// branch for the first render and swaps to the app shell once mounted
// (decisions § 2710).
export const prerender = true;
