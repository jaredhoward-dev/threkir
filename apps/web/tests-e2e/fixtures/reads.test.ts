import assert from 'node:assert/strict';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { dirname, join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

import { stripComments } from '../../src/lib/core/strip_comments';

const HERE = dirname(fileURLToPath(import.meta.url));
const E2E_ROOT = join(HERE, '..');

/**
 * How far past a held read's release the scan looks for a sleep. Every site
 * this replaced slept within three statements of the release.
 */
const WINDOW_LINES = 5;

/** 1-based lines of each sleep that follows, within the window, the release of a held read. */
function sleepsAfterRelease(source: string): number[] {
	const lines = stripComments(source).split('\n');
	const hits = new Set<number>();
	lines.forEach((line, i) => {
		if (!/^\s*release\w*\(\);\s*$/.test(line)) return;
		for (let j = i + 1; j < Math.min(lines.length, i + 1 + WINDOW_LINES); j += 1) {
			if (/\bwaitForTimeout\s*\(|\bsetTimeout\s*\(/.test(lines[j])) hits.add(j + 1);
		}
	});
	return [...hits];
}

function sourceFiles(dir: string): string[] {
	return readdirSync(dir).flatMap((name) => {
		const path = join(dir, name);
		if (statSync(path).isDirectory()) return sourceFiles(path);
		return /\.(?:ts|mjs|js)$/.test(name) && !name.endsWith('.test.ts') ? [path] : [];
	});
}

/**
 * A late-answer spec releases a held read and then asserts the page did not
 * change. A sleep there is a guess at how long the page takes to handle the
 * answer, and on a slow runner the assertion runs first and passes whether or
 * not the page drops the answer. `readsSettled` waits on the region's own
 * count of reads still out.
 */
test('no spec sleeps after releasing a held read instead of waiting for it to settle', () => {
	const offenders = sourceFiles(E2E_ROOT).flatMap((file) =>
		sleepsAfterRelease(readFileSync(file, 'utf8')).map((line) => `${relative(E2E_ROOT, file)}:${line}`),
	);
	assert.deepEqual(
		offenders,
		[],
		`A sleep follows the release of a held read — use readsSettled from fixtures/reads.ts:\n  ${offenders.join('\n  ')}`,
	);
});

test('the scan still sees the shapes it exists to catch', () => {
	const sample = [
		'releaseFirst();',
		'await landed;',
		'await page.waitForTimeout(250);',
		"await expect(page.getByTestId('park-board-empty')).toBeVisible();",
	].join('\n');
	assert.deepEqual(sleepsAfterRelease(sample), [3]);
	assert.deepEqual(
		sleepsAfterRelease(
			['release();', 'await page.evaluate(() => new Promise((resolve) => setTimeout(resolve, 100)));'].join('\n'),
		),
		[2],
	);
	assert.deepEqual(
		sleepsAfterRelease(sample.replace('await page.waitForTimeout(250);', 'await readsSettled(board);')),
		[],
	);
});
