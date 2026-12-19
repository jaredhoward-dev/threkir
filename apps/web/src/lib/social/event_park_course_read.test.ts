import assert from 'node:assert/strict';
import { test } from 'node:test';
import { PARK_COURSE_SEARCH_FETCH } from './event_park_course_picker.ts';
import { fetchParkCourseOption, searchParkCoursesForEvent } from './event_park_course_read.ts';

interface Call {
	table: string;
	ops: [string, ...unknown[]][];
}

type Answer = { data?: unknown; error?: { message: string } };

/// A chainable stand-in for the client: each `from` takes the next answer.
function fakeClient(answers: Answer[]) {
	const calls: Call[] = [];
	const client = {
		from(table: string) {
			const call: Call = { table, ops: [] };
			calls.push(call);
			const next = answers[calls.length - 1] ?? {};
			const answer = { data: next.data ?? null, error: next.error ?? null };
			const builder: Record<string, unknown> = {
				then: (resolve: (v: typeof answer) => unknown, reject?: (e: unknown) => unknown) =>
					Promise.resolve(answer).then(resolve, reject),
			};
			for (const op of ['select', 'neq', 'regexIMatch', 'limit', 'eq']) {
				builder[op] = (...args: unknown[]) => {
					call.ops.push([op, ...args]);
					return builder;
				};
			}
			builder.maybeSingle = () => {
				call.ops.push(['maybeSingle']);
				return builder;
			};
			return builder;
		},
	};
	return { client: client as never, calls };
}

const course = (id: string, name: string, park: string, status = 'live') => ({
	id,
	status,
	parks: { name: park },
	global_segments: { name, distance_m: 5000 },
});

test('a query too short to search on reads nothing', async () => {
	const { client, calls } = fakeClient([]);
	assert.deepEqual(await searchParkCoursesForEvent(client, ' l '), []);
	assert.equal(calls.length, 0);
});

test('the search reads by course name and by park name, closed courses left out, as a literal pattern', async () => {
	const { client, calls } = fakeClient([
		{ data: [course('c1', 'Lake loop', 'Riverside')] },
		{ data: [course('c2', 'Ridge trail', 'Lakeside'), course('c1', 'Lake loop', 'Riverside')] },
	]);
	const found = await searchParkCoursesForEvent(client, 'lake.');
	assert.deepEqual(
		calls.map((c) => c.table),
		['park_courses', 'park_courses'],
	);
	for (const [i, column] of ['global_segments.name', 'parks.name'].entries()) {
		const ops = new Map(calls[i].ops.map(([op, ...args]) => [op, args]));
		assert.deepEqual(ops.get('neq'), ['status', 'closed']);
		assert.deepEqual(ops.get('regexIMatch'), [column, 'lake\\.']);
		assert.deepEqual(ops.get('limit'), [PARK_COURSE_SEARCH_FETCH]);
	}
	assert.deepEqual(
		found.map((o) => o.id),
		['c1', 'c2'],
	);
});

test('the two reads merge into one list, each course once, a name starting with the text first', async () => {
	const { client } = fakeClient([
		{ data: [course('c1', 'Old lake path', 'Riverside'), course('c3', 'Lake loop', 'Hill park')] },
		{ data: [course('c2', 'Ridge trail', 'Lakeside'), course('c1', 'Old lake path', 'Riverside')] },
	]);
	const found = await searchParkCoursesForEvent(client, 'lake');
	assert.deepEqual(
		found.map((o) => o.id),
		['c3', 'c1', 'c2'],
	);
	assert.deepEqual(found[0], { id: 'c3', name: 'Lake loop', parkName: 'Hill park', distanceM: 5000, status: 'live' });
});

test('a row whose park or segment the reader cannot see is dropped', async () => {
	const { client } = fakeClient([
		{ data: [{ id: 'c9', status: 'live', parks: null, global_segments: { name: 'Lake', distance_m: 1 } }] },
		{ data: [] },
	]);
	assert.deepEqual(await searchParkCoursesForEvent(client, 'lake'), []);
});

test('either failed search read throws', async () => {
	const byCourse = fakeClient([{ error: { message: 'boom' } }, { data: [] }]);
	await assert.rejects(searchParkCoursesForEvent(byCourse.client, 'lake'));
	const byPark = fakeClient([{ data: [] }, { error: { message: 'boom' } }]);
	await assert.rejects(searchParkCoursesForEvent(byPark.client, 'lake'));
});

test('the linked course is read by id whatever its status, and an unseen one is null', async () => {
	const closed = fakeClient([{ data: course('c1', 'Lake loop', 'Riverside', 'closed') }]);
	assert.deepEqual(await fetchParkCourseOption(closed.client, 'c1'), {
		id: 'c1',
		name: 'Lake loop',
		parkName: 'Riverside',
		distanceM: 5000,
		status: 'closed',
	});
	const ops = closed.calls[0].ops.map(([op]) => op);
	assert.deepEqual(ops, ['select', 'eq', 'maybeSingle']);
	assert.deepEqual(closed.calls[0].ops[1], ['eq', 'id', 'c1']);

	const gone = fakeClient([{ data: null }]);
	assert.equal(await fetchParkCourseOption(gone.client, 'c1'), null);
});

test('a failed linked course read throws', async () => {
	const { client } = fakeClient([{ error: { message: 'boom' } }]);
	await assert.rejects(fetchParkCourseOption(client, 'c1'));
});
