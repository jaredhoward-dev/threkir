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
	'fetchEventPricing',
	'fetchMyOrder',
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
		assert.match(fn, /if \(error\) throw dbError\(error\);/);
		assert.doesNotMatch(fn, /if \(error \|\|/, 'a failure must not share the empty answer');
	});
}

test('a paid event offers no free RSVP until its price has been read', () => {
	const page = read('routes/clubs/[slug]/events/[id]/+page.svelte');
	assert.match(page, /pricing = await fetchEventPricing\([^)]*\);\s*pricingKnown = true;/);
	assert.match(page, /\{:else if !isPast && auth\.user && pricingKnown\}/);
	// A date can carry its own price, so one date's answer is not another's.
	assert.match(page, /if \(pricingFor !== activeInstance\) pricingKnown = false;/);
});

test('the paid-order poll outlives a failed read, since the money may be taken', () => {
	const page = read('routes/clubs/[slug]/events/[id]/+page.svelte');
	assert.match(page, /const order = await fetchMyOrder\([^)]*\)\.catch\(\(\) => null\);/);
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
