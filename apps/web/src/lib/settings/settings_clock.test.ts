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
		clock.hear(5 * day * 1000, 5 * day + wrong, 5 * day + wrong);
		assert.equal(clock.at(5 * day + wrong + 7), (5 * day + 7) * 1000);
	}
});

test('the middle of what a reading allows is used, and a quicker answer narrows it', () => {
	const clock = new SettingsClock();
	assert.equal(clock.wide, true);
	// True difference 0. Nine seconds on the way back alone.
	clock.hear(1_000_000, 1000, 10_000);
	assert.equal(clock.at(20_000), 15_500_000, 'half the travel time early, not all of it');
	assert.equal(clock.wide, true, 'and worth reading again');
	clock.hear(20_000_000, 19_990, 20_010);
	assert.equal(clock.at(30_000), 29_995_000);
	assert.equal(clock.wide, false);
	clock.hear(40_000_000, 39_000, 45_000);
	assert.equal(clock.at(50_000), 49_995_000, 'a slower one does not widen it again');
});

test('what one page knew is where the next starts, until it has heard for itself', () => {
	const before = new SettingsClock();
	before.hear(1_000_000, 900, 1100);
	const kept: unknown = JSON.parse(JSON.stringify(before.state));
	const clock = new SettingsClock();
	clock.restore(null);
	clock.restore({ least: 'x', most: 1, heard: 1 });
	assert.equal(clock.state, null);
	clock.restore(kept);
	assert.equal(clock.at(5000), before.at(5000));
	clock.restore({ least: 7, most: 7, heard: 7 });
	assert.deepEqual(clock.state, before.state);
});

test('a clock moved forward or back is followed from the next answer', () => {
	const clock = new SettingsClock();
	clock.hear(1_000_000, 1000, 1000);
	clock.hear(2_000_000, 62_000, 62_000);
	assert.equal(clock.at(63_000), 3_000_000);
	clock.hear(4_000_000, 4000, 4000);
	assert.equal(clock.at(5000), 5_000_000);
});

test('an answer without a usable reading changes nothing', () => {
	const clock = new SettingsClock();
	clock.hear(undefined, 1, 2);
	clock.hear(Number.NaN, 1, 2);
	clock.hear(1_000_000, 2, 1);
	assert.equal(clock.at(1), null);
});
