// `fillRunHeartRate` and `attachRunTrack` in data.ts, run for real over an account whose database
// takes heart rate out of any write made without health-data consent, as the
// `runs_health_hr_gate` trigger does:
//   npx tsx --test src/lib/core/fill_run_heart_rate.test.ts
//
// `data.ts` imports the browser client, `$app` and rune stores, which node
// cannot load, so those modules are replaced as they are resolved.

import { registerHooks } from 'node:module';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createClient } from '@supabase/supabase-js';

interface Row {
	metadata: Record<string, unknown>;
	hr_series_url: string | null;
	track_url?: string | null;
	fastest_5k_s?: number | null;
	fastest_10k_s?: number | null;
	is_public?: boolean;
	followers_only?: boolean;
}

const account = {
	consent: true,
	runs: {} as Record<string, Row>,
	/// The runs written to, in order.
	writes: [] as string[],
	/// What Storage answers a download with, and the files its list has.
	download: { status: 400, body: { statusCode: '404', error: 'not_found', message: 'Object not found' } as unknown },
	files: [] as string[],
	uploads: [] as string[],
};

async function answer(input: string | URL | Request, init?: RequestInit): Promise<Response> {
	const request = input instanceof Request ? input : null;
	const url = new URL(request?.url ?? String(input));
	const method = init?.method ?? request?.method ?? 'GET';
	if (url.pathname.endsWith('/rpc/get_my_profile')) {
		return Response.json([{ health_data_consent_at: account.consent ? '2026-01-01T00:00:00Z' : null }]);
	}
	if (url.pathname.includes('/object/list/')) return Response.json(account.files.map((name) => ({ name })));
	if (url.pathname.includes('/storage/') && method === 'GET') {
		return Response.json(account.download.body, { status: account.download.status });
	}
	if (url.pathname.includes('/storage/')) {
		if (method !== 'DELETE') account.uploads.push(url.pathname);
		return Response.json(method === 'DELETE' ? [] : { Id: 'x', Key: url.pathname });
	}
	assert.ok(url.pathname.endsWith('/rest/v1/runs'), url.pathname);
	const id = url.searchParams.get('id')!.replace('eq.', '');
	const run = account.runs[id];
	if (method === 'PATCH') {
		account.writes.push(id);
		Object.assign(run, JSON.parse(String(init?.body ?? (await request?.text()))));
		if (!account.consent) {
			const { avg_bpm: _avg, max_bpm: _max, ...rest } = run.metadata;
			run.metadata = rest;
			run.hr_series_url = null;
		}
	}
	return Response.json([
		{ track_url: null, ...run, id, updated_at: '2026-06-01T07:00:00+00:00', avg_bpm: run.metadata.avg_bpm ?? null },
	]);
}

(globalThis as Record<string, unknown>).__fillHeartRate = createClient('http://postgrest.test', 'anon-key', {
	auth: { persistSession: false, autoRefreshToken: false },
	global: { fetch: answer },
});

registerHooks({
	resolve(specifier, context, next) {
		const stubbed =
			specifier.startsWith('$app/') || /(^|\/)supabase(\.ts)?$/.test(specifier) || /\.svelte(\.ts)?$/.test(specifier);
		return stubbed ? { url: 'stub:fill-heart-rate', format: 'module', shortCircuit: true } : next(specifier, context);
	},
	load(url, context, next) {
		if (url !== 'stub:fill-heart-rate') return next(url, context);
		return {
			format: 'module',
			shortCircuit: true,
			source: `
				export const supabase = globalThis.__fillHeartRate;
				export const auth = { user: { id: 'user-1' } };
				export const browser = false;
				export const m = (key) => key;
			`,
		};
	},
});

const { attachRunTrack, fillRunHeartRate, forgetHealthDataConsent } = await import('./data.ts');

const none = (): Row => ({ metadata: { title: 'Morning' }, hr_series_url: null });

test('heart rate the database left out, consent having just been withdrawn, is not counted as given (decisions § 3507)', async () => {
	account.runs = { a: none(), b: none(), c: none() };
	assert.equal(await fillRunHeartRate('a', { avgBpm: 150, maxBpm: 171, series: [{ bpm: 149 }] }), true);
	assert.deepEqual(account.runs.a, {
		metadata: { title: 'Morning', avg_bpm: 150, max_bpm: 171 },
		hr_series_url: 'user-1/a.hr.json.gz',
	});

	// Withdrawn on another device, with the yes still remembered here.
	account.consent = false;
	const average = { avgBpm: 150, maxBpm: 171, series: [] };
	assert.equal(await fillRunHeartRate('b', average), false);
	assert.deepEqual(account.runs.b, none());

	account.writes = [];
	assert.equal(await fillRunHeartRate('c', average), false);
	assert.deepEqual(account.writes, [], 'the remembered yes is dropped');
});

test('a map brings only the bests its run does not have (decisions § 3507)', async () => {
	account.consent = true;
	account.runs = { d: { ...none(), fastest_5k_s: 1500, fastest_10k_s: null } };
	const track = [{ lat: 1, lng: 2 }, { lat: 1.1, lng: 2 }];
	assert.equal(await attachRunTrack('d', { track, embedded_bests: { fastest_5k_s: 1400, fastest_10k_s: 3000 } }), true);
	const { track_url, fastest_5k_s, fastest_10k_s } = account.runs.d;
	assert.deepEqual([track_url, fastest_5k_s, fastest_10k_s], ['user-1/d.json.gz', 1500, 3000]);
});

test('a run whose map is gone is given its heart rate, and one whose map only did not load is not (decisions § 3523)', async () => {
	account.consent = true;
	forgetHealthDataConsent();
	const file = { avgBpm: 150, maxBpm: 171, series: [{ bpm: 149 }] };
	const missing = account.download;
	const mapped = (id: string): Row => ({ ...none(), track_url: `user-1/${id}.json.gz` });
	const refused = { status: 400, body: { statusCode: '403', error: 'Unauthorized', message: 'not allowed' } };
	for (const [download, files, run] of [
		[refused, [], mapped('e')],
		[{ status: 500, body: { message: 'down' } }, [], mapped('e')],
		[missing, ['e.json.gz'], mapped('e')],
		[missing, [], { ...none(), track_url: 'user-2/e.json.gz' }],
	] as const) {
		account.runs = { e: structuredClone(run) };
		Object.assign(account, { download, files, writes: [], uploads: [] });
		await assert.rejects(fillRunHeartRate('e', file));
		assert.deepEqual([account.runs.e, account.writes, account.uploads], [run, [], []]);
	}

	Object.assign(account, { download: missing, files: [], uploads: [] });
	account.runs = { e: mapped('e') };
	assert.equal(await fillRunHeartRate('e', file), true);
	assert.deepEqual(account.runs.e, {
		metadata: { title: 'Morning', avg_bpm: 150, max_bpm: 171 },
		hr_series_url: 'user-1/e.hr.json.gz',
		track_url: 'user-1/e.json.gz',
	});
	assert.deepEqual(account.uploads.map((p) => p.split('/').at(-1)), ['e.hr.json.gz'], 'nothing is written where the map was');
});

test('a map given to a run other people can see is told apart (decisions § 3523)', async () => {
	const track = [{ lat: 1, lng: 2 }, { lat: 1.1, lng: 2 }];
	for (const [seen, expected] of [
		[{ is_public: false, followers_only: false }, true],
		[{ is_public: true, followers_only: false }, 'shown'],
		[{ is_public: false, followers_only: true }, 'shown'],
	] as const) {
		account.runs = { f: { ...none(), ...seen } };
		assert.equal(await attachRunTrack('f', { track }), expected);
		assert.equal(await attachRunTrack('f', { track }), false);
	}
});
