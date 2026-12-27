/// Run with `cd apps/backend && deno test --allow-read --allow-env supabase/functions/strava-webhook/event.test.ts`.
///
/// The event handler against an in-memory database and a stubbed Strava. The
/// rule under test: whenever a delivery is acknowledged, the event is either
/// finished or waiting in the queue (decisions § 3171).

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { isAthleteDeauthorization } from '../_shared/strava_disconnect.ts';
import {
	HANDOVER_DELAY_MS,
	handleStravaActivityEvent,
	handleStravaDeauthorization,
	JOB_HOLD_MS,
	STRAVA_EVENT_MAX_ATTEMPTS,
	type StravaActivityEvent,
} from './event.ts';

type Row = Record<string, unknown>;
type Failure = { code: string; message: string };
type InsertArgs = { p_run: Row; p_seen: string[]; p_tolerance_s: number };

const DOWN: Failure = { code: '57014', message: 'canceling statement' };

class FakeDb {
	tables: Record<string, Row[]> = {
		jobs: [],
		webhook_events: [],
		integrations: [{ user_id: 'u-1', provider: 'strava', external_id: '7', disconnected_at: null }],
		runs: [],
		user_settings: [{ user_id: 'u-1', prefs: { privacy_default: 'public' } }],
	};
	/// Keyed `table.verb` or `rpc.name`.
	failures: Record<string, Failure> = {};
	token: Row = { access_token: 'tok', refresh_token: 'ref', token_expiry: null };
	/// The database takes a run's insert and keeps no row: it is in the trash.
	keepsNoRun = false;
	/// What `disconnect_deauthorized_athlete` answers.
	links: Row[] = [];
	/// Whether the link imported the run, as `follows_strava_activity` answers.
	followed = false;
	/// Arguments of each `report_strava_deletion`.
	reported: unknown[] = [];
	#nextId = 1;

	client(): DbClient {
		return {
			from: (table: string) => new FakeQuery(this, table),
			rpc: (name: string, args?: unknown) => {
				const error = this.failures[`rpc.${name}`] ?? null;
				if (name === 'report_strava_deletion' && !error) this.reported.push(args);
				if (name === 'insert_strava_run' && !error) return Promise.resolve(this.#insertStravaRun(args as InsertArgs));
				const data = name === 'get_integration_tokens'
					? [this.token]
					: name === 'disconnect_deauthorized_athlete'
					? this.links
					: name === 'follows_strava_activity'
					? this.followed
					: null;
				return Promise.resolve({ data: error ? null : data, error });
			},
		} as unknown as DbClient;
	}

	/// insert_strava_run: one step, as the runner's lock makes it.
	#insertStravaRun({ p_run, p_seen, p_tolerance_s }: InsertArgs): { data: Row[] | null; error: Failure | null } {
		const start = Date.parse(String(p_run.started_at));
		const unseen = this.tables.runs.filter((r) =>
			r.user_id === p_run.user_id && !p_seen.includes(String(r.id)) &&
			Math.abs(Date.parse(String(r.started_at)) - start) <= p_tolerance_s * 1000
		);
		if (unseen.length > 0) return { data: unseen.map((r) => ({ ...r, id: String(r.id), inserted: false })), error: null };
		const { row, error } = this.insert('runs', p_run);
		return { data: error ? null : row ? [{ ...row, inserted: true }] : [], error };
	}

	insert(table: string, row: Row): { row: Row | null; error: Failure | null } {
		const unique = table === 'webhook_events' ? 'event_id' : table === 'runs' ? 'external_id' : null;
		if (unique && this.tables[table].some((r) => r[unique] === row[unique])) {
			return { row: null, error: { code: '23505', message: 'duplicate key' } };
		}
		if (table === 'runs' && this.keepsNoRun) return { row: null, error: null };
		const stored: Row = { id: this.#nextId++, ...(table === 'jobs' ? { status: 'queued' } : {}), ...row };
		this.tables[table].push(stored);
		return { row: stored, error: null };
	}
}

class FakeQuery {
	#verb = 'select';
	#row: Row = {};
	#one = false;
	#filters: Array<(r: Row) => boolean> = [];
	constructor(private readonly db: FakeDb, private readonly table: string) {}

	insert(row: Row) { this.#verb = 'insert'; this.#row = row; return this; }
	update(row: Row) { this.#verb = 'update'; this.#row = row; return this; }
	delete() { this.#verb = 'delete'; return this; }
	select() { return this; }
	order() { return this; }
	limit() { return this; }
	single() { this.#one = true; return this; }
	maybeSingle() { this.#one = true; return this; }
	eq(column: string, value: unknown) { this.#filters.push((r) => r[column] === value); return this; }
	is(column: string, value: unknown) { this.#filters.push((r) => (r[column] ?? null) === value); return this; }
	not(column: string, _op: string, value: unknown) { this.#filters.push((r) => r[column] !== value); return this; }
	or(filter: string) { this.#filters.push((r) => filter.includes(`external_id.eq.${r.external_id},`)); return this; }

	#run(): { data: unknown; error: Failure | null; count?: number } {
		const failure = this.db.failures[`${this.table}.${this.#verb}`];
		if (failure) return { data: null, error: failure };
		if (this.#verb === 'insert') {
			const { row, error } = this.db.insert(this.table, this.#row);
			return { data: row, error };
		}
		const hits = this.db.tables[this.table].filter((r) => this.#filters.every((f) => f(r)));
		if (this.#verb === 'update') hits.forEach((r) => Object.assign(r, this.#row));
		if (this.#verb === 'delete') {
			this.db.tables[this.table] = this.db.tables[this.table].filter((r) => !hits.includes(r));
		}
		return { data: this.#one ? (hits[0] ?? null) : hits, error: null, count: hits.length };
	}

	then<T>(resolve: (value: unknown) => T, reject?: (reason: unknown) => T): Promise<T> {
		return Promise.resolve().then(() => this.#run()).then(resolve, reject);
	}
}

const CREATE: StravaActivityEvent = {
	object_type: 'activity', object_id: 55, aspect_type: 'create', owner_id: 7, event_time: 1_790_000_000,
};
const UPDATE: StravaActivityEvent = { ...CREATE, aspect_type: 'update' };
const DELETE: StravaActivityEvent = { ...CREATE, aspect_type: 'delete' };

const activity = (over: Row = {}): Response =>
	Response.json({
		id: 55, name: 'Morning run', distance: 5000, moving_time: 1500, elapsed_time: 1500,
		total_elevation_gain: 10, start_date: '2026-12-20T07:00:00Z', type: 'Run', sport_type: 'Run',
		manual: true, private: false, visibility: 'everyone', ...over,
	});

const heldRun = (): Row => ({
	id: 'r-1', user_id: 'u-1', source: 'strava', external_id: 'strava:55', is_public: true,
	followers_only: false, updated_at: 't0', metadata: { strava_id: '55', strava_audience: 'everyone' },
});

/// Runs `body` with Strava answering through `strava`, and quiet logs.
async function withStrava(
	strava: (url: string) => Response | Promise<Response>,
	body: () => Promise<void>,
): Promise<void> {
	const saved = { fetch: globalThis.fetch, warn: console.warn, error: console.error };
	globalThis.fetch = ((input: string | URL | Request) =>
		Promise.resolve().then(() => strava(String(input)))) as typeof fetch;
	console.warn = () => {};
	console.error = () => {};
	try {
		await body();
	} finally {
		globalThis.fetch = saved.fetch;
		console.warn = saved.warn;
		console.error = saved.error;
	}
}

const deliver = (db: FakeDb, event: StravaActivityEvent, captured: string[] = []) =>
	handleStravaActivityEvent(db.client(), event, (_err, alert) => captured.push(alert));

function assertHandedOver(db: FakeDb, event: StravaActivityEvent, label = ''): void {
	assertEquals(db.tables.jobs.length, 1, `${label}: exactly one job waits`);
	const [job] = db.tables.jobs;
	assertEquals([job.kind, job.status, job.payload], ['strava_event', 'queued', event], label);
	assertEquals(job.max_attempts, STRAVA_EVENT_MAX_ATTEMPTS, label);
	const due = new Date(job.scheduled_at as string).getTime() - Date.now();
	assert(due <= HANDOVER_DELAY_MS, `${label}: due now, not when the hold ends (${due} ms)`);
}

Deno.test('a redelivery acknowledged while the first is running does not lose the event when the first fails', async () => {
	for (const event of [CREATE, UPDATE]) {
		const db = new FakeDb();
		if (event === UPDATE) db.tables.runs.push(heldRun());
		const asked = Promise.withResolvers<void>();
		const answer = Promise.withResolvers<Response>();
		let reads = 0;
		await withStrava(() => {
			reads++;
			asked.resolve();
			return answer.promise;
		}, async () => {
			const first = deliver(db, event);
			await asked.promise;
			const second = await deliver(db, event);
			assertEquals([second.status, (await second.json()).skipped], [200, 'duplicate_event']);
			answer.resolve(new Response('down', { status: 503 }));
			assertEquals((await first).status, 200);
		});
		assertHandedOver(db, event, event.aspect_type);
		assertEquals(reads, 1, 'the redelivery did no work of its own');
	}
});

Deno.test('a request that dies part-way leaves its job queued, held past the function time limit', async () => {
	const db = new FakeDb();
	const asked = Promise.withResolvers<void>();
	await withStrava(() => {
		asked.resolve();
		return new Promise<Response>(() => {});
	}, async () => {
		void deliver(db, CREATE);
		await asked.promise;
	});
	assertEquals(db.tables.jobs.length, 1);
	const due = new Date(db.tables.jobs[0].scheduled_at as string).getTime() - Date.now();
	assert(due > 400_000 && due <= JOB_HOLD_MS, `the worker must not start beside a live request (${due} ms)`);
});

Deno.test('a throttle, an outage or a dropped connection hands the event to the queue and answers 200', async () => {
	const answers: Array<[string, () => Response]> = [
		['429', () => new Response('', { status: 429 })],
		['500', () => new Response('', { status: 500 })],
		['503', () => new Response('', { status: 503 })],
		['network', () => { throw new TypeError('connection reset'); }],
	];
	for (const event of [CREATE, UPDATE]) {
		for (const [label, answer] of answers) {
			const db = new FakeDb();
			if (event === UPDATE) db.tables.runs.push(heldRun());
			await withStrava(answer, async () => assertEquals((await deliver(db, event)).status, 200, label));
			assertHandedOver(db, event, `${event.aspect_type} ${label}`);
			assertEquals(db.tables.webhook_events.length, 1, 'the row stays, so a replay is still skipped');
		}
	}
});

Deno.test('a failed database step hands the event to the queue', async () => {
	const steps: Array<[string, StravaActivityEvent]> = [
		['webhook_events.insert', CREATE],
		['integrations.select', CREATE],
		['rpc.get_integration_tokens', CREATE],
		['runs.select', CREATE],
		['rpc.insert_strava_run', CREATE],
		['rpc.get_integration_tokens', UPDATE],
		['runs.select', UPDATE],
		['runs.update', UPDATE],
	];
	for (const [step, event] of steps) {
		const db = new FakeDb();
		if (event === UPDATE) db.tables.runs.push(heldRun());
		db.failures[step] = DOWN;
		await withStrava(() => activity({ visibility: 'followers_only' }), async () => {
			assertEquals((await deliver(db, event)).status, 200, step);
		});
		assertHandedOver(db, event, `${event.aspect_type} ${step}`);
	}
});

Deno.test('an event that cannot be queued is refused before anything is reserved, so its redelivery is worked', async () => {
	const db = new FakeDb();
	db.failures['jobs.insert'] = DOWN;
	let reads = 0;
	await withStrava(() => {
		reads++;
		return activity();
	}, async () => {
		assertEquals((await deliver(db, CREATE)).status, 500);
		assertEquals([db.tables.webhook_events.length, db.tables.runs.length, reads], [0, 0, 0]);
		db.failures = {};
		assertEquals((await deliver(db, CREATE)).status, 200);
	});
	assertEquals([db.tables.runs.length, db.tables.jobs.length], [1, 0]);
});

Deno.test('a finished event leaves no job, and a replay does no work', async () => {
	const db = new FakeDb();
	let reads = 0;
	await withStrava(() => {
		reads++;
		return activity();
	}, async () => {
		assertEquals(await (await deliver(db, CREATE)).text(), 'OK');
		assertEquals((await (await deliver(db, CREATE)).json()).skipped, 'duplicate_event');
	});
	assertEquals([db.tables.runs.length, db.tables.jobs.length, reads], [1, 0, 1]);
});

Deno.test('a refusal a retry cannot change ends the event', async () => {
	for (const event of [CREATE, UPDATE]) {
		for (const status of [401, 403, 404]) {
			const db = new FakeDb();
			if (event === UPDATE) db.tables.runs.push(heldRun());
			await withStrava(() => new Response('', { status }), async () => {
				assertEquals(await (await deliver(db, event)).text(), 'OK', String(status));
			});
			assertEquals(db.tables.jobs, [], `${event.aspect_type} ${status}`);
		}
	}
});

Deno.test('an athlete nobody here is linked to, a missing grant and a ride end the event', async () => {
	const unlinked = new FakeDb();
	unlinked.tables.integrations = [];
	const noGrant = new FakeDb();
	noGrant.token = { access_token: null };
	for (const db of [unlinked, noGrant, new FakeDb()]) {
		await withStrava(() => activity({ type: 'Ride', sport_type: 'Ride' }), async () => {
			assertEquals(await (await deliver(db, CREATE)).text(), 'OK');
		});
		assertEquals([db.tables.jobs.length, db.tables.runs.length], [0, 0]);
	}
});

Deno.test('a run whose track was throttled keeps its job, which the worker finishes', async () => {
	const db = new FakeDb();
	await withStrava(
		(url) => url.includes('/streams') ? new Response('', { status: 429 }) : activity({ manual: false }),
		async () => assertEquals((await deliver(db, CREATE)).status, 200),
	);
	assertEquals((db.tables.runs[0].metadata as Row).strava_track, 'owed');
	const run = db.tables.runs[0].id as string;
	assertHandedOver(db, { ...CREATE, imported_run_id: run });
});

Deno.test('an update narrows the run, never widens it, and leaves no job', async () => {
	const db = new FakeDb();
	db.tables.runs.push(heldRun());
	await withStrava(() => activity({ visibility: 'followers_only' }), async () => {
		await deliver(db, UPDATE);
	});
	assertEquals([db.tables.runs[0].is_public, db.tables.runs[0].followers_only], [false, true]);
	await withStrava(() => activity({ visibility: 'everyone' }), async () => {
		await deliver(db, { ...UPDATE, event_time: UPDATE.event_time + 60 });
	});
	assertEquals(db.tables.runs[0].is_public, false);
	assertEquals(db.tables.jobs, []);
});

Deno.test('an update to a run the link imported goes on to the worker once who can see it is settled', async () => {
	const db = new FakeDb();
	db.followed = true;
	db.tables.runs.push(heldRun());
	await withStrava(() => activity({ visibility: 'followers_only' }), async () => void await deliver(db, UPDATE));
	assertEquals([db.tables.runs[0].is_public, db.tables.runs[0].followers_only], [false, true]);
	assertHandedOver(db, UPDATE);
});

Deno.test('a delete is left to the worker, once, and touches nothing here', async () => {
	const db = new FakeDb();
	db.tables.runs.push(heldRun());
	let reads = 0;
	await withStrava(() => {
		reads++;
		return new Response('', { status: 404 });
	}, async () => {
		assertEquals((await deliver(db, DELETE)).status, 200);
		assertEquals((await (await deliver(db, DELETE)).json()).skipped, 'duplicate_event');
	});
	assertHandedOver(db, DELETE);
	assertEquals([db.tables.runs, reads], [[heldRun()], 0]);
});

Deno.test('a delete is recorded before it is queued, and not acknowledged unless it is', async () => {
	const db = new FakeDb();
	await withStrava(() => activity(), async () => {
		db.failures['rpc.report_strava_deletion'] = DOWN;
		assertEquals((await deliver(db, DELETE)).status, 500);
		assertEquals([db.tables.jobs, db.tables.webhook_events], [[], []]);
		delete db.failures['rpc.report_strava_deletion'];
		assertEquals((await deliver(db, DELETE)).status, 200);
		await deliver(db, CREATE);
	});
	assertEquals(db.reported, [{ p_athlete_id: 7, p_activity_id: 55, p_event_time: DELETE.event_time }]);
});

Deno.test('a throw is reported under the alert its path owns', async () => {
	for (const [event, alert] of [[CREATE, 'strava_ingest_failure'], [UPDATE, 'strava_privacy_failure']] as const) {
		const db = new FakeDb();
		if (event === UPDATE) db.tables.runs.push(heldRun());
		db.failures['rpc.get_integration_tokens'] = DOWN;
		const captured: string[] = [];
		await withStrava(() => activity(), async () => void await deliver(db, event, captured));
		assertEquals(captured, [alert]);
	}
});

/// What the worker's `IsAthleteDeauthorization` and
/// `handleStravaDeauthorization` read off the payload, by its JSON names.
function assertWorkerDisconnects(job: Row, athleteId: number, eventTime: number): void {
	const payload = JSON.parse(JSON.stringify(job.payload));
	assert(isAthleteDeauthorization(payload), 'the worker would treat the job as something else');
	assertEquals(payload, {
		object_type: 'athlete', object_id: athleteId, aspect_type: 'update', owner_id: athleteId,
		event_time: eventTime, updates: { authorized: 'false' },
	});
	assertEquals([job.kind, job.status, job.max_attempts], ['strava_event', 'queued', STRAVA_EVENT_MAX_ATTEMPTS]);
}

Deno.test('a deauthorization that failed or cannot be decided here is queued as one the worker acts on', async () => {
	const eventTime = 1_790_000_000;
	const cases: Array<[string, string[], boolean, number, number]> = [
		// label, the database's answer, whether the call fails, jobs, failures reported
		['done here', ['disconnected'], false, 0, 0],
		['database down', [], true, 1, 1],
		['connected again', ['kept'], false, 0, 0],
		['nobody linked', [], false, 0, 0],
		['too close to call', ['undecided'], false, 1, 0],
		['one of two too close to call', ['disconnected', 'undecided'], false, 1, 0],
	];
	for (const [label, outcomes, down, jobs, reported] of cases) {
		const db = new FakeDb();
		db.links = outcomes.map((outcome) => ({ user_id: 'u-1', outcome, updated_at: null }));
		if (down) db.failures['rpc.disconnect_deauthorized_athlete'] = DOWN;
		let failures = 0;
		await withStrava(() => new Response('', { status: 500 }), async () => {
			const answer = await handleStravaDeauthorization(db.client(), 7, eventTime, (n) => failures += n);
			assertEquals(answer.status, 200, label);
		});
		assertEquals([db.tables.jobs.length, failures], [jobs, reported], label);
		if (jobs) assertWorkerDisconnects(db.tables.jobs[0], 7, eventTime);
	}
});

Deno.test('a deauthorization that could be neither done nor queued is refused', async () => {
	const db = new FakeDb();
	db.failures['rpc.disconnect_deauthorized_athlete'] = DOWN;
	db.failures['jobs.insert'] = DOWN;
	await withStrava(() => new Response('', { status: 500 }), async () => {
		assertEquals((await handleStravaDeauthorization(db.client(), 7, 1_790_000_000, () => {})).status, 500);
	});
});

Deno.test('an activity the database keeps no run for is finished, not queued for another try', async () => {
	const db = new FakeDb();
	db.keepsNoRun = true;
	const alerts: string[] = [];
	await withStrava(() => activity(), async () => {
		const res = await handleStravaActivityEvent(db.client(), CREATE, (_err, alert) => alerts.push(alert));
		assertEquals(res.status, 200);
	});
	assertEquals(alerts, []);
	assertEquals(db.tables.runs, []);
	assertEquals(db.tables.jobs.filter((j) => j.status === 'queued'), []);
});

Deno.test('two uploads of one run arriving together are saved once, and two repeats are both saved', async () => {
	const pair = async (first: Row, second: Row): Promise<number> => {
		const db = new FakeDb();
		// Neither event goes on until Strava has been asked about both.
		let asked = 0;
		const bothAsked = Promise.withResolvers<void>();
		await withStrava(async (url) => {
			if (++asked === 2) bothAsked.resolve();
			await bothAsked.promise;
			return activity(url.includes('/56') ? { id: 56, ...second } : first);
		}, async () => {
			const answers = await Promise.all([deliver(db, CREATE), deliver(db, { ...CREATE, object_id: 56 })]);
			assertEquals(answers.map((r) => r.status), [200, 200]);
		});
		assertEquals(db.tables.jobs.length, 0, 'both events are finished');
		return db.tables.runs.length;
	};
	assertEquals(await pair({}, { start_date: '2026-12-20T07:00:20Z', distance: 5040 }), 1);
	const rep = { distance: 400, moving_time: 90, elapsed_time: 90 };
	assertEquals(await pair(rep, { ...rep, start_date: '2026-12-20T07:02:30Z' }), 2);
});

Deno.test('a run already held from another provider is not saved again by the webhook', async () => {
	const db = new FakeDb();
	db.tables.runs.push({
		id: 'g-1', user_id: 'u-1', source: 'garmin', external_id: 'garmin:1',
		started_at: '2026-12-20T07:00:10Z', distance_m: 5020, duration_s: 1500,
	});
	await withStrava(() => activity(), async () => assertEquals((await deliver(db, CREATE)).status, 200));
	assertEquals([db.tables.runs.length, db.tables.jobs.length], [1, 0]);
});
