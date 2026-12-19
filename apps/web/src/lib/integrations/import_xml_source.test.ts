// The browser half (a whole TCX read through DOMParser) is covered by
// tests-e2e/settings/strava-archive-import.spec.ts: node has no DOMParser.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { xmlSource } from './import';

test('an XML file starts at its declaration whatever is written ahead of it', () => {
	const xml = '<?xml version="1.0"?><a/>';
	for (const lead of ['', '          ', '\n', '\r\n\t ', '\uFEFF', '\uFEFF  ']) {
		assert.equal(xmlSource(lead + xml), xml, JSON.stringify(lead));
	}
});
