// Another company's name appears only where a runner connects it, imports
// from it, sends files to it, picks out runs that came from it or fixes one
// of those, and where a law or an agreement needs it (issue #1693,
// docs/architecture/conventions.md § Other companies' names). This reads
// every value of every catalogue and the reader-facing text of every file
// under src/routes and src/lib, and fails on a name outside
// other_app_names_allowed.ts.
//
// The mobile twin is apps/mobile_android/test/other_app_names_guard_test.dart.
// Invocation: npx tsx --test src/lib/i18n/other_app_names_guard.test.ts

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { resolve } from 'node:path';

import { SUPPORTED_LOCALES } from './locale';
import { CATALOGUE_LOADERS } from './catalogues';
import {
	REASONS,
	checkCatalogues,
	checkSources,
	describe,
	readSources,
	type Catalogues,
	type Finding,
} from './other_app_names';
import { ALLOWED_FILES, ALLOWED_KEYS } from './other_app_names_allowed';

const WEB = resolve(import.meta.dirname, '..', '..', '..');

const FIX =
	'Say "another app" (or the phone\'s "health app") instead. If this is a place where a runner ' +
	'connects, imports from, sends files to, filters by or repairs that app, or a legal text, ' +
	'add it to other_app_names_allowed.ts with its reason. "HealthKit" is never allowed: ' +
	'write "Apple Health".';

function report(found: Finding[]): string {
	return `${found.length} problem(s):\n${found.map((f) => `  ${describe(f)}`).join('\n')}\n${FIX}`;
}

test('every allowed place has a reason from the rule', () => {
	for (const entry of [...ALLOWED_KEYS, ...ALLOWED_FILES]) {
		assert.ok(REASONS.includes(entry.reason), JSON.stringify(entry));
	}
});

test('catalogues name another company only in an allowed key', async () => {
	const catalogues: Catalogues = {};
	for (const loc of SUPPORTED_LOCALES) {
		catalogues[loc] = (await CATALOGUE_LOADERS[loc]()) as Record<string, string>;
	}
	const found = checkCatalogues(catalogues, ALLOWED_KEYS);
	assert.equal(found.length, 0, report(found));
});

test('source text names another company only in an allowed file', () => {
	const found = checkSources(readSources(WEB), ALLOWED_FILES);
	assert.equal(found.length, 0, report(found));
});
