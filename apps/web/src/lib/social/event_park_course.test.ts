import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import type { Event } from '#lib/types.ts';
import {
	courseTimesOccurrence,
	courseTimesPickedOccurrence,
	eventCourseClosure,
	eventCourseDistanceM,
	eventCourseTimesFromRows,
	eventParkCourseHref,
	parseEventParkCourse,
} from './event_park_course.ts';

const embed = {
	id: 'c1',
	slug: 'lake-loop-5k',
	status: 'open',
	season_reopens_on: null,
	global_segments: { name: 'Lake Loop 5 km', distance_m: 5012.4 },
	parks: { name: 'Pocahontas State Park', slug: 'pocahontas', region_code: 'US-VA' },
};

describe('parseEventParkCourse', () => {
	it('reads the embed', () => {
		assert.deepEqual(parseEventParkCourse(embed), {
			id: 'c1',
			slug: 'lake-loop-5k',
			name: 'Lake Loop 5 km',
			status: 'open',
			seasonReopensOn: null,
			distanceM: 5012.4,
			parkName: 'Pocahontas State Park',
			parkSlug: 'pocahontas',
			regionCode: 'US-VA',
		});
	});

	it('reads a to-many rendering of the same embed', () => {
		const course = parseEventParkCourse([{ ...embed, global_segments: [embed.global_segments], parks: [embed.parks] }]);
		assert.equal(course?.name, 'Lake Loop 5 km');
		assert.equal(course?.parkSlug, 'pocahontas');
	});

	it('is null for an event naming no course', () => {
		assert.equal(parseEventParkCourse(null), null);
		assert.equal(parseEventParkCourse(undefined), null);
		assert.equal(parseEventParkCourse([]), null);
	});

	it('is null when row security hides the park or the segment', () => {
		assert.equal(parseEventParkCourse({ ...embed, parks: null }), null);
		assert.equal(parseEventParkCourse({ ...embed, global_segments: null }), null);
	});

	it('keeps a course with no usable length', () => {
		const course = parseEventParkCourse({ ...embed, global_segments: { name: 'Lake Loop 5 km', distance_m: null } });
		assert.equal(course?.distanceM, null);
		assert.equal(parseEventParkCourse({ ...embed, global_segments: { name: 'x', distance_m: 0 } })?.distanceM, null);
	});
});

describe('eventParkCourseHref', () => {
	it('builds the course page path from the region, park and course', () => {
		assert.equal(eventParkCourseHref({ regionCode: 'US-VA', parkSlug: 'pocahontas', slug: 'lake-loop-5k' }), '/parks/us-va/pocahontas/lake-loop-5k');
	});
});

describe('eventCourseClosure', () => {
	it('says nothing for an open course', () => {
		assert.equal(eventCourseClosure({ status: 'open', seasonReopensOn: null }, 'en'), null);
		assert.equal(eventCourseClosure({ status: 'open', seasonReopensOn: '2027-04-01' }, 'en'), null);
	});

	it('names a closed course', () => {
		assert.deepEqual(eventCourseClosure({ status: 'closed', seasonReopensOn: null }, 'en'), { kind: 'closed' });
	});

	it('names a seasonal closure with its reopening day', () => {
		assert.deepEqual(eventCourseClosure({ status: 'seasonal', seasonReopensOn: '2027-04-01' }, 'en-US'), {
			kind: 'seasonal',
			reopens: 'Apr 1, 2027',
		});
	});

	it('names a seasonal closure with no usable day', () => {
		assert.deepEqual(eventCourseClosure({ status: 'seasonal', seasonReopensOn: null }, 'en'), {
			kind: 'seasonal',
			reopens: null,
		});
		assert.deepEqual(eventCourseClosure({ status: 'seasonal', seasonReopensOn: 'soon' }, 'en'), {
			kind: 'seasonal',
			reopens: null,
		});
	});
});

describe('eventCourseDistanceM', () => {
	it('is the derived distance when the event gives none', () => {
		assert.equal(eventCourseDistanceM(null, 5012.4), 5012.4);
		assert.equal(eventCourseDistanceM(undefined, '5012.4'), 5012.4);
	});

	it('is null when the event has its own distance', () => {
		assert.equal(eventCourseDistanceM(10000, 10000), null);
	});

	it('is null when nothing was derived', () => {
		assert.equal(eventCourseDistanceM(null, null), null);
		assert.equal(eventCourseDistanceM(null, 0), null);
		assert.equal(eventCourseDistanceM(null, 'x'), null);
	});
});

describe('eventCourseTimesFromRows', () => {
	const row = (over: Record<string, unknown>) => ({
		effort_id: 'e1',
		run_id: 'r1',
		user_id: 'u1',
		started_at: '2027-03-06T08:01:00+00:00',
		time_seconds: 1500,
		...over,
	});

	it('orders fastest first, earlier start first on a tie', () => {
		const times = eventCourseTimesFromRows([
			row({ effort_id: 'e1', user_id: 'u1', time_seconds: 1500 }),
			row({ effort_id: 'e2', user_id: 'u2', time_seconds: 1320.5 }),
			row({ effort_id: 'e3', user_id: 'u3', time_seconds: 1500, started_at: '2027-03-06T07:59:00+00:00' }),
		]);
		assert.deepEqual(times.map((t) => t.effortId), ['e2', 'e3', 'e1']);
		assert.deepEqual(times[0], {
			effortId: 'e2',
			runId: 'r1',
			userId: 'u2',
			startedAt: '2027-03-06T08:01:00+00:00',
			seconds: 1320.5,
		});
	});

	it('keeps one line per runner, the fastest', () => {
		const times = eventCourseTimesFromRows([
			row({ effort_id: 'slow', time_seconds: 1600 }),
			row({ effort_id: 'fast', time_seconds: 1400 }),
		]);
		assert.deepEqual(times.map((t) => t.effortId), ['fast']);
	});

	it('drops malformed rows', () => {
		assert.deepEqual(eventCourseTimesFromRows([
				null,
				row({ run_id: null }),
				row({ time_seconds: null }),
				row({ time_seconds: 0 }),
				row({ time_seconds: 'abc' }),
				row({ user_id: '' }),
			]), []);
	});

	it('is empty for no rows', () => {
		assert.deepEqual(eventCourseTimesFromRows(null), []);
		assert.deepEqual(eventCourseTimesFromRows([]), []);
	});
});

describe('courseTimesOccurrence', () => {
	const event = (over: Partial<Event> & { next_instance_start: string | null }) =>
		({
			starts_at: '2027-03-06T08:00:00.000Z',
			timezone: 'UTC',
			recurrence_freq: null,
			recurrence_byday: null,
			recurrence_until: null,
			recurrence_count: null,
			...over,
		}) as Event & { next_instance_start: string | null };

	it('is the next occurrence before the run', () => {
		assert.equal(courseTimesOccurrence(event({ next_instance_start: '2027-03-06T08:00:00+00:00' }), new Date('2027-03-05T12:00:00Z')), '2027-03-06T08:00:00+00:00');
	});

	it('is the one-off that started today, though nothing is next', () => {
		assert.equal(courseTimesOccurrence(event({ next_instance_start: null }), new Date('2027-03-06T10:00:00Z')), '2027-03-06T08:00:00.000Z');
	});

	it('stays on a one-off long after it', () => {
		assert.equal(courseTimesOccurrence(event({ next_instance_start: null }), new Date('2027-06-01T10:00:00Z')), '2027-03-06T08:00:00.000Z');
	});

	it('keeps this week on a series for a day, then moves to next week', () => {
		const weekly = event({
			recurrence_freq: 'weekly',
			recurrence_byday: ['SA'],
			next_instance_start: '2027-03-13T08:00:00+00:00',
		});
		assert.equal(courseTimesOccurrence(weekly, new Date('2027-03-06T09:30:00Z')), '2027-03-06T08:00:00.000Z');
		assert.equal(courseTimesOccurrence(weekly, new Date('2027-03-07T09:30:00Z')), '2027-03-13T08:00:00+00:00');
	});

	it('is the last occurrence of a series that has ended', () => {
		const ended = event({
			recurrence_freq: 'weekly',
			recurrence_byday: ['SA'],
			recurrence_count: 2,
			next_instance_start: null,
		});
		assert.equal(courseTimesOccurrence(ended, new Date('2027-05-01T09:30:00Z')), '2027-03-13T08:00:00.000Z');
	});
});

describe('courseTimesPickedOccurrence', () => {
	const weekly = {
		starts_at: '2027-03-06T08:00:00.000Z',
		timezone: 'UTC',
		recurrence_freq: 'weekly',
		recurrence_byday: ['SA'],
		recurrence_until: null,
		recurrence_count: null,
		next_instance_start: '2027-03-13T08:00:00+00:00',
	} as Event & { next_instance_start: string | null };
	const afterTheRun = new Date('2027-03-06T09:30:00Z');

	it('shows this morning\'s run when nothing is picked', () => {
		assert.equal(courseTimesPickedOccurrence(weekly, null, afterTheRun), '2027-03-06T08:00:00.000Z');
	});

	it('shows this morning\'s run while the pick is still the next occurrence, however it is spelled', () => {
		assert.equal(
			courseTimesPickedOccurrence(weekly, '2027-03-13T08:00:00.000Z', afterTheRun),
			'2027-03-06T08:00:00.000Z',
		);
	});

	it('keeps an occurrence the reader picked', () => {
		assert.equal(
			courseTimesPickedOccurrence(weekly, '2027-03-20T08:00:00.000Z', afterTheRun),
			'2027-03-20T08:00:00.000Z',
		);
	});

	it('is the next occurrence a day after the run', () => {
		assert.equal(
			courseTimesPickedOccurrence(weekly, null, new Date('2027-03-07T09:30:00Z')),
			'2027-03-13T08:00:00+00:00',
		);
	});
});
