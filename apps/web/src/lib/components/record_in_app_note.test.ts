// The web records no runs, so a page that tells a runner to start recording
// says, right under that sentence, that the run is recorded with the app and
// links the store listings. Where the note sits and where its links come from
// live in markup, which no unit test can lay out, so this reads the source.
//
// Invocation:
//   npx tsx --test src/lib/components/record_in_app_note.test.ts

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readdirSync, readFileSync } from 'node:fs';
import { join, resolve } from 'node:path';

import { en } from '../i18n/locales/en';
import { CATALOGUE_LOADERS } from '../i18n/catalogues';
import { SUPPORTED_LOCALES } from '../i18n/locale';

const srcRoot = resolve(import.meta.dirname, '../..');
const read = (rel: string) => readFileSync(resolve(srcRoot, rel), 'utf8');

function svelteFiles(dir: string): string[] {
	return readdirSync(dir, { withFileTypes: true }).flatMap((e) => {
		const p = join(dir, e.name);
		if (e.isDirectory()) return svelteFiles(p);
		return e.name.endsWith('.svelte') ? [p] : [];
	});
}

test('every page that shows the start-recording sentence shows the note right under it', () => {
	const pages = svelteFiles(srcRoot).filter((p) => /courseBoxInstruction\(/.test(readFileSync(p, 'utf8')));
	assert.ok(pages.length > 0, 'no page renders courseBoxInstruction');
	for (const p of pages) {
		assert.match(
			readFileSync(p, 'utf8'),
			/\{boxInstruction\}<\/p>\s*<RecordInAppNote\s/,
			`${p} gives the start instruction without the note under it`,
		);
	}
});

test('the note takes its links from the platform registry and writes no store URL itself', () => {
	const note = read('lib/components/RecordInAppNote.svelte');
	assert.match(note, /storeListings\(PLATFORMS\)/);
	assert.doesNotMatch(note, /https?:\/\//);
	assert.match(note, /rel="noopener noreferrer"/);
});

test('the sentence names the app, the phone and the watch, and is translated in every locale', async () => {
	assert.equal(en['parks.recordInApp'], 'To start recording, use the Threkir app on your phone or watch. Get the app:');
	for (const loc of SUPPORTED_LOCALES) {
		const dict = (await CATALOGUE_LOADERS[loc]()) as Record<string, string>;
		const text = dict['parks.recordInApp'];
		assert.ok(text, `${loc} has no parks.recordInApp`);
		assert.match(text, /Threkir/, loc);
		if (loc !== 'en') assert.notEqual(text, en['parks.recordInApp'], `${loc} is an English copy`);
	}
});
