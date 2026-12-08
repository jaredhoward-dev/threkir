import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { boundsOf, courseSearch, searchedCourseSlug, selectedCourseSlug, startSentence } from './course_preview';
import { parkSearchTerms } from './any_time_courses';
import type { GuideFormat, RouteGuide } from './route_guide';

const SLUGS = ['5k', '10k', 'beaver-lake'];

test('selectedCourseSlug: only a slug the park has', () => {
	assert.equal(selectedCourseSlug('?course=10k', SLUGS), '10k');
	assert.equal(selectedCourseSlug('course=beaver-lake&x=1', SLUGS), 'beaver-lake');
	assert.equal(selectedCourseSlug('?course=gone', SLUGS), null);
	assert.equal(selectedCourseSlug('?course=', SLUGS), null);
	assert.equal(selectedCourseSlug('', SLUGS), null);
});

test('courseSearch: sets or clears course and keeps the rest', () => {
	assert.equal(courseSearch('', '5k'), '?course=5k');
	assert.equal(courseSearch('?course=5k', '10k'), '?course=10k');
	assert.equal(courseSearch('?course=5k', null), '');
	assert.equal(courseSearch('?period=2026&course=5k', null), '?period=2026');
	assert.equal(courseSearch('?period=2026', 'a b'), '?period=2026&course=a+b');
});

test('searchedCourseSlug: the one course the words name, never the park itself', () => {
	const park = { name: 'Pocahontas State Park', regionCode: 'US-VA' };
	const courses = [
		{ slug: 'beaver-lake', name: 'Beaver Lake Trail' },
		{ slug: '5k', name: 'Swift Creek 5 km' },
		{ slug: '10k', name: 'Swift Creek 10 km' },
	];
	const slug = (query: string) => searchedCourseSlug(parkSearchTerms(query), park, courses);
	assert.equal(slug('beaver'), 'beaver-lake');
	assert.equal(slug('pocahontas beaver'), 'beaver-lake');
	// The park's own name or place: the park, with nothing picked.
	assert.equal(slug('pocahontas'), null);
	assert.equal(slug('virginia'), null);
	// Two courses match, so there is no one course to open.
	assert.equal(slug('swift'), null);
	assert.equal(slug(''), null);
	assert.equal(slug('nowhere'), null);
	assert.equal(searchedCourseSlug(['beaver'], park, []), null);
});

test('selectedCourseSlug: a slug the park no longer has selects nothing', () => {
	assert.equal(selectedCourseSlug('?course=retired-loop', SLUGS), null);
	assert.equal(selectedCourseSlug('?period=2026&course=retired-loop', SLUGS), null);
	assert.equal(selectedCourseSlug('?course=5k', []), null);
	// Never a near miss: the slug is matched whole.
	assert.equal(selectedCourseSlug('?course=5', SLUGS), null);
	assert.equal(selectedCourseSlug('?course=5K', SLUGS), null);
});

test('searchedCourseSlug: words in both the park name and one course name open the park, not the course', () => {
	const park = { name: 'Beaver Creek State Park', regionCode: 'US-VA' };
	const courses = [
		{ slug: 'beaver-lake', name: 'Beaver Lake Trail' },
		{ slug: 'ridge', name: 'Ridge Loop' },
	];
	const slug = (query: string) => searchedCourseSlug(parkSearchTerms(query), park, courses);
	assert.equal(slug('beaver'), null);
	assert.equal(slug('beaver creek'), null);
	// A word only the course has still finds it.
	assert.equal(slug('beaver lake'), 'beaver-lake');
	assert.equal(slug('ridge'), 'ridge');
});

test('boundsOf: frames every real point and skips the rest', () => {
	assert.deepEqual(
		boundsOf([
			[{ lat: 37.38, lng: -77.59 }, { lat: 37.4, lng: -77.53 }],
			[{ lat: 37.36, lng: -77.6 }],
		]),
		[[-77.6, 37.36], [-77.53, 37.4]],
	);
	assert.deepEqual(
		boundsOf([[{ lat: 0, lng: 0 }, { lat: Number.NaN, lng: 1 }, { lat: 95, lng: 0 }, { lat: 37.4, lng: -77.5 }]]),
		[[-77.5, 37.4], [-77.5, 37.4]],
	);
	assert.equal(boundsOf([]), null);
	assert.equal(boundsOf([[{ lat: 0, lng: 0 }]]), null);
});

const FMT: GuideFormat = {
	message: (key, params) => `${key}${params.name ? `:${params.name}` : ''}`,
	distance: (m) => `${m} m`,
	short: (m) => `${m} m`,
};

const guide = (gettingThere: string | null): RouteGuide => ({
	lang: 'en',
	gettingThere,
	steps: [
		{ kind: 'start', at_m: 0, name: 'Lake Trail' },
		{ kind: 'finish', at_m: 5000 },
	],
});

test('startSentence: the getting-there note first, in its own language', () => {
	assert.deepEqual(startSentence(guide('Start at the boat-ramp lot.'), FMT), {
		text: 'Start at the boat-ramp lot.',
		lang: 'en',
	});
});

test('startSentence: else the guide first line, in the reader language; nothing without a guide', () => {
	assert.deepEqual(startSentence(guide(null), FMT), { text: 'startNamed:Lake Trail', lang: null });
	assert.equal(startSentence(null, FMT), null);
});
