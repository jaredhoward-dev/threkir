#!/usr/bin/env node
// Re-reads the closure pages of the live parks whose land manager has no
// closure feed, and flags a park whose notices changed (issue #1647,
// decisions § 3205). For each park: the pages its spec cites, one at a time,
// against the notices stored in its `closure_pages.json`. The rules are in
// lib/closure_pages.mjs, the requests in lib/page_client.mjs.
//
// It rewrites a park's `closure_pages.json` only when there is something for a
// person to look at, and touches no other file: no course opens or closes
// here. The report is written every time, to the paths given, which belong
// outside the repository.
//
// THIS SCRIPT READS PUBLIC PARK WEBSITES, about 100 pages for the whole
// catalogue. The daily workflow runs it; by hand, name a park.
//
// Run: node scripts/parks/watch_closure_pages.mjs --report-json <file>
//        --report-md <file> [--park <region>/<slug>]... [--dry-run]

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { CLOSURE_PAGES_FILE, closurePagesText, closureReport, comparePage, isWatched, pagesToWatch, parseClosurePages, readNotices, reviewDigest, toReview } from './lib/closure_pages.mjs';
import { createPageClient } from './lib/page_client.mjs';
import { readIfExists } from './lib/read_if_exists.mjs';

const CATALOGUE = path.join(path.dirname(fileURLToPath(import.meta.url)), 'catalogue');

export const USER_AGENT = 'park-closure-page-check/1.0';

/**
 * @typedef {import('./lib/closure_pages.mjs').ParkRef & { file: string, pages: import('./lib/closure_pages.mjs').WatchedPage[], stored: import('./lib/closure_pages.mjs').StoredPage[] }} WatchedPark
 */

/**
 * @param {string} root the catalogue folder
 * @param {string[]} only `<region>/<slug>`, or none for every park
 * @returns {WatchedPark[]}
 */
export function readWatchedParks(root, only) {
	/** @type {WatchedPark[]} */
	const parks = [];
	/** @param {string} dir */
	const folders = (dir) => fs.readdirSync(dir, { withFileTypes: true }).filter((e) => e.isDirectory()).map((e) => e.name).sort();
	for (const region of folders(root)) {
		for (const park of folders(path.join(root, region))) {
			if (only.length > 0 && !only.includes(`${region}/${park}`)) continue;
			const dir = path.join(root, region, park);
			const manifest = readIfExists(path.join(dir, 'manifest.json'));
			if (manifest === null) continue;
			const spec = JSON.parse(fs.readFileSync(path.join(dir, 'park.json'), 'utf8'));
			if (!isWatched(spec, JSON.parse(manifest))) continue;
			const file = path.join(dir, CLOSURE_PAGES_FILE);
			parks.push({ region, park, file, pages: pagesToWatch(spec), stored: parseClosurePages(readIfExists(file), `${region}/${park}/${CLOSURE_PAGES_FILE}`) });
		}
	}
	return parks;
}

/**
 * Reads every page once, however many parks cite it, and compares it for each.
 *
 * @param {WatchedPark[]} parks
 * @param {Pick<ReturnType<typeof createPageClient>, 'getPage'>} client
 * @param {string} today
 */
export async function checkParks(parks, client, today) {
	/** @type {Map<string, import('./lib/closure_pages.mjs').PageResult>} */
	const results = new Map();
	/** @type {import('./lib/closure_pages.mjs').Finding[]} */
	const findings = [];
	/** @type {Map<string, string>} */
	const writes = new Map();

	for (const { region, park, file, pages, stored } of parks) {
		/** @type {import('./lib/closure_pages.mjs').StoredPage[]} */
		const next = [];
		let changed = false;
		for (const page of pages) {
			const before = stored.find((s) => s.url === page.url) ?? null;
			let result = results.get(page.url);
			if (result === undefined) {
				const copies = parks.filter((p) => p.pages.some((q) => q.url === page.url)).map((p) => p.stored.find((s) => s.url === page.url));
				const shared = before !== null && before.read_at !== null && before.reader === page.reader && copies.every((c) => c !== undefined && c.reader === before.reader && c.read_at !== null && c.etag === before.etag && c.last_modified === before.last_modified);
				const fetched = await client.getPage(page.url, shared ? { etag: before.etag, lastModified: before.last_modified } : {});
				if (fetched.status === 'ok') {
					const read = readNotices(fetched.body, page.reader);
					result = 'notices' in read ? { status: 'read', notices: read.notices, etag: fetched.etag, lastModified: fetched.lastModified } : { status: 'not_checked', ...read };
				} else result = fetched;
				results.set(page.url, result);
			}
			const compared = comparePage(page, before, result, today);
			findings.push({ region, park, url: page.url, verdict: compared.verdict });
			if (compared.next !== null) next.push(compared.next);
			if (compared.next !== before) changed = true;
		}
		if (changed) writes.set(file, closurePagesText(next));
	}
	return { findings, writes, unwatched: parks.filter((p) => p.pages.length === 0).map((p) => `${p.region}/${p.park}`) };
}

/** @param {string[]} argv */
function parseArgs(argv) {
	/** @type {{ reportJson: string | null, reportMd: string | null, parks: string[], dryRun: boolean }} */
	const opts = { reportJson: null, reportMd: null, parks: [], dryRun: false };
	for (let i = 0; i < argv.length; i++) {
		if (argv[i] === '--dry-run') {
			opts.dryRun = true;
			continue;
		}
		const value = argv[++i];
		if (value === undefined || value.startsWith('--')) return null;
		if (argv[i - 1] === '--report-json') opts.reportJson = value;
		else if (argv[i - 1] === '--report-md') opts.reportMd = value;
		else if (argv[i - 1] === '--park' && /^[a-z0-9-]+\/[a-z0-9-]+$/.test(value)) opts.parks.push(value);
		else return null;
	}
	const { reportJson, reportMd } = opts;
	return reportJson === null || reportMd === null ? null : { ...opts, reportJson, reportMd };
}

/** @param {string[]} argv */
async function main(argv) {
	const opts = parseArgs(argv);
	if (opts === null) {
		console.error('usage: node scripts/parks/watch_closure_pages.mjs --report-json <file> --report-md <file> [--park <region>/<slug>]... [--dry-run]');
		process.exit(2);
	}
	const parks = readWatchedParks(CATALOGUE, opts.parks);
	const missing = opts.parks.filter((only) => !parks.some((p) => `${p.region}/${p.park}` === only));
	if (missing.length > 0) {
		console.error(`not a live park without a closure feed: ${missing.join(', ')}`);
		process.exit(2);
	}
	const { findings, writes, unwatched } = await checkParks(parks, createPageClient({ userAgent: USER_AGENT }), new Date().toISOString().slice(0, 10));
	if (!opts.dryRun) for (const [file, text] of writes) fs.writeFileSync(file, text);

	fs.writeFileSync(opts.reportJson, `${JSON.stringify({ digest: reviewDigest(findings), findings, unwatched }, null, 2)}\n`);
	fs.writeFileSync(opts.reportMd, closureReport(findings, unwatched));
	if (process.env.GITHUB_OUTPUT) fs.appendFileSync(process.env.GITHUB_OUTPUT, `changed=${writes.size > 0}\ndigest=${reviewDigest(findings)}\n`);

	const notChecked = findings.filter((f) => f.verdict.kind === 'not_checked').length;
	console.log(`${parks.length} parks, ${findings.length} park pages: ${toReview(findings).length} to look at, ${notChecked} not checked, ${writes.size} baselines ${opts.dryRun ? 'would be ' : ''}written`);
	if (findings.length > 0 && notChecked === findings.length) process.exit(1);
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) await main(process.argv.slice(2));
