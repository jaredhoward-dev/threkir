// Invocation: npx tsx --test src/lib/social/event_page_change.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { isOwnPlace, postMayBeOnPage } from './event_page_change';

const place = { event_id: 'e1', user_id: 'me', instance_start: '2026-07-04T10:00:00+00:00' };

test('a place is the viewer\'s own by its user, a deleted one by its key', () => {
	assert.equal(isOwnPlace({ eventType: 'INSERT', new: place, old: {} }, 'me'), true);
	assert.equal(isOwnPlace({ eventType: 'DELETE', new: {}, old: place }, 'me'), true);
	assert.equal(isOwnPlace({ eventType: 'UPDATE', new: { ...place, user_id: 'you' }, old: place }, 'me'), false);
	assert.equal(isOwnPlace({ eventType: 'INSERT', new: {}, old: {} }, 'me'), false);
	assert.equal(isOwnPlace({ eventType: 'INSERT', new: {}, old: {} }, null), false);
});

test('only a post of this event, or one on screen, is read again', () => {
	const post = (event_id: string | null) => ({ id: 'p1', event_id });
	assert.equal(postMayBeOnPage({ eventType: 'INSERT', new: post('e1'), old: {} }, 'e1', []), true);
	assert.equal(postMayBeOnPage({ eventType: 'INSERT', new: post('e2'), old: {} }, 'e1', []), false);
	assert.equal(postMayBeOnPage({ eventType: 'INSERT', new: post(null), old: {} }, 'e1', []), false);
	assert.equal(
		postMayBeOnPage({ eventType: 'UPDATE', new: post(null), old: {} }, 'e1', ['p1']),
		true,
		'a post taken off the event has to leave the page',
	);
	assert.equal(postMayBeOnPage({ eventType: 'DELETE', new: {}, old: { id: 'p1' } }, 'e1', ['p1']), true);
	assert.equal(postMayBeOnPage({ eventType: 'DELETE', new: {}, old: { id: 'p2' } }, 'e1', ['p1']), false);
});

test('a change that does not say what it is about is read', () => {
	assert.equal(postMayBeOnPage({ eventType: 'INSERT', new: {}, old: {} }, 'e1', []), true);
	assert.equal(postMayBeOnPage({ eventType: 'DELETE', new: {}, old: {} }, 'e1', []), true);
});
