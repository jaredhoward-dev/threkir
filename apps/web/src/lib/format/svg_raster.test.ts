import { test } from 'node:test';
import assert from 'node:assert/strict';
import { fileNamePart } from './svg_raster';

test('a certificate or results file keeps the event title in its own script', () => {
	assert.equal(fileNamePart('Richmond Half 2026'), 'Richmond_Half_2026');
	assert.equal(fileNamePart('東京マラソン'), '東京マラソン');
	assert.equal(fileNamePart('5K/10K: relay'), '5K_10K_relay');
	assert.equal(fileNamePart(' ... '), 'event');
});
