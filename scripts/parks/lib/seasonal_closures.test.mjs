import assert from 'node:assert/strict';
import test from 'node:test';
import { MAX_CLOSURES, closedAllYear, closureDateForm, courseClosureOrThrow, seasonalClosuresByCourse } from './seasonal_closures.mjs';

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

test('courseClosureOrThrow: a closure with no reopening date is open-ended, written as null (decisions § 2866)', () => {
	assert.deepEqual(courseClosureOrThrow({ closed_from: null, reopens_on: null }, 'x'), { closed_from: null, reopens_on: null });
	assert.deepEqual(courseClosureOrThrow({ reopens_on: null }, 'x'), { closed_from: null, reopens_on: null });
	assert.deepEqual(courseClosureOrThrow({ closed_from: '2026-08-01', reopens_on: null }, 'x'), { closed_from: '2026-08-01', reopens_on: null });
	assert.throws(() => courseClosureOrThrow({ closed_from: '2026-08-01' }, 'x'), /needs reopens_on/);
	assert.throws(() => courseClosureOrThrow({ closed_from: '11-01', reopens_on: null }, 'x'), /no reopening date takes closed_from as YYYY-MM-DD/);
	assert.throws(() => courseClosureOrThrow({ closed_from: '2026-02-30', reopens_on: null }, 'x'), /closed_from 2026-02-30/);
	assert.throws(() => courseClosureOrThrow({ reopens_on: '' }, 'x'), /is not an MM-DD or YYYY-MM-DD date, or null/);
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
	const openEnded = seasonalClosuresByCourse(
		{ seasonal_closures: [{ ...prose, courses: 'all', closed_from: '2026-08-01', reopens_on: null }] },
		slugs,
	);
	assert.deepEqual(openEnded.get('a-10k'), [{ closed_from: '2026-08-01', reopens_on: null }]);
});

test('seasonalClosuresByCourse refuses a malformed entry', () => {
	const slugs = ['a-5k'];
	const refuse = (/** @type {any} */ entry, /** @type {RegExp} */ re) =>
		assert.throws(() => seasonalClosuresByCourse({ seasonal_closures: [entry] }, slugs), re);
	refuse({ ...prose, courses: 'all' }, /needs both courses and reopens_on/);
	refuse({ ...prose, courses: 'all', closed_from: '2026-08-01' }, /needs both courses and reopens_on/);
	refuse({ ...prose, reopens_on: null }, /needs both courses and reopens_on/);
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

test('a course takes at most the 20 closures the database allows', () => {
	assert.equal(MAX_CLOSURES, 20);
	const one = (/** @type {number} */ i) => ({ ...prose, courses: 'all', reopens_on: `2030-01-${String(i + 1).padStart(2, '0')}` });
	assert.doesNotThrow(() => seasonalClosuresByCourse({ seasonal_closures: Array.from({ length: 20 }, (_, i) => one(i)) }, ['a-5k']));
	assert.throws(
		() => seasonalClosuresByCourse({ seasonal_closures: Array.from({ length: 21 }, (_, i) => one(i)) }, ['a-5k']),
		/a-5k: 21 seasonal closures, over the 20/,
	);
});

test('yearly seasons that close a course every day are refused; back-to-back ones that leave a day are not', () => {
	const season = (/** @type {string} */ from, /** @type {string} */ reopens) => ({ ...prose, courses: 'all', closed_from: from, reopens_on: reopens });
	assert.throws(
		() => seasonalClosuresByCourse({ seasonal_closures: [season('01-01', '07-01'), season('07-01', '01-01')] }, ['a-5k']),
		/cover every day of the year/,
	);
	assert.equal(closedAllYear([{ closed_from: '11-01', reopens_on: '01-15' }, { closed_from: '01-15', reopens_on: '10-31' }]), false);
	assert.equal(closedAllYear([{ closed_from: '11-01', reopens_on: '01-15' }, { closed_from: '01-15', reopens_on: '11-01' }]), true);
	assert.equal(closedAllYear([{ closed_from: null, reopens_on: '2027-03-31' }]), false);
});
