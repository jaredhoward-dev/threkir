// The line survey pull (issue #1588, Slice 2): the stored aggregates of
// `park_course_line_surveys`, shaped into one
// `catalogue/<region>/<park>/line_survey.json` per park, the file
// lib/survey_report.mjs reads. Pure: ../survey_pull.mjs owns psql and the
// files.
//
// A file is a function of the table and the committed catalogue alone: courses
// by slug, stations along the course, no time but the table's own
// `surveyed_at`, so a pull with nothing new changes no byte.
//
// Only a survey filed under the course's CURRENT line version and matcher
// version is written. The table keeps an old line's rows under their own
// version; their offsets are measured from a line the catalogue no longer
// draws, and metres along it are not metres along the new one.

import { compactJson } from './compact_json.mjs';

/** @typedef {import('./survey_report.mjs').LineSurvey} LineSurvey */
/** @typedef {import('./survey_report.mjs').CourseSurvey} CourseSurvey */
/**
 * One stored station with where its course lives and the versions the course
 * is on now.
 *
 * @typedef {{
 *   region: string,
 *   park: string,
 *   course: string,
 *   matcher_version: number,
 *   line_version: string,
 *   current_matcher_version: number,
 *   current_line_version: string,
 *   station_m: number,
 *   runners: number,
 *   median_offset_m: number,
 *   iqr_m: number,
 *   surveyed_at: string,
 * }} SurveyRow
 */
/** @typedef {{ dir: string, park: string, courses: string[] }} CataloguePark `dir` is `<region>/<park>`; `park` the manifest's park slug */
/**
 * @typedef {{
 *   surveys: number,
 *   stations: number,
 *   stale_line: number,
 *   stale_matcher: number,
 *   not_in_catalogue: number,
 *   emptied: number,
 * }} PullCounts
 */

/**
 * The spacing `internal/linesurvey` in apps/job_worker walks a line at
 * (`StationM`). The table does not store it and the file must name it, so it
 * is restated here, and a station off this grid stops the pull.
 */
export const STATION_LENGTH_M = 10;

/** The local stack's database (config.toml's port, the CLI's fixed local password). */
export const LOCAL_CONNECTION = Object.freeze({ url: 'postgresql://postgres@127.0.0.1:24322/postgres', password: 'postgres' });

/** The columns of the pull's one result set, in order. */
export const SURVEY_COLUMNS = [
	'region',
	'park',
	'course',
	'matcher_version',
	'line_version',
	'current_matcher_version',
	'current_line_version',
	'station_m',
	'runners',
	'median_offset_m',
	'iqr_m',
	'surveyed_at',
];

/**
 * The whole pull: one read-only transaction, one result set, rolled back.
 * `set transaction read only` makes the database refuse a write whatever role
 * the operator connected as.
 */
export const SURVEY_PULL_SCRIPT =
	'\\set ON_ERROR_STOP on\n' +
	'begin;\n' +
	'set transaction read only;\n' +
	"set local statement_timeout = '5min';\n" +
	'select lower(p.region_code) as region,\n' +
	'       p.slug as park,\n' +
	'       pc.slug as course,\n' +
	'       s.matcher_version,\n' +
	'       s.line_version,\n' +
	'       private.segment_matcher_version() as current_matcher_version,\n' +
	'       private.course_line_version(gs.waypoints) as current_line_version,\n' +
	'       s.station_m,\n' +
	'       s.runners,\n' +
	'       s.median_offset_m,\n' +
	'       s.iqr_m,\n' +
	`       to_char(s.surveyed_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') as surveyed_at\n` +
	'  from public.park_course_line_surveys s\n' +
	'  join public.park_courses pc on pc.id = s.park_course_id\n' +
	'  join public.parks p on p.id = pc.park_id\n' +
	'  join public.global_segments gs on gs.id = pc.global_segment_id\n' +
	' order by 1, 2, 3, 4, 5, 8;\n' +
	'rollback;\n';

const SLUG = /^[a-z0-9]+(-[a-z0-9]+)*$/;
const REGION = /^[a-z]{2}-[a-z0-9]{1,3}$/;
const TIMESTAMP = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/;
const INTEGER = /^\d+$/;
const NUMBER = /^-?\d+(\.\d+)?$/;

/**
 * Where psql connects and what it authenticates with, from the two variables
 * the release's own database steps take (apps/backend/scripts/lib/db_url.sh).
 * The password never rides in the URL, because the URL is on psql's command
 * line: one found there is refused rather than passed on, and no message
 * quotes the URL.
 *
 * @param {Record<string, string | undefined>} env
 * @returns {{ url: string, password: string | null }}
 */
export function connectionFromEnv(env) {
	const raw = env.SUPABASE_DB_URL;
	if (!raw) throw new Error('SUPABASE_DB_URL is not set (or pass --local for the local stack)');
	const sep = raw.indexOf('://');
	const scheme = sep < 0 ? '' : raw.slice(0, sep);
	if (scheme !== 'postgresql' && scheme !== 'postgres') throw new Error('SUPABASE_DB_URL must be a postgresql:// connection string');
	const rest = raw.slice(sep + 3);
	if (/[?&]password=/i.test(rest)) {
		throw new Error('SUPABASE_DB_URL carries a password parameter; give the password in SUPABASE_DB_PASSWORD so it stays off the command line');
	}
	const at = rest.lastIndexOf('@');
	const password = env.SUPABASE_DB_PASSWORD || null;
	if (at < 0) return { url: raw, password };
	const userinfo = rest.slice(0, at);
	const colon = userinfo.indexOf(':');
	if (colon >= 0 && password === null) {
		throw new Error('SUPABASE_DB_URL carries a password; give the password in SUPABASE_DB_PASSWORD so it stays off the command line');
	}
	const user = colon < 0 ? userinfo : userinfo.slice(0, colon);
	return { url: `${scheme}://${user}@${rest.slice(at + 1)}`, password };
}

/**
 * psql's error text with the password blanked, should a server or a driver
 * ever echo it.
 *
 * @param {string} text
 * @param {string | null} password
 */
export function scrubbed(text, password) {
	return password ? text.split(password).join('[redacted]') : text;
}

/**
 * @param {unknown} cond
 * @param {string} message
 * @returns {asserts cond}
 */
function check(cond, message) {
	if (!cond) throw new Error(message);
}

/**
 * The result set as checked rows. Anything out of shape stops the pull: a
 * wrong file is worse than none.
 *
 * @param {{ header: string[], rows: string[][] }} table psql's `--csv` output, parsed
 * @returns {SurveyRow[]}
 */
export function parseSurveyRows(table) {
	if (table.header.length === 0 && table.rows.length === 0) return [];
	check(table.header.join(',') === SURVEY_COLUMNS.join(','), `the survey query returned columns ${table.header.join(',')}, expected ${SURVEY_COLUMNS.join(',')}`);
	return table.rows.map((cells, i) => {
		const where = `survey row ${i + 1}`;
		/** @type {Record<string, string>} */
		const r = Object.fromEntries(SURVEY_COLUMNS.map((name, k) => [name, cells[k]]));
		check(REGION.test(r.region), `${where}: region is not a lower-cased region code`);
		check(SLUG.test(r.park), `${where}: park is not a slug`);
		check(SLUG.test(r.course), `${where}: course is not a slug`);
		for (const name of ['matcher_version', 'current_matcher_version', 'station_m', 'runners']) {
			check(INTEGER.test(r[name]), `${where}: ${name} is not a non-negative integer`);
		}
		check(Number(r.matcher_version) >= 1 && Number(r.current_matcher_version) >= 1, `${where}: a matcher version must be 1 or more`);
		check(r.line_version.length > 0 && r.current_line_version.length > 0, `${where}: a line version is empty`);
		check(Number(r.station_m) % STATION_LENGTH_M === 0, `${where}: station_m ${r.station_m} is not on the ${STATION_LENGTH_M} m grid; the worker's spacing changed and STATION_LENGTH_M must follow it`);
		check(NUMBER.test(r.median_offset_m), `${where}: median_offset_m is not a number`);
		check(NUMBER.test(r.iqr_m) && Number(r.iqr_m) >= 0, `${where}: iqr_m is not a non-negative number`);
		check(TIMESTAMP.test(r.surveyed_at), `${where}: surveyed_at is not a UTC timestamp`);
		return {
			region: r.region,
			park: r.park,
			course: r.course,
			matcher_version: Number(r.matcher_version),
			line_version: r.line_version,
			current_matcher_version: Number(r.current_matcher_version),
			current_line_version: r.current_line_version,
			station_m: Number(r.station_m),
			runners: Number(r.runners),
			median_offset_m: Number(r.median_offset_m),
			iqr_m: Number(r.iqr_m),
			surveyed_at: r.surveyed_at,
		};
	});
}

/**
 * Whether a stored survey still describes its course. The line is checked
 * first: a survey of a line that has since moved is stale whatever matched it.
 *
 * @param {Pick<SurveyRow, 'matcher_version' | 'line_version' | 'current_matcher_version' | 'current_line_version'>} row
 * @returns {'current' | 'stale_line' | 'stale_matcher'}
 */
export function surveyStaleness(row) {
	if (row.line_version !== row.current_line_version) return 'stale_line';
	if (row.matcher_version !== row.current_matcher_version) return 'stale_matcher';
	return 'current';
}

/** @param {string} a @param {string} b */
const byText = (a, b) => (a < b ? -1 : a > b ? 1 : 0);

/**
 * Every file the pull writes, by park directory, and what it left out.
 *
 * A park gets a file when a current survey of one of its manifest's courses
 * exists. A park that already has a file and no longer has one is written
 * with no courses, so an old line's figures do not outlive it in the tree.
 * `only` narrows the pull; a park outside it is neither written nor counted.
 *
 * @param {SurveyRow[]} rows
 * @param {CataloguePark[]} catalogue every park with a built manifest
 * @param {{ existing?: string[], only?: { region?: string | null, park?: string | null } }} [opts] `existing` lists the park directories that hold a line_survey.json today
 * @returns {{ files: Map<string, LineSurvey>, counts: PullCounts }}
 */
export function shapeSurveys(rows, catalogue, { existing = [], only = {} } = {}) {
	/** @param {string} dir */
	const wanted = (dir) => {
		const [region, park] = dir.split('/');
		return (only.region == null || only.region === region) && (only.park == null || only.park === park);
	};
	const parksBySlug = new Map(catalogue.map((p) => [p.park, p]));
	check(parksBySlug.size === catalogue.length, 'two catalogue directories name the same park slug');

	/** @type {Map<string, { dir: string | null, rows: SurveyRow[] }>} */
	const surveys = new Map();
	for (const row of rows) {
		const park = parksBySlug.get(row.park);
		const dir = park !== undefined && park.courses.includes(row.course) ? park.dir : null;
		if (dir !== null ? !wanted(dir) : !wanted(`${row.region}/${row.park}`)) continue;
		const key = [row.park, row.course, row.matcher_version, row.line_version].join('\n');
		const survey = surveys.get(key);
		if (survey === undefined) surveys.set(key, { dir, rows: [row] });
		else survey.rows.push(row);
	}

	/** @type {PullCounts} */
	const counts = { surveys: 0, stations: 0, stale_line: 0, stale_matcher: 0, not_in_catalogue: 0, emptied: 0 };
	/** @type {Map<string, CourseSurvey[]>} */
	const byDir = new Map();
	for (const survey of surveys.values()) {
		const first = survey.rows[0];
		if (survey.dir === null) {
			counts.not_in_catalogue++;
			continue;
		}
		const staleness = surveyStaleness(first);
		if (staleness !== 'current') {
			counts[staleness]++;
			continue;
		}
		const stations = survey.rows
			.map((r) => ({ station_m: r.station_m, runners: r.runners, median_offset_m: r.median_offset_m, iqr_m: r.iqr_m }))
			.sort((a, b) => a.station_m - b.station_m);
		for (let i = 1; i < stations.length; i++) {
			check(stations[i].station_m !== stations[i - 1].station_m, `${survey.dir} ${first.course}: station ${stations[i].station_m} m appears twice`);
		}
		const courses = byDir.get(survey.dir) ?? [];
		courses.push({
			course: first.course,
			matcher_version: first.matcher_version,
			line_version: first.line_version,
			surveyed_at: survey.rows.reduce((latest, r) => (r.surveyed_at > latest ? r.surveyed_at : latest), first.surveyed_at),
			stations,
		});
		byDir.set(survey.dir, courses);
		counts.surveys++;
		counts.stations += stations.length;
	}

	for (const dir of existing) {
		if (wanted(dir) && !byDir.has(dir)) {
			byDir.set(dir, []);
			counts.emptied++;
		}
	}

	/** @type {Map<string, LineSurvey>} */
	const files = new Map();
	for (const dir of [...byDir.keys()].sort(byText)) {
		const courses = /** @type {CourseSurvey[]} */ (byDir.get(dir)).sort((a, b) => byText(a.course, b.course));
		files.set(dir, { station_length_m: STATION_LENGTH_M, courses });
	}
	return { files, counts };
}

/**
 * The file's text: the catalogue's compact layout, a station per line.
 *
 * @param {LineSurvey} survey
 */
export function lineSurveyText(survey) {
	return compactJson({
		station_length_m: survey.station_length_m,
		courses: survey.courses.map((c) => ({
			course: c.course,
			matcher_version: c.matcher_version,
			line_version: c.line_version,
			surveyed_at: c.surveyed_at,
			stations: c.stations.map((s) => ({ station_m: s.station_m, runners: s.runners, median_offset_m: s.median_offset_m, iqr_m: s.iqr_m })),
		})),
	});
}

/**
 * What the pull prints: counts, never a figure from a survey.
 *
 * @param {PullCounts} counts
 * @param {{ changed: number, unchanged: number, dryRun: boolean }} files
 */
export function pullSummary(counts, { changed, unchanged, dryRun }) {
	const out = [
		`${counts.surveys} current survey(s), ${counts.stations} station(s), in ${changed + unchanged} park file(s)`,
		`${dryRun ? 'would change' : 'changed'} ${changed} file(s), ${unchanged} already up to date`,
	];
	if (counts.emptied > 0) out.push(`${counts.emptied} existing file(s) left with no course: no current survey remains for the park`);
	if (counts.stale_line > 0) out.push(`${counts.stale_line} survey(s) skipped: measured against a line the course no longer has`);
	if (counts.stale_matcher > 0) out.push(`${counts.stale_matcher} survey(s) skipped: measured under an earlier matcher version`);
	if (counts.not_in_catalogue > 0) out.push(`${counts.not_in_catalogue} survey(s) skipped: the committed catalogue does not name the park or the course`);
	return out.join('\n');
}
