// The line survey report: the file's checked parse, the flagged-stretch rule
// and the text a review session reads.
// Run: node --test scripts/parks/lib/survey_report.test.mjs

import assert from 'node:assert/strict';
import test from 'node:test';

import {
	FLAG_MAX_IQR_M,
	FLAG_MIN_LENGTH_M,
	FLAG_OFFSET_M,
	MIN_RUNNERS,
	courseReportLines,
	flaggedStretches,
	lineLengthM,
	maxRunners,
	osmLink,
	parseLineSurvey,
	pointAlongLine,
	surveyReportText,
} from './survey_report.mjs';

const STATION = 10;

/**
 * @param {number} count
 * @param {{ runners?: number, offset?: number, iqr?: number, fromM?: number }} [shape]
 */
function stations(count, { runners = MIN_RUNNERS, offset = FLAG_OFFSET_M, iqr = 1, fromM = 0 } = {}) {
	return Array.from({ length: count }, (_, k) => ({ station_m: fromM + k * STATION, runners, median_offset_m: offset, iqr_m: iqr }));
}

/**
 * @param {object} [over]
 * @returns {any} loosely typed, so a case can bend one field out of shape
 */
function survey(over = {}) {
	return {
		pulled_at: '2026-12-08T20:00:00Z',
		station_length_m: STATION,
		courses: [
			{
				course: 'beaver-lake-trail',
				matcher_version: 4,
				line_version: 'a1b2c3',
				surveyed_at: '2026-12-07T03:00:00Z',
				stations: stations(3),
			},
		],
		...over,
	};
}

test('a well-formed survey parses, keeping its aggregates and nothing else', () => {
	const parsed = parseLineSurvey(JSON.stringify(survey()), 'f.json');
	assert.equal(parsed.station_length_m, STATION);
	assert.equal(parsed.courses.length, 1);
	assert.deepEqual(parsed.courses[0].stations[1], { station_m: 10, runners: 5, median_offset_m: 4, iqr_m: 1 });
	assert.equal(parsed.courses[0].line_version, 'a1b2c3');
	const numbered = survey();
	numbered.courses[0].line_version = 7;
	assert.equal(parseLineSurvey(JSON.stringify(numbered), 'f.json').courses[0].line_version, '7');
});

test('a station with no runners carries null offsets', () => {
	const s = survey();
	s.courses[0].stations = [{ station_m: 0, runners: 0, median_offset_m: null, iqr_m: null }];
	assert.equal(parseLineSurvey(JSON.stringify(s), 'f.json').courses[0].stations[0].median_offset_m, null);
});

test('a malformed survey is refused naming the file and the field', () => {
	/** @type {[(s: any) => void, RegExp][]} */
	const cases = [
		[(s) => delete s.pulled_at, /f\.json: pulled_at/],
		[(s) => (s.station_length_m = 0), /f\.json: station_length_m/],
		[(s) => (s.courses = {}), /f\.json: courses must be an array/],
		[(s) => (s.courses[0].course = 'Beaver Lake'), /courses\[0\]\.course must be a slug/],
		[(s) => (s.courses[0].matcher_version = 0), /courses\[0\]\.matcher_version/],
		[(s) => (s.courses[0].line_version = ''), /courses\[0\]\.line_version/],
		[(s) => (s.courses[0].surveyed_at = 5), /courses\[0\]\.surveyed_at/],
		[(s) => (s.courses[0].stations[1].station_m = 0), /stations\[1\]\.station_m must increase/],
		[(s) => (s.courses[0].stations[0].runners = 2.5), /stations\[0\]\.runners/],
		[(s) => (s.courses[0].stations[0].median_offset_m = 'four'), /stations\[0\]\.median_offset_m/],
		[(s) => (s.courses[0].stations[0].iqr_m = -1), /stations\[0\]\.iqr_m/],
		[(s) => (s.courses[0].stations[0].median_offset_m = null), /stations\[0\]: a station with runners needs its offsets/],
		[(s) => s.courses.push({ ...s.courses[0] }), /f\.json: a course appears twice/],
	];
	for (const [mutate, message] of cases) {
		const s = survey();
		mutate(s);
		assert.throws(() => parseLineSurvey(JSON.stringify(s), 'f.json'), message);
	}
	assert.throws(() => parseLineSurvey('{', 'f.json'), /f\.json: not JSON/);
});

test('five adjacent stations off to one side with a tight spread flag one stretch; four do not', () => {
	assert.deepEqual(flaggedStretches(stations(5), STATION), [{ from_m: 0, to_m: 50, mean_offset_m: FLAG_OFFSET_M, runners: MIN_RUNNERS }]);
	assert.deepEqual(flaggedStretches(stations(4), STATION), []);
	assert.equal(FLAG_MIN_LENGTH_M, 50);
});

test('a stretch breaks on a station below the floor, with a smaller offset, with a wider spread, or on a gap', () => {
	const thin = stations(11);
	thin[5].runners = MIN_RUNNERS - 1;
	assert.deepEqual(
		flaggedStretches(thin, STATION).map((s) => [s.from_m, s.to_m]),
		[
			[0, 50],
			[60, 110],
		],
	);
	const straight = stations(11);
	straight[5].median_offset_m = FLAG_OFFSET_M - 0.5;
	assert.deepEqual(flaggedStretches(straight, STATION).map((s) => [s.from_m, s.to_m]), [[0, 50], [60, 110]]);
	const scattered = stations(11);
	scattered[5].iqr_m = FLAG_MAX_IQR_M + 0.1;
	assert.deepEqual(flaggedStretches(scattered, STATION).map((s) => [s.from_m, s.to_m]), [[0, 50], [60, 110]]);
	const gapped = [...stations(5), ...stations(5, { fromM: 70 })];
	assert.deepEqual(flaggedStretches(gapped, STATION).map((s) => [s.from_m, s.to_m]), [[0, 50], [70, 120]]);
	assert.deepEqual(flaggedStretches(stations(5, { iqr: FLAG_MAX_IQR_M }), STATION).length, 1, 'the spread limit is inclusive');
});

test('a stretch is one side of the line: a flip of sign starts another', () => {
	const flipped = [...stations(5, { offset: -5 }), ...stations(5, { offset: 5, fromM: 50 })];
	const out = flaggedStretches(flipped, STATION);
	assert.deepEqual(
		out.map((s) => [s.from_m, s.to_m, s.mean_offset_m]),
		[
			[0, 50, -5],
			[50, 100, 5],
		],
	);
});

test('a stretch reports its mean offset and the fewest runners any of its stations has', () => {
	const mixed = stations(5, { offset: 4 });
	mixed[2].median_offset_m = 6;
	mixed[3].runners = 9;
	const [s] = flaggedStretches(mixed, STATION);
	assert.equal(s.mean_offset_m, 4.4);
	assert.equal(s.runners, MIN_RUNNERS);
	assert.equal(maxRunners(mixed), 9);
	assert.equal(maxRunners([]), 0);
});

test('a point along a line is interpolated by distance and clamped to the ends', () => {
	const line = [
		{ lat: 37.5, lng: -77.5 },
		{ lat: 37.5009, lng: -77.5 },
	];
	const mid = pointAlongLine(line, 50);
	assert.ok(Math.abs(mid.lat - 37.50045) < 0.00002, `${mid.lat}`);
	assert.equal(mid.lng, -77.5);
	assert.deepEqual(pointAlongLine(line, -3), line[0]);
	assert.deepEqual(pointAlongLine(line, 5000), line[1]);
});

test('the map link puts a marker on the point and zooms to the trail', () => {
	assert.equal(
		osmLink({ lat: 37.50045, lng: -77.5 }),
		'https://www.openstreetmap.org/?mlat=37.500450&mlon=-77.500000#map=18/37.500450/-77.500000',
	);
});

const LINE = [
	{ lat: 37.5, lng: -77.5 },
	{ lat: 37.509, lng: -77.5 },
];

test('a course with a flagged stretch prints where, which side, how many runners and a map link to its middle', () => {
	const lines = courseReportLines(
		{ course: 'beaver-lake-trail', matcher_version: 4, line_version: 'a1b2c3', surveyed_at: '2026-12-07', stations: stations(6, { offset: -4.6, runners: 7 }) },
		STATION,
		LINE,
	);
	assert.equal(lines[0], '  beaver-lake-trail (matcher 4, line a1b2c3, surveyed 2026-12-07)');
	assert.equal(lines[1], '    0-60 m: runners 4.6 m left of the line over 60 m, 7 runners');
	assert.match(lines[2], /^ {6}https:\/\/www\.openstreetmap\.org\/\?mlat=37\.50027\d&mlon=-77\.500000#map=18\//);
	assert.equal(lines.length, 3);
});

test('a stretch reaching the finish ends at the line, not a whole station past it', () => {
	// 55 m of line: six stations, the last one 5 m long.
	const line = [
		{ lat: 37.5, lng: -77.5 },
		{ lat: 37.5 + 55 / 111_195, lng: -77.5 },
	];
	assert.ok(Math.abs(lineLengthM(line) - 55) < 0.05, `${lineLengthM(line)}`);
	const [stretch] = flaggedStretches(stations(6), STATION, lineLengthM(line));
	assert.ok(Math.abs(stretch.to_m - 55) < 0.05, `${stretch.to_m}`);
	assert.equal(flaggedStretches(stations(6), STATION)[0].to_m, 60);
	const lines = courseReportLines(
		{ course: 'c', matcher_version: 4, line_version: '1', surveyed_at: 'd', stations: stations(6) },
		STATION,
		line,
	);
	assert.match(lines[1], /^ {4}0-55(\.\d+)? m: /);
});

test('a course the manifest no longer names gets its stretch but no map link', () => {
	const lines = courseReportLines(
		{ course: 'gone', matcher_version: 4, line_version: '1', surveyed_at: '2026-12-07', stations: stations(5) },
		STATION,
		null,
	);
	assert.equal(lines[2], '      no map link: the manifest does not name this course');
});

test('a course with nothing flagged says so, and one short of runners everywhere says how many it has', () => {
	const clean = courseReportLines(
		{ course: 'c', matcher_version: 4, line_version: '1', surveyed_at: 'd', stations: stations(20, { offset: 1 }) },
		STATION,
		LINE,
	);
	assert.equal(clean[1], '    no stretch flagged: no 50 m with a median offset of 4 m or more and a spread of 6 m or less among stations with 5 or more runners');
	const few = courseReportLines(
		{ course: 'c', matcher_version: 4, line_version: '1', surveyed_at: 'd', stations: stations(20, { runners: 3, offset: 9 }) },
		STATION,
		LINE,
	);
	assert.equal(few[1], '    too few runners: at most 3 distinct runners at any station, 5 needed');
	const one = courseReportLines({ course: 'c', matcher_version: 4, line_version: '1', surveyed_at: 'd', stations: stations(2, { runners: 1 }) }, STATION, LINE);
	assert.equal(one[1], '    too few runners: at most 1 distinct runner at any station, 5 needed');
});

test('the report heads each park with when it was pulled, and says when no survey exists at all', () => {
	const text = surveyReportText([{ park: 'us-va/pocahontas', survey: parseLineSurvey(JSON.stringify(survey()), 'f'), lines: new Map([['beaver-lake-trail', LINE]]) }]);
	assert.match(text, /^us-va\/pocahontas \(pulled 2026-12-08T20:00:00Z, stations every 10 m\)\n {2}beaver-lake-trail \(matcher 4/);
	assert.match(text, /no stretch flagged/);
	assert.match(surveyReportText([]), /^No line survey has been pulled: no catalogue\/<region>\/<park>\/line_survey\.json exists\./);
	const empty = surveyReportText([{ park: 'us-va/x', survey: parseLineSurvey(JSON.stringify(survey({ courses: [] })), 'f'), lines: new Map() }]);
	assert.match(empty, /\n {2}no course surveyed$/);
});
