import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

import { stripComments } from '../../src/lib/core/strip_comments';

// Reason: a page that polls or loads map tiles may never go quiet, so a helper
// that waits for the network times out on it (issue #1780), and a fixed sleep
// measures whatever is drawn by then.

const HERE = dirname(fileURLToPath(import.meta.url));
const MEASURING = ['settled.ts', 'large-text.ts', 'reflow.ts'];
const WRONG_WAIT = /networkidle|waitForTimeout/;

const code = (file: string) => stripComments(readFileSync(join(HERE, file), 'utf8'));

test('the large-text and reflow helpers never wait on the network or a sleep', () => {
	assert.deepEqual(MEASURING.filter((file) => WRONG_WAIT.test(code(file))), []);
});

test('both open a page through pageSettled, with an element the caller must name', () => {
	assert.match(code('large-text.ts'), /px: number, shows: string \| Locator\)/);
	assert.match(code('large-text.ts'), /await pageSettled\(page, shows,/);
	assert.match(code('reflow.ts'), /\bpopulated: \{ locator: string/);
	assert.match(code('reflow.ts'), /await pageSettled\(page, populated\.locator,/);
});

test('the scan sees the wait it forbids, and not one in a comment', () => {
	assert.match(stripComments("await page.waitForLoadState('networkidle');"), WRONG_WAIT);
	assert.doesNotMatch(stripComments('// networkidle never comes here'), WRONG_WAIT);
});
