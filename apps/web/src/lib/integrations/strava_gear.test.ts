import { test } from 'node:test';
import assert from 'node:assert/strict';

import { matchStravaShoe, type ShoeLike } from './strava_gear';

const shoe = (id: string, over: Partial<ShoeLike> = {}): ShoeLike => ({
	id,
	kind: 'shoe',
	name: 'Daily trainer',
	brand: null,
	model: null,
	retired_at: null,
	...over,
});

test('a shoe matches on its name, whatever the case and spacing', () => {
	assert.equal(matchStravaShoe('  pegasus   39 ', [shoe('a', { name: 'Pegasus 39' }), shoe('b')]), 'a');
});

test('a shoe matches on its brand with its model or its name', () => {
	const pair = shoe('a', { name: 'Old blue ones', brand: 'Nike', model: 'Pegasus 39' });
	assert.equal(matchStravaShoe('Nike Pegasus 39', [pair]), 'a');
	assert.equal(matchStravaShoe('Nike Old Blue Ones', [pair]), 'a');
	assert.equal(matchStravaShoe('Pegasus', [pair]), null, 'part of a name is not the name');
});

test('a retired pair still owns the runs it was worn on', () => {
	assert.equal(matchStravaShoe('Vaporfly', [shoe('a', { name: 'Vaporfly', retired_at: '2021-01-01' })]), 'a');
});

test('two pairs under one name resolve to the one in use, or to neither', () => {
	const retired = shoe('old', { name: 'Ghost', retired_at: '2020-01-01' });
	assert.equal(matchStravaShoe('Ghost', [retired, shoe('new', { name: 'Ghost' })]), 'new');
	assert.equal(matchStravaShoe('Ghost', [shoe('x', { name: 'Ghost' }), shoe('y', { name: 'Ghost' })]), null);
});

test('a bike, a blank cell and an unknown name match nothing', () => {
	assert.equal(matchStravaShoe('Trek', [shoe('a', { name: 'Trek', kind: 'bike' })]), null);
	for (const cell of [undefined, '', '   ', 'Somebody else’s']) {
		assert.equal(matchStravaShoe(cell, [shoe('a', { name: '' })]), null);
	}
});

test('a full-width name matches its ordinary spelling', () => {
	assert.equal(matchStravaShoe('Ｐｅｇａｓｕｓ\u300039', [shoe('a', { name: 'Pegasus 39' })]), 'a');
});
