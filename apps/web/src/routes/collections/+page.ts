import type { PageLoad } from './$types';

// CSR like the park pages: the list reads the catalogue and, signed in, the
// reader's own ticks, so there is nothing fixed to prerender.
export const prerender = false;
export const load: PageLoad = () => ({});
