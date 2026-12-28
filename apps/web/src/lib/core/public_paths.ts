// Which pages open without a sign-in. The root layout gates on this, and the
// Supabase client reads it to know whether a request may go out as a visitor's
// (`visitor_fetch.ts`, decisions § 3527, § 3535).

// "Shell-less" surfaces: rendered without the app sidebar regardless of
// auth state. Landing, auth flows, and the share / spectator pages that
// have their own chrome. A signed-in user visiting /share/run/<id> sees
// the share view, not the dashboard's sidebar wrapped around it.
// `/auth/confirm-age` rides the same shell-less chrome as the rest
// of the /auth/* flows — a post-OAuth user landing on the consent
// gate should see the focused card, not the dashboard sidebar.
// /audit/owasp May 2026 Low #8.
const shellLessExact = [
	'/',
	'/login',
	'/auth/callback',
	'/auth/reset',
	'/auth/confirm-age',
	'/onboarding',
	// The safety-contact email-link confirm: reachable logged-out by an
	// external (non-app-user) contact who only got the email (decisions §131).
	'/safety/confirm',
];
export const isShellless = (path: string) =>
	shellLessExact.includes(path) ||
	path.startsWith('/share/') ||
	path.startsWith('/live/') ||
	path.startsWith('/learn') ||
	// Search-intent landing pages: public marketing, the learn chrome.
	path.startsWith('/running/') ||
	path.startsWith('/clubs/join/') ||
	path.startsWith('/challenges/join/') ||
	path.startsWith('/coaching/accept/');

// "Anon-allowed" surfaces: reachable without auth. Superset of shell-less
// — also includes the legal pages, marketing pages, and the guided /
// recap content surfaces. When a signed-in user visits one of these,
// the app shell still wraps it (sidebar stays put).
const anonExtraExact = [
	'/privacy',
	'/terms',
	'/cookie-notice',
	'/health-data-notice',
	// Play Console "Delete account URL" — reviewers open it logged-out.
	'/delete-account',
	'/compare',
	'/guided',
	// The segment catalogue: `global_segments` carries an explicit
	// `grant select ... to anon` (migration 20270512_001) and the page
	// takes no auth gate, so the guard was the only thing turning an
	// anon visitor away from world-readable content — and /sitemap.xml
	// now points crawlers at it (decisions.md § 677). The per-segment
	// leaderboard at /segments/[id] stays gated: it names runners.
	'/segments',
	// The fuelling plan the Coach hands a fuelling question to (decisions
	// § 1975). The mobile Coach opens it on the web host, where the runner
	// is usually signed out, and the page needs no session: it plans from
	// the link and the app defaults, and reads saved rates only for a
	// signed-in runner.
	'/nutrition/fuel',
];
// `/clubs/*` paths that REQUIRE auth — keep them out of the anon-
// allowed set so a signed-in user lands directly in the loggedIn
// branch instead of briefly rendering through the anon branch
// during the auth.loading window, which would tear down + remount
// any in-flight form state (decisions/audit: clubs/new e2e flake).
const clubsAuthRequired = (path: string) =>
	path === '/clubs/new' || /^\/clubs\/[^/]+\/events\/new$/.test(path);
export const isAnonAllowed = (path: string) =>
	isShellless(path) ||
	anonExtraExact.includes(path) ||
	path.startsWith('/guided/') ||
	path.startsWith('/recap/') ||
	// Public clubs + their event detail pages are RLS-visible to
	// anon (clubs.is_public + events FK). The page-level guards on
	// /clubs/new and /clubs/[slug]/events/new still kick non-admins,
	// so adding the prefix here only unblocks the read surfaces.
	(path.startsWith('/clubs/') && !clubsAuthRequired(path)) ||
	// /events/[id] only resolves the club slug and forwards to the
	// nested page above; gating it tighter than its destination would
	// bounce an anon visitor who could have read the event.
	path.startsWith('/events/') ||
	// Park courses (decisions § 2383): the catalogue tables grant select
	// to anon, and a signed-out visitor sees the course and its safety
	// notice. The boards name runners, so the page asks for a sign-in
	// before it reads them.
	path === '/parks' ||
	path.startsWith('/parks/') ||
	// Explore (issue #1558) is the parks map with the public routes, races,
	// segments and route heat over it, every one of them readable by anon.
	path === '/explore' ||
	// A fundraiser page is a share target a logged-out stranger follows in
	// order to donate — the anchor-visibility RLS and the donations
	// checkout both admit anon (fundraising.md). Without the prefix the
	// auth guard bounced exactly that visitor to /login.
	path.startsWith('/fundraisers/') ||
	// The help centre is static guide data with no per-user read, and the
	// public live-event page links a signed-out spectator into it
	// (decisions § 1866). Still noindex + robots-disallowed.
	path === '/help' ||
	path.startsWith('/help/');

/// Pages a visitor may open that say something wrong when a signed-in runner
/// is read as one: an invite or a gate for one account, and a club or an event
/// that offers Join to its own member, or "not found" when it is private
/// (decisions § 3535). Share and live links are never here.
export const asksWhoIsHere = (path: string) =>
	path === '/onboarding' ||
	path === '/auth/confirm-age' ||
	path.startsWith('/clubs/') ||
	path.startsWith('/events/') ||
	path.startsWith('/challenges/join/') ||
	path.startsWith('/coaching/accept/');

export const readsAsVisitor = (path: string) => isAnonAllowed(path) && !asksWhoIsHere(path);
