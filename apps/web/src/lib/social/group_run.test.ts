import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	eventPath,
	groupRunCadence,
	groupRunDistanceMetres,
	groupRunFieldsFrom,
	groupRunPaceSecPerKm,
	groupRunProblems,
	groupRunRefusalKey,
	groupRunWeekdayTime,
	nextGroupRunStart,
	type GroupRunDraft,
} from './group_run';
import { DbError } from '../core/supabase_error';

const draft = (over: Partial<GroupRunDraft> = {}): GroupRunDraft => ({
	title: 'Tuesday 5k',
	weekday: 'TU',
	time: '18:30',
	cadence: 'weekly',
	place: 'Park gates',
	lat: 37.55,
	lng: -77.45,
	distance: null,
	paceMin: null,
	paceSec: null,
	ack: true,
	...over,
});

test('eventPath — a posted run and an unknown club open the stable-id page; a club event its club page', () => {
	assert.equal(eventPath('e1', { slug: 'host-abc', kind: 'host' }), '/events/e1');
	assert.equal(eventPath('e1', { slug: 'host-abc', hostRun: true }), '/events/e1');
	assert.equal(eventPath('e1', null), '/events/e1');
	assert.equal(eventPath('e1', { slug: null, kind: 'club' }), '/events/e1');
	assert.equal(eventPath('e1', { slug: 'rva-runners', kind: 'club' }), '/clubs/rva-runners/events/e1');
	assert.equal(eventPath('e1', { slug: 'rva-runners' }), '/clubs/rva-runners/events/e1');
});

test('groupRunCadence — a missing or unknown recurrence is a one-off', () => {
	assert.equal(groupRunCadence('weekly'), 'weekly');
	assert.equal(groupRunCadence('biweekly'), 'biweekly');
	assert.equal(groupRunCadence(null), 'once');
	assert.equal(groupRunCadence('monthly'), 'once');
});

test('groupRunRefusalKey — every refusal the posting RPC and the run triggers raise has its own sentence', () => {
	assert.equal(groupRunRefusalKey(new DbError('group_runs_disabled', 'P0001')), 'groupRun.errorDisabled');
	assert.equal(groupRunRefusalKey(new DbError('public_place_ack_required', 'P0001')), 'groupRun.errorAck');
	assert.equal(groupRunRefusalKey(new DbError('group_run_limit_reached', 'P0001')), 'groupRun.errorLimit');
	assert.equal(groupRunRefusalKey(new DbError('host_run_public', '42501')), 'groupRun.errorStaysPublic');
	assert.equal(
		groupRunRefusalKey(new DbError('host_run_meeting_point_required', '22023')),
		'groupRun.errorPlaceRequired',
	);
	assert.equal(
		groupRunRefusalKey(new DbError('post_group_run: display name required', '22023')),
		'groupRun.errorDisplayName',
	);
	assert.equal(groupRunRefusalKey(new DbError('post_group_run: invalid weekday XX', '22023')), 'groupRun.errorInvalid');
	assert.equal(groupRunRefusalKey({ code: 'P0001', message: 'group_run_limit_reached' }), 'groupRun.errorLimit');
});

test('groupRunRefusalKey — anything else is left to errorCopy, and a code inside a longer word is not a match', () => {
	assert.equal(groupRunRefusalKey(new TypeError('Failed to fetch')), null);
	assert.equal(groupRunRefusalKey(new DbError('permission denied', '42501')), null);
	assert.equal(groupRunRefusalKey(new DbError('host_run_public_extra', 'P0001')), null);
	assert.equal(groupRunRefusalKey(new DbError('invalid input', '22023')), null);
	assert.equal(groupRunRefusalKey(null), null);
});

test('groupRunDistanceMetres — converts the reader unit, blank is null, garbage is NaN', () => {
	assert.equal(groupRunDistanceMetres(5, 'km'), 5000);
	assert.equal(groupRunDistanceMetres('3.1', 'mi'), Math.round(3.1 * 1609.344));
	assert.equal(groupRunDistanceMetres('5,5', 'km'), 5500);
	assert.equal(groupRunDistanceMetres('', 'km'), null);
	assert.equal(groupRunDistanceMetres(null, 'km'), null);
	assert.ok(Number.isNaN(groupRunDistanceMetres('far', 'km')));
});

test('groupRunPaceSecPerKm — stores seconds per kilometre whatever the reader unit', () => {
	assert.equal(groupRunPaceSecPerKm(6, 0, 'km'), 360);
	assert.equal(groupRunPaceSecPerKm('5', '30', 'km'), 330);
	assert.equal(groupRunPaceSecPerKm(9, 39, 'mi'), 359.77);
	assert.equal(groupRunPaceSecPerKm(null, null, 'km'), null);
	assert.equal(groupRunPaceSecPerKm(6, null, 'km'), 360);
	assert.ok(Number.isNaN(groupRunPaceSecPerKm(6, 75, 'km')));
	assert.ok(Number.isNaN(groupRunPaceSecPerKm(0, 0, 'km')));
	assert.ok(Number.isNaN(groupRunPaceSecPerKm(5.5, 0, 'km')));
});

test('groupRunFieldsFrom — an edit opens with the stored distance and pace in the reader unit', () => {
	assert.deepEqual(groupRunFieldsFrom(5000, 360, 'km'), { distance: 5, paceMin: 6, paceSec: 0 });
	assert.deepEqual(groupRunFieldsFrom(4989, 300, 'mi'), { distance: 3.1, paceMin: 8, paceSec: 3 });
	assert.deepEqual(groupRunFieldsFrom(10000, null, 'mi'), { distance: 6.21, paceMin: null, paceSec: null });
	assert.deepEqual(groupRunFieldsFrom(null, null, 'km'), { distance: null, paceMin: null, paceSec: null });
	assert.deepEqual(groupRunFieldsFrom(null, 0, 'km'), { distance: null, paceMin: null, paceSec: null });
});

test('groupRunPaceSecPerKm — a pace typed per mile reads back as typed', () => {
	assert.equal(groupRunPaceSecPerKm(9, 0, 'mi'), 335.54);
	assert.deepEqual(groupRunFieldsFrom(null, groupRunPaceSecPerKm(9, 0, 'mi'), 'mi'), {
		distance: null,
		paceMin: 9,
		paceSec: 0,
	});
	assert.equal(groupRunPaceSecPerKm(8, 2, 'mi'), 299.5);
	assert.deepEqual(groupRunFieldsFrom(null, groupRunPaceSecPerKm(8, 2, 'mi'), 'mi'), {
		distance: null,
		paceMin: 8,
		paceSec: 2,
	});
});

test('groupRunProblems — a complete draft has none', () => {
	assert.deepEqual(groupRunProblems(draft(), 'km'), []);
	assert.deepEqual(groupRunProblems(draft({ distance: 5, paceMin: 6, paceSec: 15 }), 'km'), []);
});

test('groupRunProblems — names each missing or out-of-range field, in form order', () => {
	assert.deepEqual(
		groupRunProblems(
			draft({ title: ' ', weekday: '', time: '25:00', place: '', lat: null, distance: -1, paceSec: 90, ack: false }),
			'km',
		),
		['title', 'weekday', 'time', 'place', 'point', 'distance', 'pace', 'ack'],
	);
	assert.deepEqual(groupRunProblems(draft({ title: 'x'.repeat(121) }), 'km'), ['title']);
	assert.deepEqual(groupRunProblems(draft({ place: 'x'.repeat(81) }), 'km'), ['place']);
	assert.deepEqual(groupRunProblems(draft({ lat: 91 }), 'km'), ['point']);
	assert.deepEqual(groupRunProblems(draft({ distance: 600 }), 'km'), ['distance']);
});

test('groupRunProblems — the edit form needs no tick', () => {
	assert.deepEqual(groupRunProblems(draft({ ack: false }), 'km', { needAck: false }), []);
});

test('nextGroupRunStart — the weekday ahead in the run zone, today when the time is still to come', () => {
	// 2026-12-15 is a Tuesday. 12:00Z is 07:00 in New York.
	const now = new Date('2026-12-15T12:00:00Z');
	assert.equal(
		nextGroupRunStart('TU', '18:30', 'America/New_York', now).toISOString(),
		'2026-12-15T23:30:00.000Z',
	);
	assert.equal(
		nextGroupRunStart('TU', '06:00', 'America/New_York', now).toISOString(),
		'2026-12-22T11:00:00.000Z',
	);
	assert.equal(
		nextGroupRunStart('SA', '08:00', 'America/New_York', now).toISOString(),
		'2026-12-19T13:00:00.000Z',
	);
	assert.equal(nextGroupRunStart('MO', '08:00', 'Europe/London', now).toISOString(), '2026-12-21T08:00:00.000Z');
});

test('nextGroupRunStart — the day is the run zone day, not the UTC one', () => {
	// 03:00Z on Wednesday is still Tuesday evening in Los Angeles.
	const now = new Date('2026-12-16T03:00:00Z');
	assert.equal(
		nextGroupRunStart('TU', '20:00', 'America/Los_Angeles', now).toISOString(),
		'2026-12-16T04:00:00.000Z',
	);
});

test('nextGroupRunStart — a time the spring-forward gap skips moves forward by the gap', () => {
	// 2026-03-08 02:30 never happens in New York: clocks go 01:59 EST to 03:00 EDT.
	const now = new Date('2026-03-07T12:00:00Z');
	assert.equal(
		nextGroupRunStart('SU', '02:30', 'America/New_York', now).toISOString(),
		'2026-03-08T07:30:00.000Z',
	);
});

test('nextGroupRunStart — a time the fall-back overlap repeats takes the earlier instant', () => {
	// 2026-11-01 01:30 happens twice in New York: 05:30Z (EDT), then 06:30Z (EST).
	const now = new Date('2026-10-31T12:00:00Z');
	assert.equal(
		nextGroupRunStart('SU', '01:30', 'America/New_York', now).toISOString(),
		'2026-11-01T05:30:00.000Z',
	);
});

test('groupRunWeekdayTime — reads the start on the run clock', () => {
	assert.deepEqual(groupRunWeekdayTime('2026-12-15T23:30:00Z', 'America/New_York'), { weekday: 'TU', time: '18:30' });
	assert.deepEqual(groupRunWeekdayTime('2026-12-16T04:00:00Z', 'America/Los_Angeles'), { weekday: 'TU', time: '20:00' });
});

test('groupRunProblems — title and place are counted in code points', () => {
	const runner = String.fromCodePoint(0x1f3c3);
	assert.deepEqual(groupRunProblems(draft({ title: runner.repeat(120), place: runner.repeat(80) }), 'km'), []);
	assert.deepEqual(groupRunProblems(draft({ title: runner.repeat(121), place: runner.repeat(81) }), 'km'), ['title', 'place']);
});
