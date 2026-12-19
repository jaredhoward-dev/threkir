import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
	clubEventHref,
	formatClubEventStart,
	formatClubEventTime,
	groupClubEvents,
	type ClubEventRow,
} from './club_events.ts';

const NOW = new Date('2026-12-12T12:00:00Z'); // a Saturday

function row(over: Partial<ClubEventRow>): ClubEventRow {
	return {
		id: 'e1',
		title: 'Run',
		category: 'run',
		starts_at: '2026-12-14T18:00:00Z',
		timezone: 'UTC',
		duration_min: 60,
		recurrence_freq: null,
		recurrence_byday: null,
		recurrence_until: null,
		recurrence_count: null,
		cancelled_starts: null,
		club_id: 'c1',
		club_name: 'Riverside',
		club_slug: 'riverside',
		lng: -73.9,
		lat: 40.7,
		host_run: false,
		...over,
	};
}

test('one pin per club at the club point, its events soonest first', () => {
	const pins = groupClubEvents(
		[
			row({ id: 'late', starts_at: '2026-12-20T09:00:00Z' }),
			row({
				id: 'soon',
				starts_at: '2026-12-13T09:00:00Z',
				park_course: {
					id: 'pc1',
					slug: 'lake-loop',
					status: 'open',
					season_reopens_on: null,
					global_segments: { name: 'Lake Loop 5 km', distance_m: 5000 },
					parks: { name: 'Pocahontas State Park', slug: 'pocahontas', region_code: 'US-VA' },
				},
			}),
			row({ id: 'other', club_id: 'c2', club_name: 'Hills', club_slug: 'hills', lat: 41, lng: -74, starts_at: '2026-12-15T09:00:00Z' }),
		],
		NOW,
	);
	assert.deepEqual(
		pins.map((p) => [p.clubId, p.lat, p.lng, p.events.map((e) => e.id)]),
		[
			['c1', 40.7, -73.9, ['soon', 'late']],
			['c2', 41, -74, ['other']],
		],
	);
	// An event on a park course names it (issue #1627); one naming none does not.
	assert.deepEqual(
		pins[0].events.map((e) => e.courseName),
		['Lake Loop 5 km', null],
	);
});

test('a weekly series shows as its next occurrence on its own clock', () => {
	const [pin] = groupClubEvents(
		[
			row({
				id: 'sat',
				starts_at: '2025-12-06T13:00:00Z', // Saturday 08:00 New York
				timezone: 'America/New_York',
				recurrence_freq: 'weekly',
				recurrence_byday: ['SA'],
			}),
		],
		NOW,
	);
	const next = pin.events[0].next;
	assert.ok(next > NOW);
	assert.ok(next.getTime() - NOW.getTime() <= 7 * 86_400_000);
	// 08:00 EST today is 13:00 UTC, an hour after NOW.
	assert.equal(next.toISOString(), '2026-12-12T13:00:00.000Z');
	assert.equal(pin.events[0].recurring, true);
});

test('a past one-off and an ended series are dropped, and a club left with none is not pinned', () => {
	const pins = groupClubEvents(
		[
			row({ id: 'past', starts_at: '2026-12-01T09:00:00Z' }),
			row({
				id: 'ended',
				starts_at: '2026-01-03T09:00:00Z',
				recurrence_freq: 'weekly',
				recurrence_count: 3,
			}),
			row({ id: 'kept', club_id: 'c2', club_name: 'Hills', starts_at: '2026-12-13T09:00:00Z' }),
		],
		NOW,
	);
	assert.deepEqual(
		pins.map((p) => p.clubId),
		['c2'],
	);
});

test('a cancelled occurrence is skipped: the series shows its next date left', () => {
	const series = {
		id: 'sat',
		starts_at: '2025-12-06T13:00:00Z', // Saturday 08:00 New York
		timezone: 'America/New_York',
		recurrence_freq: 'weekly',
		recurrence_byday: ['SA'],
	};
	const [pin] = groupClubEvents(
		[row({ ...series, cancelled_starts: ['2026-12-12T13:00:00Z', '2026-12-19T13:00:00Z'] })],
		NOW,
	);
	assert.equal(pin.events[0].next.toISOString(), '2026-12-26T13:00:00.000Z');
});

test('an event whose every remaining occurrence is cancelled is dropped', () => {
	const pins = groupClubEvents(
		[
			row({ id: 'off', starts_at: '2026-12-14T18:00:00Z', cancelled_starts: ['2026-12-14T18:00:00Z'] }),
			row({
				id: 'block',
				starts_at: '2026-12-05T09:00:00Z',
				recurrence_freq: 'weekly',
				recurrence_count: 3,
				cancelled_starts: ['2026-12-19T09:00:00Z', '2026-12-12T09:00:00Z'],
			}),
		],
		NOW,
	);
	assert.deepEqual(pins, []);
});

test('an event page link uses the club slug, else its id; a posted group run opens its own page', () => {
	assert.equal(clubEventHref({ clubId: 'c1', clubSlug: 'riverside', hostRun: false }, 'e1'), '/clubs/riverside/events/e1');
	assert.equal(clubEventHref({ clubId: 'c1', clubSlug: null, hostRun: false }, 'e1'), '/clubs/c1/events/e1');
	const [host] = groupClubEvents([row({ club_id: 'h1', club_slug: 'host-0123456789ab', host_run: true })], NOW);
	assert.equal(host.hostRun, true);
	assert.equal(clubEventHref(host, 'e1'), '/events/e1');
});

test('a start reads on the event clock, whatever the reader is in', () => {
	const start = { next: new Date('2026-07-05T23:00:00Z'), timezone: 'America/New_York' };
	// ICU writes a narrow no-break space before PM.
	const plain = (s: string) => s.replace(/\u202f/g, ' ');
	assert.equal(plain(formatClubEventStart(start, 'en-US')), 'Sun, Jul 5, 7:00 PM');
	assert.equal(plain(formatClubEventTime(start, 'en-US')), '7:00 PM');
});
