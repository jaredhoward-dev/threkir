import { afterEach, test } from 'node:test';
import assert from 'node:assert/strict';

import { NEAR_VIEWPORT_MARGIN, nearViewport } from './near_viewport.ts';

type Entry = { isIntersecting: boolean };

/// Records every observer the action makes, so a test can fire entries at it.
class FakeObserver {
	static made: FakeObserver[] = [];
	observed: unknown[] = [];
	disconnected = false;
	constructor(
		public fire: (entries: Entry[]) => void,
		public options: { rootMargin?: string },
	) {
		FakeObserver.made.push(this);
	}
	observe(node: unknown) {
		this.observed.push(node);
	}
	disconnect() {
		this.disconnected = true;
	}
}

const g = globalThis as { IntersectionObserver?: unknown };
const original = g.IntersectionObserver;
afterEach(() => {
	g.IntersectionObserver = original;
	FakeObserver.made = [];
});

const node = {} as Element;

test('without IntersectionObserver the item is drawn at once, not left blank', () => {
	delete g.IntersectionObserver;
	let calls = 0;
	nearViewport(node, () => calls++);
	assert.equal(calls, 1);
});

test('waits until the node nears the viewport, then calls once and stops watching', () => {
	g.IntersectionObserver = FakeObserver;
	let calls = 0;
	nearViewport(node, () => calls++);
	const [io] = FakeObserver.made;
	assert.deepEqual(io.observed, [node]);
	assert.equal(io.options.rootMargin, NEAR_VIEWPORT_MARGIN);
	assert.equal(calls, 0, 'nothing is drawn before the node is near');

	io.fire([{ isIntersecting: false }]);
	assert.equal(calls, 0, 'an entry leaving the margin draws nothing');

	io.fire([{ isIntersecting: true }]);
	assert.equal(calls, 1);
	assert.equal(io.disconnected, true, 'a drawn item is not watched again');

	io.fire([{ isIntersecting: true }]);
	assert.equal(calls, 1, 'scrolling back past it does not draw it twice');
});

test('a newer callback replaces the old, and destroy stops the watch', () => {
	g.IntersectionObserver = FakeObserver;
	const seen: string[] = [];
	const action = nearViewport(node, () => seen.push('old'));
	action.update?.(() => seen.push('new'));
	FakeObserver.made[0].fire([{ isIntersecting: true }]);
	assert.deepEqual(seen, ['new']);

	const other = nearViewport(node, () => seen.push('gone'));
	other.destroy?.();
	assert.equal(FakeObserver.made[1].disconnected, true);
});

test('the margin draws ahead of the scroll, vertically only', () => {
	assert.match(NEAR_VIEWPORT_MARGIN, /^\d+px 0px$/);
	assert.ok(Number.parseInt(NEAR_VIEWPORT_MARGIN, 10) >= 200);
});
