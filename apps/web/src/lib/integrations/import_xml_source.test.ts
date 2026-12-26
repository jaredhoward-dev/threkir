// A whole TCX with Strava's ten spaces ahead of its declaration is read in
// strava_archive_xml_members.test.ts, through the DOMParser xml_test_dom.ts
// supplies, and in a browser in tests-e2e/settings/strava-archive-import.spec.ts.
import { test } from 'node:test';
import assert from 'node:assert/strict';

import { xmlSource } from './import';

test('an XML file starts at its declaration whatever is written ahead of it', () => {
	const xml = '<?xml version="1.0"?><a/>';
	for (const lead of ['', '          ', '\n', '\r\n\t ', '\uFEFF', '\uFEFF  ']) {
		assert.equal(xmlSource(lead + xml), xml, JSON.stringify(lead));
	}
});
