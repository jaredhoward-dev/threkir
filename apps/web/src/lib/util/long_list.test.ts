import { test } from 'node:test';
import assert from 'node:assert/strict';
import { OFF_SCREEN_TICK_MS, drawRows, steppedClock } from './long_list.ts';

const field = Array.from({ length: 5000 }, (_, i) => `Runner ${i + 1}`);
const draw = (over: Partial<Parameters<typeof drawRows<string>>[1]> = {}, items: string[] = field) =>
	drawRows(items, { limit: 100, query: '', textOf: (s) => s, isPinned: () => false, ...over });

test('a field of 5,000 draws its first hundred and says what the next press adds', () => {
	const out = draw();
	assert.equal(out.rows.length, 100);
	assert.equal(out.matched, 5000);
	assert.equal(out.next, 100);
	assert.deepEqual(out.rows[99], { item: 'Runner 100', index: 99, held: false });
});

test('a list no longer than the cut is drawn whole', () => {
	const out = draw({}, field.slice(0, 100));
	assert.equal(out.rows.length, 100);
	assert.equal(out.next, 0);
});

test('the last press adds only what is left', () => {
	assert.equal(draw({}, field.slice(0, 130)).next, 30);
});

test('a pinned row past the cut is drawn at its true place, and is not counted as still to come', () => {
	const out = draw({ isPinned: (s) => s === 'Runner 150' || s === 'Runner 3412' });
	assert.deepEqual(out.rows.slice(100), [
		{ item: 'Runner 150', index: 149, held: true },
		{ item: 'Runner 3412', index: 3411, held: true },
	]);
	assert.equal(out.next, 99);
});

test('a pinned row inside the cut is drawn once, where it stands', () => {
	const out = draw({ isPinned: (s) => s === 'Runner 5' });
	assert.equal(out.rows.length, 100);
	assert.equal(out.rows[4].held, false);
});

test('the search reads the whole list, not the drawn rows', () => {
	const out = draw({ query: ' runner 4321 ' });
	assert.deepEqual(out.rows, [{ item: 'Runner 4321', index: 4320, held: false }]);
	assert.equal(out.matched, 1);
	assert.equal(out.next, 0);
});

test('the search ignores accents and case, and may find nobody', () => {
	assert.equal(draw({ query: 'zoe' }, ['Zoë Müller', 'Ann']).matched, 1);
	assert.deepEqual(draw({ query: 'nobody' }), { rows: [], matched: 0, next: 0 });
});

test('a search with many matches is cut the same way', () => {
	const out = draw({ query: 'runner' });
	assert.equal(out.rows.length, 100);
	assert.equal(out.next, 100);
});

test('the off-screen clock stands still between its steps and never runs ahead', () => {
	const at = OFF_SCREEN_TICK_MS * 7;
	assert.equal(steppedClock(at), at);
	assert.equal(steppedClock(at + OFF_SCREEN_TICK_MS - 1), at);
	assert.equal(steppedClock(at + OFF_SCREEN_TICK_MS), at + OFF_SCREEN_TICK_MS);
});
