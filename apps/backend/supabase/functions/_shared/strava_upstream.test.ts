/// What the Strava helpers do with an answer from Strava, and with the
/// database reads the dedupe depends on.
///
/// `strava.test.ts` covers `buildTrackFromStreams` and
/// `strava_sport_filter.test.ts` the sport allowlist; `ingest_activity.test.ts`
/// covers the insert. Three exported helpers between them had nothing:
/// `fetchStravaActivity`, whose three-state answer decides whether a webhook
/// returns 500 (Strava RETRIES the delivery) or 200 (Strava DROPS it forever);
/// `isAlreadyImported`, the per-provider dedupe read; and `gzipBytes`, which
/// every uploaded track passes through.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/_shared/strava_upstream.test.ts`.

import { assert, assertEquals, assertRejects, assertThrows } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
	fetchStravaActivity,
	fetchStravaActivityWithGrant,
	type StravaActivity,
	gzipBytes,
	isAlreadyImported,
	narrowRunOnStravaUpdate,
	recordStravaAudienceAtSync,
	audienceAfterStravaUpdate,
	stravaAudience,
	stravaGrantFromRead,
	type StravaFetchResult,
	fetchAndStoreStravaTrack,
	uploadTrack,
} from './strava.ts';

// A deployment without these refreshes nothing (decisions § 3357).
Deno.env.set('STRAVA_CLIENT_ID', '1');
Deno.env.set('STRAVA_CLIENT_SECRET', 'fake');

function stubFetch(responder: (url: string, init?: RequestInit) => Response) {
	const original = globalThis.fetch;
	const calls: Array<{ url: string; init?: RequestInit }> = [];
	globalThis.fetch = ((url: string | URL | Request, init?: RequestInit) => {
		calls.push({ url: String(url), init });
		return Promise.resolve(responder(String(url), init));
	}) as typeof fetch;
	return { calls, restore: () => { globalThis.fetch = original; } };
}

function silenceWarn(): () => void {
	const original = console.warn;
	console.warn = () => {};
	return () => { console.warn = original; };
}

Deno.test('fetchStravaActivity — a throttle is reported as a throttle, so the delivery is retried', async () => {
	// 429 and every 5xx mean "ask again later". The webhook leaves the event
	// to its queued job; collapsing this into `not_found` would settle the
	// event and lose the run with no error anywhere.
	const unwarn = silenceWarn();
	for (const status of [429, 500, 502, 503, 504]) {
		const { restore } = stubFetch(() => new Response('slow down', { status }));
		try {
			assertEquals(await fetchStravaActivity('tok', 1), { status: 'rate_limited' });
		} finally {
			restore();
		}
	}
	unwarn();
});

Deno.test('fetchStravaActivity — every other refusal is not_found, and never a throttle', async () => {
	// The inverse of the case above: answering `rate_limited` for a 401 would
	// keep a job retrying a read that can never succeed.
	for (const status of [400, 401, 403, 404, 410]) {
		const { restore } = stubFetch(() => new Response('nope', { status }));
		try {
			assertEquals(await fetchStravaActivity('tok', 1), { status: 'not_found' }, String(status));
		} finally {
			restore();
		}
	}
});

Deno.test('fetchStravaActivity — a success carries the activity and the bearer', async () => {
	const activity = {
		id: 99,
		name: 'Trail loop',
		distance: 21097,
		moving_time: 7200,
		elapsed_time: 7400,
		total_elevation_gain: 640,
		start_date: '2026-05-01T06:00:00Z',
		type: 'Run',
		sport_type: 'TrailRun',
	};
	const { calls, restore } = stubFetch(() => Response.json(activity));
	try {
		const result = await fetchStravaActivity('tok-abc', 99);
		assertEquals(result, { status: 'ok', activity: activity as StravaActivity });
	} finally {
		restore();
	}
	// The id reaches the path and the token reaches the header — a helper that
	// dropped either would 401 on every real call while every stubbed one
	// still passed.
	assertEquals(calls.length, 1);
	assertEquals(calls[0].url, 'https://www.strava.com/api/v3/activities/99');
	const headers = calls[0].init?.headers as Record<string, string>;
	assertEquals(headers.Authorization, 'Bearer tok-abc');
});

interface RecordedFilter {
	fn: string;
	args: unknown[];
}

function countingClient(count: number | null, error: { code: string } | null = null) {
	const filters: RecordedFilter[] = [];
	let table = '';
	// deno-lint-ignore no-explicit-any
	const builder: any = {};
	for (const fn of ['select', 'eq', 'or']) {
		builder[fn] = (...args: unknown[]) => {
			filters.push({ fn, args });
			return builder;
		};
	}
	builder.then = (onF: (v: unknown) => unknown, onR?: (e: unknown) => unknown) =>
		Promise.resolve({ count, error }).then(onF, onR);
	const client = {
		from: (t: string) => {
			table = t;
			return builder;
		},
	};
	// deno-lint-ignore no-explicit-any
	return { client: client as any, filters, tableOf: () => table };
}

Deno.test('isAlreadyImported — the dedupe is scoped to this user, this source and this activity', async () => {
	const { client, filters, tableOf } = countingClient(1);
	assertEquals(await isAlreadyImported(client, 'u-1', 12345), true);
	assertEquals(tableOf(), 'runs');
	// All three predicates. Losing `user_id` would let one runner's import
	// suppress another's; losing `source` would let a manual run of the same
	// id suppress the Strava one; losing the id would suppress everything.
	assertEquals(
		new Set(filters.filter((f) => f.fn === 'eq').map((f) => `${f.args[0]}=${f.args[1]}`)),
		new Set(['user_id=u-1', 'source=strava']),
	);
	// Either key: a phone archive import has no metadata.strava_id, an older web
	// one has no external_id.
	assertEquals(
		filters.filter((f) => f.fn === 'or').map((f) => f.args[0]),
		['external_id.eq.strava:12345,metadata->>strava_id.eq.12345'],
	);
	// A head-only exact count, so the check costs no rows.
	const select = filters.find((f) => f.fn === 'select');
	assertEquals(select?.args[1], { count: 'exact', head: true });
});

Deno.test('isAlreadyImported — a failed or missing count throws, so the event is retried', async () => {
	for (const [count, error] of [[null, null], [null, { code: '57014' }], [0, { code: '57014' }]] as const) {
		await assertRejects(() => isAlreadyImported(countingClient(count, error).client, 'u-1', 1), Error, 'dedupe read');
	}
	assertEquals(await isAlreadyImported(countingClient(0).client, 'u-1', 1), false);
	assertEquals(await isAlreadyImported(countingClient(2).client, 'u-1', 1), true);
});

/// A `runs` table holding at most one Strava run. A write lands only when
/// its filters still describe the row, as PostgREST would decide it, and
/// every write moves `updated_at`. `writes` lists the audience writes.
function heldRun(have: [boolean, boolean] | null, metadata: Record<string, unknown> = {}) {
	const row = have === null ? null : {
		id: 'r',
		is_public: have[0] as boolean | null,
		followers_only: have[1],
		updated_at: 't0' as string | null,
		metadata,
	};
	const writes: Record<string, unknown>[] = [];
	let reads = 0;
	let tick = 0;
	let beforeWrite: (() => void) | null = null;
	const touch = (patch: Record<string, unknown>) => {
		if (row) Object.assign(row, patch, { updated_at: `t${++tick}` });
	};
	// deno-lint-ignore no-explicit-any
	const b: any = { eq: () => b, or: () => b, limit: () => b, select: () => b };
	b.maybeSingle = () => {
		reads++;
		return Promise.resolve({ data: row === null ? null : { ...row }, error: null });
	};
	b.update = (patch: Record<string, unknown>) => {
		const racing = beforeWrite;
		beforeWrite = null;
		racing?.();
		let matches = row !== null;
		// deno-lint-ignore no-explicit-any
		const w: any = {
			eq: (col: string, v: unknown) => {
				matches &&= (row as Record<string, unknown>)[col] === v;
				return w;
			},
			is: (col: string, v: unknown) => w.eq(col, v),
			not: (col: string, _op: string, v: unknown) => {
				matches &&= (row as Record<string, unknown>)[col] !== v;
				return w;
			},
			select: () => {
				if (!matches) return Promise.resolve({ data: [], error: null });
				if ('is_public' in patch) {
					writes.push({ is_public: patch.is_public, followers_only: patch.followers_only });
				}
				touch(patch);
				return Promise.resolve({ data: [{ id: 'r' }], error: null });
			},
		};
		return w;
	};
	return {
		// deno-lint-ignore no-explicit-any
		client: { from: () => b } as any,
		writes,
		row,
		touch,
		reads: () => reads,
		/// Runs once, after the next read and before the next write lands.
		raceNextWrite: (change: () => void) => {
			beforeWrite = change;
		},
	};
}

/// A run that is only in Recently deleted. With `live`, the first write finds
/// that it was restored meanwhile.
function trashedRun(have: [boolean, boolean], audience: string | null, live: ReturnType<typeof heldRun> | null = null) {
	const calls: Record<string, unknown>[] = [];
	let restored = false;
	// deno-lint-ignore no-explicit-any
	const table = (data: unknown): any => {
		// deno-lint-ignore no-explicit-any
		const b: any = { eq: () => b, or: () => b, limit: () => b, select: () => b };
		b.maybeSingle = () => Promise.resolve({ data, error: null });
		return b;
	};
	return {
		calls,
		client: {
			from: (name: string) =>
				name === 'runs'
					? (restored ? live!.client.from('runs') : table(null))
					: table(restored ? null : { id: 'r', is_public: have[0], followers_only: have[1], strava_audience: audience }),
			rpc: (name: string, args: Record<string, unknown>) => {
				assertEquals(name, 'narrow_trashed_strava_run');
				calls.push(args);
				if (live) restored = true;
				return Promise.resolve({ data: live === null, error: null });
			},
			// deno-lint-ignore no-explicit-any
		} as any,
	};
}

const EVERYONE: Partial<StravaActivity> = { private: false, visibility: 'everyone' };
const FOLLOWERS: Partial<StravaActivity> = { private: false, visibility: 'followers_only' };
const ONLY_ME: Partial<StravaActivity> = { private: true, visibility: 'only_me' };

Deno.test('with no Strava audience recorded, an update caps the run and records what it saw', async () => {
	const cases: Array<[[boolean, boolean], Partial<StravaActivity>, [boolean, boolean] | null, string]> = [
		[[true, false], ONLY_ME, [false, false], 'only_me'],
		[[true, false], FOLLOWERS, [false, true], 'followers'],
		[[false, true], ONLY_ME, [false, false], 'only_me'],
		[[false, true], EVERYONE, null, 'everyone'],
		[[true, false], EVERYONE, null, 'everyone'],
		[[true, false], { private: false }, [false, true], 'followers'],
		[[true, false], {}, [false, false], 'only_me'],
	];
	for (const [have, act, want, seen] of cases) {
		const { client, writes, row } = heldRun(have, { strava_id: '5', title: 'Long run' });
		const outcome = await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(act).fetchActivity);
		assertEquals(outcome, want === null ? 'unchanged' : 'narrowed', JSON.stringify([have, act]));
		assertEquals(writes, want === null ? [] : [{ is_public: want[0], followers_only: want[1] }]);
		assertEquals(row!.metadata, { strava_id: '5', title: 'Long run', strava_audience: seen });
	}
});

Deno.test('a sync records the Strava audience of a held run that has none, and changes nobody\'s view', async () => {
	const cases: Array<[[boolean, boolean], Partial<StravaActivity>, string]> = [
		[[false, false], EVERYONE, 'everyone'],
		[[false, true], EVERYONE, 'everyone'],
		[[true, false], EVERYONE, 'everyone'],
		[[false, true], FOLLOWERS, 'followers'],
		[[false, false], FOLLOWERS, 'followers'],
		[[false, false], ONLY_ME, 'only_me'],
	];
	for (const [have, act, seen] of cases) {
		const { client, writes, row } = heldRun(have, { strava_id: '5', title: 'Long run' });
		assertEquals(await recordStravaAudienceAtSync(client, 'u', { id: 5, ...act }), true, JSON.stringify([have, act]));
		assertEquals(writes, []);
		assertEquals([row!.is_public, row!.followers_only], have);
		assertEquals(row!.metadata, { strava_id: '5', title: 'Long run', strava_audience: seen });
	}
});

Deno.test('a sync records nothing for a run wider here than on Strava, so its first update still caps it', async () => {
	for (const [have, act] of [
		[[true, false], FOLLOWERS],
		[[true, false], ONLY_ME],
		[[false, true], ONLY_ME],
	] as Array<[[boolean, boolean], Partial<StravaActivity>]>) {
		const { client, row } = heldRun(have, { strava_id: '5' });
		assertEquals(await recordStravaAudienceAtSync(client, 'u', { id: 5, ...act }), false);
		assertEquals([row!.metadata, row!.updated_at], [{ strava_id: '5' }, 't0']);
		assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(act).fetchActivity), 'narrowed');
	}
});

Deno.test('a sync records nothing from a list entry that does not say which audience it is', async () => {
	for (const act of [{ private: false }, {}, { visibility: 'only_me' }] as Partial<StravaActivity>[]) {
		const { client, row } = heldRun([false, false], { strava_id: '5' });
		assertEquals(await recordStravaAudienceAtSync(client, 'u', { id: 5, ...act }), false, JSON.stringify(act));
		assertEquals(row!.metadata, { strava_id: '5' });
	}
});

Deno.test('a sync never replaces a recorded audience, and finds no run to write when none is held', async () => {
	const recorded = heldRun([true, false], { strava_audience: 'everyone' });
	assertEquals(await recordStravaAudienceAtSync(recorded.client, 'u', { id: 5, ...FOLLOWERS }), false);
	assertEquals(recorded.row!.metadata, { strava_audience: 'everyone' });
	assertEquals(await narrowRunOnStravaUpdate(recorded.client, 'u', 5, stravaSays(FOLLOWERS).fetchActivity), 'narrowed');
	const none = heldRun(null);
	assertEquals(await recordStravaAudienceAtSync(none.client, 'u', { id: 5, ...EVERYONE }), false);
});

Deno.test('a sync that lost a race with the runner writes nothing and leaves their change', async () => {
	const { client, row, raceNextWrite, touch } = heldRun([true, false], { strava_id: '5' });
	raceNextWrite(() => touch({ is_public: false }));
	assertEquals(await recordStravaAudienceAtSync(client, 'u', { id: 5, ...EVERYONE }), false);
	assertEquals([row!.is_public, row!.metadata], [false, { strava_id: '5' }]);
});

Deno.test('a run recorded at sync survives a title edit, and is still capped when Strava narrows', async () => {
	const { client, writes, row } = heldRun([true, false], { strava_id: '5' });
	assertEquals(await recordStravaAudienceAtSync(client, 'u', { id: 5, ...EVERYONE }), true);
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(EVERYONE).fetchActivity), 'unchanged');
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(FOLLOWERS).fetchActivity), 'narrowed');
	assertEquals(writes, [{ is_public: false, followers_only: true }]);
	assertEquals(row!.metadata, { strava_id: '5', strava_audience: 'followers' });
});

Deno.test('a run published here on purpose survives a title edit on Strava', async () => {
	const { client, writes, row, reads } = heldRun([true, false], { strava_audience: 'followers' });
	const strava = stravaSays(FOLLOWERS);
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, strava.fetchActivity), 'unchanged');
	assertEquals(writes, []);
	assertEquals([row!.is_public, row!.followers_only, row!.updated_at], [true, false, 't0']);
	assertEquals(reads(), 1);
});

Deno.test('an update narrows only when Strava is narrower than it was last seen', async () => {
	const cases: Array<[string, [boolean, boolean], Partial<StravaActivity>, [boolean, boolean] | null, string]> = [
		['everyone', [true, false], FOLLOWERS, [false, true], 'followers'],
		['followers', [true, false], ONLY_ME, [false, false], 'only_me'],
		['followers', [false, true], ONLY_ME, [false, false], 'only_me'],
		['everyone', [true, false], ONLY_ME, [false, false], 'only_me'],
		['followers', [false, true], EVERYONE, null, 'everyone'],
		['only_me', [true, false], FOLLOWERS, null, 'followers'],
		['only_me', [true, false], ONLY_ME, null, 'only_me'],
		// `private: false` alone cannot tell Everyone from Followers.
		['everyone', [true, false], { private: false }, null, 'everyone'],
		['followers', [true, false], { private: false }, null, 'followers'],
		['only_me', [true, false], { private: false }, null, 'followers'],
		// Neither field is not an activity Strava sends: fail closed.
		['everyone', [true, false], {}, [false, false], 'only_me'],
	];
	for (const [lastSeen, have, act, want, seen] of cases) {
		const { client, writes, row } = heldRun(have, { strava_audience: lastSeen, notes: 'kept' });
		const outcome = await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(act).fetchActivity);
		const label = JSON.stringify([lastSeen, have, act]);
		assertEquals(outcome, want === null ? 'unchanged' : 'narrowed', label);
		assertEquals(writes, want === null ? [] : [{ is_public: want[0], followers_only: want[1] }], label);
		assertEquals(row!.metadata, { strava_audience: seen, notes: 'kept' }, label);
	}
});

Deno.test('a run in Recently deleted is narrowed there, for its restore', async () => {
	const { client, calls } = trashedRun([true, false], 'everyone');
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(ONLY_ME).fetchActivity), 'narrowed');
	assertEquals(calls, [{
		p_user_id: 'u',
		p_run_id: 'r',
		p_is_public: false,
		p_followers_only: false,
		p_strava_audience: 'only_me',
	}]);
	const same = trashedRun([true, false], 'everyone');
	assertEquals(await narrowRunOnStravaUpdate(same.client, 'u', 5, stravaSays(EVERYONE).fetchActivity), 'unchanged');
	assertEquals(same.calls, []);
});

Deno.test('a run restored while Strava was asked is narrowed where it is now', async () => {
	const live = heldRun([true, false], { strava_audience: 'everyone' });
	const { client } = trashedRun([true, false], 'everyone', live);
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(ONLY_ME).fetchActivity), 'narrowed');
	assertEquals(live.writes, [{ is_public: false, followers_only: false }]);
});

Deno.test('audienceAfterStravaUpdate never widens, whatever was recorded', () => {
	const audiences = [
		{ isPublic: true, followersOnly: false },
		{ isPublic: false, followersOnly: true },
		{ isPublic: false, followersOnly: false },
	];
	const rank = (a: { isPublic: boolean; followersOnly: boolean }) => (a.isPublic ? 2 : a.followersOnly ? 1 : 0);
	for (const here of audiences) {
		for (const lastSeen of ['everyone', 'followers', 'only_me', null] as const) {
			for (const act of [EVERYONE, FOLLOWERS, ONLY_ME, { private: false }, { private: true }, {}]) {
				const { audience, seen } = audienceAfterStravaUpdate(here, lastSeen, act);
				assert(rank(audience) <= rank(here), JSON.stringify([here, lastSeen, act]));
				if (act.visibility != null || act.private !== false) assertEquals(seen, stravaAudience(act));
			}
		}
	}
});

Deno.test('an update that goes unread drops the recorded audience instead of trusting it later', async () => {
	// Private here: no request is spent, so Strava may have changed unseen.
	const hidden = heldRun([false, false], { strava_audience: 'only_me', title: 'kept' });
	const strava = stravaSays(EVERYONE);
	assertEquals(await narrowRunOnStravaUpdate(hidden.client, 'u', 5, strava.fetchActivity), 'nothing_to_narrow');
	assertEquals(strava.calls(), 0);
	assertEquals(hidden.row!.metadata, { title: 'kept' });

	// Refused outright: acknowledged, the run left as it is.
	const refused = heldRun([true, false], { strava_audience: 'everyone' });
	const outcome = await narrowRunOnStravaUpdate(refused.client, 'u', 5, stravaSays({ status: 'not_found' }).fetchActivity);
	assertEquals(outcome, 'unreadable');
	assertEquals(refused.writes, []);
	assertEquals(refused.row!.metadata, {});
	assertEquals(refused.row!.is_public, true);
});

Deno.test('an audience the runner sets between the read and the write is never widened', async () => {
	const { client, writes, row, touch, reads, raceNextWrite } = heldRun([true, false]);
	raceNextWrite(() => touch({ is_public: false, followers_only: false }));
	const outcome = await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(FOLLOWERS).fetchActivity);
	assertEquals(outcome, 'nothing_to_narrow');
	assertEquals(writes, []);
	assertEquals([row!.is_public, row!.followers_only], [false, false]);
	assertEquals(reads(), 2);
});

Deno.test('a run changed without touching its audience is read again, narrowed, and keeps the new key', async () => {
	const { client, writes, row, touch, raceNextWrite } = heldRun([true, false], { title: 'old' });
	const strava = stravaSays(ONLY_ME);
	raceNextWrite(() => touch({ metadata: { title: 'new', notes: 'added meanwhile' } }));
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, strava.fetchActivity), 'narrowed');
	assertEquals(writes, [{ is_public: false, followers_only: false }]);
	assertEquals(row!.metadata, { title: 'new', notes: 'added meanwhile', strava_audience: 'only_me' });
	assertEquals(strava.calls(), 1);
});

function stravaSays(act: Partial<StravaActivity> | StravaFetchResult | null) {
	let calls = 0;
	const fetchActivity = () => {
		calls++;
		const result: StravaFetchResult | null = act === null || 'status' in act
			? act as StravaFetchResult | null
			: { status: 'ok', activity: { id: 5, ...act } as StravaActivity };
		return Promise.resolve(result);
	};
	return { fetchActivity, calls: () => calls };
}

Deno.test('a Strava update with no privacy key still narrows: Everyone to Followers', async () => {
	// Strava's `updates.private` is "false" for both Everyone and Followers,
	// so this change is only visible on the activity itself.
	const { client, writes } = heldRun([true, false]);
	const strava = stravaSays({ private: false, visibility: 'followers_only' });
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, strava.fetchActivity), 'narrowed');
	assertEquals(writes, [{ is_public: false, followers_only: true }]);
});

Deno.test('a Strava update never widens: Followers to Everyone', async () => {
	const { client, writes } = heldRun([false, true]);
	const strava = stravaSays({ private: false, visibility: 'everyone' });
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, strava.fetchActivity), 'unchanged');
	assertEquals(writes, []);
});

Deno.test('a title-only Strava update re-reads the activity and leaves the audience alone', async () => {
	const { client, writes } = heldRun([true, false]);
	const strava = stravaSays({ private: false, visibility: 'everyone' });
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, strava.fetchActivity), 'unchanged');
	assertEquals(strava.calls(), 1);
	assertEquals(writes, []);
});

Deno.test('a Strava update for a run nobody else can see, or not held, costs no Strava request', async () => {
	for (const have of [[false, false] as [boolean, boolean], null]) {
		const { client, writes } = heldRun(have);
		const strava = stravaSays({ private: false, visibility: 'everyone' });
		assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, strava.fetchActivity), 'nothing_to_narrow');
		assertEquals(strava.calls(), 0);
		assertEquals(writes, []);
	}
});

Deno.test('a Strava update whose activity cannot be read writes nothing; only a throttle or an outage is retried', async () => {
	const throttled = heldRun([true, false]);
	assertEquals(
		await narrowRunOnStravaUpdate(throttled.client, 'u', 5, stravaSays({ status: 'rate_limited' }).fetchActivity),
		'retry',
	);
	assertEquals(throttled.writes, []);
	// A 404 or a dead grant is permanent: a redelivery cannot read it either.
	const gone = heldRun([true, false]);
	assertEquals(
		await narrowRunOnStravaUpdate(gone.client, 'u', 5, stravaSays({ status: 'not_found' }).fetchActivity),
		'unreadable',
	);
	assertEquals(gone.writes, []);
	const { client, writes } = heldRun([true, false]);
	assertEquals(await narrowRunOnStravaUpdate(client, 'u', 5, stravaSays(null).fetchActivity), 'no_grant');
	assertEquals(writes, []);
});

Deno.test('a failed token read is retried; only a missing token is no grant', async () => {
	assertEquals(stravaGrantFromRead([{ access_token: 'present' }], null), { access_token: 'present' });
	const absent: Array<Array<{ access_token: string | null }> | null | undefined> = [
		[],
		null,
		undefined,
		[{ access_token: null }],
		[{ access_token: '' }],
	];
	for (const rows of absent) {
		assertEquals(stravaGrantFromRead(rows, null), null);
	}
	assertThrows(() => stravaGrantFromRead(null, { code: '57014', message: 'row values' }), Error, 'token read failed');
	assertThrows(() => stravaGrantFromRead([{ access_token: 'present' }], { code: 'PGRST301' }));

	// The throw leaves narrowRunOnStravaUpdate as a throw, not as `no_grant`.
	const { client, writes } = heldRun([true, false]);
	const failedRead = (): Promise<StravaFetchResult | null> => {
		stravaGrantFromRead(null, { code: '57014' });
		return Promise.resolve(null);
	};
	await assertRejects(() => narrowRunOnStravaUpdate(client, 'u', 5, failedRead));
	assertEquals(writes, []);
});

/// Strava as the webhook meets it: the token endpoint and the activity read,
/// each answering with a scripted status.
function stravaAnswers(refreshStatus: number, readStatus: number, act: Partial<StravaActivity> = ONLY_ME) {
	const bearers: Array<string | null> = [];
	let refreshes = 0;
	const { restore } = stubFetch((url, init) => {
		if (url.endsWith('/oauth/token')) {
			refreshes++;
			return refreshStatus === 200
				? Response.json({ access_token: 'fresh', refresh_token: 'next', expires_at: 4102444800 })
				: Response.json({ error: 'invalid_grant' }, { status: refreshStatus });
		}
		bearers.push(new Headers(init?.headers).get('Authorization'));
		return readStatus === 200 ? Response.json({ id: 5, ...act }) : new Response('no', { status: readStatus });
	});
	return { bearers, refreshes: () => refreshes, restore };
}

const EXPIRED = { access_token: 'old', refresh_token: 'r', token_expiry: '2020-01-01T00:00:00Z' };

/// The webhook's own fetcher over a held run: the grant, then the read.
function webhookRead(held: ReturnType<typeof heldRun>, grant = EXPIRED) {
	const client = { ...held.client, rpc: () => Promise.resolve({ data: true, error: null }) };
	const fetchActivity = async () => (await fetchStravaActivityWithGrant(client, 'u', grant, 5)).result;
	return narrowRunOnStravaUpdate(client, 'u', 5, fetchActivity);
}

Deno.test('a refresh that failed for now turns a refused read into a retry, and nothing is written', async () => {
	// The run is public here and now Only Me on Strava. The token expired, the
	// refresh met a throttle or an outage, and the old token is refused. The
	// grant is alive, so acknowledging the event would leave the run public.
	const unwarn = silenceWarn();
	for (const refreshStatus of [429, 500, 503]) {
		for (const readStatus of [401, 403, 404]) {
			const held = heldRun([true, false], { strava_audience: 'everyone' });
			const strava = stravaAnswers(refreshStatus, readStatus);
			try {
				assertEquals(await webhookRead(held), 'retry', `refresh ${refreshStatus}, read ${readStatus}`);
			} finally {
				strava.restore();
			}
			assertEquals(strava.bearers, ['Bearer old']);
			assertEquals(held.writes, []);
			assertEquals(held.row!.metadata, { strava_audience: 'everyone' });
		}
	}
	unwarn();
});

Deno.test('a dead grant is permanent: the refused read is acknowledged and the run keeps its audience', async () => {
	for (const refreshStatus of [400, 401]) {
		const held = heldRun([true, false], { strava_audience: 'everyone' });
		const strava = stravaAnswers(refreshStatus, 401);
		try {
			assertEquals(await webhookRead(held), 'unreadable');
		} finally {
			strava.restore();
		}
		assertEquals(held.writes, []);
		assertEquals([held.row!.is_public, held.row!.followers_only], [true, false]);
	}
});

Deno.test('a refusal read with a valid token is permanent, refreshed or not', async () => {
	const refreshed = heldRun([true, false]);
	const afterRefresh = stravaAnswers(200, 404);
	try {
		assertEquals(await webhookRead(refreshed), 'unreadable');
	} finally {
		afterRefresh.restore();
	}
	assertEquals(afterRefresh.bearers, ['Bearer fresh']);
	assertEquals(refreshed.writes, []);

	const current = heldRun([true, false]);
	const noRefresh = stravaAnswers(503, 404);
	try {
		assertEquals(
			await webhookRead(current, { ...EXPIRED, token_expiry: '2100-01-01T00:00:00Z' }),
			'unreadable',
		);
	} finally {
		noRefresh.restore();
	}
	assertEquals(noRefresh.refreshes(), 0);
	assertEquals(current.writes, []);
});

Deno.test('a refresh that failed for now still narrows when the old token is accepted', async () => {
	const unwarn = silenceWarn();
	const held = heldRun([true, false], { strava_audience: 'everyone' });
	const strava = stravaAnswers(503, 200);
	try {
		assertEquals(await webhookRead(held), 'narrowed');
	} finally {
		strava.restore();
	}
	unwarn();
	assertEquals(held.writes, [{ is_public: false, followers_only: false }]);
});

Deno.test('a new activity whose refresh failed for now is asked for again, not acknowledged and lost', async () => {
	const client = heldRun(null).client;
	const strava = stravaAnswers(429, 401);
	try {
		assertEquals(await fetchStravaActivityWithGrant(client, 'u', EXPIRED, 5), {
			accessToken: 'old',
			result: { status: 'rate_limited' },
		});
	} finally {
		strava.restore();
	}
});

Deno.test('a refresh that gets no answer is failed for now: the refused read is asked for again', async () => {
	// The connection to the token endpoint failed, or dropped before the tokens
	// arrived. Neither says the grant is dead, and neither may escape the
	// webhook as an error.
	const noAnswers: Array<() => Promise<Response>> = [
		() => Promise.reject(new TypeError('network')),
		() => Promise.resolve(new Response('{"access_token":"fre', { status: 200 })),
	];
	for (const tokenEndpoint of noAnswers) {
		const unwarn = silenceWarn();
		const original = globalThis.fetch;
		const bearers: Array<string | null> = [];
		globalThis.fetch = ((url: string | URL | Request, init?: RequestInit) => {
			if (String(url).endsWith('/oauth/token')) return tokenEndpoint();
			bearers.push(new Headers(init?.headers).get('Authorization'));
			return Promise.resolve(new Response('no', { status: 401 }));
		}) as typeof fetch;
		const client = {
			...heldRun(null).client,
			rpc: () => {
				throw new Error('no token write without tokens');
			},
		};
		try {
			assertEquals(await fetchStravaActivityWithGrant(client, 'u', EXPIRED, 5), {
				accessToken: 'old',
				result: { status: 'rate_limited' },
			});
		} finally {
			globalThis.fetch = original;
			unwarn();
		}
		assertEquals(bearers, ['Bearer old']);
	}
});

Deno.test('gzipBytes — the bytes round-trip through a real gunzip', async () => {
	// Stated as a round trip rather than as a byte count: an implementation
	// that returned its input unchanged, or that dropped every chunk after the
	// first, satisfies any length assertion but not this.
	const original = new TextEncoder().encode(
		JSON.stringify(Array.from({ length: 2000 }, (_, i) => ({ lat: 51.5 + i / 1e5, lng: -0.1 }))),
	) as Uint8Array<ArrayBuffer>;
	const gz = await gzipBytes(original);
	assert(gz.byteLength < original.byteLength, 'a repetitive track must compress');
	assertEquals(gz[0], 0x1f, 'gzip magic byte 0');
	assertEquals(gz[1], 0x8b, 'gzip magic byte 1');
	const ds = new DecompressionStream('gzip');
	const back = new Uint8Array(
		await new Response(new Response(gz).body!.pipeThrough(ds)).arrayBuffer(),
	);
	assertEquals(back.byteLength, original.byteLength);
	assertEquals(new TextDecoder().decode(back), new TextDecoder().decode(original));
});

Deno.test('gzipBytes — an empty input still yields a valid gzip member', async () => {
	const gz = await gzipBytes(new Uint8Array(new ArrayBuffer(0)));
	assert(gz.byteLength > 0, 'an empty payload still has a gzip header and trailer');
	const ds = new DecompressionStream('gzip');
	const back = new Uint8Array(
		await new Response(new Response(gz).body!.pipeThrough(ds)).arrayBuffer(),
	);
	assertEquals(back.byteLength, 0);
});

Deno.test('uploadTrack — the object lands on the owner-scoped path the CHECK enforces', async () => {
	// `runs.track_url` carries a CHECK for `{user_id}/{run_id}.json.gz`
	// (20260621_001), and both `clip-public-track` and the export downloader
	// re-derive that exact shape before handing a path to a service-role
	// download. A writer that used a different shape would store an object
	// neither reader could ever reach.
	const uploads: Array<{ path: string; opts: unknown }> = [];
	// deno-lint-ignore no-explicit-any
	const supabase: any = {
		storage: {
			from: () => ({
				upload: (path: string, _blob: Blob, opts: unknown) => {
					uploads.push({ path, opts });
					return Promise.resolve({ error: null });
				},
			}),
		},
	};
	const stored = await uploadTrack(supabase, 'user-9', 'run-7', [{ lat: 1, lng: 2 }]);
	assertEquals(uploads.length, 1);
	assertEquals(uploads[0].path, 'user-9/run-7.json.gz');
	assertEquals(uploads[0].opts, { contentType: 'application/gzip', upsert: true });
	// The caller points the row at what this answers, so it must be that path.
	assertEquals(stored, 'user-9/run-7.json.gz');
});

Deno.test('uploadTrack — a failed upload throws rather than pointing the row at nothing', async () => {
	// The row update runs after the upload. Swallowing the upload error would
	// stamp `track_url` for an object that does not exist, and every later
	// read would 502 on a run the importer reported as successful.
	let updated = false;
	// deno-lint-ignore no-explicit-any
	const supabase: any = {
		storage: {
			from: () => ({
				upload: () => Promise.resolve({ error: { message: 'quota exceeded' } }),
			}),
		},
		from: () => {
			updated = true;
			throw new Error('the row must not be touched');
		},
	};
	const err = await uploadTrack(supabase, 'u', 'r', []).then(() => null, (e: unknown) => e);
	assert(err !== null, 'a failed upload must not resolve');
	assertEquals(updated, false);
});

Deno.test('a failed POINTER write reads as a track still owed, or the object is orphaned', async () => {
	// The upload succeeds and the statement pointing the run at it does not.
	// The gzipped trace then sits in Storage with no row naming it, so the run
	// must stay owed its track: the next sync stores the same path again and
	// points the row at it.
	let settled = 0;
	// deno-lint-ignore no-explicit-any
	const supabase: any = {
		storage: { from: () => ({ upload: () => Promise.resolve({ error: null }) }) },
		rpc: () => {
			settled++;
			return Promise.resolve({ error: { code: '40001', message: 'serialization failure' } });
		},
	};
	const original = globalThis.fetch;
	const originalError = console.error;
	console.error = () => {};
	globalThis.fetch = (() =>
		Promise.resolve(
			new Response(JSON.stringify({ latlng: { data: [[1, 2], [1.0001, 2]] }, time: { data: [0, 1] } })),
		)) as typeof fetch;
	try {
		const outcome = await fetchAndStoreStravaTrack(supabase, 'tok', {
			runId: 'r',
			userId: 'u',
			stravaId: '1',
			activityType: 'run',
			startIso: '2026-06-01T06:00:00Z',
			keepHeartRate: false,
		});
		assertEquals(settled, 1, 'the pointer write must have been attempted');
		assertEquals(outcome, 'failed');
	} finally {
		globalThis.fetch = original;
		console.error = originalError;
	}
});
