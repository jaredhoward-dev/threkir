import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { annotations, classify, parseResults, parseReviewed, parseReviewedFiles, run, summary } from './secret_scan_report.mjs';

const SHA = '92959c5f31210d842f081bbbd4d18b2b08c38ded';
const OTHER = 'a'.repeat(40);
const SENTINEL = 'raw-value-that-must-never-be-printed';

/** @param {Record<string, unknown>} over */
function gitResult(over = {}) {
	return {
		DetectorName: 'Postgres',
		Verified: false,
		VerificationError: 'lookup failed',
		Raw: SENTINEL,
		RawV2: SENTINEL,
		Redacted: SENTINEL,
		SourceMetadata: { Data: { Git: { commit: SHA, file: 'a/b.test.mjs', line: 296 } } },
		...over,
	};
}

const treeResult = {
	DetectorName: 'URI',
	Verified: false,
	Raw: SENTINEL,
	SourceMetadata: { Data: { Filesystem: { file: 'x.ts', line: 3 } } },
};

const entry = { commit: SHA, file: 'a/b.test.mjs', line: 296, detector: 'Postgres', reason: 'fixture' };
const fileEntry = { file: 'pubspec.lock', detector: 'SentryToken', reason: 'package hash' };

/** @param {unknown[]} objs */
const jsonl = (objs) => ['trufflehog log line', ...objs.map((o) => JSON.stringify(o))].join('\n');

test('parseResults keeps only metadata, reads status, and skips log lines', () => {
	const findings = parseResults(jsonl([gitResult(), gitResult({ Verified: true, VerificationError: undefined }), treeResult]));
	assert.deepEqual(findings, [
		{ status: 'unknown', detector: 'Postgres', file: 'a/b.test.mjs', line: 296, commit: SHA },
		{ status: 'verified', detector: 'Postgres', file: 'a/b.test.mjs', line: 296, commit: SHA },
		{ status: 'unverified', detector: 'URI', file: 'x.ts', line: 3, commit: null },
	]);
	assert.doesNotMatch(JSON.stringify(findings), new RegExp(SENTINEL));
});

test('parseReviewed requires a full SHA, every field, and a reason', () => {
	assert.deepEqual(parseReviewed({ findings: [entry] }), [entry]);
	assert.throws(() => parseReviewed({}), /findings/);
	assert.throws(() => parseReviewed({ findings: [{ ...entry, commit: SHA.slice(0, 12) }] }), /40-character/);
	assert.throws(() => parseReviewed({ findings: [{ ...entry, line: 0 }] }), /line/);
	assert.throws(() => parseReviewed({ findings: [{ ...entry, detector: '' }] }), /detector/);
	assert.throws(() => parseReviewed({ findings: [{ ...entry, reason: ' ' }] }), /reason/);
});

test('an unknown finding fails unless a reviewed entry names its commit, file, line and detector', () => {
	const findings = parseResults(jsonl([gitResult()]));
	assert.equal(classify(findings, [], { fullHistory: true }).failing, 1);
	const { rows, failing, stale } = classify(findings, [entry], { fullHistory: true });
	assert.equal(failing, 0);
	assert.equal(rows[0].reviewed, true);
	assert.deepEqual(stale, []);
	for (const miss of [{ commit: OTHER }, { line: 297 }, { file: 'c.mjs' }, { detector: 'URI' }]) {
		assert.equal(classify(findings, [{ ...entry, ...miss }], { fullHistory: false }).failing, 1, JSON.stringify(miss));
	}
});

test('a verified finding fails even when a reviewed entry names it', () => {
	const findings = parseResults(jsonl([gitResult({ Verified: true, VerificationError: undefined })]));
	const { rows, failing, stale } = classify(findings, [entry], { fullHistory: true });
	assert.equal(failing, 1);
	assert.equal(rows[0].reviewed, false);
	assert.deepEqual(stale, [], 'the entry still matched, so it is not stale');
});

test('a working-tree finding is never covered by a commit entry', () => {
	const tree = { ...gitResult(), SourceMetadata: { Data: { Filesystem: { file: 'a/b.test.mjs', line: 296 } } } };
	assert.equal(classify(parseResults(jsonl([tree])), [entry], { fullHistory: false }).failing, 1);
});

test('parseReviewedFiles is optional and requires file, detector and a reason', () => {
	assert.deepEqual(parseReviewedFiles({ findings: [] }), []);
	assert.deepEqual(parseReviewedFiles({ files: [fileEntry] }), [fileEntry]);
	assert.throws(() => parseReviewedFiles({ files: {} }), /array/);
	assert.throws(() => parseReviewedFiles({ files: [{ ...fileEntry, file: '' }] }), /file/);
	assert.throws(() => parseReviewedFiles({ files: [{ ...fileEntry, detector: '' }] }), /detector/);
	assert.throws(() => parseReviewedFiles({ files: [{ ...fileEntry, reason: ' ' }] }), /reason/);
});

test('a file entry covers its detector in that file, in the tree and in any commit, on any line', () => {
	const inTree = {
		...gitResult({ DetectorName: 'SentryToken' }),
		SourceMetadata: { Data: { Filesystem: { file: 'pubspec.lock', line: 1507 } } },
	};
	const inCommit = gitResult({
		DetectorName: 'SentryToken',
		SourceMetadata: { Data: { Git: { commit: OTHER, file: 'pubspec.lock', line: 9 } } },
	});
	const findings = parseResults(jsonl([inTree, inCommit]));
	assert.equal(classify(findings, [], { fullHistory: false }).failing, 2);
	const { rows, failing, staleFiles } = classify(findings, [], { fullHistory: true, files: [fileEntry] });
	assert.equal(failing, 0);
	assert.deepEqual(rows.map((r) => r.reviewed), [true, true]);
	assert.deepEqual(staleFiles, []);
	for (const miss of [{ file: 'deno.lock' }, { detector: 'URI' }]) {
		assert.equal(classify(findings, [], { fullHistory: false, files: [{ ...fileEntry, ...miss }] }).failing, 2, JSON.stringify(miss));
	}
});

test('a verified finding fails even when a file entry names its file and detector', () => {
	const live = {
		...gitResult({ DetectorName: 'SentryToken', Verified: true, VerificationError: undefined }),
		SourceMetadata: { Data: { Filesystem: { file: 'pubspec.lock', line: 1507 } } },
	};
	const { rows, failing, staleFiles } = classify(parseResults(jsonl([live])), [], { fullHistory: true, files: [fileEntry] });
	assert.equal(failing, 1);
	assert.equal(rows[0].reviewed, false);
	assert.deepEqual(staleFiles, [], 'the entry still matched, so it is not stale');
});

test('a file entry that matches nothing is stale in a full-history run only', () => {
	assert.deepEqual(classify([], [], { fullHistory: true, files: [fileEntry] }).staleFiles, [fileEntry]);
	assert.deepEqual(classify([], [], { fullHistory: false, files: [fileEntry] }).staleFiles, []);
	assert.deepEqual(annotations([], [], [fileEntry]), [
		'::error file=.github/secret-scan-reviewed.json::reviewed file SentryToken pubspec.lock matched nothing in the full-history scan; remove it',
	]);
	assert.match(summary([], [], 0, [fileEntry]), /\*\*1 stale reviewed file\*\* matched nothing/);
});

test('an entry that matches nothing is stale in a full-history run only', () => {
	assert.deepEqual(classify([], [entry], { fullHistory: true }).stale, [entry]);
	assert.deepEqual(classify([], [entry], { fullHistory: false }).stale, []);
});

test('annotations and summary name status, detector, file and commit, never the value', () => {
	const { rows, stale, failing } = classify(parseResults(jsonl([gitResult(), treeResult])), [entry], { fullHistory: true });
	const lines = annotations(rows, [...stale, { ...entry, commit: OTHER }]);
	assert.deepEqual(lines, [
		'::notice file=a/b.test.mjs,line=296::unknown, reviewed Postgres credential in commit 92959c5f3121',
		'::warning file=x.ts,line=3::unverified URI credential in the working tree',
		'::error file=.github/secret-scan-reviewed.json::reviewed entry Postgres a/b.test.mjs:296 in commit aaaaaaaaaaaa matched nothing in the full-history scan; remove it',
	]);
	const s = summary(rows, stale, failing);
	assert.match(s, /\*\*0 verified\/unknown\*\*.*\*\*1 reviewed\*\*.*\*\*1 unverified\*\*/);
	assert.doesNotMatch(lines.join('\n') + s, new RegExp(SENTINEL));
});

test('run exits 1 on a failing finding or a stale entry and 0 otherwise', (t) => {
	const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'secret-scan-report-'));
	t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
	t.mock.method(console, 'log', () => {});
	const results = path.join(dir, 'r.jsonl');
	const reviewed = path.join(dir, 'reviewed.json');
	const summaryPath = path.join(dir, 'summary.md');
	const go = (/** @type {unknown[]} */ objs, /** @type {unknown[]} */ entries, fullHistory = true, /** @type {unknown[]} */ files = []) => {
		fs.writeFileSync(results, jsonl(objs));
		fs.writeFileSync(reviewed, JSON.stringify({ findings: entries, files }));
		return run({ resultsPath: results, reviewedPath: reviewed, summaryPath, fullHistory });
	};
	assert.equal(go([gitResult()], []), 1);
	assert.equal(go([gitResult()], [entry]), 0);
	assert.equal(go([treeResult], [entry]), 1, 'stale entry in a full-history run');
	assert.equal(go([treeResult], [entry], false), 0);
	const lockHash = { ...treeResult, DetectorName: 'SentryToken', VerificationError: 'timeout', SourceMetadata: { Data: { Filesystem: { file: 'pubspec.lock', line: 1507 } } } };
	assert.equal(go([lockHash], [], false), 1);
	assert.equal(go([lockHash], [], false, [fileEntry]), 0);
	assert.equal(go([treeResult], [], true, [fileEntry]), 1, 'stale file entry in a full-history run');
	assert.doesNotMatch(fs.readFileSync(summaryPath, 'utf8'), new RegExp(SENTINEL));
});

test('the committed reviewed list parses', () => {
	const file = fileURLToPath(new URL('../secret-scan-reviewed.json', import.meta.url));
	const json = JSON.parse(fs.readFileSync(file, 'utf8'));
	assert.ok(parseReviewed(json).length > 0);
	assert.ok(parseReviewedFiles(json).length > 0);
});
