import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { joinCourseParks } from './course_parks.ts';

const parks = [
	{ id: 'p1', name: 'Pocahontas' },
	{ id: 'p2', name: 'Shenandoah' },
];

test('each course gets its park, in the order the courses came', () => {
	const joined = joinCourseParks(
		[
			{ id: 'c2', park_id: 'p2' },
			{ id: 'c1', park_id: 'p1' },
			{ id: 'c3', park_id: 'p1' },
		],
		parks,
	);
	assert.deepEqual(
		joined.map((c) => [c.id, c.park.name]),
		[
			['c2', 'Shenandoah'],
			['c1', 'Pocahontas'],
			['c3', 'Pocahontas'],
		],
	);
});

test('a park with many courses is one object, not a copy per course', () => {
	const [a, b] = joinCourseParks(
		[
			{ id: 'c1', park_id: 'p1' },
			{ id: 'c3', park_id: 'p1' },
		],
		parks,
	);
	assert.equal(a.park, b.park);
	assert.equal(a.park, parks[0]);
});

test('a course whose park the reader cannot see is dropped, not shown parkless', () => {
	const joined = joinCourseParks(
		[
			{ id: 'c1', park_id: 'p1' },
			{ id: 'hidden', park_id: 'pulled' },
		],
		parks,
	);
	assert.deepEqual(
		joined.map((c) => c.id),
		['c1'],
	);
});

test('no parks read means no courses to list', () => {
	assert.deepEqual(joinCourseParks([{ id: 'c1', park_id: 'p1' }], []), []);
});
