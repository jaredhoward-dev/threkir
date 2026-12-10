// Turns TruffleHog's JSON lines into the secret-scan job's verdict, its
// annotations and its step summary (.github/workflows/secret-scan.yml).
//
// A finding fails the job when it is verified (the provider accepted it) or
// unknown (verification errored, so it may be live). Unverified findings only
// warn. A reviewed false positive in the working tree is marked with a
// `trufflehog:ignore` comment on its line, which TruffleHog honours. That
// cannot reach a commit already in history, so a fixture committed before its
// comment existed would fail every full-history sweep for good. Those are
// listed in .github/secret-scan-reviewed.json by commit, file, line and
// detector, each with the reason it was judged not a credential (decisions
// § 2689). Commits are immutable, so an entry never covers a new finding.
// Verified findings are never downgraded by an entry: the provider accepting
// the value outranks any review. In a full-history run an entry that matches
// nothing has gone stale and fails the job until it is removed.
//
// A generated lockfile can carry neither comment: `dart pub get` rewrites
// pubspec.lock whole and deno.lock is JSON. Its package hashes sit next to the
// package's name, so a 64-hex sha256 under `sentry` matches SentryToken, and
// the line moves on every bump. Those are the `files` entries (decisions
// § 2913): one file and one detector, covering that detector's findings in
// that file in the tree and in any commit, under the same two rules: a
// verified finding still fails, and in a full-history run an entry that
// matches nothing is stale.
//
// Only metadata is read from a result (detector, status, file, line, commit);
// the Raw / Redacted fields are never kept, printed or written. This
// repository is public.

import fs from 'node:fs';
import { fileURLToPath } from 'node:url';

/**
 * @typedef {'verified' | 'unknown' | 'unverified'} Status
 * @typedef {{ status: Status, detector: string, file: string, line: number | null, commit: string | null }} Finding
 * @typedef {{ commit: string, file: string, line: number, detector: string, reason: string }} Reviewed
 * @typedef {{ file: string, detector: string, reason: string }} ReviewedFile
 * @typedef {Finding & { reviewed: boolean, fails: boolean }} Row
 */

/** @param {unknown} v @returns {v is Record<string, unknown>} */
const isObject = (v) => typeof v === 'object' && v !== null && !Array.isArray(v);

/**
 * Parse TruffleHog's `--json` output into metadata-only findings. Lines that
 * are not JSON objects (log lines) are skipped.
 * @param {string} text
 * @returns {Finding[]}
 */
export function parseResults(text) {
	/** @type {Finding[]} */
	const out = [];
	for (const raw of text.split('\n')) {
		const line = raw.trim();
		if (!line.startsWith('{')) continue;
		const r = JSON.parse(line);
		if (!isObject(r)) continue;
		const meta = isObject(r.SourceMetadata) ? r.SourceMetadata : {};
		const data = isObject(meta.Data) ? meta.Data : {};
		const git = isObject(data.Git) ? data.Git : null;
		const where = git ?? (isObject(data.Filesystem) ? data.Filesystem : {});
		/** @type {Status} */
		const status = r.Verified === true ? 'verified' : r.VerificationError ? 'unknown' : 'unverified';
		out.push({
			status,
			detector: typeof r.DetectorName === 'string' ? r.DetectorName : '?',
			file: typeof where.file === 'string' ? where.file : '?',
			line: typeof where.line === 'number' ? where.line : null,
			commit: git && typeof git.commit === 'string' ? git.commit : null,
		});
	}
	return out;
}

/**
 * Validate the reviewed-history list. Every field is required, and the commit
 * must be a full SHA so an entry can only ever name one commit.
 * @param {unknown} json
 * @returns {Reviewed[]}
 */
export function parseReviewed(json) {
	if (!isObject(json) || !Array.isArray(json.findings)) {
		throw new Error('secret-scan-reviewed.json: expected an object with a "findings" array');
	}
	return json.findings.map((e, i) => {
		const at = `secret-scan-reviewed.json findings[${i}]`;
		if (!isObject(e)) throw new Error(`${at}: expected an object`);
		const { commit, file, line, detector, reason } = e;
		if (typeof commit !== 'string' || !/^[0-9a-f]{40}$/.test(commit)) {
			throw new Error(`${at}: "commit" must be a full 40-character SHA`);
		}
		if (typeof file !== 'string' || file === '') throw new Error(`${at}: "file" is required`);
		if (typeof line !== 'number' || !Number.isInteger(line) || line < 1) {
			throw new Error(`${at}: "line" must be a positive integer`);
		}
		if (typeof detector !== 'string' || detector === '') throw new Error(`${at}: "detector" is required`);
		if (typeof reason !== 'string' || reason.trim() === '') {
			throw new Error(`${at}: "reason" is required: say why it is not a credential`);
		}
		return { commit, file, line, detector, reason };
	});
}

/**
 * Validate the reviewed-files list: generated files whose matches of one
 * detector are package hashes, not credentials. Optional; an entry needs the
 * exact path, the detector and a reason.
 * @param {unknown} json
 * @returns {ReviewedFile[]}
 */
export function parseReviewedFiles(json) {
	if (!isObject(json)) throw new Error('secret-scan-reviewed.json: expected an object');
	if (json.files === undefined) return [];
	if (!Array.isArray(json.files)) throw new Error('secret-scan-reviewed.json: "files" must be an array');
	return json.files.map((e, i) => {
		const at = `secret-scan-reviewed.json files[${i}]`;
		if (!isObject(e)) throw new Error(`${at}: expected an object`);
		const { file, detector, reason } = e;
		if (typeof file !== 'string' || file === '') throw new Error(`${at}: "file" is required`);
		if (typeof detector !== 'string' || detector === '') throw new Error(`${at}: "detector" is required`);
		if (typeof reason !== 'string' || reason.trim() === '') {
			throw new Error(`${at}: "reason" is required: say why its matches are not credentials`);
		}
		return { file, detector, reason };
	});
}

/** @param {{ commit: string | null, file: string, line: number | null, detector: string }} f */
const key = (f) => `${f.commit}\0${f.file}\0${f.line}\0${f.detector}`;

/** @param {{ file: string, detector: string }} f */
const fileKey = (f) => `${f.file}\0${f.detector}`;

/**
 * Decide which findings fail the job, and which reviewed entries went stale.
 * A commit entry covers one finding in one commit; a file entry covers its
 * detector's findings in that file, in the tree and in any commit.
 * @param {Finding[]} findings
 * @param {Reviewed[]} reviewed
 * @param {{ fullHistory: boolean, files?: ReviewedFile[] }} opts
 * @returns {{ rows: Row[], stale: Reviewed[], staleFiles: ReviewedFile[], failing: number }}
 */
export function classify(findings, reviewed, { fullHistory, files = [] }) {
	const byKey = new Map(reviewed.map((e) => [key(e), e]));
	const byFile = new Map(files.map((e) => [fileKey(e), e]));
	const matched = new Set();
	const rows = findings.map((f) => {
		const entry = (f.commit === null ? undefined : byKey.get(key(f))) ?? byFile.get(fileKey(f));
		if (entry) matched.add(entry);
		const isReviewed = entry !== undefined && f.status !== 'verified';
		return { ...f, reviewed: isReviewed, fails: f.status !== 'unverified' && !isReviewed };
	});
	const stale = fullHistory ? reviewed.filter((e) => !matched.has(e)) : [];
	const staleFiles = fullHistory ? files.filter((e) => !matched.has(e)) : [];
	return { rows, stale, staleFiles, failing: rows.filter((r) => r.fails).length };
}

const ORDER = { verified: 0, unknown: 1, unverified: 2 };

/** @param {Row} r */
const label = (r) => (r.reviewed ? `${r.status}, reviewed` : r.status);

/** @param {Row} r */
const source = (r) => (r.commit === null ? 'the working tree' : `commit ${r.commit.slice(0, 12)}`);

/**
 * The workflow-command annotations, one per finding and one per stale entry.
 * @param {Row[]} rows
 * @param {Reviewed[]} stale
 * @param {ReviewedFile[]} [staleFiles]
 * @returns {string[]}
 */
export function annotations(rows, stale, staleFiles = []) {
	const sorted = [...rows].sort((a, b) => ORDER[a.status] - ORDER[b.status]);
	const lines = sorted.map((r) => {
		const level = r.fails ? 'error' : r.reviewed ? 'notice' : 'warning';
		return `::${level} file=${r.file},line=${r.line ?? '?'}::${label(r)} ${r.detector} credential in ${source(r)}`;
	});
	for (const e of stale) {
		lines.push(
			`::error file=.github/secret-scan-reviewed.json::reviewed entry ${e.detector} ${e.file}:${e.line} in commit ${e.commit.slice(0, 12)} matched nothing in the full-history scan; remove it`,
		);
	}
	for (const e of staleFiles) {
		lines.push(
			`::error file=.github/secret-scan-reviewed.json::reviewed file ${e.detector} ${e.file} matched nothing in the full-history scan; remove it`,
		);
	}
	return lines;
}

/**
 * The job-summary markdown.
 * @param {Row[]} rows
 * @param {Reviewed[]} stale
 * @param {number} failing
 * @param {ReviewedFile[]} [staleFiles]
 */
export function summary(rows, stale, failing, staleFiles = []) {
	let s = '## secret scan (trufflehog)\n\n';
	if (rows.length === 0) {
		s += 'No secrets found.\n';
	} else {
		const reviewed = rows.filter((r) => r.reviewed).length;
		s +=
			`**${failing} verified/unknown** (fail the job), ` +
			`**${reviewed} reviewed** (in .github/secret-scan-reviewed.json), ` +
			`**${rows.length - failing - reviewed} unverified** (warning only).\n\n`;
		s += '| Status | Detector | File | Line | Commit |\n| --- | --- | --- | --- | --- |\n';
		const sorted = [...rows].sort((a, b) => ORDER[a.status] - ORDER[b.status]);
		for (const r of sorted) {
			s += `| ${label(r)} | ${r.detector} | \`${r.file}\` | ${r.line ?? '?'} | \`${r.commit === null ? 'tree' : r.commit.slice(0, 12)}\` |\n`;
		}
		s +=
			'\nVerified: rotate the credential now. Unverified: review; mark a false positive with a ' +
			'`trufflehog:ignore` comment on its line, or, for one only in a past commit, an entry in ' +
			'.github/secret-scan-reviewed.json with the reason; a package hash in a generated lockfile ' +
			'goes in its `files` list.\n';
	}
	if (stale.length > 0) {
		s += `\n**${stale.length} stale reviewed entr${stale.length === 1 ? 'y' : 'ies'}** matched nothing in the full history; remove from .github/secret-scan-reviewed.json.\n`;
	}
	if (staleFiles.length > 0) {
		s += `\n**${staleFiles.length} stale reviewed file${staleFiles.length === 1 ? '' : 's'}** matched nothing in the full history; remove from .github/secret-scan-reviewed.json.\n`;
	}
	return s;
}

/**
 * @param {{ resultsPath: string, reviewedPath: string, summaryPath: string | undefined, fullHistory: boolean }} opts
 * @returns {number} the exit code
 */
export function run({ resultsPath, reviewedPath, summaryPath, fullHistory }) {
	const reviewedJson = JSON.parse(fs.readFileSync(reviewedPath, 'utf8'));
	const reviewed = parseReviewed(reviewedJson);
	const files = parseReviewedFiles(reviewedJson);
	const findings = parseResults(fs.readFileSync(resultsPath, 'utf8'));
	const { rows, stale, staleFiles, failing } = classify(findings, reviewed, { fullHistory, files });
	for (const line of annotations(rows, stale, staleFiles)) console.log(line);
	if (summaryPath) fs.appendFileSync(summaryPath, summary(rows, stale, failing, staleFiles));
	return failing > 0 || stale.length > 0 || staleFiles.length > 0 ? 1 : 0;
}

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
	const resultsPath = process.env.RESULTS;
	if (!resultsPath) throw new Error('RESULTS is not set');
	const event = process.env.EVENT ?? '';
	process.exitCode = run({
		resultsPath,
		reviewedPath: fileURLToPath(new URL('../secret-scan-reviewed.json', import.meta.url)),
		summaryPath: process.env.GITHUB_STEP_SUMMARY,
		fullHistory: event !== 'pull_request' && event !== 'push',
	});
}
