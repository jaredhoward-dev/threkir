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
import { gzipSync } from 'node:zlib';
import { createClient } from '@supabase/supabase-js';

import { MAX_MEMBER_BYTES, ZipTooLargeError } from './unpack_limit';

interface Row {
	metadata: Record<string, unknown>;
	hr_series_url: string | null;
	track_url?: string | null;
	fastest_5k_s?: number | null;
	fastest_10k_s?: number | null;
	is_public?: boolean;
	source?: string;
	started_at?: string;
	duration_s?: number;
	distance_m?: number;
	followers_only?: boolean;
	import_provenance?: string | null;
	strava_track?: string | null;
}

const account = {
	consent: true,
	runs: {} as Record<string, Row>,
	/// The runs written to, in order.
	writes: [] as string[],
	/// What Storage answers a download with, and the files its list has.
	download: { status: 400, body: { statusCode: '404', error: 'not_found', message: 'Object not found' } as unknown },
	files: [] as string[],
	/// The bytes a download answers with instead, and the size the list states.
	map: null as Uint8Array | null,
	mapSize: null as number | null,
	uploads: [] as string[],
	/// What `strava_map_completion` answers; null for a server without it.
	completion: 'allowed' as string | null,
	/// What it answers from the second ask on, when that differs.
	completionLater: undefined as string | undefined,
	writesFail: false,
};

async function answer(input: string | URL | Request, init?: RequestInit): Promise<Response> {
	const request = input instanceof Request ? input : null;
	const url = new URL(request?.url ?? String(input));
	const method = init?.method ?? request?.method ?? 'GET';
	if (url.pathname.endsWith('/rpc/get_my_profile')) {
		return Response.json([{ health_data_consent_at: account.consent ? '2026-01-01T00:00:00Z' : null }]);
	}
	if (url.pathname.endsWith('/rpc/strava_map_completion')) {
		const said = account.completion;
		account.completion = account.completionLater ?? said;
		return said === null
			? Response.json({ code: 'PGRST202', message: 'no such function' }, { status: 404 })
			: Response.json(said);
	}
	if (url.pathname.includes('/object/list/')) {
		return Response.json(account.files.map((name) => ({ name, updated_at: 'then', metadata: { size: account.mapSize } })));
	}
	if (url.pathname.includes('/storage/') && method === 'GET') {
		if (account.map) return new Response(account.map as BodyInit, { headers: { 'content-type': 'application/gzip' } });
		return Response.json(account.download.body, { status: account.download.status });
	}
	if (url.pathname.includes('/storage/')) {
		if (method !== 'DELETE') account.uploads.push(url.pathname);
		return Response.json(method === 'DELETE' ? [] : { Id: 'x', Key: url.pathname });
	}
	assert.ok(url.pathname.endsWith('/rest/v1/runs'), url.pathname);
	const id = url.searchParams.get('id')!.replace('eq.', '');
	const run = account.runs[id];
	if (method === 'PATCH' && account.writesFail) return Response.json({ message: 'down' }, { status: 403 });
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

const { attachRunTrack, fetchStoredMapIds, fillRunHeartRate, forgetHealthDataConsent } = await import('./data.ts');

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

const whole = (points: unknown) => new Uint8Array(gzipSync(JSON.stringify(points)));
const recorded = { source: 'strava' as 'strava' | 'garmin', startedAt: '2026-06-01T07:00:00Z', distanceM: 5000, durationS: 1800 };
const lostMap = (id: string): Row => ({
	...none(),
	track_url: `user-1/${id}.json.gz`,
	source: 'strava',
	started_at: '2026-06-01T07:00:00+00:00',
	duration_s: 1800,
	distance_m: 5000,
	fastest_5k_s: null,
});

test('a map that is gone or corrupt is put back from the archive, and any other is left (decisions § 3657)', async () => {
	account.consent = true;
	forgetHealthDataConsent();
	const track = [
		{ lat: 1, lng: 2, bpm: 140, ts: '2026-06-01T07:00:00Z' },
		{ lat: 1.1, lng: 2, bpm: 141, ts: '2026-06-01T07:30:00Z' },
	];
	const attach = (figures: typeof recorded | undefined = recorded) =>
		attachRunTrack('g', { track, embedded_bests: { fastest_5k_s: 1500 }, recorded: figures });
	const set = (over: Partial<typeof account>, run: Partial<Row> = {}) => {
		account.runs = { g: { ...lostMap('g'), ...run } };
		Object.assign(account, { map: null, files: [], uploads: [], writes: [], mapSize: null }, over);
	};
	const missing = { status: 400, body: { statusCode: '404', error: 'not_found', message: 'Object not found' } };
	const broken = new Uint8Array([31, 139, 8, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18]);
	const notTrack = whole({ not: 'a track' });

	set({ download: missing });
	assert.equal(await attach(), true);
	assert.deepEqual(account.uploads.map((p) => p.split('/').at(-1)), ['g.json.gz']);
	assert.equal(account.runs.g.fastest_5k_s, 1500);

	for (const map of [broken, notTrack]) {
		set({ map, files: ['g.json.gz'], mapSize: map.byteLength }, { is_public: true });
		assert.equal(await attach(), 'shown');
		assert.equal(account.uploads.length, 1);
	}

	const untouched = async (what: string, answer: false | 'unfit' = false) => {
		await attach().then((given) => assert.equal(given, answer, what), (err) => assert.equal(answer, false, String(err)));
		assert.deepEqual([account.uploads, account.writes], [[], []], what);
	};
	set({ map: broken, files: ['g.json.gz'], mapSize: broken.byteLength + 1 });
	await untouched('a download cut short');
	const good = whole([{ lat: 1, lng: 2 }]);
	set({ map: good, files: ['g.json.gz'], mapSize: good.byteLength });
	await untouched('a good map');
	for (const status of [403, 500]) {
		set({ download: { status, body: { statusCode: String(status), message: 'no' } } });
		await untouched(`a ${status}`);
	}
	set({ download: missing }, { duration_s: 1700 });
	await untouched('a run that was cropped', 'unfit');
	set({ map: good, files: ['g.json.gz'], mapSize: good.byteLength }, { duration_s: 1700 });
	await untouched('a cropped run that has its map');
	set({ download: missing }, { track_url: 'user-2/g.json.gz' });
	await untouched('a file in another folder');
	set({ download: missing });
	assert.equal(await attachRunTrack('g', { track }), false, 'an import that does not say whose map it is');
	assert.deepEqual(account.uploads, []);

	// A run with no map at all is asked the same.
	set({}, { track_url: null, duration_s: 1700 });
	await untouched('a cropped run without a map', 'unfit');
	set({}, { track_url: null });
	assert.equal(await attachRunTrack('g', { track: [{ ...track[0], ts: '2026-06-01T06:59:00Z' }, track[1]] }), 'unfit');
	assert.deepEqual(account.uploads, []);
	assert.equal(await attach(), true);
	assert.equal(account.uploads.length, 1);
});

test('a map that is only the first track of its file is replaced by the whole, and no other is (decisions § 3764)', async () => {
	const at = (minute: number) => ({ lat: 1 + minute / 1000, lng: 2, ts: `2026-06-01T07:${String(minute).padStart(2, '0')}:00Z` });
	const firstTrack = [at(0), at(5), at(10)];
	const track = [...firstTrack, at(12), at(30)];
	const attach = (figures = recorded) =>
		attachRunTrack('g', {
			track,
			firstTrack,
			embedded_bests: { fastest_5k_s: 1500, fastest_10k_s: 3600 },
			recorded: figures,
		});
	const set = (points: unknown, run: Partial<Row> = {}) => {
		const map = whole(points);
		account.runs = { g: { ...lostMap('g'), import_provenance: null, strava_track: null, ...run } };
		Object.assign(account, { map, files: ['g.json.gz'], mapSize: map.byteLength, uploads: [], writes: [] });
	};

	set(firstTrack, { fastest_5k_s: 1600, fastest_10k_s: 3500 });
	account.writesFail = true;
	await assert.rejects(attach());
	assert.equal(account.uploads.length, 0, 'the map stays short, so the next import tries the bests again');
	account.writesFail = false;
	assert.equal(await attach(), true);
	assert.deepEqual(account.uploads.map((p) => p.split('/').at(-1)), ['g.json.gz']);
	assert.deepEqual([account.runs.g.fastest_5k_s, account.runs.g.fastest_10k_s], [1500, 3500], 'the quicker of the two');

	for (const [what, points, run, figures] of [
		['the whole map', track, {}, recorded],
		['cropped inside the first track', firstTrack.slice(0, 2), {}, recorded],
		['cropped inside the second', track.slice(0, 4), {}, recorded],
		['brought over the Strava link', firstTrack, { import_provenance: 'recorded' }, recorded],
		["given Strava's own track by a sync", firstTrack, { strava_track: 'stored' }, recorded],
		['cropped, its figures with it', firstTrack, { duration_s: 600 }, recorded],
		['an archive that states the crop', firstTrack, { duration_s: 600, distance_m: 1100 }, { ...recorded, durationS: 600, distanceM: 1100 }],
	] as const) {
		set(points, run);
		assert.equal(await attach(figures), false, what);
		assert.deepEqual([account.uploads, account.writes], [[], []], what);
	}

	for (const [completion, found] of [
		['shared', 'shared'],
		['unclear', false],
	] as const) {
		set(firstTrack, { fastest_5k_s: 1600 });
		account.completion = completion;
		assert.equal(await attach(), found);
		assert.deepEqual([account.uploads, account.writes], [[], []], completion);
	}
	for (const [later, found] of [
		['shared', 'shared'],
		['unclear', false],
	] as const) {
		set(firstTrack, { fastest_5k_s: 1600 });
		Object.assign(account, { completion: 'allowed', completionLater: later });
		assert.equal(await attach(), found, `${later} by the time the map would go up`);
		assert.equal(account.uploads.length, 0);
	}
	account.completionLater = undefined;
	set(firstTrack);
	account.completion = null;
	await assert.rejects(attach(), 'a server that cannot say');
	assert.deepEqual([account.uploads, account.writes], [[], []]);
	account.completion = 'allowed';

	set(firstTrack, { strava_track: 'stored' });
	account.map = null;
	account.files = [];
	account.download = { status: 400, body: { statusCode: '404', error: 'not_found', message: 'Object not found' } };
	assert.equal(await attach(), 'unfit', "a lost map that was Strava's own is not put back from the file");
	assert.deepEqual(account.uploads, []);

	set(firstTrack);
	account.map = null;
	account.download = { status: 500, body: { message: 'down' } };
	await assert.rejects(attach());
	assert.deepEqual(account.uploads, []);
});

test("a Garmin file's map is put back on the Garmin run that still has its figures", async () => {
	const track = [
		{ lat: 1, lng: 2, ts: '2026-06-01T07:00:00Z' },
		{ lat: 1.1, lng: 2, ts: '2026-06-01T07:30:00Z' },
	];
	const missing = { status: 400, body: { statusCode: '404', error: 'not_found', message: 'Object not found' } };
	for (const [edit, answer] of [[{}, true], [{ distance_m: 4800 }, 'unfit']] as const) {
		account.runs = { g: { ...lostMap('g'), source: 'garmin', ...edit } };
		Object.assign(account, { map: null, download: missing, files: [], uploads: [], writes: [], mapSize: null });
		assert.equal(await attachRunTrack('g', { track, recorded: { ...recorded, source: 'garmin' } }), answer);
		assert.equal(account.uploads.length, answer === true ? 1 : 0);
	}
});

test('a map that did not unpack for want of memory or by a limit is not a corrupt one', async () => {
	const good = whole([{ lat: 1, lng: 2 }]);
	const file = { avgBpm: 150, maxBpm: 171, series: [{ bpm: 149 }] };
	class OverTheLimit extends Error {}
	const parse = JSON.parse;
	for (const reason of [new RangeError('Array buffer allocation failed'), new OverTheLimit('too large')]) {
		account.runs = { h: lostMap('h') };
		Object.assign(account, { map: good, files: ['h.json.gz'], mapSize: good.byteLength, uploads: [], writes: [] });
		JSON.parse = (text: string, ...rest) => {
			if (text === '[{"lat":1,"lng":2}]') throw reason;
			return parse(text, ...rest);
		};
		let asked = false;
		try {
			await assert.rejects(fillRunHeartRate('h', file, async () => (asked = true)), reason);
		} finally {
			JSON.parse = parse;
		}
		assert.equal(asked, false);
		assert.deepEqual([account.uploads, account.writes], [[], []]);
	}
});

test('a map too large to unpack is not a corrupt one, and is left as it is', async () => {
	const huge = new Uint8Array(gzipSync(Buffer.alloc(MAX_MEMBER_BYTES + 1, ' '), { level: 1 }));
	account.runs = { g: lostMap('g') };
	Object.assign(account, { map: huge, files: ['g.json.gz'], mapSize: huge.byteLength, uploads: [], writes: [] });
	const track = [
		{ lat: 1, lng: 2, ts: '2026-06-01T07:00:00Z' },
		{ lat: 1.1, lng: 2, ts: '2026-06-01T07:30:00Z' },
	];
	await assert.rejects(attachRunTrack('g', { track, recorded }), ZipTooLargeError);
	await assert.rejects(fillRunHeartRate('g', { avgBpm: 150, maxBpm: 171, series: [{ bpm: 149 }] }, async () => true), ZipTooLargeError);
	assert.deepEqual([account.uploads, account.writes], [[], []]);
	account.map = null;
});

test('a corrupt map holds no heart rate back, and one put back with heart rate needs no series', async () => {
	const file = { avgBpm: 150, maxBpm: 171, series: [{ bpm: 149 }] };
	const broken = new Uint8Array(30);
	for (const [putBack, url] of [
		[undefined, 'user-1/h.hr.json.gz'],
		[async () => false, 'user-1/h.hr.json.gz'],
		[async () => true, null],
	] as const) {
		account.runs = { h: lostMap('h') };
		Object.assign(account, { map: broken, files: ['h.json.gz'], mapSize: 30, uploads: [], writes: [] });
		assert.equal(await fillRunHeartRate('h', file, putBack), true);
		assert.deepEqual([account.runs.h.hr_series_url, account.runs.h.metadata.avg_bpm], [url, 150]);
	}
	account.runs = { h: lostMap('h') };
	Object.assign(account, { mapSize: 31, uploads: [], writes: [] });
	await assert.rejects(fillRunHeartRate('h', file), 'a download cut short is one to try again');
	assert.deepEqual([account.uploads, account.writes], [[], []]);
});

test('the maps an import need not look at are those in the folder that are big enough to be one', async () => {
	Object.assign(account, { files: ['a.json.gz', 'a.hr.json.gz', 'b.matched.json.gz'], mapSize: 400 });
	assert.deepEqual([...(await fetchStoredMapIds())!], ['a']);
	account.mapSize = 20;
	assert.deepEqual([...(await fetchStoredMapIds())!], []);
});
