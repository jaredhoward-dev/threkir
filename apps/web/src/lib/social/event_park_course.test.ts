import { describe, expect, it } from 'vitest';
import type { Event } from '#lib/types.ts';
import {
	courseTimesOccurrence,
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
		expect(parseEventParkCourse(embed)).toEqual({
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
		expect(course?.name).toBe('Lake Loop 5 km');
		expect(course?.parkSlug).toBe('pocahontas');
	});

	it('is null for an event naming no course', () => {
		expect(parseEventParkCourse(null)).toBeNull();
		expect(parseEventParkCourse(undefined)).toBeNull();
		expect(parseEventParkCourse([])).toBeNull();
	});

	it('is null when row security hides the park or the segment', () => {
		expect(parseEventParkCourse({ ...embed, parks: null })).toBeNull();
		expect(parseEventParkCourse({ ...embed, global_segments: null })).toBeNull();
	});

	it('keeps a course with no usable length', () => {
		const course = parseEventParkCourse({ ...embed, global_segments: { name: 'Lake Loop 5 km', distance_m: null } });
		expect(course?.distanceM).toBeNull();
		expect(parseEventParkCourse({ ...embed, global_segments: { name: 'x', distance_m: 0 } })?.distanceM).toBeNull();
	});
});

describe('eventParkCourseHref', () => {
	it('builds the course page path from the region, park and course', () => {
		expect(eventParkCourseHref({ regionCode: 'US-VA', parkSlug: 'pocahontas', slug: 'lake-loop-5k' })).toBe(
			'/parks/us-va/pocahontas/lake-loop-5k',
		);
	});
});

describe('eventCourseClosure', () => {
	it('says nothing for an open course', () => {
		expect(eventCourseClosure({ status: 'open', seasonReopensOn: null }, 'en')).toBeNull();
		expect(eventCourseClosure({ status: 'open', seasonReopensOn: '2027-04-01' }, 'en')).toBeNull();
	});

	it('names a closed course', () => {
		expect(eventCourseClosure({ status: 'closed', seasonReopensOn: null }, 'en')).toEqual({ kind: 'closed' });
	});

	it('names a seasonal closure with its reopening day', () => {
		expect(eventCourseClosure({ status: 'seasonal', seasonReopensOn: '2027-04-01' }, 'en-US')).toEqual({
			kind: 'seasonal',
			reopens: 'Apr 1, 2027',
		});
	});

	it('names a seasonal closure with no usable day', () => {
		expect(eventCourseClosure({ status: 'seasonal', seasonReopensOn: null }, 'en')).toEqual({
			kind: 'seasonal',
			reopens: null,
		});
		expect(eventCourseClosure({ status: 'seasonal', seasonReopensOn: 'soon' }, 'en')).toEqual({
			kind: 'seasonal',
			reopens: null,
		});
	});
});

describe('eventCourseDistanceM', () => {
	it('is the derived distance when the event gives none', () => {
		expect(eventCourseDistanceM(null, 5012.4)).toBe(5012.4);
		expect(eventCourseDistanceM(undefined, '5012.4')).toBe(5012.4);
	});

	it('is null when the event has its own distance', () => {
		expect(eventCourseDistanceM(10000, 10000)).toBeNull();
	});

	it('is null when nothing was derived', () => {
		expect(eventCourseDistanceM(null, null)).toBeNull();
		expect(eventCourseDistanceM(null, 0)).toBeNull();
		expect(eventCourseDistanceM(null, 'x')).toBeNull();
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
		expect(times.map((t) => t.effortId)).toEqual(['e2', 'e3', 'e1']);
		expect(times[0]).toEqual({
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
		expect(times.map((t) => t.effortId)).toEqual(['fast']);
	});

	it('drops malformed rows', () => {
		expect(
			eventCourseTimesFromRows([
				null,
				row({ run_id: null }),
				row({ time_seconds: null }),
				row({ time_seconds: 0 }),
				row({ time_seconds: 'abc' }),
				row({ user_id: '' }),
			]),
		).toEqual([]);
	});

	it('is empty for no rows', () => {
		expect(eventCourseTimesFromRows(null)).toEqual([]);
		expect(eventCourseTimesFromRows([])).toEqual([]);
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
		expect(
			courseTimesOccurrence(event({ next_instance_start: '2027-03-06T08:00:00+00:00' }), new Date('2027-03-05T12:00:00Z')),
		).toBe('2027-03-06T08:00:00+00:00');
	});

	it('is the one-off that started today, though nothing is next', () => {
		expect(courseTimesOccurrence(event({ next_instance_start: null }), new Date('2027-03-06T10:00:00Z'))).toBe(
			'2027-03-06T08:00:00.000Z',
		);
	});

	it('stays on a one-off long after it', () => {
		expect(courseTimesOccurrence(event({ next_instance_start: null }), new Date('2027-06-01T10:00:00Z'))).toBe(
			'2027-03-06T08:00:00.000Z',
		);
	});

	it('keeps this week on a series for a day, then moves to next week', () => {
		const weekly = event({
			recurrence_freq: 'weekly',
			recurrence_byday: ['SA'],
			next_instance_start: '2027-03-13T08:00:00+00:00',
		});
		expect(courseTimesOccurrence(weekly, new Date('2027-03-06T09:30:00Z'))).toBe('2027-03-06T08:00:00.000Z');
		expect(courseTimesOccurrence(weekly, new Date('2027-03-07T09:30:00Z'))).toBe('2027-03-13T08:00:00+00:00');
	});

	it('is the last occurrence of a series that has ended', () => {
		const ended = event({
			recurrence_freq: 'weekly',
			recurrence_byday: ['SA'],
			recurrence_count: 2,
			next_instance_start: null,
		});
		expect(courseTimesOccurrence(ended, new Date('2027-05-01T09:30:00Z'))).toBe('2027-03-13T08:00:00.000Z');
	});
});
