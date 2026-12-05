import { redirect } from '@sveltejs/kit';
import { legacyMapRedirect } from '#lib/explore/legacy_redirects.ts';
import type { PageLoad } from './$types';

// The map this page showed is Explore's now (issue #1558).
export const load: PageLoad = ({ url }) => {
	const to = legacyMapRedirect(url.pathname, url.searchParams);
	if (to) redirect(308, to);
};
