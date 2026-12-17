import { describe, expect, it } from 'vitest';

import { DbError } from '../core/supabase_error';
import {
	isParkCourseNotLiveError,
	mergeParkCourseOptions,
	parkCourseIdForSave,
	parkCourseOptionFromRow,
	parkCourseSearchPattern,
	type ParkCourseOption,
} from './event_park_course_picker';

function option(id: string, name: string, parkName = 'Pony Pasture', status = 'open'): ParkCourseOption {
	return { id, name, parkName, distanceM: 5000, status };
}

describe('parkCourseSearchPattern', () => {
	it('is null until two characters are typed', () => {
		expect(parkCourseSearchPattern('')).toBeNull();
		expect(parkCourseSearchPattern(' a ')).toBeNull();
		expect(parkCourseSearchPattern('ab')).toBe('%ab%');
	});

	it('trims and makes the wildcard characters literal', () => {
		expect(parkCourseSearchPattern('  river loop ')).toBe('%river loop%');
		expect(parkCourseSearchPattern('100%_a\\b')).toBe('%100\\%\\_a\\\\b%');
	});
});

describe('parkCourseOptionFromRow', () => {
	it('reads the name and distance from the segment and the park name from the park', () => {
		expect(
			parkCourseOptionFromRow({
				id: 'c1',
				status: 'seasonal',
				parks: { name: 'Belle Isle' },
				global_segments: { name: 'Island Loop', distance_m: 2400 },
			}),
		).toEqual({ id: 'c1', name: 'Island Loop', parkName: 'Belle Isle', distanceM: 2400, status: 'seasonal' });
	});

	it('drops a course whose park or segment is hidden', () => {
		const segment = { name: 'Island Loop', distance_m: 2400 };
		expect(parkCourseOptionFromRow({ id: 'c1', status: 'open', parks: null, global_segments: segment })).toBeNull();
		expect(
			parkCourseOptionFromRow({ id: 'c1', status: 'open', parks: { name: 'Belle Isle' }, global_segments: null }),
		).toBeNull();
	});
});

describe('mergeParkCourseOptions', () => {
	it('lists a course once when both reads return it', () => {
		const a = option('a', 'River Loop', 'River Park');
		expect(mergeParkCourseOptions([a], [a], 'river')).toEqual([a]);
	});

	it('puts a name that starts with the query first, then one that contains it, then park matches', () => {
		const starts = option('1', 'River Loop');
		const contains = option('2', 'Big River Loop');
		const park = option('3', 'Meadow Mile', 'River Park');
		expect(mergeParkCourseOptions([contains, starts], [park], ' RIVER ').map((o) => o.id)).toEqual(['1', '2', '3']);
	});

	it('orders by name, then park, within a rank', () => {
		const b = option('1', 'Loop B');
		const a2 = option('2', 'Loop A', 'Zed Park');
		const a1 = option('3', 'Loop A', 'Alpha Park');
		expect(mergeParkCourseOptions([b, a2, a1], [], 'loop').map((o) => o.id)).toEqual(['3', '2', '1']);
	});

	it('leaves out a closed course and keeps a seasonal one', () => {
		const closed = option('1', 'Loop A', 'Park', 'closed');
		const seasonal = option('2', 'Loop B', 'Park', 'seasonal');
		expect(mergeParkCourseOptions([closed, seasonal], [], 'loop')).toEqual([seasonal]);
	});

	it('stops at the limit', () => {
		const many = Array.from({ length: 5 }, (_, i) => option(String(i), `Loop ${i}`));
		expect(mergeParkCourseOptions(many, [], 'loop', 3).map((o) => o.id)).toEqual(['0', '1', '2']);
	});
});

describe('parkCourseIdForSave', () => {
	it('keeps the picked course on a run or a ride', () => {
		expect(parkCourseIdForSave('run', 'c1')).toBe('c1');
		expect(parkCourseIdForSave('cycle', 'c1')).toBe('c1');
	});

	it('is null with nothing picked and on an event that is not athletic', () => {
		expect(parkCourseIdForSave('run', '')).toBeNull();
		expect(parkCourseIdForSave('class', 'c1')).toBeNull();
		expect(parkCourseIdForSave('social', 'c1')).toBeNull();
	});
});

describe('isParkCourseNotLiveError', () => {
	it('recognises the trigger refusal as the data layer throws it', () => {
		expect(isParkCourseNotLiveError(new DbError('event_park_course_not_live', '23514', 400))).toBe(true);
	});

	it('is false for another CHECK violation on the event and for other failures', () => {
		expect(isParkCourseNotLiveError(new DbError('violates check constraint "events_category_check"', '23514'))).toBe(
			false,
		);
		expect(isParkCourseNotLiveError(new DbError('event_park_course_not_live', '42501'))).toBe(false);
		expect(isParkCourseNotLiveError(new Error('event_park_course_not_live'))).toBe(false);
		expect(isParkCourseNotLiveError(null)).toBe(false);
	});
});
