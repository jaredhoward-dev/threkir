// The line survey report (issue #1588, Slice 2): where a course's drawn line
// looks wrong, read from the aggregates `survey_pull.mjs` writes to
// `catalogue/<region>/<park>/line_survey.json`. The file holds no run, no
// runner and no fix: per course, per station, how many distinct runners, the
// median sideways offset of their tracks from the line (negative left,
// positive right of the drawn direction) and its interquartile range, as
// `internal/linesurvey` in apps/job_worker measures them.
//
// A stretch is flagged when, for FLAG_MIN_LENGTH_M or more of consecutive
// stations, each with MIN_RUNNERS or more runners, the median offset is at
// least FLAG_OFFSET_M to one side and the spread is at most FLAG_MAX_IQR_M:
// many runners, agreeing with each other, metres from the line. A wide spread
// is trees or a canyon, not a misdrawn line, and is left alone.

import { haversineM } from './course_geometry.mjs';

/** @typedef {import('./course_geometry.mjs').LatLng} LatLng */
/** @typedef {{ station_m: number, runners: number, median_offset_m: number | null, iqr_m: number | null }} SurveyStation */
/**
 * @typedef {{
 *   course: string,
 *   matcher_version: number,
 *   line_version: string,
 *   surveyed_at: string,
 *   stations: SurveyStation[],
 * }} CourseSurvey
 */
/** @typedef {{ pulled_at: string, station_length_m: number, courses: CourseSurvey[] }} LineSurvey */
/** @typedef {{ from_m: number, to_m: number, mean_offset_m: number, runners: number }} FlaggedStretch */

/**
 * The fewest distinct runners a station needs before it says anything: the
 * floor the vetted-runner rule uses (`flag_segment_effort`, migration
 * 20280110140002), which lives only in SQL, so it is restated here.
 */
export const MIN_RUNNERS = 5;
/** A median offset this far to one side flags a station. */
export const FLAG_OFFSET_M = 4;
/** An interquartile range wider than this is GPS scatter, not a misdrawn line. */
export const FLAG_MAX_IQR_M = 6;
/** Flagged stations must run on for at least this much course. */
export const FLAG_MIN_LENGTH_M = 50;

/**
 * @param {unknown} cond
 * @param {string} message
 * @returns {asserts cond}
 */
function check(cond, message) {
	if (!cond) throw new Error(message);
}

/** @param {unknown} v */
const isFiniteNumber = (v) => typeof v === 'number' && Number.isFinite(v);

/**
 * The parsed `line_survey.json`, every field checked, so a malformed pull
 * stops the report rather than printing a wrong one.
 *
 * @param {string} text
 * @param {string} file named in every error
 * @returns {LineSurvey}
 */
export function parseLineSurvey(text, file) {
	/** @type {any} */
	let raw;
	try {
		raw = JSON.parse(text);
	} catch (err) {
		throw new Error(`${file}: not JSON: ${/** @type {Error} */ (err).message}`);
	}
	check(raw !== null && typeof raw === 'object' && !Array.isArray(raw), `${file}: the survey must be an object`);
	check(typeof raw.pulled_at === 'string' && raw.pulled_at.length > 0, `${file}: pulled_at must be a timestamp string`);
	check(isFiniteNumber(raw.station_length_m) && raw.station_length_m > 0, `${file}: station_length_m must be a positive number`);
	check(Array.isArray(raw.courses), `${file}: courses must be an array`);
	/** @type {CourseSurvey[]} */
	const courses = raw.courses.map((/** @type {any} */ c, /** @type {number} */ i) => {
		const where = `${file}: courses[${i}]`;
		check(c !== null && typeof c === 'object', `${where} must be an object`);
		check(typeof c.course === 'string' && /^[a-z0-9-]+$/.test(c.course), `${where}.course must be a slug`);
		check(Number.isInteger(c.matcher_version) && c.matcher_version >= 1, `${where}.matcher_version must be a positive integer`);
		check(
			(typeof c.line_version === 'string' && c.line_version.length > 0) || Number.isInteger(c.line_version),
			`${where}.line_version must be a non-empty string or an integer`,
		);
		check(typeof c.surveyed_at === 'string' && c.surveyed_at.length > 0, `${where}.surveyed_at must be a timestamp string`);
		check(Array.isArray(c.stations), `${where}.stations must be an array`);
		let lastM = -Infinity;
		/** @type {SurveyStation[]} */
		const stations = c.stations.map((/** @type {any} */ s, /** @type {number} */ j) => {
			const at = `${where}.stations[${j}]`;
			check(s !== null && typeof s === 'object', `${at} must be an object`);
			check(isFiniteNumber(s.station_m) && s.station_m >= 0, `${at}.station_m must be a non-negative number`);
			check(s.station_m > lastM, `${at}.station_m must increase along the course`);
			lastM = s.station_m;
			check(Number.isInteger(s.runners) && s.runners >= 0, `${at}.runners must be a non-negative integer`);
			check(s.median_offset_m === null || isFiniteNumber(s.median_offset_m), `${at}.median_offset_m must be a number or null`);
			check(s.iqr_m === null || (isFiniteNumber(s.iqr_m) && s.iqr_m >= 0), `${at}.iqr_m must be a non-negative number or null`);
			check(s.runners === 0 || (s.median_offset_m !== null && s.iqr_m !== null), `${at}: a station with runners needs its offsets`);
			return { station_m: s.station_m, runners: s.runners, median_offset_m: s.median_offset_m, iqr_m: s.iqr_m };
		});
		return { course: c.course, matcher_version: c.matcher_version, line_version: String(c.line_version), surveyed_at: c.surveyed_at, stations };
	});
	const slugs = courses.map((c) => c.course);
	check(new Set(slugs).size === slugs.length, `${file}: a course appears twice`);
	return { pulled_at: raw.pulled_at, station_length_m: raw.station_length_m, courses };
}

/**
 * Whether a station on its own would be part of a flagged stretch, and on which side.
 *
 * @param {SurveyStation} s
 * @returns {-1 | 0 | 1} the side (-1 left, 1 right), 0 when it does not qualify
 */
function flagSide(s) {
	if (s.runners < MIN_RUNNERS || s.median_offset_m === null || s.iqr_m === null) return 0;
	if (Math.abs(s.median_offset_m) < FLAG_OFFSET_M || s.iqr_m > FLAG_MAX_IQR_M) return 0;
	return s.median_offset_m < 0 ? -1 : 1;
}

/**
 * The stretches of a course where the line looks wrong: runs of adjacent
 * qualifying stations on the same side, FLAG_MIN_LENGTH_M or longer. A
 * stretch's runner count is its smallest station's, the figure every station
 * in it can vouch for.
 *
 * @param {SurveyStation[]} stations in course order
 * @param {number} stationLengthM
 * @param {number} [lengthM] the line's length, when known: the last station is shorter than the rest unless the length is a whole number of stations, so a stretch reaching the finish ends there
 * @returns {FlaggedStretch[]}
 */
export function flaggedStretches(stations, stationLengthM, lengthM = Infinity) {
	/** @type {FlaggedStretch[]} */
	const out = [];
	/** @type {SurveyStation[]} */
	let run = [];
	let side = 0;
	const flush = () => {
		if (run.length * stationLengthM >= FLAG_MIN_LENGTH_M) {
			out.push({
				from_m: run[0].station_m,
				to_m: Math.min(run[run.length - 1].station_m + stationLengthM, lengthM),
				mean_offset_m: run.reduce((sum, s) => sum + /** @type {number} */ (s.median_offset_m), 0) / run.length,
				runners: Math.min(...run.map((s) => s.runners)),
			});
		}
		run = [];
		side = 0;
	};
	for (const s of stations) {
		const thisSide = flagSide(s);
		const adjacent = run.length > 0 && Math.abs(s.station_m - run[run.length - 1].station_m - stationLengthM) < 1e-6;
		if (thisSide === 0 || thisSide !== side || !adjacent) {
			flush();
			if (thisSide === 0) continue;
			side = thisSide;
		}
		run.push(s);
	}
	flush();
	return out;
}

/**
 * The most distinct runners any station of the course has.
 *
 * @param {SurveyStation[]} stations
 */
export function maxRunners(stations) {
	return stations.reduce((max, s) => Math.max(max, s.runners), 0);
}

/**
 * The length of a line in metres, summed over its hops.
 *
 * @param {LatLng[]} line
 */
export function lineLengthM(line) {
	let m = 0;
	for (let i = 0; i + 1 < line.length; i++) m += haversineM(line[i], line[i + 1]);
	return m;
}

/**
 * The point `m` metres along a line, clamped to its ends.
 *
 * @param {LatLng[]} line
 * @param {number} m
 * @returns {LatLng}
 */
export function pointAlongLine(line, m) {
	check(line.length >= 1, 'a line needs a point to measure along');
	if (m <= 0) return { lat: line[0].lat, lng: line[0].lng };
	let walked = 0;
	for (let i = 0; i + 1 < line.length; i++) {
		const hop = haversineM(line[i], line[i + 1]);
		if (walked + hop >= m && hop > 0) {
			const t = (m - walked) / hop;
			return { lat: line[i].lat + t * (line[i + 1].lat - line[i].lat), lng: line[i].lng + t * (line[i + 1].lng - line[i].lng) };
		}
		walked += hop;
	}
	const last = line[line.length - 1];
	return { lat: last.lat, lng: last.lng };
}

/**
 * An OpenStreetMap link with a marker on the point, zoomed to see a trail.
 *
 * @param {LatLng} p
 */
export function osmLink(p) {
	const lat = p.lat.toFixed(6);
	const lng = p.lng.toFixed(6);
	return `https://www.openstreetmap.org/?mlat=${lat}&mlon=${lng}#map=18/${lat}/${lng}`;
}

/**
 * The report lines for one surveyed course. `line` is the course's built
 * geometry, or null when the manifest no longer names the course.
 *
 * @param {CourseSurvey} survey
 * @param {number} stationLengthM
 * @param {LatLng[] | null} line
 * @returns {string[]}
 */
export function courseReportLines(survey, stationLengthM, line) {
	const head = `  ${survey.course} (matcher ${survey.matcher_version}, line ${survey.line_version}, surveyed ${survey.surveyed_at})`;
	const most = maxRunners(survey.stations);
	if (most < MIN_RUNNERS) {
		const have = most === 1 ? '1 distinct runner' : `${most} distinct runners`;
		return [head, `    too few runners: at most ${have} at any station, ${MIN_RUNNERS} needed`];
	}
	const stretches = flaggedStretches(survey.stations, stationLengthM, line === null ? Infinity : lineLengthM(line));
	if (stretches.length === 0) {
		return [
			head,
			`    no stretch flagged: no ${FLAG_MIN_LENGTH_M} m with a median offset of ${FLAG_OFFSET_M} m or more and a spread of ${FLAG_MAX_IQR_M} m or less among stations with ${MIN_RUNNERS} or more runners`,
		];
	}
	const out = [head];
	for (const s of stretches) {
		const side = s.mean_offset_m < 0 ? 'left' : 'right';
		out.push(`    ${s.from_m}-${s.to_m} m: runners ${Math.abs(s.mean_offset_m).toFixed(1)} m ${side} of the line over ${s.to_m - s.from_m} m, ${s.runners} runners`);
		out.push(line === null ? '      no map link: the manifest does not name this course' : `      ${osmLink(pointAlongLine(line, (s.from_m + s.to_m) / 2))}`);
	}
	return out;
}

/**
 * The whole report: one block per park that has a pulled survey.
 *
 * @param {{ park: string, survey: LineSurvey, lines: Map<string, LatLng[]> }[]} parks `park` is `<region>/<park>`; `lines` holds each manifest course's geometry by slug
 */
export function surveyReportText(parks) {
	if (parks.length === 0) {
		return 'No line survey has been pulled: no catalogue/<region>/<park>/line_survey.json exists. scripts/parks/survey_pull.mjs writes one (issue #1588).';
	}
	/** @type {string[]} */
	const out = [];
	for (const { park, survey, lines } of parks) {
		out.push(`${park} (pulled ${survey.pulled_at}, stations every ${survey.station_length_m} m)`);
		if (survey.courses.length === 0) out.push('  no course surveyed');
		for (const course of survey.courses) out.push(...courseReportLines(course, survey.station_length_m, lines.get(course.course) ?? null));
	}
	return out.join('\n');
}
