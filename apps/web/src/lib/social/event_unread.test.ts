import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { unreadEventReads } from './event_unread';

const HERE = dirname(fileURLToPath(import.meta.url));
const read = (rel: string) => readFileSync(join(HERE, '..', '..', rel), 'utf-8');

const known = {
	attendee_count: 4,
	viewer_rsvp_known: true,
	cancellations_known: true,
	next_instance_start: '2027-01-09T13:00:00Z',
};

test('an event whose reads all landed has nothing unread', () => {
	assert.deepEqual(unreadEventReads(known, { signedIn: true }), { count: false, answer: false, calledOff: false });
});

test('a null count is unread, and a count of zero is a count', () => {
	assert.equal(unreadEventReads({ ...known, attendee_count: null }, { signedIn: true }).count, true);
	assert.equal(unreadEventReads({ ...known, attendee_count: 0 }, { signedIn: true }).count, false);
});

test('an unread answer is told only to someone who could have one', () => {
	const event = { ...known, viewer_rsvp_known: false };
	assert.equal(unreadEventReads(event, { signedIn: true }).answer, true);
	assert.equal(unreadEventReads(event, { signedIn: false }).answer, false);
});

test('unread called-off dates are told while a date is still shown', () => {
	const event = { ...known, cancellations_known: false };
	assert.equal(unreadEventReads(event, { signedIn: false }).calledOff, true);
	assert.equal(unreadEventReads({ ...event, next_instance_start: null }, { signedIn: false }).calledOff, false);
});

test("the page's own called-off read wins over the event's mark", () => {
	assert.equal(unreadEventReads(known, { signedIn: true, cancellationsKnown: false }).calledOff, true);
	assert.equal(
		unreadEventReads({ ...known, cancellations_known: false }, { signedIn: true, cancellationsKnown: true }).calledOff,
		false,
	);
});

test('both event pages draw the two notices from the shared reading, each with Retry', () => {
	const run = read('routes/events/[id]/GroupRunView.svelte');
	const club = read('routes/clubs/[slug]/events/[id]/+page.svelte');
	for (const [source, ids] of [
		[run, ['group-run-going-unread', 'group-run-cancellations-unread']],
		[club, ['club-event-going-unread', 'club-event-cancellations-unread']],
	] as const) {
		assert.match(source, /unreadEventReads\(/);
		for (const id of ids) {
			const at = source.indexOf(`data-testid="${id}"`);
			assert.notEqual(at, -1, `${id} is missing`);
			assert.match(source.slice(at, at + 700), /clubEvent\.retry/, `${id} offers no Retry`);
		}
		assert.match(source, /clubHome\.goingUnread/);
		assert.match(source, /clubHome\.cancellationsUnread/);
	}
	// The count was printed as a dash with nothing said, and never as 0.
	assert.doesNotMatch(club, /attendee_count \?\? 0/);
	assert.doesNotMatch(run, /attendee_count \?\? 0/);
});

test("the run page blames the reader's own answer, not the count it is showing", () => {
	const page = read('routes/events/[id]/GroupRunView.svelte');
	const at = page.indexOf('data-testid="group-run-rsvp-unknown"');
	assert.notEqual(at, -1);
	assert.match(
		page.slice(at, page.indexOf('</p>', at)),
		/m\(unread\.count \? 'clubHome\.goingUnread' : 'groupRun\.answerUnread'\)/,
	);
});
