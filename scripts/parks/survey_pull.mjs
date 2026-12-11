#!/usr/bin/env node
// Pull the course line surveys into the catalogue (issue #1588, Slice 2).
// Reads `park_course_line_surveys` in one read-only transaction and writes
// each park's current surveys to `catalogue/<region>/<park>/line_survey.json`,
// the file survey_report.mjs reads. Aggregates only: no run, runner or track
// is in the table to pull. It commits nothing and writes no other file.
//
// An operator's step, on the operator's machine. The connection is the
// release's own (apps/backend/scripts/lib/db_url.sh): SUPABASE_DB_URL, with
// the password in SUPABASE_DB_PASSWORD, which reaches psql as PGPASSWORD and
// is never printed or written. Prints counts only.
//
// Run: SUPABASE_DB_URL=… SUPABASE_DB_PASSWORD=… \
//        node scripts/parks/survey_pull.mjs [--dry-run] [--region us-va] [--park <slug>]
//      node scripts/parks/survey_pull.mjs --local [--dry-run]

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { readIfExists } from './lib/read_if_exists.mjs';
import {
	LOCAL_CONNECTION,
	SURVEY_PULL_SCRIPT,
	connectionFromEnv,
	lineSurveyText,
	parseSurveyRows,
	pullSummary,
	scrubbed,
	shapeSurveys,
} from './lib/survey_pull.mjs';
import { parseCsv } from '../prod_sync/lib/stages.mjs';

const CATALOGUE = path.join(path.dirname(fileURLToPath(import.meta.url)), 'catalogue');
const USAGE = 'usage: node scripts/parks/survey_pull.mjs [--local] [--dry-run] [--region <region>] [--park <slug>]';

/**
 * @param {string[]} argv
 * @returns {{ local: boolean, dryRun: boolean, region: string | null, park: string | null }}
 */
function parseArgs(argv) {
	/** @type {{ local: boolean, dryRun: boolean, region: string | null, park: string | null }} */
	const opts = { local: false, dryRun: false, region: null, park: null };
	for (let i = 0; i < argv.length; i++) {
		const a = argv[i];
		const value = argv[i + 1];
		if (a === '--local') opts.local = true;
		else if (a === '--dry-run') opts.dryRun = true;
		else if ((a === '--region' || a === '--park') && value !== undefined && !value.startsWith('--')) {
			opts[a === '--region' ? 'region' : 'park'] = value;
			i++;
		} else throw new Error(USAGE);
	}
	return opts;
}

/** @param {string} dir */
function subdirs(dir) {
	return fs
		.readdirSync(dir, { withFileTypes: true })
		.filter((e) => e.isDirectory())
		.map((e) => e.name)
		.sort();
}

/**
 * Every built park, with the courses its manifest names, and the parks that
 * hold a pulled survey today.
 *
 * @returns {{ catalogue: import('./lib/survey_pull.mjs').CataloguePark[], existing: string[] }}
 */
function readCatalogue() {
	/** @type {import('./lib/survey_pull.mjs').CataloguePark[]} */
	const catalogue = [];
	/** @type {string[]} */
	const existing = [];
	for (const region of subdirs(CATALOGUE)) {
		for (const park of subdirs(path.join(CATALOGUE, region))) {
			const parkDir = path.join(CATALOGUE, region, park);
			if (fs.existsSync(path.join(parkDir, 'line_survey.json'))) existing.push(`${region}/${park}`);
			const text = readIfExists(path.join(parkDir, 'manifest.json'));
			if (text === null) continue;
			/** @type {{ park: { slug: string }, courses?: { slug: string }[], race_courses?: { slug: string }[] }} */
			const manifest = JSON.parse(text);
			catalogue.push({
				dir: `${region}/${park}`,
				park: manifest.park.slug,
				courses: [...(manifest.courses ?? []), ...(manifest.race_courses ?? [])].map((c) => c.slug),
			});
		}
	}
	return { catalogue, existing };
}

/**
 * The survey table's rows as psql's CSV. Every inherited PG* variable is
 * dropped so none can redirect the connection or add to it.
 *
 * @param {{ url: string, password: string | null }} connection
 */
function querySurveys(connection) {
	/** @type {NodeJS.ProcessEnv} */
	const env = Object.fromEntries(Object.entries(process.env).filter(([name]) => !name.startsWith('PG')));
	if (connection.password !== null) env.PGPASSWORD = connection.password;
	const r = spawnSync('psql', [connection.url, '-X', '-q', '--csv', '-v', 'ON_ERROR_STOP=1', '-f', '-'], {
		input: SURVEY_PULL_SCRIPT,
		encoding: 'utf8',
		env,
		maxBuffer: 256 * 1024 * 1024,
	});
	if (r.status !== 0) {
		const detail = scrubbed(r.stderr || (r.error ? String(r.error.message) : ''), connection.password).trim();
		throw new Error(`the survey query failed (psql exit ${r.status ?? 'none'})${detail ? `:\n${detail}` : ''}`);
	}
	return r.stdout;
}

function main() {
	try {
		const opts = parseArgs(process.argv.slice(2));
		const connection = opts.local ? LOCAL_CONNECTION : connectionFromEnv(process.env);
		const { catalogue, existing } = readCatalogue();
		const rows = parseSurveyRows(parseCsv(querySurveys(connection)));
		const { files, counts } = shapeSurveys(rows, catalogue, { existing, only: { region: opts.region, park: opts.park } });
		let changed = 0;
		let unchanged = 0;
		for (const [dir, survey] of files) {
			const file = path.join(CATALOGUE, dir, 'line_survey.json');
			const text = lineSurveyText(survey);
			if (readIfExists(file) === text) {
				unchanged++;
				continue;
			}
			changed++;
			if (!opts.dryRun) fs.writeFileSync(file, text);
		}
		console.log(pullSummary(counts, { changed, unchanged, dryRun: opts.dryRun }));
	} catch (err) {
		console.error(err instanceof Error ? err.message : String(err));
		process.exit(2);
	}
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) main();
