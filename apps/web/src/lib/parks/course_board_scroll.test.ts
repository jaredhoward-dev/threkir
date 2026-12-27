import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';

import { boardScrollStep } from './course_board_scroll.ts';
import { COURSE_BOARD_HASH } from './park_courses.ts';

const BOARD = `#${COURSE_BOARD_HASH}`;
const COURSE = '/parks/va/pocahontas/lake-loop';

function walk(steps: Array<{ pathname?: string; hash: string; mounted: boolean }>): boolean[] {
	let scrolledFor: string | null = null;
	return steps.map(({ pathname = COURSE, hash, mounted }) => {
		const step = boardScrollStep(scrolledFor, { pathname, hash }, mounted);
		scrolledFor = step.scrolledFor;
		return step.scroll;
	});
}

test('board scroll: a board link scrolls once the board has mounted', () => {
	assert.deepEqual(
		walk([
			{ hash: BOARD, mounted: false },
			{ hash: BOARD, mounted: true },
		]),
		[false, true],
	);
});

test('board scroll: the board remounting at a new width does not scroll again', () => {
	assert.deepEqual(
		walk([
			{ hash: BOARD, mounted: true },
			{ hash: BOARD, mounted: false },
			{ hash: BOARD, mounted: true },
			{ hash: BOARD, mounted: true },
		]),
		[true, false, false, false],
	);
});

test('board scroll: no board hash, no scroll', () => {
	assert.deepEqual(
		walk([
			{ hash: '', mounted: true },
			{ hash: '#map', mounted: true },
		]),
		[false, false],
	);
});

test('board scroll: another course reached on the same page scrolls for its own board link', () => {
	assert.deepEqual(
		walk([
			{ hash: BOARD, mounted: true },
			{ pathname: '/parks/va/pocahontas/forest-5k', hash: BOARD, mounted: true },
		]),
		[true, true],
	);
});

test('board scroll: leaving the board address and coming back scrolls again', () => {
	assert.deepEqual(
		walk([
			{ hash: BOARD, mounted: true },
			{ hash: '', mounted: true },
			{ hash: BOARD, mounted: true },
		]),
		[true, false, true],
	);
});

test('board scroll: the course page scrolls to its board only through boardScrollStep', () => {
	const src = resolve(new URL('.', import.meta.url).pathname, '..', '..');
	const page = readFileSync(resolve(src, 'routes/parks/[region]/[park]/[course]/+page.svelte'), 'utf-8');
	const script = page.slice(0, page.indexOf('</script>'));
	const calls = [...script.matchAll(/scrollIntoView\(/g)];
	assert.equal(calls.length, 1, 'one scrollIntoView in the page script');
	const effectStart = script.lastIndexOf('$effect(', calls[0].index);
	const effect = script.slice(effectStart, calls[0].index);
	assert.match(effect, /boardScrollStep\(/);
	assert.match(effect, /if \(!step\.scroll/);
	assert.match(script, /let boardScrolledFor: string \| null = null;/, 'plain state: a write must not rerun the effect');
});
