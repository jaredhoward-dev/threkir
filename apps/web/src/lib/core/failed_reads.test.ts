// A failed read is not an empty answer (decisions § 3416). Invocation:
//   npx tsx --test src/lib/core/failed_reads.test.ts
//
// data.ts pulls in the Svelte stores and the Supabase client, so it cannot be
// imported under tsx; the readers and the pages that draw them are pinned by
// shape. The rendered states are in tests-e2e/cross-cutting/failed-reads.spec.ts.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { stripComments } from './strip_comments.ts';

const SRC = resolve(import.meta.dirname, '../..');
const read = (path: string) => stripComments(readFileSync(resolve(SRC, path), 'utf-8'));
const source = read('lib/core/data.ts');

function body(name: string): string {
	const start = source.lastIndexOf(`export async function ${name}(`);
	assert.ok(start >= 0, `Could not locate ${name} — rename?`);
	const next = source.indexOf('\nexport ', start + 1);
	return source.slice(start, next === -1 ? undefined : next);
}

const THROWING = [
	'fetchEventById',
	'fetchEventPricing',
	'fetchMyOrder',
	'fetchMyReturnedPayment',
	'fetchOccurrenceRefunds',
	'fetchPayoutAccount',
	'fetchEventAttendees',
	'fetchEventResults',
	'fetchMyEventResultClaims',
	'fetchPendingEventResultClaims',
	'fetchUpcomingEvents',
	'fetchPastEvents',
	'fetchClubPosts',
	'fetchPostReplies',
	'fetchClubMembers',
	'fetchIntegrations',
	'searchPeople',
	'fetchAthleteRuns',
];

for (const name of THROWING) {
	test(`${name} throws a failed read and still answers an empty one`, () => {
		const fn = body(name);
		assert.match(fn, /if \((?:error|!walk\.complete)\) throw dbError\(/);
		assert.doesNotMatch(fn, /if \(error \|\|/, 'a failure must not share the empty answer');
	});
}

const EVENT_PAGE = 'routes/clubs/[slug]/events/[id]/+page.svelte';

test('a paid event offers no free RSVP until the price of the date on screen has been read', () => {
	const page = read(EVENT_PAGE);
	// A date can carry its own price, so one date's answer is not another's.
	assert.match(page, /let pricingKnown = \$derived\(pricingFor !== null && pricingFor === activeInstance\);/);
	assert.match(page, /if \(price\) \{[^}]*pricing = price\.value;\s*pricingFor = instance;/);
	assert.match(page, /\{:else if !isPast && pricing && pricingKnown\}/);
	assert.match(page, /\{:else if !isPast && auth\.user && pricingKnown\}/);
});

test('the price is read beside the route and the summary, not after them', () => {
	const page = read(EVENT_PAGE);
	const batch = page.slice(page.indexOf('const [roster, routeRead'), page.indexOf('if (detailsFor !== instance)'));
	assert.match(batch, /money\.read\(fetchEventPricing\(/);
	assert.match(batch, /money\.read\(fetchEventRsvpSummary\(/);
	assert.match(batch, /details\.read\(ev\.route_id \? fetchRouteById\(/);
});

test('registration is offered only on an RSVP answer read for the date on screen', () => {
	const page = read(EVENT_PAGE);
	assert.match(page, /if \(!summaryKnown\) return 'unknown';/);
	assert.match(page, /return summaryKnown \? rsvpSummary\.viewerStatus : null;/);
	assert.doesNotMatch(page, /event\.viewer_rsvp/, 'the event row answers null for a failed RSVP read');
	assert.match(source, /viewer_rsvp_known: rsvpRes\.error == null/);
});

test('an answer for a date the reader has left is dropped after every read', () => {
	const page = read(EVENT_PAGE);
	const start = page.indexOf('async function readInstance(');
	assert.ok(start > 0);
	const fn = page.slice(start, page.indexOf('\n\t}\n', start));
	assert.match(fn, /const moved = \(\) => lifetime\.aborted \|\| activeInstance !== instance;/);
	assert.equal([...fn.matchAll(/activeInstance/g)].length, 1, 'read the date passed in, not the one on screen');
	const waits = [...fn.matchAll(/^\t+(?:const .*= |refunds = )?\(?await /gm)].length;
	assert.equal([...fn.matchAll(/if \(moved\(\)\) return;/g)].length, waits);
});

test('money sent back or owed is told as unread, and only under its own date', () => {
	const page = read(EVENT_PAGE);
	assert.match(page, /details\.read\(fetchMyReturnedPayment\(ev\.id, instance\)\)/);
	assert.match(page, /details\.read\(\s*fetchOccurrenceRefunds\(/);
	assert.match(page, /else if \(pricingFor !== instance\) returnedPayment = null;/);
	assert.match(page, /\{#if returnedPayment && pricingKnown && !refundFailed\}/);
	assert.match(page, /let refundFailed = \$derived\(pricingKnown && /);
});

test('a page that loads on mount is mounted again when its address changes', () => {
	const ROUTES: Record<string, string[]> = {
		'clubs/[slug]': ['slug', 'id'],
		'events/[id]': ['id'],
		'live/event/[id]/[instance]': ['id', 'instance'],
		'share/event/[id]/results': ['id'],
		'coaching/athletes/[id]': ['id'],
	};
	for (const [route, params] of Object.entries(ROUTES)) {
		const key = /\{#key ([^\n]*)\}\n\t\{@render children\(\)\}/.exec(read(`routes/${route}/+layout.svelte`));
		assert.ok(key, `${route} has no keyed layout`);
		for (const param of params) assert.ok(key[1].includes(`page.params.${param}`), `${route}: ${param}`);
	}
});

test('a saved RSVP keeps its page when the re-read fails', () => {
	assert.match(read(EVENT_PAGE), /if \(inPlace && event && activeInstance\) \{\s*await reloadInstance\(\);\s*detailsError \?\?= copy;/);
	const run = read('routes/events/[id]/GroupRunView.svelte');
	assert.match(run, /event = \{ \.\.\.answered, viewer_rsvp_known: false \};/);
	assert.match(run, /\{#if myId && !event\.viewer_rsvp_known\}/);
});

test('a failed public results read is not "no such event"', () => {
	const page = read('routes/share/event/[id]/results/+page.svelte');
	assert.match(page, /catch \(e\) \{\s*loadError = errorCopy\(/);
});

test('the paid-order poll outlives a failed read, since the money may be taken', () => {
	assert.match(read(EVENT_PAGE), /const order = await fetchMyOrder\([^)]*\)\.catch\(\(\) => null\);/);
});

test('a post that was saved is not reported as failed when the re-read fails', () => {
	const page = read('routes/clubs/[slug]/+page.svelte');
	assert.match(page, /await createClubPost\(\{ club_id: club\.id, body: draftPost \}\);\s*draftPost = '';\s*await readFeed\(club\.id\);/);
	assert.match(page, /async function readFeed[\s\S]*?catch \(e\) \{\s*feedError =/);
});

test('connect cards wait for a read that answered', () => {
	const page = read('routes/settings/integrations/+page.svelte');
	assert.match(page, /\{#if accountsKnown && visibleConnect\.length > 0\}/);
	assert.match(page, /\{#if accountsKnown && offersConnection/);
});

test('the club page and the payouts page draw their failures', () => {
	const club = read('routes/clubs/[slug]/+page.svelte');
	for (const name of ['feedError', 'eventsError', 'membersError']) {
		assert.match(club, new RegExp(`\\{#if ${name} !== null\\}[\\s\\S]{0,400}\\b${name}\\b`), name);
	}
	assert.match(read('routes/settings/payouts/+page.svelte'), /\{(?:#if|:else if) accountFailed\}/);
	assert.match(read('routes/settings/integrations/+page.svelte'), /m\('settingsIntegrations\.stravaFirstImportReach'\)/);
});
