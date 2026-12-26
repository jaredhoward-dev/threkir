import type { EntryGenerator, PageLoad } from './$types';
import { error } from '@sveltejs/kit';
import { PUBLIC_SITE_URL } from '$app/env/public';
import { openGuideBody } from '#lib/learn/bodies.svelte.ts';
import { getGuide, listGuideSlugs } from '#lib/learn/guides.ts';
import { siteOrigin } from '#lib/core/site_url.ts';

// Finite, evergreen, known at build time → every guide prerenders to a
// static HTML file in build/learn/<slug>/. entries() enumerates the
// dynamic [slug] segment so adapter-static bakes them all.
export const prerender = true;


export const entries: EntryGenerator = () => listGuideSlugs().map((slug) => ({ slug }));

export const load: PageLoad = async ({ params, parent }) => {
	await parent();
	const guide = getGuide(params.slug);
	if (!guide) throw error(404, 'Guide not found');
	// After `parent()`: the root layout's load applies the reader's locale, which
	// decides which languages' text this page needs.
	await openGuideBody(guide.slug);
	const siteUrl = siteOrigin(PUBLIC_SITE_URL);
	return {
		siteUrl,
		guide,
		categoryId: guide.category,
	};
};
