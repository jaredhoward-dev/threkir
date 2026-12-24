#!/usr/bin/env node
// The scheduled refresh of closure dates (issue #1647, decisions § 3206).
// Lists every dated closure in the committed park specs that needs a fresh
// look, most pressing first, re-reads the sources each one cites, and says
// whether the dates still agree. Where a source clearly states one new date
// it edits that closure's `reopens_on` and rebuilds the park offline; the
// workflow turns the change into a draft pull request. It never opens or
// closes a course: that takes a merge and a backend release.
//
// The rules are in lib/closure_dates.mjs, the requests in lib/page_client.mjs
// and the page's text in lib/page_text.mjs. THIS SCRIPT CALLS THE CITED WEBSITES unless
// `--list` is given; `--dry-run` reads them and writes nothing.
//
// Run: node scripts/parks/closure_dates.mjs --list
//      node scripts/parks/closure_dates.mjs --report-json <file> --report-md <file>
//        [--max-closures 40] [--park <region>/<slug>] [--dry-run]

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { buildPark } from './build.mjs';
import { DEFAULT_MAX_CLOSURES, assertOnlyClosuresChanged, editClosureDates, judgeClosure, listClosures, readStatements, reportMarkdown } from './lib/closure_dates.mjs';
import { createPageClient } from './lib/page_client.mjs';
import { MIN_PAGE_TEXT, plainLine, textBlocks } from './lib/page_text.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';
import { CATALOGUE } from './list_waits.mjs';

export const USER_AGENT = 'park-closure-dates/1.0';

/**
 * Reads a cited source as text, each address once per run. It never throws: a
 * source it could not read is an `error`.
 *
 * @typedef {{ blocks: string[], error: null } | { blocks: null, error: string }} SourceText
 * @param {Pick<ReturnType<typeof createPageClient>, 'getPage'>} client
 * @returns {(url: string) => Promise<SourceText>}
 */
export function sourceReader(client) {
	/** @type {Map<string, SourceText>} */
	const sources = new Map();
	return async (url) => {
		const known = sources.get(url);
		if (known !== undefined) return known;
		const page = await client.getPage(url);
		/** @type {SourceText} */
		let source;
		if (page.status !== 'ok') source = { blocks: null, error: page.status === 'not_checked' ? page.detail : 'answered "not modified" to a request that did not ask' };
		else {
			const blocks = page.type === 'text' ? page.body.split(/\n\s*\n/).map(plainLine) : (textBlocks(page.body, { everything: true }) ?? []);
			source = blocks.join('').length < MIN_PAGE_TEXT ? { blocks: null, error: 'almost no text on the page' } : { blocks, error: null };
		}
		sources.set(url, source);
		return source;
	};
}

/** @param {string} root @param {string | null} only `<region>/<slug>` */
export function readParks(root, only = null) {
	/** @type {{ region: string, park: string, spec: any }[]} */
	const parks = [];
	for (const region of fs.readdirSync(root).sort()) {
		for (const park of fs.readdirSync(path.join(root, region)).sort()) {
			if (only !== null && `${region}/${park}` !== only) continue;
			const text = readIfExists(path.join(root, region, park, 'park.json'));
			if (text !== null) parks.push({ region, park, spec: JSON.parse(text) });
		}
	}
	return parks;
}

/**
 * The park's files with the proposed dates in, built in a temporary copy so a
 * refused edit leaves the committed park alone.
 *
 * @param {string} parkDir
 * @param {{ index: number, proposal: { closed_from: string | null, reopens_on: string } }[]} edits
 * @param {{ build?: (dir: string) => Map<string, string> }} [opts]
 * @returns {Map<string, string>} the changed files only, by name
 */
export function proposePark(parkDir, edits, { build = (dir) => buildPark(dir) } = {}) {
	const workDir = fs.mkdtempSync(path.join(os.tmpdir(), 'closure-dates-'));
	try {
		fs.cpSync(parkDir, workDir, { recursive: true });
		const specFile = path.join(workDir, 'park.json');
		const spec = edits.reduce((text, e) => editClosureDates(text, e.index, e.proposal), fs.readFileSync(specFile, 'utf8'));
		fs.writeFileSync(specFile, spec);
		/** @type {Map<string, string>} */
		const changed = new Map([['park.json', spec]]);
		for (const [file, contents] of build(workDir)) {
			const name = path.relative(workDir, file);
			const committed = readIfExists(path.join(parkDir, name));
			if (committed === contents) continue;
			if (name !== 'manifest.json' || committed === null) throw new Error(`the rebuild changed ${name}: the committed park is stale, so rebuild it by hand first`);
			assertOnlyClosuresChanged(committed, contents);
			changed.set(name, contents);
		}
		return changed;
	} finally {
		fs.rmSync(workDir, { recursive: true, force: true });
	}
}

/** @param {string[]} argv */
export function parseArgs(argv) {
	/** @type {{ list: boolean, dryRun: boolean, reportJson: string | null, reportMd: string | null, maxClosures: number, park: string | null }} */
	const opts = { list: false, dryRun: false, reportJson: null, reportMd: null, maxClosures: DEFAULT_MAX_CLOSURES, park: null };
	for (let i = 0; i < argv.length; i++) {
		if (argv[i] === '--list') opts.list = true;
		else if (argv[i] === '--dry-run') opts.dryRun = true;
		else {
			const value = argv[i + 1];
			if (value === undefined || value.startsWith('--')) return null;
			if (argv[i] === '--report-json') opts.reportJson = value;
			else if (argv[i] === '--report-md') opts.reportMd = value;
			else if (argv[i] === '--max-closures' && /^[1-9]\d{0,3}$/.test(value)) opts.maxClosures = Number(value);
			else if (argv[i] === '--park' && /^[a-z0-9-]+\/[a-z0-9-]+$/.test(value)) opts.park = value;
			else return null;
			i++;
		}
	}
	return opts.list || (opts.reportJson !== null && opts.reportMd !== null) ? opts : null;
}

/** @param {string[]} argv */
async function main(argv) {
	const opts = parseArgs(argv);
	if (opts === null) {
		console.error('usage: node scripts/parks/closure_dates.mjs --list | --report-json <file> --report-md <file> [--max-closures <n>] [--park <region>/<slug>] [--dry-run]');
		process.exit(2);
	}
	const now = new Date();
	const parks = readParks(CATALOGUE, opts.park);
	if (parks.length === 0) {
		console.error(`no park ${opts.park} in the catalogue`);
		process.exit(2);
	}
	const { due, fresh, undated } = listClosures(parks, now);
	if (opts.list) {
		console.log(JSON.stringify({ closures: due }, null, 2));
		return;
	}

	const read = sourceReader(createPageClient({ userAgent: USER_AGENT, plainText: true }));
	/** @type {import('./lib/closure_dates.mjs').CheckedClosure[]} */
	const checked = [];
	for (const closure of due.slice(0, opts.maxClosures)) {
		/** @type {import('./lib/closure_dates.mjs').SourceReading[]} */
		const sources = [];
		for (const url of closure.source_urls) {
			const page = await read(url);
			sources.push({ url, error: page.error, statements: page.blocks === null ? [] : readStatements(page.blocks, closure.trails) });
		}
		checked.push({ ...closure, ...judgeClosure(closure, sources), written: false, write_error: null });
		console.log(`${closure.region}/${closure.park} closure ${closure.index + 1}: ${checked[checked.length - 1].status}`);
	}

	const moved = checked.filter((c) => c.proposal !== null);
	for (const where of new Set(moved.map((c) => `${c.region}/${c.park}`))) {
		const own = moved.filter((c) => `${c.region}/${c.park}` === where);
		const parkDir = path.join(CATALOGUE, where);
		try {
			const files = proposePark(parkDir, own.map((c) => ({ index: c.index, proposal: /** @type {NonNullable<typeof c.proposal>} */ (c.proposal) })));
			if (opts.dryRun) {
				for (const c of own) c.write_error = 'dry run';
				continue;
			}
			for (const [name, contents] of files) fs.writeFileSync(path.join(parkDir, name), contents);
			for (const c of own) c.written = true;
		} catch (err) {
			for (const c of own) c.write_error = err instanceof Error ? err.message : String(err);
		}
	}

	const notReached = due.slice(opts.maxClosures);
	const changed = checked.some((c) => c.written);
	fs.writeFileSync(/** @type {string} */ (opts.reportJson), `${JSON.stringify({ generated_at: now.toISOString(), changed, checked, not_reached: notReached, fresh, undated }, null, 2)}\n`);
	fs.writeFileSync(/** @type {string} */ (opts.reportMd), reportMarkdown({ checked, notReached, fresh, undated }));
	if (process.env.GITHUB_OUTPUT) fs.appendFileSync(process.env.GITHUB_OUTPUT, `changed=${changed}\n`);
	if (checked.length > 0 && checked.every((c) => c.status === 'not_checked')) {
		console.error('no closure could be checked: every cited source failed to load');
		process.exit(1);
	}
	if (!opts.dryRun && !changed && moved.length > 0) {
		console.error('no proposed date could be written; the report names each park and why');
		process.exit(1);
	}
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) await main(process.argv.slice(2));
