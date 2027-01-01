// Mirrored by packages/api_client/test/settings_clock_test.dart.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { SettingsClock } from './settings_clock';

test('knows nothing before the server has answered', () => {
	assert.equal(new SettingsClock().at(1000), null);
});

test('a device a day ahead and one a day behind date the same moment alike', () => {
	const day = 86_400_000;
	for (const wrong of [day, -day]) {
		const clock = new SettingsClock();
		clock.heard(5 * day * 1000, 5 * day + wrong, 5 * day + wrong);
		assert.equal(clock.at(5 * day + wrong + 7), (5 * day + 7) * 1000);
	}
});

test('a change is never dated later than it was made, and a quicker answer narrows it', () => {
	const clock = new SettingsClock();
	// True difference 0: read at 1000, asked at 900, back at 1400.
	clock.heard(1_000_000, 900, 1400);
	assert.equal(clock.at(2000), 1_600_000);
	clock.heard(3_000_000, 2990, 3010);
	assert.equal(clock.at(4000), 3_990_000);
	clock.heard(5_000_000, 4900, 5400);
	assert.equal(clock.at(6000), 5_990_000, 'a slower one does not widen it again');
});

test('a clock moved forward or back is followed from the next answer', () => {
	const clock = new SettingsClock();
	clock.heard(1_000_000, 1000, 1000);
	clock.heard(2_000_000, 62_000, 62_000);
	assert.equal(clock.at(63_000), 3_000_000);
	clock.heard(4_000_000, 4000, 4000);
	assert.equal(clock.at(5000), 5_000_000);
});

test('an answer without a usable reading changes nothing', () => {
	const clock = new SettingsClock();
	clock.heard(undefined, 1, 2);
	clock.heard(Number.NaN, 1, 2);
	clock.heard(1_000_000, 2, 1);
	assert.equal(clock.at(1), null);
});
