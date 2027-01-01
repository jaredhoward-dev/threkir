import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { stripComments } from '../core/strip_comments';
import { collectRunIdentities } from './garmin_dedupe';
import { guide } from '../help/guides/import-your-history.ts';
import { translatableStrings } from '../help/translate.ts';

/// garmin-zip.ts imports the Supabase client, so what it saves is read from
/// the source (decisions § 3209).
const source = stripComments(readFileSync(resolve('src/lib/integrations/garmin-zip.ts'), 'utf-8'));

test('every run from a Garmin file is saved private', () => {
	assert.match(source, /GARMIN_IMPORT_AUDIENCE = \{ isPublic: false, followersOnly: false \}/);
	const saves = source.match(/\bsaveRun\(\{/g) ?? [];
	const priv = source.match(/\bsaveRun\(\{\s*\.\.\.GARMIN_IMPORT_AUDIENCE,/g) ?? [];
	assert.ok(saves.length >= 3, 'the savers moved: point this guard at them');
	assert.equal(priv.length, saves.length, 'a saver would take the runner\'s default audience');
	assert.equal((source.match(/isPublic|followersOnly/g) ?? []).length, 2, 'nothing sets it again below');
});

test('the import guide says which imports arrive private', () => {
	const said = new Map(translatableStrings(guide)).get('s4.b2') ?? '';
	assert.match(said, /Strava or Garmin export, Health Connect or Apple Health arrive private/);
	assert.match(said, /connected Strava account follow your default run privacy/);
	assert.match(said, /never come in more visible than they are on Strava/);
});

test('an import that cannot read the runs already here refuses', () => {
	assert.equal((source.match(/new ImportRefusedError\('existing_runs_unread'\)/g) ?? []).length, 3);
	assert.match(source, /if \(!garminRuns\.complete\) \{[^}]*throw new ImportRefusedError/);
});

test('a walk that ends short says so, and a whole one does not', async () => {
	const seen: unknown[] = [];
	const failure = new Error('timeout');
	const short = await collectRunIdentities(
		async () => ({ data: null, error: failure }),
		undefined,
		(e) => seen.push(e),
	);
	assert.deepEqual(short, []);
	assert.equal(seen[0], failure);
	await collectRunIdentities(async () => ({ data: [], error: null }), undefined, (e) => seen.push(e));
	assert.equal(seen.length, 1);
});

test('a file with no start time is refused, not dated today', () => {
	assert.doesNotMatch(source, /firstTs \?\? new Date/);
	assert.match(source, /if \(firstTs === undefined\) return null;/);
	assert.match(source, /if \(line === null\) throw new Error/);
});

test('an activity the runner deleted and can restore is not counted as a failure or as already here', () => {
	assert.equal((source.match(/return saved \? 'imported' : 'trashed';/g) ?? []).length, 3);
	assert.equal((source.match(/else if \(handled === 'trashed'\) progress\.trashed/g) ?? []).length, 1);
	const data = stripComments(readFileSync(resolve('src/lib/core/data.ts'), 'utf-8'));
	const from = data.indexOf('export async function saveRun(input');
	const body = data.slice(from, data.indexOf('\n}\n', from));
	assert.match(body, /\.maybeSingle\(\);[\s\S]*?if \(runId === null\) return null;/);
});

test('every Garmin save asks about a run the account got meanwhile, and does not count it as added', () => {
	assert.equal((source.match(/\bsaveRun\(\{[^}]*?\bnear: NEAR_RUN_RULE,/g) ?? []).length, 3);
	assert.equal(
		(source.match(/if \(saved && 'alreadyHere' in saved\)(?: return| \{\s+await (?:attachMap|giveHeartRate)\(saved\.alreadyHere,[^}]*?return) 'skipped';/g) ?? []).length,
		3,
	);
});

test('the card says what it left out, and counts it as done', () => {
	const page = readFileSync(resolve('src/routes/settings/integrations/+page.svelte'), 'utf-8');
	assert.match(page, /return p\.imported \+ p\.skipped \+ p\.otherSports \+ p\.noActivity \+ p\.failed \+/);
	assert.match(page, /m\('settingsIntegrations\.garminOtherSports', \{ count: garminOtherSports \}\)/);
	assert.match(page, /m\('settingsIntegrations\.garminNoActivity', \{ count: garminNoActivity \}\)/);
	assert.match(page, /garminOtherSports = result\.otherSports;\s+garminNoActivity = result\.noActivity;/);
});
