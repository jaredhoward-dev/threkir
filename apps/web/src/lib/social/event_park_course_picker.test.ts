import { describe, it } from 'node:test';
import assert from 'node:assert/strict';

import { DbError } from '../core/supabase_error';
import {
	isParkCourseNotLiveError,
	mergeParkCourseOptions,
	parkCourseIdForSave,
	parkCourseIsPickable,
	parkCourseOptionFromRow,
	parkCourseSearchPattern,
	type ParkCourseOption,
} from './event_park_course_picker';

function option(id: string, name: string, parkName = 'Pony Pasture', status = 'open'): ParkCourseOption {
	return { id, name, parkName, distanceM: 5000, status };
}

describe('parkCourseSearchPattern', () => {
	it('is null until two characters are typed', () => {
		assert.equal(parkCourseSearchPattern(''), null);
		assert.equal(parkCourseSearchPattern(' a '), null);
		assert.equal(parkCourseSearchPattern('ab'), '%ab%');
	});

	it('trims and makes the wildcard characters literal', () => {
		assert.equal(parkCourseSearchPattern('  river loop '), '%river loop%');
		assert.equal(parkCourseSearchPattern('100%_a\\b'), '%100\\%\\_a\\\\b%');
	});
});

describe('parkCourseOptionFromRow', () => {
	it('reads the name and distance from the segment and the park name from the park', () => {
		assert.deepEqual(
			parkCourseOptionFromRow({
				id: 'c1',
				status: 'seasonal',
				parks: { name: 'Belle Isle' },
				global_segments: { name: 'Island Loop', distance_m: 2400 },
			}),
			{ id: 'c1', name: 'Island Loop', parkName: 'Belle Isle', distanceM: 2400, status: 'seasonal' },
		);
	});

	it('drops a course whose park or segment is hidden', () => {
		const segment = { name: 'Island Loop', distance_m: 2400 };
		assert.equal(parkCourseOptionFromRow({ id: 'c1', status: 'open', parks: null, global_segments: segment }), null);
		assert.equal(
			parkCourseOptionFromRow({ id: 'c1', status: 'open', parks: { name: 'Belle Isle' }, global_segments: null }),
			null,
		);
	});
});

describe('mergeParkCourseOptions', () => {
	it('lists a course once when both reads return it', () => {
		const a = option('a', 'River Loop', 'River Park');
		assert.deepEqual(mergeParkCourseOptions([a], [a], 'river'), [a]);
	});

	it('puts a name that starts with the query first, then one that contains it, then park matches', () => {
		const starts = option('1', 'River Loop');
		const contains = option('2', 'Big River Loop');
		const park = option('3', 'Meadow Mile', 'River Park');
		assert.deepEqual(mergeParkCourseOptions([contains, starts], [park], ' RIVER ').map((o) => o.id), ['1', '2', '3']);
	});

	it('orders by name, then park, within a rank', () => {
		const b = option('1', 'Loop B');
		const a2 = option('2', 'Loop A', 'Zed Park');
		const a1 = option('3', 'Loop A', 'Alpha Park');
		assert.deepEqual(mergeParkCourseOptions([b, a2, a1], [], 'loop').map((o) => o.id), ['3', '2', '1']);
	});

	it('leaves out a closed course and keeps a seasonal one', () => {
		const closed = option('1', 'Loop A', 'Park', 'closed');
		const seasonal = option('2', 'Loop B', 'Park', 'seasonal');
		assert.deepEqual(mergeParkCourseOptions([closed, seasonal], [], 'loop'), [seasonal]);
	});

	it('stops at the limit', () => {
		const many = Array.from({ length: 5 }, (_, i) => option(String(i), `Loop ${i}`));
		assert.deepEqual(mergeParkCourseOptions(many, [], 'loop', 3).map((o) => o.id), ['0', '1', '2']);
	});
});

describe('parkCourseIsPickable', () => {
	it('is false only for a closed course', () => {
		assert.equal(parkCourseIsPickable(option('1', 'Loop', 'Park', 'open')), true);
		assert.equal(parkCourseIsPickable(option('1', 'Loop', 'Park', 'seasonal')), true);
		assert.equal(parkCourseIsPickable(option('1', 'Loop', 'Park', 'closed')), false);
	});
});

describe('parkCourseIdForSave', () => {
	it('keeps the picked course on a run or a ride', () => {
		assert.equal(parkCourseIdForSave('run', 'c1'), 'c1');
		assert.equal(parkCourseIdForSave('cycle', 'c1'), 'c1');
	});

	it('is null with nothing picked and on an event that is not athletic', () => {
		assert.equal(parkCourseIdForSave('run', ''), null);
		assert.equal(parkCourseIdForSave('class', 'c1'), null);
		assert.equal(parkCourseIdForSave('social', 'c1'), null);
	});
});

describe('isParkCourseNotLiveError', () => {
	it('recognises the trigger refusal as the data layer throws it', () => {
		assert.equal(isParkCourseNotLiveError(new DbError('event_park_course_not_live', '23514', 400)), true);
	});

	it('is false for another CHECK violation on the event and for other failures', () => {
		assert.equal(isParkCourseNotLiveError(new DbError('violates check constraint "events_category_check"', '23514')), false);
		assert.equal(isParkCourseNotLiveError(new DbError('event_park_course_not_live', '42501')), false);
		assert.equal(isParkCourseNotLiveError(new Error('event_park_course_not_live')), false);
		assert.equal(isParkCourseNotLiveError(null), false);
	});
});
