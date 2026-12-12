// Invocation:
//   npx tsx --test src/lib/routes/map_whole_view.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { FramedView } from './map_whole_view.ts';

test('the way back is offered only once the reader has moved the map', () => {
	const seen: boolean[] = [];
	const view = new FramedView((away) => seen.push(away));
	assert.equal(view.away, false);
	assert.equal(view.claimed, false);
	view.readerMoved();
	view.readerMoved();
	assert.equal(view.away, true);
	assert.equal(view.claimed, true);
	assert.deepEqual(seen, [true]);
});

test('pressing the way back hides it and keeps the camera the reader\'s', () => {
	const seen: boolean[] = [];
	const view = new FramedView((away) => seen.push(away));
	view.readerMoved();
	view.wentBack();
	assert.equal(view.away, false);
	assert.equal(view.claimed, true, 'data landing later must not re-frame after the press');
	view.readerMoved();
	assert.deepEqual(seen, [true, false, true]);
});

test('a press with no gesture before it still claims the camera', () => {
	const view = new FramedView();
	view.wentBack();
	assert.equal(view.claimed, true);
	assert.equal(view.away, false);
});

test('a frame the page takes on a pick releases the camera and hides the way back', () => {
	const seen: boolean[] = [];
	const view = new FramedView((away) => seen.push(away));
	view.readerMoved();
	view.reframed();
	assert.equal(view.claimed, false);
	assert.equal(view.away, false);
	view.reframed();
	assert.deepEqual(seen, [true, false]);
});
