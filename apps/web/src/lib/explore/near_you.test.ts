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

const NOW = new Date('2026-12-13T15:30:00Z');
const inDays = (days: number) => new Date(NOW.getTime() + days * 86_400_000).toISOString();
const weekEvent = (id: string, starts_at: string | null, club_id = 'club-other') =>
	row('event', id, 1000, { club_id }, starts_at);
const weekRace = (id: string, race_date: unknown) => row('race', id, 1000, { race_date } as HappeningNearRow['details']);
const weekPick = (rows: HappeningNearRow[], mine: string[] = []) => pickThisWeekNearYou(rows, NOW, mine)?.id ?? null;

test('pickThisWeekNearYou: empty input gives null', () => {
	assert.equal(pickThisWeekNearYou([], NOW, []), null);
});

test('pickThisWeekNearYou: an event in 3 days is picked', () => {
	assert.equal(weekPick([weekEvent('e1', inDays(3))]), 'e1');
	assert.equal(weekPick([weekEvent('now', NOW.toISOString())]), 'now');
});

test('pickThisWeekNearYou: an event exactly 7 days out is not picked', () => {
	assert.equal(weekPick([weekEvent('e1', inDays(7))]), null);
	assert.equal(weekPick([weekEvent('e2', new Date(NOW.getTime() + 7 * 86_400_000 - 1).toISOString())]), 'e2');
});

test('pickThisWeekNearYou: a past event is not picked', () => {
	assert.equal(weekPick([weekEvent('e1', new Date(NOW.getTime() - 1).toISOString())]), null);
});

test('pickThisWeekNearYou: an event of a club the runner is in is skipped for the next candidate', () => {
	const rows = [weekEvent('mine', inDays(1), 'club-mine'), weekEvent('later', inDays(4)), weekEvent('sooner', inDays(2))];
	assert.equal(weekPick(rows, ['club-mine']), 'sooner');
	assert.equal(weekPick(rows), 'mine');
	assert.equal(weekPick([weekEvent('mine', inDays(1), 'club-mine')], ['club-mine']), null);
});

test('pickThisWeekNearYou: a race on today\'s UTC date is picked and a race 7 days out is not', () => {
	assert.equal(weekPick([weekRace('today', '2026-12-13')]), 'today');
	assert.equal(weekPick([weekRace('day6', '2026-12-19')]), 'day6');
	assert.equal(weekPick([weekRace('day7', '2026-12-20')]), null);
	assert.equal(weekPick([weekRace('yesterday', '2026-12-12')]), null);
});

test('pickThisWeekNearYou: an event and a race on the same instant gives the event, then the lower id', () => {
	const midnight = '2026-12-15T00:00:00Z';
	assert.equal(weekPick([weekRace('a-race', '2026-12-15'), weekEvent('z-event', midnight)]), 'z-event');
	assert.equal(weekPick([weekEvent('b', midnight), weekEvent('a', midnight), weekEvent('B', midnight)]), 'B');
	assert.equal(weekPick([weekEvent('later', inDays(5)), weekRace('sooner', '2026-12-14')]), 'sooner');
});

test('pickThisWeekNearYou: a park course, a route, a club and a fallback row never qualify', () => {
	const rows = [
		row('park_course', 'p1', 10, {}, inDays(1)),
		row('route', 'r1', 10, {}, inDays(1)),
		row('club', 'c1', 10, {}, inDays(1)),
		FALLBACK,
		{ ...weekEvent('flagged', inDays(1)), fallback: true },
	];
	assert.equal(weekPick(rows), null);
});

test('pickThisWeekNearYou: a row with an unparseable date is skipped', () => {
	const rows = [
		weekEvent('bad', 'next tuesday'),
		weekEvent('none', null),
		weekRace('worded', 'soon'),
		weekRace('stamped', '2026-12-14T09:00:00Z'),
		weekRace('impossible', '2026-13-40'),
		weekRace('number', 20261214),
		weekEvent('good', inDays(6)),
	];
	assert.equal(weekPick(rows), 'good');
});

test('pickThisWeekNearYou: a race dated a day the calendar does not have is skipped', () => {
	const at = (now: string, date: string) =>
		pickThisWeekNearYou([weekRace('r1', date)], new Date(now), [])?.id ?? null;
	assert.equal(at('2026-03-01T12:00:00Z', '2026-02-31'), null);
	assert.equal(at('2026-03-01T12:00:00Z', '2026-03-03'), 'r1');
	assert.equal(at('2027-02-27T12:00:00Z', '2027-02-29'), null);
	assert.equal(at('2028-02-27T12:00:00Z', '2028-02-29'), 'r1');
	assert.equal(at('2026-12-30T12:00:00Z', '2026-12-32'), null);
});

test('pickThisWeekNearYou: an event starting exactly at now is picked', () => {
	assert.equal(weekPick([weekEvent('e1', NOW.toISOString())]), 'e1');
});

test('pickThisWeekNearYou: nothing qualifying gives null', () => {
	const rows = [
		weekEvent('past', inDays(-1)),
		weekEvent('far', inDays(8)),
		weekEvent('mine', inDays(1), 'club-mine'),
		weekRace('gone', '2026-12-12'),
		weekRace('later', '2026-12-20'),
		weekRace('undated', null),
	];
	assert.equal(weekPick(rows, ['club-mine']), null);
});

test('pickThisWeekNearYou: the earliest wins, then the id by code unit', () => {
	const at = inDays(2);
	assert.equal(
		weekPick([weekEvent('b', at), weekEvent('B', at), weekEvent('a', at), weekRace('r0', '2026-12-16')]),
		'B',
	);
	assert.equal(weekPick([weekEvent('e1', inDays(4)), weekRace('r1', '2026-12-14')]), 'r1');
});

test('pickThisWeekNearYou: the race window is on UTC dates, not local ones', () => {
	const late = new Date('2026-12-13T23:30:00Z');
	const pick = (date: string) => pickThisWeekNearYou([weekRace('r1', date)], late, [])?.id ?? null;
	assert.equal(pick('2026-12-13'), 'r1');
	assert.equal(pick('2026-12-20'), null);
});
