// A page that steps back once lands on itself after the skip link, whose entry
// is the same page (`util/step_back.ts`). Every back control goes through
// `leavePage` or `backUntil`.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync, readdirSync } from 'node:fs';
import { stripComments } from './core/strip_comments.ts';

const ALLOWED: Record<string, string> = {
	'lib/util/step_back.ts': 'the one place the rule lives',
	'lib/components/UnsavedChangesGuard.svelte': "replays the exact step SvelteKit cancelled, after the reader's Discard",
};

const STEPS = /\bhistory\s*\??\.\s*(?:back|go)\b|\bhistory\s*\[|\{[^}]*\b(?:back|go)\b[^}]*\}\s*=\s*(?:window\.)?history\b/;

const stepping = (source: string) => STEPS.test(stripComments(source));

test('only the shared helper steps through history', () => {
	const found = readdirSync('src', { recursive: true, encoding: 'utf-8' })
		.filter((f) => /\.(svelte|ts|js)$/.test(f) && !/\.test\.ts$/.test(f))
		.filter((f) => stepping(readFileSync(`src/${f}`, 'utf-8')))
		.sort();
	assert.deepEqual(
		found,
		Object.keys(ALLOWED).sort(),
		'use leavePage() or backUntil() from #lib/util/step_back.ts: one step back lands on the same page after the skip link',
	);
});

test('the scan sees each way of writing it', () => {
	for (const source of [
		'history.back()',
		'onclick={() => window.history.back()}',
		'history.go(-1)',
		'setTimeout(history.back)',
		'history?.back()',
		"history['back']()",
		'const { back } = window.history;',
	]) {
		assert.equal(stepping(source), true, source);
	}
	for (const source of ['// history.back()\nleavePage();', 'history.length > 1', 'history.state', 'goBack()']) {
		assert.equal(stepping(source), false, source);
	}
});
