import assert from 'node:assert/strict';
import test from 'node:test';
import { closureDateForm, courseClosureOrThrow, seasonalClosuresByCourse } from './seasonal_closures.mjs';

const prose = { trails: 'The whole park', closure: 'Closed in winter.', source_urls: ['https://example.org/park'] };

test('closureDateForm tells a yearly MM-DD from a one-off date and refuses the rest', () => {
	assert.equal(closureDateForm('05-15'), 'yearly');
	assert.equal(closureDateForm('12-31'), 'yearly');
	assert.equal(closureDateForm('2027-03-31'), 'one_off');
	assert.equal(closureDateForm('2028-02-29'), 'one_off');
	for (const bad of ['02-29', '13-01', '04-31', '2027-02-29', '2027-3-31', '', null, 515]) {
		assert.equal(closureDateForm(bad), null, String(bad));
	}
});

test('courseClosureOrThrow: a yearly season needs both ends yearly; a one-off may omit its start', () => {
	assert.deepEqual(courseClosureOrThrow({ closed_from: '11-01', reopens_on: '04-15' }, 'x'), { closed_from: '11-01', reopens_on: '04-15' });
	assert.deepEqual(courseClosureOrThrow({ reopens_on: '2027-03-31' }, 'x'), { closed_from: null, reopens_on: '2027-03-31' });
	assert.throws(() => courseClosureOrThrow({ reopens_on: '04-15' }, 'x'), /a yearly season/);
	assert.throws(() => courseClosureOrThrow({ closed_from: '04-15', reopens_on: '04-15' }, 'x'), /same day/);
	assert.throws(() => courseClosureOrThrow({ closed_from: '11-01', reopens_on: '2027-03-31' }, 'x'), /a one-off closure/);
	assert.throws(() => courseClosureOrThrow({ closed_from: '2027-04-01', reopens_on: '2027-03-31' }, 'x'), /is not before/);
	assert.throws(() => courseClosureOrThrow({ reopens_on: 'spring' }, 'x'), /reopens_on spring/);
	assert.throws(() => courseClosureOrThrow(['05-15'], 'x'), /must be an object/);
});

test('seasonalClosuresByCourse maps "all", named slugs and prose-only entries', () => {
	const slugs = ['a-5k', 'a-10k'];
	const byCourse = seasonalClosuresByCourse(
		{
			seasonal_closures: [
				prose,
				{ ...prose, courses: 'all', closed_from: '11-01', reopens_on: '05-15' },
				{ ...prose, courses: ['a-10k'], reopens_on: '2027-03-31' },
				{ ...prose, courses: [], reopens_on: '2027-03-31' },
			],
		},
		slugs,
	);
	assert.deepEqual(byCourse.get('a-5k'), [{ closed_from: '11-01', reopens_on: '05-15' }]);
	assert.deepEqual(byCourse.get('a-10k'), [
		{ closed_from: '11-01', reopens_on: '05-15' },
		{ closed_from: null, reopens_on: '2027-03-31' },
	]);
	assert.deepEqual(seasonalClosuresByCourse(undefined, slugs).get('a-5k'), []);
});

test('seasonalClosuresByCourse refuses a malformed entry', () => {
	const slugs = ['a-5k'];
	const refuse = (/** @type {any} */ entry, /** @type {RegExp} */ re) =>
		assert.throws(() => seasonalClosuresByCourse({ seasonal_closures: [entry] }, slugs), re);
	refuse({ ...prose, courses: 'all' }, /needs both courses and reopens_on/);
	refuse({ ...prose, reopens_on: '05-15', closed_from: '11-01' }, /needs both courses and reopens_on/);
	refuse({ ...prose, courses: ['b-5k'], reopens_on: '2027-03-31' }, /names b-5k, which is not a course/);
	refuse({ ...prose, courses: 'some', reopens_on: '2027-03-31' }, /must be "all" or an array/);
	refuse({ ...prose, source_urls: [] }, /https source_url/);
	refuse({ ...prose, trails: '' }, /names no trails/);
	assert.throws(() => seasonalClosuresByCourse({ seasonal_closures: {} }, slugs), /must be an array/);
});

test('every committed park spec has well-formed seasonal closures', async () => {
	const fs = await import('node:fs');
	const path = await import('node:path');
	const root = path.join(import.meta.dirname, '..', 'catalogue');
	for (const region of fs.readdirSync(root)) {
		for (const park of fs.readdirSync(path.join(root, region))) {
			const spec = path.join(root, region, park, 'park.json');
			if (!fs.existsSync(spec)) continue;
			const parsed = JSON.parse(fs.readFileSync(spec, 'utf8'));
			const slugs = [...(parsed.courses ?? []), ...(parsed.race_courses ?? [])].map((c) => c.slug);
			assert.doesNotThrow(() => seasonalClosuresByCourse(parsed.trail_review, slugs), `${region}/${park}`);
		}
	}
});
