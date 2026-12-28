// A paid event place must never be offered for sale twice because a read
// failed. `fetchEventRsvpSummary` used to drop its `error` and return an
// all-zero summary, and `viewerStatus: null` is exactly what the event
// page reads as "this viewer has no slot" — so a transient RLS/network
// failure re-showed "Register for £X" to a runner who had already paid.
//
// Source-level, because both files reach the `supabase` singleton and the
// page is a .svelte component (see data.test.ts's header for the same
// reasoning). cwd is apps/web.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { SUPPORTED_LOCALES } from '../i18n/locale';
import { CATALOGUE_LOADERS } from '../i18n/catalogues';

const PAGE = 'src/routes/clubs/[slug]/events/[id]/+page.svelte';

function read(path: string): string {
	return readFileSync(resolve(path), 'utf-8');
}

test('fetchEventRsvpSummary fails the read instead of returning a zeroed summary', () => {
	const source = read('src/lib/core/data.ts');
	const start = source.indexOf('export async function fetchEventRsvpSummary');
	assert.ok(start >= 0, 'Could not locate fetchEventRsvpSummary — rename?');
	const next = source.indexOf('\nexport ', start + 1);
	const body = source.slice(start, next > start ? next : undefined);
	// The claim is that every read is RAISED on failure, not that it is spelled
	// one particular way. Pinning the literal `if (error) throw error;` made this
	// guard fail the moment the read became four counts plus a scoped viewer row
	// (decisions § 1222) -- a strictly stronger body than the one it was written
	// against.
	//
	// The count is anchored to the READS, never to the error references: deriving
	// it from `.error` occurrences lets deleting a check delete its own
	// requirement, which is how a guard passes a body it should refuse. A read
	// cannot be removed without changing what the function does, so it is the
	// honest denominator. One check may cover several reads built in a loop --
	// that is one `supabase` expression, so the arithmetic still holds.
	const reads = [...body.matchAll(/\bsupabase\s*\n?\s*\.from\(/g)].length;
	const raised = [...body.matchAll(/throw\s+dbError\(\s*(?:\w+\.)?error\b/g)].length;
	assert.ok(reads > 0, 'fetchEventRsvpSummary performs no read at all -- renamed?');
	assert.ok(
		raised >= reads,
		`fetchEventRsvpSummary makes ${reads} read(s) but raises only ${raised} of them. ` +
			'a dropped error hands back going/maybe/declined/waitlisted = 0 and ' +
			'viewerStatus = null, which the page reads as "not registered"',
	);
});

test('the event page keeps a failed instance read apart from a loaded one', () => {
	const page = read(PAGE);
	assert.match(page, /let instanceError = \$state<string \| null>\(null\)/);
	assert.match(
		page,
		/if \(instanceError !== null\) return 'unknown';/,
		'regState must not fall through to registrationOpen with an unknown RSVP state',
	);
	const markup = page.slice(page.indexOf('</script>'));
	const unknownAt = markup.indexOf("regState === 'unknown'");
	const registerCtaAt = markup.indexOf('data-testid="register-cta"');
	assert.ok(unknownAt > 0, 'the register box needs an explicit unknown branch');
	assert.ok(
		unknownAt < registerCtaAt,
		'the unknown branch must be ordered before the Register fallback, or the fallback wins',
	);
	assert.match(page, /data-testid="club-event-instance-retry"/, 'the failure needs a retry');
});

test('a failed read of the viewer\'s waitlist place is unknown, never "not on the waitlist"', () => {
	// Since 20270726000002 a priced occurrence has an unpaid waitlist, and a
	// seat may be HELD for the viewer. Reading that row as absent on an error
	// would offer them a second place in the queue, or hide a held seat.
	const page = read(PAGE);
	assert.match(page, /if \(placeUnknown\) return 'unknown';/);
	const body = page.slice(page.indexOf('async function readInstance('));
	assert.match(body, /fetchMyWaitlistPlace\(/);
	assert.match(body, /return 'failed' as const;/);
	assert.match(body, /placeUnknown = place === 'failed';/);
	const offeredAt = page.indexOf("offerState.kind === 'offered'");
	assert.ok(
		offeredAt > page.indexOf("regState === 'unknown'"),
		'a held seat must not be offered for payment while the page cannot read the registration',
	);
});

test('reloadInstance reports its own failure rather than rethrowing into an action handler', () => {
	const page = read(PAGE);
	const start = page.indexOf('async function reloadInstance()');
	assert.ok(start >= 0, 'Could not locate reloadInstance — rename?');
	const body = page.slice(start, page.indexOf('async function readInstance(', start));
	assert.match(body, /catch \(e\)/);
	assert.match(body, /instanceError =/);
});

test('leaving a free place asks for a live order first and can delete only an orderless row', () => {
	const source = read('src/lib/core/data.ts');
	const start = source.indexOf('export async function leaveFreePlace(');
	assert.ok(start >= 0, 'Could not locate leaveFreePlace, renamed?');
	const body = source.slice(start, source.indexOf('\nexport ', start + 1));
	const asked = body.indexOf(".in('status', [...LIVE_ORDER_STATUSES])");
	const refused = body.indexOf("return 'paid'");
	const deleted = body.indexOf('.delete()');
	assert.ok(asked > 0 && asked < refused && refused < deleted);
	assert.match(body, /if \(orders\.error\) throw/);
	assert.match(body.slice(deleted), /^[^;]*\.is\('order_id', null\);/);
});

test('an empty answer replaces what is on screen only once the event is known to be there', () => {
	const page = read(PAGE);
	const body = page.slice(page.indexOf('async function readInstance('));
	const checked = body.indexOf('await stillThere(ev.id)');
	assert.ok(checked > 0 && checked < body.indexOf('attendees = roster.value.rows'));
	assert.match(page, /if \(held && !fresh\) await throwIfGone\(id\);/);
	assert.match(page, /heldRows\.length > 0 && rows\.length === 0/);
	assert.match(
		page,
		/if \(!there\) await currentSession\(\);\s*if \(lifetime\.aborted\) return;\s*if \(event && club && \(!landEvent\(turn, there\) \|\| !there\)\) return;\s*club = clubRead\.club;/,
	);
	const fnOf = (name: string) => {
		const start = page.indexOf(`function ${name}(`);
		assert.ok(start > 0, name);
		return page.slice(start, page.indexOf('\n\t}\n', start));
	};
	for (const [name, drawn] of [
		['readChangedPeople', 'attendees = roster.rows'],
		['readChangedPosts', 'eventPosts = posts'],
		['readChangedRace', 'raceSession = fresh'],
		['readChangedResults', 'results = rows'],
	]) {
		const fn = fnOf(name);
		const asked = fn.indexOf('await throwIfGone(id);');
		assert.ok(asked > 0 && asked < fn.indexOf(drawn), name);
		assert.ok(fn.indexOf('reads.lands(') < fn.indexOf(drawn), `${name}: an older answer must not be drawn`);
	}
	// Neither verdict may replace one from a check that began after it.
	assert.match(fnOf('landEvent'), /if \(!reads\.lands\('event', turn\)\) return !eventGone;/);
	assert.match(fnOf('stillThere'), /const turn = reads\.begin\(\);\s*const there = await canReadEvent\(id\);/);
});

for (const loc of SUPPORTED_LOCALES) {
	test(`${loc} carries the unknown-registration copy`, async () => {
		const dict = (await CATALOGUE_LOADERS[loc]()) as Record<string, string>;
		for (const key of ['clubEvent.registrationUnknown', 'clubEvent.instanceLoadError', 'clubEvent.eventGone']) {
			assert.ok(dict[key] && dict[key].trim().length > 0, `${loc}.${key} is present`);
		}
	});
}
