// The segment catalogue is client-rendered, as production serves it (the app
// shell, not a prerendered page; docs/features/seo.md): the list is read in the
// browser. Rendered on the dev server instead, its view menu arrived before
// hydration and dropped the first tap.
export const prerender = false;
export const ssr = false;
