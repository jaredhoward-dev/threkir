// Explore is client-rendered, as production serves it (the app shell, not a
// prerendered page; docs/features/seo.md). Everything it shows comes from the
// browser: the map, the viewport reads and geolocation. Rendered on the dev
// server instead, its search bar, Filters and list arrived before hydration and
// took input that hydration then dropped.
export const prerender = false;
export const ssr = false;
