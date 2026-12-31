#!/usr/bin/env node
// The scheduled re-check of park courses (issue #1648, decisions § 3104 and
// § 3134). For the parks with a live failure on record (decisions § 3139),
// then a window of the parks with a held course, then a window of the parks
// whose courses are all live, one park at a time: copy the park to a
// temporary folder, re-fetch its snapshot there with `fetch_snapshot.mjs` (the
// catalogue's own fetch, with its own retries, Overpass failover and reuse of
// the elevation of every node that has not moved), rebuild, fetch the course
// ends, rebuild again, and compare the gate's verdict with the committed
// manifest. The rules are in lib/course_recheck.mjs.
//
// It writes the catalogue only when something changed: a park whose held
// course now passes gets its rebuilt files and the wait's `cleared_at`, and a
// live course that would now fail is recorded in `recheck_live_failures.json`
// with the park's files left alone, and an entry there for a park whose
// folder is gone is removed, whichever park `--park` names. The report is
// written every time, to the
// paths given, which belong outside the repository.
//
// THIS SCRIPT CALLS PUBLIC SERVICES (the OSM API, Overpass, USGS 3DEP). The
// weekly workflow runs it; by hand, keep the caps small.
//
// Run: node scripts/parks/recheck.mjs --report-json <file> --report-md <file>
//        [--max-parks 5] [--max-live-parks 10] [--max-recorded-parks 5]
//        [--park <region>/<slug>]

import { spawn } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { buildPark } from './build.mjs';
import {
	DEFAULT_MAX_LIVE_PARKS,
	DEFAULT_MAX_PARKS,
	DEFAULT_MAX_RECORDED_PARKS,
	LIVE_FAILURES_FILE,
	buildReport,
	liveFailuresText,
	mergeLiveFailures,
	parseLiveFailures,
	recheckPark,
	reportMarkdown,
	selectLiveParks,
	selectParks,
	selectRecordedParks,
	visitOrder,
	weekIndex,
} from './lib/course_recheck.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';
import { CATALOGUE, UNBUILT_PARKS, readCatalogueWaits } from './list_waits.mjs';

const HERE = path.dirname(fileURLToPath(import.meta.url));

/**
 * `fetch_snapshot.mjs` on one park folder, as its own process: the script
 * runs on import, and a process apiece keeps one park's failure from ending
 * the run.
 *
 * @param {string} dir
 * @param {'full' | 'course-ends'} mode
 * @returns {Promise<void>}
 */
function fetchSnapshotProcess(dir, mode) {
	const args = [path.join(HERE, 'fetch_snapshot.mjs'), ...(mode === 'course-ends' ? ['--course-ends-only'] : []), dir];
	return new Promise((resolve, reject) => {
		const child = spawn(process.execPath, args, { stdio: ['ignore', 'inherit', 'inherit'] });
		child.on('error', reject);
		child.on('close', (code) => (code === 0 ? resolve() : reject(new Error(`fetch_snapshot.mjs${mode === 'course-ends' ? ' --course-ends-only' : ''} exited ${code}`))));
	});
}

/** @param {string[]} argv */
function parseArgs(argv) {
	/** @type {{ reportJson: string | null, reportMd: string | null, maxParks: number, maxLiveParks: number, maxRecordedParks: number, park: string | null }} */
	const opts = { reportJson: null, reportMd: null, maxParks: DEFAULT_MAX_PARKS, maxLiveParks: DEFAULT_MAX_LIVE_PARKS, maxRecordedParks: DEFAULT_MAX_RECORDED_PARKS, park: null };
	for (let i = 0; i < argv.length; i += 2) {
		const value = argv[i + 1];
		if (value === undefined || value.startsWith('--')) return null;
		if (argv[i] === '--report-json') opts.reportJson = value;
		else if (argv[i] === '--report-md') opts.reportMd = value;
		else if (argv[i] === '--max-parks' && /^[1-9]\d*$/.test(value)) opts.maxParks = Number(value);
		else if (argv[i] === '--max-live-parks' && /^(0|[1-9]\d*)$/.test(value)) opts.maxLiveParks = Number(value);
		else if (argv[i] === '--max-recorded-parks' && /^(0|[1-9]\d*)$/.test(value)) opts.maxRecordedParks = Number(value);
		else if (argv[i] === '--park' && /^[a-z0-9-]+\/[a-z0-9-]+$/.test(value)) opts.park = value;
		else return null;
	}
	const { reportJson, reportMd } = opts;
	return reportJson === null || reportMd === null ? null : { ...opts, reportJson, reportMd };
}

/**
 * One run. `deps` stands in for the committed paths, the network fetch, the
 * build and the clock, so a test runs the whole script on a folder of its own.
 *
 * @param {string[]} argv
 * @param {{
 *   catalogue?: string,
 *   unbuiltParks?: string,
 *   liveFailuresPath?: string,
 *   fetchSnapshot?: (dir: string, mode: 'full' | 'course-ends') => Promise<void>,
 *   build?: (dir: string) => Map<string, string>,
 *   now?: Date,
 *   githubOutput?: string,
 * }} [deps]
 * @returns {Promise<number>} the exit code
 */
export async function main(
	argv,
	{
		catalogue = CATALOGUE,
		unbuiltParks = UNBUILT_PARKS,
		liveFailuresPath = path.join(HERE, LIVE_FAILURES_FILE),
		fetchSnapshot = fetchSnapshotProcess,
		build = (dir) => buildPark(dir),
		now = new Date(),
		githubOutput = process.env.GITHUB_OUTPUT,
	} = {},
) {
	const opts = parseArgs(argv);
	if (opts === null) {
		console.error('usage: node scripts/parks/recheck.mjs --report-json <file> --report-md <file> [--max-parks <n>] [--max-live-parks <n>] [--max-recorded-parks <n>] [--park <region>/<slug>]');
		return 2;
	}
	const { waits, problems, parks } = readCatalogueWaits(catalogue, unbuiltParks);
	if (problems.length > 0) {
		for (const problem of problems) console.error(problem);
		return 1;
	}
	const today = now.toISOString().slice(0, 10);
	const week = weekIndex(now);
	/** @param {{ region: string, park: string }} p */
	const wanted = (p) => opts.park === null || `${p.region}/${p.park}` === opts.park;
	const selection = selectParks(waits.filter(wanted), { maxParks: opts.maxParks, week });
	const liveSelection = selectLiveParks(parks.filter(wanted), waits, { maxParks: opts.maxLiveParks, week });
	const before = readIfExists(liveFailuresPath);
	const recordedFailures = parseLiveFailures(before);
	const recorded = selectRecordedParks(recordedFailures, parks, { maxParks: opts.maxRecordedParks, week, onlyPark: opts.park });
	const rechecked = visitOrder(recorded, selection, liveSelection);

	/** @type {import('./lib/course_recheck.mjs').ParkOutcome[]} */
	const outcomes = [];
	/** @type {import('./lib/course_recheck.mjs').ParkRef[]} */
	const written = [];
	/** @type {import('./lib/course_recheck.mjs').RecheckReport['errors']} */
	const errors = [];
	/** @type {import('./lib/course_recheck.mjs').Visit[]} */
	const visits = [];
	for (const { window, ...ref } of rechecked) {
		const startedAt = Date.now();
		const parkDir = path.join(catalogue, ref.region, ref.park);
		const workDir = fs.mkdtempSync(path.join(os.tmpdir(), 'parks-recheck-'));
		console.log(`rechecking ${ref.region}/${ref.park}`);
		try {
			const { outcome, files } = await recheckPark({ ref, parkDir, workDir, today, fetchSnapshot, build });
			outcomes.push(outcome);
			if (files !== null) {
				for (const [name, contents] of files) fs.writeFileSync(path.join(parkDir, name), contents);
				written.push(ref);
			}
		} catch (err) {
			const error = err instanceof Error ? err.message : String(err);
			errors.push({ ...ref, error });
			console.error(`${ref.region}/${ref.park}: ${error}`);
		} finally {
			fs.rmSync(workDir, { recursive: true, force: true });
			visits.push({ ...ref, window, seconds: Math.round((Date.now() - startedAt) / 1000) });
			console.log(`${ref.region}/${ref.park}: ${visits[visits.length - 1].seconds} s`);
		}
	}

	const { failures, cleared } = mergeLiveFailures(recordedFailures, outcomes, today, recorded.missing);
	const after = liveFailuresText(failures);
	if (after !== before) {
		if (after === null) fs.rmSync(liveFailuresPath);
		else fs.writeFileSync(liveFailuresPath, after);
	}

	const report = buildReport({
		generatedAt: now.toISOString(),
		onlyPark: opts.park,
		recorded,
		visits,
		selection,
		liveSelection,
		outcomes,
		written,
		liveFailuresCleared: cleared,
		liveFailuresChanged: after !== before,
		errors,
	});
	fs.writeFileSync(opts.reportJson, `${JSON.stringify(report, null, 2)}\n`);
	fs.writeFileSync(opts.reportMd, reportMarkdown(report));
	if (githubOutput) fs.appendFileSync(githubOutput, `changed=${report.changed}\n`);
	console.log(
		`${rechecked.length} parks rechecked (${recorded.rechecked.length} with a live failure on record, ${selection.rechecked.length} in the held window, ${liveSelection.rechecked.length} in the live window), ${written.length} written, ${report.newly_passes.length} courses now pass, ${report.live_now_fails.length} live courses would now fail, ${errors.length} parks failed to fetch`,
	);
	return rechecked.length > 0 && errors.length === rechecked.length ? 1 : 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) process.exitCode = await main(process.argv.slice(2));
