import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { isRestAnnouncementMark } from './rest_timer.ts';

test('a rest speaks at each minute and at 30, 10 and 5 seconds', () => {
	const marks = Array.from({ length: 180 }, (_, i) => 180 - i).filter(isRestAnnouncementMark);
	assert.deepEqual(marks, [180, 120, 60, 30, 10, 5]);
});

test('a finished or negative rest says nothing', () => {
	assert.equal(isRestAnnouncementMark(0), false);
	assert.equal(isRestAnnouncementMark(-60), false);
});

test('the ticking clock is not a live region; a separate status speaks the marks', () => {
	const here = dirname(fileURLToPath(import.meta.url));
	const src = readFileSync(resolve(here, 'RestTimer.svelte'), 'utf-8');
	const timerTag = src.match(/<div[^>]*role="timer"[^>]*>/)?.[0] ?? '';
	assert.ok(timerTag, 'RestTimer keeps role="timer" on the clock');
	assert.doesNotMatch(timerTag, /aria-live="(polite|assertive)"/);
	assert.match(src, /role="status"[^>]*>\{announcement\}/);
	assert.match(src, /isRestAnnouncementMark\(/);
});
