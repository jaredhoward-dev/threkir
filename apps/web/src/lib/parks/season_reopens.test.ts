import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { seasonReopensLabel } from './season_reopens.ts';

test('seasonReopensLabel: a seasonal course shows its park-local reopening day', () => {
	assert.equal(seasonReopensLabel({ status: 'seasonal', season_reopens_on: '2027-05-15' }, 'en-US'), 'May 15, 2027');
	// UTC midnight keeps the day for a reader west of UTC.
	assert.equal(seasonReopensLabel({ status: 'seasonal', season_reopens_on: '2027-03-01' }, 'en-US'), 'Mar 1, 2027');
});

test('seasonReopensLabel: nothing for an open or closed course, a missing day or a malformed one', () => {
	assert.equal(seasonReopensLabel({ status: 'open', season_reopens_on: '2027-05-15' }, 'en-US'), null);
	assert.equal(seasonReopensLabel({ status: 'closed', season_reopens_on: '2027-05-15' }, 'en-US'), null);
	assert.equal(seasonReopensLabel({ status: 'seasonal', season_reopens_on: null }, 'en-US'), null);
	assert.equal(seasonReopensLabel({ status: 'seasonal', season_reopens_on: '05-15' }, 'en-US'), null);
	assert.equal(seasonReopensLabel(null, 'en-US'), null);
});

test('seasonReopensLabel: an unset format locale still gives a label', () => {
	// Before the i18n store sets a locale, the page passes undefined: the
	// runtime default formats it, never a missing status line.
	const label = seasonReopensLabel({ status: 'seasonal', season_reopens_on: '2027-05-15' }, undefined);
	assert.notEqual(label, null);
	assert.match(label ?? '', /2027/);
});
