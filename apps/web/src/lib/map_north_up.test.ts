import { test } from 'node:test';
import assert from 'node:assert/strict';
import { lockNorthUp } from './map_north_up.ts';

function fakeMap() {
	const calls: string[] = [];
	return {
		calls,
		dragRotate: { disable: () => void calls.push('dragRotate.disable') },
		touchZoomRotate: { disableRotation: () => void calls.push('touchZoomRotate.disableRotation') },
		touchPitch: { disable: () => void calls.push('touchPitch.disable') },
		keyboard: { disableRotation: () => void calls.push('keyboard.disableRotation') },
	};
}

test('lockNorthUp takes every way of turning or tilting the map away and hands the map back', () => {
	const map = fakeMap();
	assert.equal(lockNorthUp(map), map);
	assert.deepEqual(map.calls, [
		'dragRotate.disable',
		'touchZoomRotate.disableRotation',
		'touchPitch.disable',
		'keyboard.disableRotation',
	]);
});
