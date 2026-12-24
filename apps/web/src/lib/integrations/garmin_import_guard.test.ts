import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { stripComments } from '../core/strip_comments';
import { collectRunIdentities } from './garmin_dedupe';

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

test('an import that cannot read the runs already here refuses', () => {
	assert.equal((source.match(/new ImportRefusedError\('existing_runs_unread'\)/g) ?? []).length, 2);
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
	assert.match(source, /if \(firstTs === undefined\) throw new Error/);
});

test('a run in Recently deleted counts as skipped, from every kind of file', () => {
	assert.match(source, /if \(err instanceof RunNotKeptError\) return 'skipped';/);
	assert.match(source, /const importFitFile = skippingNotKept\(saveFitFile\);/);
	assert.match(source, /const importRouteFile = skippingNotKept\(saveRouteFile\);/);
	assert.equal((source.match(/\bsave(?:Fit|Route)File\b/g) ?? []).length, 4, 'a caller goes round it');
});
