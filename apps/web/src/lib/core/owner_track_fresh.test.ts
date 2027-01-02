// The run page reads its track past the browser's own copy (decisions § 3697):
//   npx tsx --test src/lib/core/owner_track_fresh.test.ts
//
// `data.ts` imports the browser client, `$app` and rune stores, which node
// cannot load, so those modules are replaced as they are resolved.

import { registerHooks } from 'node:module';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { gzipSync } from 'node:zlib';
import { createClient } from '@supabase/supabase-js';

const before = [{ lat: 1, lng: 2 }, { lat: 1.1, lng: 2 }, { lat: 1.2, lng: 2 }];
const cropped = before.slice(1);
const asked: { path: string; cache: RequestCache | undefined }[] = [];
let storage: 'up' | 'down' | 'gone' | 'refused' = 'up';
let listed = false;

/// A browser holding the track from before a crop, within its max-age.
async function browser(input: string | URL | Request, init?: RequestInit): Promise<Response> {
	const url = new URL(input instanceof Request ? input.url : String(input));
	if (url.pathname.includes('/storage/')) {
		asked.push({ path: url.pathname, cache: init?.cache });
		if (url.pathname.includes('/object/list/')) return Response.json(listed ? [{ name: 'a.json.gz' }] : []);
		if (storage === 'gone') {
			return Response.json({ statusCode: '404', error: 'not_found', message: 'Object not found' }, { status: 400 });
		}
		if (storage === 'refused') return Response.json({ statusCode: '403', message: 'no' }, { status: 400 });
		if (storage === 'down') return Response.json({ message: 'down' }, { status: 503 });
		const points = init?.cache === 'no-store' ? cropped : before;
		return new Response(gzipSync(JSON.stringify(points)) as BodyInit);
	}
	if (url.pathname.endsWith('/run_matched_tracks')) {
		return Response.json([{ status: 'matched', matched_track_url: 'user-1/a.matched.json.gz' }]);
	}
	return Response.json([{ id: 'a', user_id: 'user-1', source: 'app', metadata: {}, track_url: 'user-1/a.json.gz' }]);
}

(globalThis as Record<string, unknown>).__ownerTrack = createClient('http://postgrest.test', 'anon-key', {
	auth: { persistSession: false, autoRefreshToken: false },
	global: { fetch: browser },
});

registerHooks({
	resolve(specifier, context, next) {
		const stubbed =
			specifier.startsWith('$app/') || /(^|\/)supabase(\.ts)?$/.test(specifier) || /\.svelte(\.ts)?$/.test(specifier);
		return stubbed ? { url: 'stub:owner-track', format: 'module', shortCircuit: true } : next(specifier, context);
	},
	load(url, context, next) {
		if (url !== 'stub:owner-track') return next(url, context);
		return {
			format: 'module',
			shortCircuit: true,
			source: `
				export const supabase = globalThis.__ownerTrack;
				export const auth = { user: { id: 'user-1' } };
				export const browser = false;
				export const m = (key) => key;
			`,
		};
	},
});

const { fetchRunById, fetchRunMatchedTrack } = await import('./data.ts');

test("the run page's track is the stored one, not the browser's copy", async () => {
	const { run, trackUnread } = await fetchRunById('a');
	assert.deepEqual(run?.track, cropped);
	assert.equal(trackUnread, undefined);
	assert.deepEqual((await fetchRunMatchedTrack('a'))?.track, cropped);
	assert.ok(asked.length >= 2 && asked.every((a) => a.cache === 'no-store'), JSON.stringify(asked));
});

test('a track that did not load is told apart from a run without one', async () => {
	storage = 'down';
	const { run, error, trackUnread } = await fetchRunById('a');
	assert.deepEqual([run?.track, error, trackUnread], [null, null, true]);
});

test('a map whose file is gone is not one to load again (decisions § 3764)', async () => {
	for (const [answer, inList, lost] of [
		['gone', false, true],
		['gone', true, false],
		['refused', false, false],
		['down', false, false],
	] as const) {
		[storage, listed] = [answer, inList];
		const { run, trackUnread } = await fetchRunById('a');
		assert.deepEqual(
			[run?.track, run?.map_lost ?? false, run?.line_unavailable ?? false, trackUnread ?? false],
			[null, lost, !lost, !lost],
			`${answer}, ${inList}`,
		);
	}
});

test('a backup takes the stored track too', () => {
	const backup = readFileSync(resolve(import.meta.dirname, '../backup/backup.ts'), 'utf-8');
	assert.match(backup, /\.download\(trackUrl, \{\}, \{ cache: 'no-store' \}\)/);
});
