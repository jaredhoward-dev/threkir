import assert from 'node:assert/strict';
import { test } from 'node:test';

import type { HappeningNearKind, HappeningNearRow } from '../core/data.ts';
import {
	hasNearYouFallback,
	nearYouHref,
	nearYouMetaParts,
	nearYouStartZone,
	pickNearYouRows,
	pickThisWeekNearYou,
} from './near_you.ts';

function row(
	kind: HappeningNearKind,
	id: string,
	distance_m: number,
	details: HappeningNearRow['details'] = {},
	starts_at: string | null = null,
): HappeningNearRow {
	return {
		kind,
		id,
		name: id,
		lat: 37.5,
		lng: -77.4,
		distance_m,
		starts_at,
		details,
		search_radius_m: 50000,
		widened: false,
		fallback: false,
	};
}

const FALLBACK: HappeningNearRow = {
	kind: 'fallback',
	id: null,
	name: null,
	lat: null,
	lng: null,
	distance_m: null,
	starts_at: null,
	details: {},
	search_radius_m: 200000,
	widened: true,
	fallback: true,
};

const ids = (rows: HappeningNearRow[]) => rows.map((r) => r.id);

test('pickNearYouRows: empty input gives no rows', () => {
	assert.deepEqual(pickNearYouRows([]), []);
});

test('pickNearYouRows: only a fallback row gives no rows', () => {
	assert.deepEqual(pickNearYouRows([FALLBACK]), []);
	assert.equal(hasNearYouFallback([FALLBACK]), true);
	assert.equal(hasNearYouFallback([row('club', 'c1', 10)]), false);
});

test('pickNearYouRows: one of each kind plus extras gives the five firsts in kind order', () => {
	const rows = [
		row('event', 'e1', 9000),
		row('event', 'e2', 9500),
		row('club', 'c1', 4000),
		row('club', 'c2', 4100),
		row('race', 'r1', 30000),
		row('park_course', 'p1', 100),
		row('park_course', 'p2', 200),
		row('route', 't1', 50),
		row('route', 't2', 60),
	];
	assert.deepEqual(ids(pickNearYouRows(rows)), ['e1', 'c1', 'r1', 'p1', 't1']);
});

test('pickNearYouRows: three park courses and two routes fill by distance after the firsts', () => {
	const rows = [
		row('park_course', 'p1', 1000),
		row('park_course', 'p2', 5000),
		row('park_course', 'p3', 9000),
		row('route', 't1', 2000),
		row('route', 't2', 7000),
	];
	assert.deepEqual(ids(pickNearYouRows(rows, 5)), ['p1', 't1', 'p2', 't2', 'p3']);
});

test('pickNearYouRows: limit 3 with all five kinds gives the first three kinds', () => {
	const rows = [
		row('event', 'e1', 9000),
		row('club', 'c1', 4000),
		row('race', 'r1', 30000),
		row('park_course', 'p1', 100),
		row('route', 't1', 50),
	];
	assert.deepEqual(ids(pickNearYouRows(rows, 3)), ['e1', 'c1', 'r1']);
});

test('pickNearYouRows: a distance tie fills in kind order, then by id', () => {
	const rows = [
		row('club', 'c1', 100),
		row('route', 't1', 100),
		row('route', 'tb', 500),
		row('route', 'ta', 500),
		row('club', 'c2', 500),
	];
	assert.deepEqual(ids(pickNearYouRows(rows, 5)), ['c1', 't1', 'c2', 'ta', 'tb']);
});

test('pickNearYouRows: a fallback row beside real rows is dropped', () => {
	assert.deepEqual(ids(pickNearYouRows([FALLBACK, row('route', 'route1', 10)])), ['route1']);
});

test('pickNearYouRows: a limit of zero or less gives no rows', () => {
	const rows = [row('route', 'route1', 10), row('club', 'club1', 20)];
	assert.deepEqual(pickNearYouRows(rows, 0), []);
	assert.deepEqual(pickNearYouRows(rows, -1), []);
});

test('nearYouStartZone: an unknown or missing zone reads in the device zone', () => {
	assert.equal(nearYouStartZone('America/New_York'), 'America/New_York');
	assert.equal(nearYouStartZone('Mars/Olympus_Mons'), undefined);
	assert.equal(nearYouStartZone(''), undefined);
	assert.equal(nearYouStartZone(null), undefined);
	const at = new Date('2026-12-19T13:00:00Z');
	const shape = { weekday: 'short', hour: 'numeric', minute: '2-digit' } as const;
	assert.equal(
		new Intl.DateTimeFormat('en', { ...shape, timeZone: nearYouStartZone('Mars/Olympus_Mons') }).format(at),
		new Intl.DateTimeFormat('en', shape).format(at),
	);
});

test('nearYouMetaParts: each kind lists its parts in reading order', () => {
	assert.deepEqual(
		nearYouMetaParts(
			row('event', 'e1', 3200, { club_name: 'Riverside Runners', timezone: 'America/New_York' }, '2026-12-19T13:00:00Z'),
		),
		[
			{ type: 'club_name', name: 'Riverside Runners' },
			{ type: 'starts', at: '2026-12-19T13:00:00Z', timeZone: 'America/New_York' },
			{ type: 'away', metres: 3200 },
		],
	);
	// A posted group run names its host, not a club (decisions § 2982).
	assert.deepEqual(
		nearYouMetaParts(
			row('event', 'e2', 900, { club_name: 'Sam', host_run: true, timezone: 'America/New_York' }, '2026-12-19T13:00:00Z'),
		),
		[
			{ type: 'hosted_by', name: 'Sam' },
			{ type: 'starts', at: '2026-12-19T13:00:00Z', timeZone: 'America/New_York' },
			{ type: 'away', metres: 900 },
		],
	);
	// A group run on a park course names the course after its club (issue #1627).
	assert.deepEqual(
		nearYouMetaParts(
			row(
				'event',
				'e3',
				1200,
				{
					club_name: 'Riverside Runners',
					timezone: 'America/New_York',
					park_course: {
						id: 'pc1',
						slug: 'lake-loop',
						status: 'open',
						season_reopens_on: null,
						global_segments: { name: 'Lake Loop 5 km', distance_m: 5000 },
						parks: { name: 'Pocahontas State Park', slug: 'pocahontas', region_code: 'US-VA' },
					},
				},
				'2026-12-19T13:00:00Z',
			),
		),
		[
			{ type: 'club_name', name: 'Riverside Runners' },
			{ type: 'runs_course', name: 'Lake Loop 5 km' },
			{ type: 'starts', at: '2026-12-19T13:00:00Z', timeZone: 'America/New_York' },
			{ type: 'away', metres: 1200 },
		],
	);
	// A course the read could not give whole is left out.
	assert.deepEqual(
		nearYouMetaParts(row('event', 'e4', 1200, { club_name: 'Riverside Runners', park_course: null })),
		[
			{ type: 'club_name', name: 'Riverside Runners' },
			{ type: 'away', metres: 1200 },
		],
	);
	assert.deepEqual(nearYouMetaParts(row('club', 'c1', 4000, { member_count: 42 })), [
		{ type: 'kind', kind: 'club' },
		{ type: 'members', count: 42 },
		{ type: 'away', metres: 4000 },
	]);
	assert.deepEqual(nearYouMetaParts(row('race', 'r1', 30000, { race_date: '2027-03-14', distance_m: 10000 })), [
		{ type: 'kind', kind: 'race' },
		{ type: 'race_date', date: '2027-03-14' },
		{ type: 'length', metres: 10000 },
		{ type: 'away', metres: 30000 },
	]);
	assert.deepEqual(nearYouMetaParts(row('park_course', 'p1', 100, { distance_m: 5000 })), [
		{ type: 'kind', kind: 'park_course' },
		{ type: 'any_time' },
		{ type: 'away', metres: 100 },
	]);
	assert.deepEqual(nearYouMetaParts(row('route', 't1', 50, { distance_m: 8046 })), [
		{ type: 'kind', kind: 'route' },
		{ type: 'length', metres: 8046 },
		{ type: 'away', metres: 50 },
	]);
});

test('nearYouMetaParts: a part the row has no value for is left out', () => {
	assert.deepEqual(nearYouMetaParts(row('race', 'r1', 30000, { race_date: '2027-03-14', distance_m: null })), [
		{ type: 'kind', kind: 'race' },
		{ type: 'race_date', date: '2027-03-14' },
		{ type: 'away', metres: 30000 },
	]);
	assert.deepEqual(nearYouMetaParts(row('club', 'c1', 4000)), [
		{ type: 'kind', kind: 'club' },
		{ type: 'away', metres: 4000 },
	]);
	assert.deepEqual(nearYouMetaParts(FALLBACK), []);
});

test('nearYouHref: each kind opens its existing page', () => {
	assert.equal(nearYouHref(row('event', 'e1', 1, { club_slug: 'riverside' })), '/clubs/riverside/events/e1');
	// A posted group run opens its own page, never its hidden host club.
	assert.equal(nearYouHref(row('event', 'e2', 1, { club_slug: 'host-0123456789ab', host_run: true })), '/events/e2');
	assert.equal(nearYouHref(row('event', 'e3', 1, { host_run: true })), '/events/e3');
	assert.equal(nearYouHref(row('event', 'e4', 1)), '/explore');
	assert.equal(nearYouHref(row('club', 'c1', 1, { slug: 'riverside' })), '/clubs/riverside');
	assert.equal(nearYouHref(row('race', 'r1', 1)), '/races/r1');
	assert.equal(
		nearYouHref(
			row('park_course', 'p1', 1, { park_region_code: 'US-VA', park_slug: 'pocahontas', course_slug: 'lake-5k' }),
		),
		'/parks/us-va/pocahontas/lake-5k',
	);
	assert.equal(nearYouHref(row('park_course', 'p1', 1, { park_slug: 'pocahontas', course_slug: 'lake-5k' })), '/explore');
	assert.equal(nearYouHref(row('route', 't1', 1)), '/routes/t1');
});

const NOW = new Date('2026-12-13T10:30:00Z');
// Noon on the machine's own clock, for the cases the device's zone decides.
const LOCAL_NOON = new Date(2026, 11, 13, 12);
const LOCAL_DAY_3 = new Date(2026, 11, 16, 12).toISOString();

function eventAt(id: string, starts_at: string, timezone: string | null = 'UTC', distance_m = 1000): HappeningNearRow {
	return row('event', id, distance_m, timezone ? { timezone } : {}, starts_at);
}

function raceOn(id: string, race_date: string | null, distance_m = 1000): HappeningNearRow {
	return row('race', id, distance_m, race_date ? { race_date } : {});
}

test('pickThisWeekNearYou: nothing, or only a fallback row, gives null', () => {
	assert.equal(pickThisWeekNearYou([], NOW), null);
	assert.equal(pickThisWeekNearYou([FALLBACK], NOW), null);
});

test('pickThisWeekNearYou: a result with nothing dated gives null', () => {
	const rows = [
		row('club', 'c1', 10),
		row('park_course', 'p1', 20),
		row('route', 't1', 30),
		row('event', 'e0', 40),
		raceOn('r0', null),
	];
	assert.equal(pickThisWeekNearYou(rows, NOW), null);
});

test('pickThisWeekNearYou: the window is today and the six days after it', () => {
	assert.equal(pickThisWeekNearYou([eventAt('today', '2026-12-13T18:00:00Z')], NOW)?.id, 'today');
	assert.equal(pickThisWeekNearYou([eventAt('day6', '2026-12-19T23:59:00Z')], NOW)?.id, 'day6');
	assert.equal(pickThisWeekNearYou([eventAt('day7', '2026-12-20T00:00:00Z')], NOW), null);
});

test('pickThisWeekNearYou: an event that has already started is not picked', () => {
	assert.equal(pickThisWeekNearYou([eventAt('gone', '2026-12-13T10:29:00Z')], NOW), null);
	assert.equal(pickThisWeekNearYou([eventAt('bad', 'not a date')], NOW), null);
});

test('pickThisWeekNearYou: the day is counted in the event\'s own timezone', () => {
	const at = '2026-12-19T11:30:00Z';
	assert.equal(pickThisWeekNearYou([eventAt('akl', at, 'Pacific/Auckland')], NOW), null);
	assert.equal(pickThisWeekNearYou([eventAt('lax', at, 'America/Los_Angeles')], NOW)?.id, 'lax');
});

test('pickThisWeekNearYou: an unknown or missing timezone still counts mid-window days', () => {
	assert.equal(pickThisWeekNearYou([eventAt('odd', LOCAL_DAY_3, 'Mars/Olympus')], LOCAL_NOON)?.id, 'odd');
	assert.equal(pickThisWeekNearYou([eventAt('none', LOCAL_DAY_3, null)], LOCAL_NOON)?.id, 'none');
});

test('pickThisWeekNearYou: a race is picked by its date', () => {
	assert.equal(pickThisWeekNearYou([raceOn('today', '2026-12-13')], LOCAL_NOON)?.id, 'today');
	assert.equal(pickThisWeekNearYou([raceOn('day6', '2026-12-19')], LOCAL_NOON)?.id, 'day6');
	assert.equal(pickThisWeekNearYou([raceOn('day7', '2026-12-20')], LOCAL_NOON), null);
	assert.equal(pickThisWeekNearYou([raceOn('past', '2026-12-12')], LOCAL_NOON), null);
});

test('pickThisWeekNearYou: the earliest day wins, then the nearest, then an event, then the id', () => {
	const far = eventAt('far-soon', '2026-12-14T09:00:00Z', 'UTC', 40000);
	const near = eventAt('near-late', '2026-12-17T09:00:00Z', 'UTC', 500);
	assert.equal(pickThisWeekNearYou([near, far], NOW)?.id, 'far-soon');

	const sameDayFar = eventAt('same-far', '2026-12-17T07:00:00Z', 'UTC', 900);
	assert.equal(pickThisWeekNearYou([sameDayFar, near], NOW)?.id, 'near-late');

	const race = raceOn('race', '2026-12-16', 500);
	const event = eventAt('event', LOCAL_DAY_3, null, 500);
	assert.equal(pickThisWeekNearYou([race, event], LOCAL_NOON)?.id, 'event');

	const b = eventAt('b', '2026-12-16T12:00:00Z', 'UTC', 500);
	const a = eventAt('a', '2026-12-16T15:00:00Z', 'UTC', 500);
	assert.equal(pickThisWeekNearYou([b, a], NOW)?.id, 'a');
});

test('pickThisWeekNearYou: a row with no id, or a fallback-flagged row, is skipped', () => {
	const noId = { ...eventAt('x', '2026-12-14T09:00:00Z'), id: null };
	const flagged = { ...eventAt('y', '2026-12-14T09:00:00Z'), fallback: true };
	assert.equal(pickThisWeekNearYou([noId, flagged], NOW), null);
});
