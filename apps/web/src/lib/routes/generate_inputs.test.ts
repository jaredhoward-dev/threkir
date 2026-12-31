import { test } from 'node:test';
import { strict as assert } from 'node:assert';

import { generateInputsKey, type GenerateInputs } from './generate_inputs.ts';

const asked: GenerateInputs = {
	start: { lat: 37.6519, lng: -77.3611 },
	end: null,
	targetKm: 5,
	surface: 'road',
	preference: 'quiet_strict',
	allowedStreets: ['Main Street'],
};

test('every choice the runner can change makes it another request', () => {
	const changes: Partial<GenerateInputs>[] = [
		{ start: { lat: 37.66, lng: -77.3611 } },
		{ start: { lat: 37.6519, lng: -77.37 } },
		{ start: null },
		{ end: { lat: 37.66, lng: -77.37 } },
		{ targetKm: 5.1 },
		{ surface: 'trail' },
		{ preference: null },
		{ preference: 'scenic' },
		{ allowedStreets: [] },
		{ allowedStreets: ['Main Street', 'Oak Avenue'] },
	];
	const keys = changes.map((change) => generateInputsKey({ ...asked, ...change }));
	assert.equal(new Set([generateInputsKey(asked), ...keys]).size, changes.length + 1);
});

test('a start and an end at the same place are not the same request', () => {
	const at = { lat: 37.66, lng: -77.37 };
	assert.notEqual(
		generateInputsKey({ ...asked, start: at, end: null }),
		generateInputsKey({ ...asked, start: null, end: at }),
	);
});

test('the same choices made again are the same request', () => {
	assert.equal(
		generateInputsKey({ ...asked, start: { ...asked.start! }, allowedStreets: ['Main Street'] }),
		generateInputsKey(asked),
	);
});

test('allowed streets count only with quiet streets, the only time they are sent', () => {
	const scenic: GenerateInputs = { ...asked, preference: 'scenic' };
	assert.equal(generateInputsKey(scenic), generateInputsKey({ ...scenic, allowedStreets: [] }));
});
