// The line survey pull: the checked rows, the staleness rule, the files a
// pull writes and that writing them twice changes nothing.
// Run: node --test scripts/parks/lib/survey_pull.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import { parseLineSurvey } from './survey_report.mjs';
import {
	LOCAL_CONNECTION,
	STATION_LENGTH_M,
	SURVEY_COLUMNS,
	SURVEY_PULL_SCRIPT,
	connectionFromEnv,
	lineSurveyText,
	parseSurveyRows,
	pullSummary,
	scrubbed,
	shapeSurveys,
	surveyStaleness,
} from './survey_pull.mjs';

const LINE = 'a3f1c0de9b7742d18e6f5a4b3c2d1e0f';
const OLD_LINE = '00000000000000000000000000000000';

/**
 * @param {Partial<import('./survey_pull.mjs').SurveyRow>} [over]
 * @returns {import('./survey_pull.mjs').SurveyRow}
 */
function row(over = {}) {
	return {
		region: 'us-va',
		park: 'pocahontas',
		course: 'beaver-lake-trail',
		matcher_version: 4,
		line_version: LINE,
		current_matcher_version: 4,
		current_line_version: LINE,
		station_m: 0,
		runners: 7,
		median_offset_m: -4.6,
		iqr_m: 1.2,
		surveyed_at: '2026-12-07T05:17:03Z',
		...over,
	};
}

/** @param {import('./survey_pull.mjs').SurveyRow[]} rows */
function table(rows) {
	return { header: SURVEY_COLUMNS, rows: rows.map((r) => SURVEY_COLUMNS.map((name) => String(/** @type {Record<string, unknown>} */ (r)[name]))) };
}

const CATALOGUE = [
	{ dir: 'us-va/pocahontas', park: 'pocahontas', courses: ['beaver-lake-trail', 'swift-creek-5k'] },
	{ dir: 'us-va/cold-harbor', park: 'cold-harbor', courses: ['cold-harbor-5k'] },
];

test('the query is one read-only transaction that is rolled back and selects the columns in order', () => {
	assert.match(SURVEY_PULL_SCRIPT, /^\\set ON_ERROR_STOP on\nbegin;\nset transaction read only;\n/);
	assert.match(SURVEY_PULL_SCRIPT, /rollback;\n$/);
	assert.doesNotMatch(SURVEY_PULL_SCRIPT, /\b(insert|update|delete|commit|run_id|user_id|track_url|course_line_survey_source)\b/i);
	const selectList = SURVEY_PULL_SCRIPT.slice(SURVEY_PULL_SCRIPT.indexOf('select '), SURVEY_PULL_SCRIPT.indexOf('  from '));
	const selected = [...selectList.matchAll(/(?:\bas |s\.)([a-z_]+),?\n/g)].map((m) => m[1]);
	assert.deepEqual(selected, SURVEY_COLUMNS);
});

test('the password is taken from SUPABASE_DB_PASSWORD and stripped from the URL', () => {
	assert.deepEqual(
		connectionFromEnv({ SUPABASE_DB_URL: 'postgresql://postgres.ref:p@ss:w%rd@db.example.com:5432/postgres?sslmode=require', SUPABASE_DB_PASSWORD: 'real' }),
		{ url: 'postgresql://postgres.ref@db.example.com:5432/postgres?sslmode=require', password: 'real' },
	);
	assert.deepEqual(connectionFromEnv({ SUPABASE_DB_URL: 'postgres://reader@db.example.com/postgres' }), {
		url: 'postgres://reader@db.example.com/postgres',
		password: null,
	});
});

test('a URL that carries its own password is refused without being quoted', () => {
	const env = { SUPABASE_DB_URL: 'postgresql://postgres:hunter2@surveyhost:5432/postgres' }; // trufflehog:ignore -- placeholder fixture (surveyhost), not a credential
	assert.throws(
		() => connectionFromEnv(env),
		(err) => err instanceof Error && /SUPABASE_DB_PASSWORD/.test(err.message) && !err.message.includes('hunter2') && !err.message.includes('surveyhost'),
	);
	assert.throws(() => connectionFromEnv({}), /SUPABASE_DB_URL is not set/);
	assert.throws(
		() => connectionFromEnv({ SUPABASE_DB_URL: 'postgresql://reader@db.example.com/postgres?sslmode=require&password=x', SUPABASE_DB_PASSWORD: 'real' }), // trufflehog:ignore -- placeholder fixture (db.example.com), not a credential
		/carries a password parameter/,
	);
	assert.throws(
		() => connectionFromEnv({ SUPABASE_DB_URL: 'https://db.example.com/x?secret=hunter2' }),
		(err) => err instanceof Error && /postgresql:\/\//.test(err.message) && !err.message.includes('hunter2'),
	);
});

test('the local connection is the local stack and no other host', () => {
	assert.match(LOCAL_CONNECTION.url, /^postgresql:\/\/postgres@127\.0\.0\.1:24322\//);
});

test('an error has the password blanked', () => {
	assert.equal(scrubbed('FATAL: bad hunter2 for user', 'hunter2'), 'FATAL: bad [redacted] for user');
	assert.equal(scrubbed('FATAL: no', null), 'FATAL: no');
});

test('rows parse to numbers, and an empty result is no rows', () => {
	assert.deepEqual(parseSurveyRows(table([row()])), [row()]);
	assert.deepEqual(parseSurveyRows({ header: [], rows: [] }), []);
	assert.deepEqual(parseSurveyRows({ header: SURVEY_COLUMNS, rows: [] }), []);
});

test('a row out of shape stops the pull', () => {
	/** @type {[Partial<Record<string, unknown>>, RegExp][]} */
	const cases = [
		[{ region: 'US-VA' }, /row 1: region/],
		[{ park: 'Pocahontas' }, /row 1: park/],
		[{ course: '../x' }, /row 1: course/],
		[{ matcher_version: 0 }, /matcher version must be 1 or more/],
		[{ runners: '7.5' }, /runners is not a non-negative integer/],
		[{ line_version: '' }, /line version is empty/],
		[{ station_m: 25 }, /not on the 10 m grid/],
		[{ median_offset_m: 'NaN' }, /median_offset_m is not a number/],
		[{ iqr_m: -1 }, /iqr_m is not a non-negative number/],
		[{ surveyed_at: '2026-12-07 05:17:03+00' }, /surveyed_at is not a UTC timestamp/],
	];
	for (const [over, message] of cases) {
		assert.throws(() => parseSurveyRows(table([/** @type {any} */ ({ ...row(), ...over })])), message);
	}
	assert.throws(() => parseSurveyRows({ header: ['park'], rows: [['x']] }), /returned columns park, expected region,/);
});

test('a survey is current only on the course line and matcher version of today, the line checked first', () => {
	assert.equal(surveyStaleness(row()), 'current');
	assert.equal(surveyStaleness(row({ line_version: OLD_LINE })), 'stale_line');
	assert.equal(surveyStaleness(row({ matcher_version: 3 })), 'stale_matcher');
	assert.equal(surveyStaleness(row({ line_version: OLD_LINE, matcher_version: 3 })), 'stale_line');
});

test('current surveys land in their park file, courses by slug and stations along the course', () => {
	const rows = [
		row({ course: 'swift-creek-5k', station_m: 20, runners: 9, median_offset_m: 0.4, iqr_m: 2 }),
		row({ station_m: 30, surveyed_at: '2026-12-07T05:17:04Z' }),
		row({ station_m: 0 }),
		row({ park: 'cold-harbor', course: 'cold-harbor-5k', station_m: 10, runners: 5, median_offset_m: 6, iqr_m: 0 }),
	];
	const { files, counts } = shapeSurveys(rows, CATALOGUE);
	assert.deepEqual([...files.keys()], ['us-va/cold-harbor', 'us-va/pocahontas']);
	assert.deepEqual(files.get('us-va/pocahontas'), {
		station_length_m: STATION_LENGTH_M,
		courses: [
			{
				course: 'beaver-lake-trail',
				matcher_version: 4,
				line_version: LINE,
				surveyed_at: '2026-12-07T05:17:04Z',
				stations: [
					{ station_m: 0, runners: 7, median_offset_m: -4.6, iqr_m: 1.2 },
					{ station_m: 30, runners: 7, median_offset_m: -4.6, iqr_m: 1.2 },
				],
			},
			{
				course: 'swift-creek-5k',
				matcher_version: 4,
				line_version: LINE,
				surveyed_at: '2026-12-07T05:17:03Z',
				stations: [{ station_m: 20, runners: 9, median_offset_m: 0.4, iqr_m: 2 }],
			},
		],
	});
	assert.deepEqual(counts, { surveys: 3, stations: 4, stale_line: 0, stale_matcher: 0, not_in_catalogue: 0, emptied: 0 });
});

test('the file is the same bytes whatever order the rows arrive in, and the report parses it', () => {
	const rows = [row({ station_m: 0 }), row({ station_m: 10 }), row({ course: 'swift-creek-5k', station_m: 0 })];
	const text = lineSurveyText(/** @type {any} */ (shapeSurveys(rows, CATALOGUE).files.get('us-va/pocahontas')));
	const again = lineSurveyText(/** @type {any} */ (shapeSurveys([...rows].reverse(), CATALOGUE).files.get('us-va/pocahontas')));
	assert.equal(again, text);
	assert.ok(text.endsWith('\n'));
	assert.ok(text.includes('\n    {"station_m":10,"runners":7,"median_offset_m":-4.6,"iqr_m":1.2}'));
	assert.doesNotMatch(text, /pulled_at/);
	const parsed = parseLineSurvey(text, 'f.json');
	assert.equal(parsed.station_length_m, STATION_LENGTH_M);
	assert.deepEqual(
		parsed.courses.map((c) => [c.course, c.stations.length]),
		[
			['beaver-lake-trail', 2],
			['swift-creek-5k', 1],
		],
	);
});

test('a survey of an old line or under an old matcher is counted and left out, beside the current one', () => {
	const rows = [
		row({ station_m: 0 }),
		row({ station_m: 0, line_version: OLD_LINE, median_offset_m: 9 }),
		row({ station_m: 10, line_version: OLD_LINE, median_offset_m: 9 }),
		row({ station_m: 0, matcher_version: 3, median_offset_m: 8 }),
	];
	const { files, counts } = shapeSurveys(rows, CATALOGUE);
	const file = /** @type {any} */ (files.get('us-va/pocahontas'));
	assert.equal(file.courses.length, 1);
	assert.deepEqual(file.courses[0].stations, [{ station_m: 0, runners: 7, median_offset_m: -4.6, iqr_m: 1.2 }]);
	assert.deepEqual(counts, { surveys: 1, stations: 1, stale_line: 1, stale_matcher: 1, not_in_catalogue: 0, emptied: 0 });
});

test('a park with only stale surveys gets no file, unless it has one, which is then emptied', () => {
	const stale = [row({ line_version: OLD_LINE })];
	assert.equal(shapeSurveys(stale, CATALOGUE).files.size, 0);
	const { files, counts } = shapeSurveys(stale, CATALOGUE, { existing: ['us-va/pocahontas'] });
	assert.deepEqual(files.get('us-va/pocahontas'), { station_length_m: STATION_LENGTH_M, courses: [] });
	assert.equal(counts.emptied, 1);
	assert.equal(counts.stale_line, 1);
	assert.deepEqual(parseLineSurvey(lineSurveyText(/** @type {any} */ (files.get('us-va/pocahontas'))), 'f.json').courses, []);
});

test('a survey the committed catalogue does not name is counted and written nowhere', () => {
	const rows = [row({ park: 'not-built' }), row({ course: 'dropped-course' }), row({ course: 'dropped-course', station_m: 10 })];
	const { files, counts } = shapeSurveys(rows, CATALOGUE);
	assert.equal(files.size, 0);
	assert.equal(counts.not_in_catalogue, 2);
});

test('the park is found by its manifest slug, not by the directory name', () => {
	const { files } = shapeSurveys([row({ park: 'pocahontas-state-park' })], [{ dir: 'us-va/pocahontas', park: 'pocahontas-state-park', courses: ['beaver-lake-trail'] }]);
	assert.deepEqual([...files.keys()], ['us-va/pocahontas']);
	assert.throws(
		() => shapeSurveys([], [CATALOGUE[0], { ...CATALOGUE[0], dir: 'us-nc/pocahontas' }]),
		/two catalogue directories name the same park slug/,
	);
});

test('--region and --park narrow the pull, the emptying included', () => {
	const rows = [row(), row({ park: 'cold-harbor', course: 'cold-harbor-5k' }), row({ region: 'us-nc', park: 'not-built' })];
	const one = shapeSurveys(rows, CATALOGUE, { existing: ['us-va/pocahontas', 'us-nc/umstead'], only: { park: 'cold-harbor' } });
	assert.deepEqual([...one.files.keys()], ['us-va/cold-harbor']);
	assert.deepEqual(one.counts, { surveys: 1, stations: 1, stale_line: 0, stale_matcher: 0, not_in_catalogue: 0, emptied: 0 });
	const region = shapeSurveys(rows, CATALOGUE, { existing: ['us-nc/umstead'], only: { region: 'us-nc' } });
	assert.deepEqual([...region.files.keys()], ['us-nc/umstead']);
	assert.equal(region.counts.not_in_catalogue, 1);
	assert.equal(region.counts.emptied, 1);
});

test('a station stored twice in one survey stops the pull', () => {
	assert.throws(() => shapeSurveys([row(), row()], CATALOGUE), /us-va\/pocahontas beaver-lake-trail: station 0 m appears twice/);
});

test('the summary is counts, with a line per thing left out', () => {
	const counts = { surveys: 3, stations: 41, stale_line: 1, stale_matcher: 2, not_in_catalogue: 1, emptied: 1 };
	assert.equal(
		pullSummary(counts, { changed: 2, unchanged: 1, dryRun: true }),
		[
			'3 current survey(s), 41 station(s), in 3 park file(s)',
			'would change 2 file(s), 1 already up to date',
			'1 existing file(s) left with no course: no current survey remains for the park',
			'1 survey(s) skipped: measured against a line the course no longer has',
			'2 survey(s) skipped: measured under an earlier matcher version',
			'1 survey(s) skipped: the committed catalogue does not name the park or the course',
		].join('\n'),
	);
	assert.equal(
		pullSummary({ surveys: 0, stations: 0, stale_line: 0, stale_matcher: 0, not_in_catalogue: 0, emptied: 0 }, { changed: 0, unchanged: 0, dryRun: false }),
		'0 current survey(s), 0 station(s), in 0 park file(s)\nchanged 0 file(s), 0 already up to date',
	);
});
