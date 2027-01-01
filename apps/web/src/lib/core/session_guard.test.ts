// Browser code asks who is signed in through `core/session.ts` only
// (decisions § 3486). Invocation:
//   npx tsx --test src/lib/core/session_guard.test.ts
//
// supabase-js answers a null session with an error beside it when an expired
// sign-in could not be refreshed. About 40 readers took only the null and
// answered "signed out", "none" or "following nobody".

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { globSync, readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { stripComments } from './strip_comments.ts';

const SRC = resolve(import.meta.dirname, '../..');
const read = (path: string) => stripComments(readFileSync(resolve(SRC, path), 'utf-8'));
const sources = globSync('**/*.{ts,svelte}', { cwd: SRC })
	.map((f) => f.replaceAll('\\', '/'))
	.filter((f) => !f.endsWith('.test.ts'))
	.map((f) => [f, read(f)] as const);

const asks = (source: string) =>
	/\bgetSession\b/.test(source) || /\bauth\s*\.\s*getUser\(\s*\)/.test(source);

test('only core/session_read.ts asks supabase-js for the session', () => {
	assert.ok(sources.length > 500, `expected the whole tree, found ${sources.length} files`);
	const found = sources.filter(([, source]) => asks(source)).map(([file]) => file);
	assert.deepEqual(
		found.sort(),
		// app.d.ts only declares a type.
		['app.d.ts', 'lib/core/session_read.ts'],
		'take sessionUserId(), sessionAccessToken() or currentSession() from core/session.ts: ' +
			'they throw when the sign-in could not be refreshed',
	);
});

test('the scan sees both calls', () => {
	assert.ok(asks('const { data } = await supabase.auth.getSession();'));
	assert.ok(asks('const { data } = await supabase.auth.getUser();'));
	// A server handler checks the token it was sent.
	assert.ok(!asks('await supabase.auth.getUser(accessToken);'));
});

/// Files that may go on without knowing who is looking, each with its reason.
/// `readSession` hands the failure back, so it is the call a new reader could
/// ignore it with.
const GOES_ON: Record<string, string> = {
	'lib/core/session.ts': 'defines it',
	'lib/core/data.ts': 'every use reads the failure, pinned below',
	'lib/settings/settings.ts': 'a failure, no session or another user stops the send, and the change stays queued',
	'lib/stores/auth.svelte.ts': 'a failure leaves whoever was signed in as they were',
	'routes/auth/callback/+page.svelte': 'the sign-in error itself is already on screen',
	'routes/live/[id]/+page.svelte': 'public page: a visitor sees the run under an anonymous handle',
	'routes/live/event/[id]/[instance]/+page.svelte': 'public page: runners show as anonymous handles',
};

test('only the listed files take the session with its failure beside it', () => {
	const found = sources.filter(([, source]) => /\breadSession\b/.test(source)).map(([file]) => file);
	assert.deepEqual(found.sort(), Object.keys(GOES_ON).sort());
});

test('data.ts reads the failure at every readSession', () => {
	const data = read('lib/core/data.ts');
	const calls = data.match(/await readSession\(\)/g) ?? [];
	const answered = [
		...data.matchAll(/const viewer = await readSession\(\);\s*if \(viewer\.error\) return \{[^\n]*error: viewer\.error \};/g),
		...data.matchAll(/const \{ session, error \} = await readSession\(\);\s*return \{[^\n]*\berror \};/g),
	];
	assert.ok(calls.length > 0);
	assert.equal(answered.length, calls.length);

	const viewers = data.match(/await readViewer\(\)/g) ?? [];
	const used = [
		/if \(!viewer\.id\) return \{ run: null, error: viewer\.error, shared: false \};/,
		/if \(viewer\.error\) return \{ plans: \[\], error: viewer\.error \};/,
		/const \{ id, error \} = await readViewer\(\);\s*if \(error\) throw dbError\(error\);/,
		/if \(!assembled\) \{\s*if \(viewerError\) throw dbError\(viewerError\);\s*return null;/,
	];
	for (const shape of used) assert.match(data, shape);
	assert.equal(viewers.length, used.length, 'a new readViewer call must say what a failure means');
});

test('a public route opens when the sign-in could not be read, and never passes for the owner’s copy', () => {
	const data = read('lib/core/data.ts');
	const fn = data.slice(data.indexOf('export async function fetchRouteById('), data.indexOf('export async function fetchPublicRoute('));
	assert.match(fn, /const unread = viewerError \? \{ viewer_unread: true \} : \{\};/);
	assert.equal(fn.split('...unread,').length - 1, 2, 'both clipped answers carry the mark');
	for (const page of ['routes/routes/[id]/+page.svelte', 'routes/routes/[id]/roadbook/+page.svelte']) {
		assert.match(read(page), /let ownCopyUnread = \$derived\(isOwner && route\?\.viewer_unread === true\);/, page);
		assert.match(read(page), /\{:else if loadFailed \|\| ownCopyUnread\}/, page);
	}
	assert.match(read('lib/components/RouteHistory.svelte'), /route && !route\.viewer_unread && route\.user_id === auth\.user\?\.id/);
});

test('the auth store does not sign anyone out over a refresh that failed', () => {
	const store = read('lib/stores/auth.svelte.ts');
	const fn = store.slice(store.indexOf('async function refreshSession('), store.indexOf('async function fetchUser('));
	const failed = fn.slice(fn.indexOf('if (error) {'), fn.indexOf('} else if (session) {'));
	assert.ok(failed.length > 0);
	assert.doesNotMatch(failed, /loggedIn|user = null|resetProfileState/);
});

test('a page opened while the sign-in is unread waits on a Retry screen, not /login', () => {
	const store = read('lib/stores/auth.svelte.ts');
	assert.match(store, /function couldNotRead\(error: unknown\) \{[^}]*signInUnread = !loggedIn;\s*loading = false;\s*\}/);
	assert.match(
		store,
		/onAuthStateChange\(\(event, session\) => \{\s*if \(!session && !eventEndsSession\(event, session\)\) return;/,
	);
	assert.equal(store.split('couldNotRead(error);').length - 1, 2, 'both session reads report the failure');

	const layout = read('routes/+layout.svelte');
	assert.match(layout, /mustSignIn\(\{[^}]*signInUnread: auth\.signInUnread,[^}]*\}\);\s*if \(browser && signIn\) goto\(/);
	assert.match(layout, /\{:else if auth\.signInUnread\}\s*<SignInUnread signInHref=/);
	const anon = layout.indexOf('(!auth.loggedIn || hydrating) && isAnonAllowed(');
	assert.ok(anon > 0 && anon < layout.indexOf('{:else if auth.signInUnread}'), 'public pages open first');
});

test('a page that depends on who is here says the sign-in could not be checked', () => {
	const layout = read('routes/+layout.svelte');
	const held = layout.search(
		/\{#if auth\.signInUnread && !hydrating && asksWhoIsHere\(page\.url\.pathname\)\}\s*<SignInUnread signInHref=/,
	);
	assert.ok(held > 0 && held < layout.indexOf('{:else if isShellless('), 'before the visitor branches');

	// Under an open app the layout knows who is here, so the page's own failed
	// read says it.
	for (const page of ['routes/clubs/join/[token]/+page.svelte', 'routes/coaching/accept/[token]/+page.svelte']) {
		const src = read(page);
		assert.match(src, /if \(isSignInUnread\(e\)\) \{\s*status = 'unread';\s*return;\s*\}\s*status = 'error';/, page);
		assert.match(src, /\{#if status === 'unread'\}\s*<SignInUnread signInHref=/, page);
	}
	assert.match(
		read('routes/challenges/join/[token]/+page.svelte'),
		/signInUnread \? m\('coachChat\.errorSignInUnread'\) : m\('challengeJoin\.loadFailedBody'\)/,
	);
	assert.match(
		read('routes/clubs/[slug]/+page.svelte'),
		/isSignInUnread\(loadError\) \? tr\('coachChat\.errorSignInUnread'\) : tr\('clubHome\.loadErrorBody'\)/,
	);
});

test('a fundraiser with no row is "not found" only once the sign-in was read', () => {
	const src = read('routes/fundraisers/[id]/+page.svelte');
	assert.match(src, /if \(fundraiser\) await refreshTotalsFeed\(\);\s*else await currentSession\(\);\s*\} catch/);
	assert.match(src, /signInUnread \? m\('coachChat\.errorSignInUnread'\) : m\('fundraiser\.loadFailed'\)/);
});

test('a page open to visitors names what of the runner\'s own it could not load', () => {
	for (const [page, when, missing] of [
		['parks/+page.svelte', 'auth.signInUnread || ticksUnread', 'collections.ticksFailed'],
		['parks/[region]/[park]/[course]/+page.svelte', 'auth.signInUnread || boardUnread', 'parks.boardFailed'],
		['nutrition/fuel/+page.svelte', "unread && (carbs.source === 'fromDefault' || fluid.source === 'fromDefault')", 'fuelPlan.ratesUnread'],
	]) {
		const src = read(`routes/${page}`).replace(/\s+/g, ' ');
		assert.ok(src.includes(`{#if ${when}} <SignInUnread missing={m('${missing}')}`), page);
	}
	for (const page of ['recap/[year]/+page.svelte', 'recap/[year]/[month]/+page.svelte']) {
		const src = read(`routes/${page}`).replace(/\s+/g, ' ');
		assert.ok(src.includes("{:else if auth.signInUnread || readUnread} <SignInUnread missing={t('runs.loadFailed')} /> {:else if !auth.user}"), page);
	}
	const explore = read('routes/explore/+page.svelte');
	assert.match(explore, /note=\{locateNote \?\? unreadNote \?\? mineNote\}/);
	assert.match(read('lib/explore/personal_heat.ts'), /await currentSession\(\);\s*const paths = /);
});

test('a failed unread count is never answered as none', () => {
	const data = read('lib/core/data.ts');
	const fn = data.slice(data.indexOf('export async function fetchUnreadNotificationCount('));
	assert.match(fn.slice(0, fn.indexOf('\n}')), /if \(error\) throw dbError\(error\);/);
});

test('Retry asks at once by loading the page again, and stays put offline', () => {
	const screen = read('lib/components/SignInUnread.svelte');
	assert.match(screen, /if \(navigator\.onLine\) \{\s*location\.reload\(\);\s*return;/);
	assert.match(screen, /await auth\.refreshSession\(\);/);
	assert.match(screen, /const href = \$derived\(signInHref \?\? signInUrl\(/);
});

test('the Coach chat says it could not open instead of drawing an empty one', () => {
	const chat = read('lib/components/CoachChat.svelte');
	assert.match(chat, /session = await currentSession\(\);\s*\} catch \(e\) \{[^}]*signInUnread = true;\s*openFailed = true;\s*return false;/);
	assert.match(chat, /\{#if openFailed && !viewingArchiveAt\}[\s\S]{0,500}handsFocus\(reopenChat,/);
	assert.match(chat, /signInUnread \? t\('coachChat\.errorSignInUnread'\) : t\('coachChat\.errorLoad'\)/);
});

test('a conversation that could not be read is not drawn empty, and Send waits for it', () => {
	const chat = read('lib/components/CoachChat.svelte');
	const reads = chat.match(/\bawait loadThread\((?:cachedUserId|session\.user\.id)\)/g) ?? [];
	assert.equal(reads.length, 2);
	assert.equal(chat.split('openFailed = !(await loadThread(').length - 1, reads.length, 'each read says whether it landed');
	const failed = /if \(err\) \{\s*console\.error\('\[coach\] load thread failed', err\);([^}]*)\}/.exec(chat)?.[1];
	assert.equal(failed?.trim(), 'return false;', 'the primer shows once threadLoaded is set');
	const send = chat.slice(chat.indexOf('async function send('), chat.indexOf('async function regenerate('));
	assert.match(send, /if \([^\n]*\bopenFailed\b[^\n]*\) return;/);
	assert.match(chat, /aria-disabled=\{busy \|\| openFailed \|\| !draft\.trim\(\)\}/);
	assert.match(chat, /if \(!cachedUserId \|\| realtimeChannel\) return;/, 'a reopened chat must not subscribe twice');
});
