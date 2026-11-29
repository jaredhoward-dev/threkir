import { test } from 'node:test';
import assert from 'node:assert/strict';
import {
	DEFAULT_PACING_MODEL,
	PACING_MODELS,
	pacingModelParam,
	parsePacingModel
} from './roadbook_params';

test('every pacing model round-trips through the URL param (issue #1486)', () => {
	for (const model of PACING_MODELS) {
		assert.equal(parsePacingModel(pacingModelParam(model)), model);
	}
});

test('the Even button writes model=even, not a cleared param', () => {
	assert.equal(pacingModelParam('even'), 'even');
	assert.equal(pacingModelParam('effort'), 'effort');
});

test('a link without a model, or with an unknown one, reads as Effort', () => {
	assert.equal(DEFAULT_PACING_MODEL, 'effort');
	assert.equal(parsePacingModel(null), 'effort');
	assert.equal(parsePacingModel(undefined), 'effort');
	assert.equal(parsePacingModel(''), 'effort');
	assert.equal(parsePacingModel('EVEN'), 'effort');
	assert.equal(parsePacingModel('steady'), 'effort');
});

test('the two models the page renders are effort and even', () => {
	assert.deepEqual([...PACING_MODELS], ['effort', 'even']);
});
