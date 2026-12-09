import type { EntryGenerator, PageLoad } from './$types';
import { error } from '@sveltejs/kit';
import { PUBLIC_SITE_URL } from '$app/env/public';
import { siteOrigin } from '#lib/core/site_url.ts';
import { getLandingPage, listLandingPages } from '#lib/running/landing_pages.ts';

// Search-intent landing pages: build-time markdown, so each prerenders to
// build/running/<slug>.html with its head and body in the HTML.
export const prerender = true;

export const entries: EntryGenerator = () => listLandingPages().map((p) => ({ slug: p.slug }));

export const load: PageLoad = ({ params }) => {
	const landing = getLandingPage(params.slug);
	if (!landing) throw error(404, 'Not found');
	return { siteUrl: siteOrigin(PUBLIC_SITE_URL), slug: landing.slug };
};
