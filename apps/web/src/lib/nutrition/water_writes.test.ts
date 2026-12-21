import { test } from 'node:test';
import assert from 'node:assert/strict';
import { WaterWrites } from './water_writes.ts';

test('only the newest tap\'s reply is shown, so a late older reply cannot lower the count', () => {
	const w = new WaterWrites();
	const a = w.begin();
	const b = w.begin();
	assert.equal(w.answered(b, 'd1', 'd1', 500), 500);
	assert.equal(w.answered(a, 'd1', 'd1', 250), null);
});

test('a reply for a day no longer in view is not shown on the new day', () => {
	const w = new WaterWrites();
	const a = w.begin();
	assert.equal(w.answered(a, 'd1', 'd2', 750), null);
	const b = w.begin();
	assert.equal(w.failed(b, 'd1', 'd2', 1000, 250), null);
});

test('a failed tap takes back only its own change', () => {
	const w = new WaterWrites();
	const a = w.begin();
	w.begin();
	// Two taps shown as 500; the first fails before the second answers.
	assert.equal(w.failed(a, 'd1', 'd1', 500, 250), 250);
	assert.equal(w.failed(a, 'd1', 'd1', 0, 250), 0);
	assert.equal(w.failed(a, 'd1', 'd1', null, 250), null);
});

test('a failed tap leaves alone a newer total that never counted it', () => {
	const w = new WaterWrites();
	const a = w.begin();
	const b = w.begin();
	assert.equal(w.answered(b, 'd1', 'd1', 250), 250);
	assert.equal(w.failed(a, 'd1', 'd1', 250, 250), null);
});
