/// What the page walk INGESTS, and what it tells the runner about it.
///
/// The sibling suite drives every exit of the loop, but every fixture activity
/// in it is a `Ride`, so no page it walks ever reaches `ingestActivity`: the
/// three counters the two clients render — imported, skipped, failed — are
/// returned by a code path that suite never enters, and neither is the
/// `privacy_default` resolution that decides whether an imported run is
/// published. Both are exercised here.
///
/// Run with `cd apps/backend && deno test --no-check --allow-read --allow-env
/// supabase/functions/strava-import/backfill_ingest.test.ts`.

import { assert, assertEquals, assertRejects } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { backfill } from './backfill.ts';

interface FakeActivity {
  id: number;
  sport_type?: string;
  type?: string;
  start_date: string;
  distance: number;
  moving_time?: number;
  elapsed_time?: number;
  name?: string;
  total_elevation_gain?: number;
  average_heartrate?: number;
  manual?: boolean;
  trainer?: boolean;
  flagged?: boolean;
  private?: boolean;
  visibility?: string;
  gear_id?: string | null;
}

interface StubOptions {
  prefs?: Record<string, unknown> | null;
  prefsThrows?: boolean;
  stravaIds?: string[];
  existingRuns?: Array<{ id: string; started_at: string | null; distance_m: number | null } & Record<string, unknown>>;
  rpc?: (name: string, args: Record<string, unknown>) => { data: unknown; error: unknown } | undefined;
  /// Runs near the activity that another writer saved after the history read.
  arrivedSince?: Array<{ id: string; started_at: string; distance_m: number; duration_s: number; source: string; deleted?: boolean }>;
  failInsertFor?: (row: Record<string, unknown>) => boolean;
  /// Inserts the database takes and keeps no row for: a run in the trash.
  notKept?: (row: Record<string, unknown>) => boolean;
  /// The row a read of one held Strava run answers with.
  heldRun?: Record<string, unknown>;
}

interface Stub {
  client: DbClient;
  inserted: Array<Record<string, unknown>>;
  integrationPatches: Array<Record<string, unknown>>;
  rpcs: Array<{ name: string; args: Record<string, unknown> }>;
  /// The single-run reads `recordStravaAudienceAtSync` made, and every `runs` patch.
  heldReads: { count: number };
  runPatches: Array<Record<string, unknown>>;
}

function dbStub(opts: StubOptions = {}): Stub {
  const inserted: Array<Record<string, unknown>> = [];
  const integrationPatches: Array<Record<string, unknown>> = [];
  const rpcs: Stub['rpcs'] = [];
  const heldReads = { count: 0 };
  const runPatches: Array<Record<string, unknown>> = [];
  let insertSeq = 0;
  // What insert_strava_run does for the cases here: runs that turned up since
  // the walk's read are returned once, then the row is taken.
  const insertStravaRun = (args: Record<string, unknown>) => {
    const row = args.p_run as Record<string, unknown>;
    const unseen = (opts.arrivedSince ?? []).filter((r) => !(args.p_seen as string[]).includes(r.id));
    if (unseen.length > 0) return { data: unseen.map((r) => ({ ...r, inserted: false })), error: null };
    inserted.push(row);
    if (opts.failInsertFor?.(row) === true) {
      return { data: null, error: { code: '23505', message: 'duplicate' } };
    }
    if (opts.notKept?.(row) === true) return { data: [], error: null };
    return { data: [{ id: `run_${++insertSeq}`, inserted: true }], error: null };
  };
  // deno-lint-ignore no-explicit-any
  const chain = (result: unknown): any => ({
    select: () => chain(result),
    eq: () => chain(result),
    order: () => chain(result),
    range: () => chain(result),
    // The identity walk's second page starts after the last row it saw, and
    // the stub serves its runs on one page, so a cursor reads past the end.
    or: () => chain({ data: [], error: null }),
    limit: () => chain(result),
    is: () => chain(result),
    not: () => chain(result),
    maybeSingle: () => Promise.resolve(result),
    single: () => Promise.resolve(result),
    // deno-lint-ignore no-explicit-any
    then: (res: any, rej: any) => Promise.resolve(result).then(res, rej),
  });
  const client = {
    rpc: (name: string, args: Record<string, unknown>) => {
      rpcs.push({ name, args });
      if (name === 'insert_strava_run') return Promise.resolve(insertStravaRun(args));
      return Promise.resolve(opts.rpc?.(name, args) ?? { data: name === 'strava_tracks_owed' ? [] : null, error: null });
    },
    storage: { from: () => ({ upload: () => Promise.resolve({ error: null }) }) },
    from(table: string) {
      if (table === 'user_settings') {
        if (opts.prefsThrows) {
          return {
            select: () => ({
              eq: () => ({
                maybeSingle: () => Promise.reject(new Error('prefs read failed')),
              }),
            }),
          };
        }
        return chain({ data: { prefs: opts.prefs ?? null }, error: null });
      }
      if (table === 'runs') {
        return {
          select: (cols: string) => {
            if (cols.includes('updated_at')) {
              // deno-lint-ignore no-explicit-any
              const one: any = { eq: () => one, or: () => one, limit: () => one };
              one.maybeSingle = () => {
                heldReads.count++;
                return Promise.resolve({ data: opts.heldRun ?? null, error: null });
              };
              return one;
            }
            return chain({
              data: cols.includes('strava_id')
                ? [
                  ...(opts.stravaIds ?? []).map((id) => ({ id: `run-${id}`, started_at: '', strava_id: id })),
                  ...(opts.existingRuns ?? []),
                ]
                : [],
              error: null,
            });
          },
          update: (patch: Record<string, unknown>) => {
            runPatches.push(patch);
            return chain({ data: null, error: null });
          },
        };
      }
      return {
        select: () => chain({ data: { sync_cursor: null }, error: null }),
        update: (patch: Record<string, unknown>) => {
          integrationPatches.push(patch);
          return chain({ data: null, error: null });
        },
      };
    },
  } as unknown as DbClient;
  return { client, inserted, integrationPatches, rpcs, heldReads, runPatches };
}

const DAY_MS = 86400_000;
const BASE_MS = Date.now() - 30 * DAY_MS;
const iso = (offsetMs: number) => new Date(BASE_MS + offsetMs).toISOString();

// Ten minutes apart by id: two half-hour runs that start a minute apart from
// one account are one run uploaded twice, and only one of them is added.
const activity = (over: Partial<FakeActivity> & { id: number }): FakeActivity => ({
  sport_type: 'Run',
  start_date: iso(over.id * 600_000),
  distance: 5000,
  moving_time: 1800,
  elapsed_time: 1900,
  private: false,
  visibility: 'everyone',
  ...over,
});

/// Serve one page of activities, then an empty page that ends the window. The
/// activity-streams fetch answers 404, which is what Strava returns for a short
/// or indoor activity and the path `ingestActivity` treats as "no track".
async function walk(
  stub: Stub,
  activities: FakeActivity[],
  run: (result: Awaited<ReturnType<typeof backfill>>, urls: string[]) => void | Promise<void>,
): Promise<void> {
  const urls: string[] = [];
  const original = globalThis.fetch;
  globalThis.fetch = ((input: string | URL | Request) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    urls.push(url);
    if (url.includes('/streams')) return Promise.resolve(new Response('{}', { status: 404 }));
    const first = urls.filter((u) => u.includes('athlete/activities')).length === 1;
    return Promise.resolve(
      new Response(JSON.stringify(first ? activities : []), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      }),
    );
  }) as typeof fetch;
  try {
    await run(await backfill(stub.client, 'u1', 'tok', 90), urls);
  } finally {
    globalThis.fetch = original;
  }
}

Deno.test('the three counters are what the walk actually did, one of each', async () => {
  // A helper that returned constants would satisfy any single-counter test.
  // One page produces one of every outcome at once.
  const stub = dbStub({
    stravaIds: ['200'],
    failInsertFor: (row) => String(row.external_id) === 'strava:300',
  });
  await walk(
    stub,
    [
      activity({ id: 100 }),
      activity({ id: 200 }),
      activity({ id: 300 }),
      activity({ id: 400, sport_type: 'Ride' }),
    ],
    (r) => {
      assertEquals(r.imported, 1, 'only the fresh run-family activity is imported');
      assertEquals(r.skipped, 1, 'the already-imported strava id is skipped');
      assertEquals(r.skipped_deleted, 0, 'and it is here, not in Recently deleted');
      assertEquals(r.failed, 1, 'the refused insert is counted, not swallowed');
      assertEquals(r.complete, true);
      assertEquals(r.resumable, false);
    },
  );
  // The Ride never reached the insert, so it is in none of the three.
  assertEquals(stub.inserted.map((r) => r.external_id), ['strava:100', 'strava:300']);
});

Deno.test('a refused insert does not stop the rest of the page', async () => {
  const stub = dbStub({ failInsertFor: (row) => String(row.external_id) === 'strava:100' });
  await walk(stub, [activity({ id: 100 }), activity({ id: 101 }), activity({ id: 102 })], (r) => {
    assertEquals(r.failed, 1);
    assertEquals(r.imported, 2);
  });
  assertEquals(stub.inserted.length, 3);
});

Deno.test('an imported run is private unless the runner\'s default is literally public', async () => {
  // Publishing a runner's history because a preference could not be read is the
  // one direction that cannot be undone from here, so every unreadable answer
  // has to land on private.
  const publishes: Array<Record<string, unknown> | null> = [{ privacy_default: 'public' }];
  const withholds: Array<Record<string, unknown> | null> = [
    null,
    {},
    { privacy_default: 'followers' },
    { privacy_default: 'private' },
    { privacy_default: 'Public' },
    { privacy_default: 'PUBLIC' },
    { privacy_default: true },
    { privacy_default: null },
    { privacy_default: ['public'] },
  ];
  for (const prefs of publishes) {
    const stub = dbStub({ prefs });
    await walk(stub, [activity({ id: 1 })], () => {});
    assertEquals(stub.inserted[0].is_public, true, JSON.stringify(prefs));
  }
  for (const prefs of withholds) {
    const stub = dbStub({ prefs });
    await walk(stub, [activity({ id: 1 })], () => {});
    assertEquals(stub.inserted[0].is_public, false, JSON.stringify(prefs));
  }
});

Deno.test('a preference read that throws imports privately rather than failing the sync', async () => {
  const stub = dbStub({ prefsThrows: true });
  await walk(stub, [activity({ id: 1 })], (r) => {
    assertEquals(r.imported, 1);
    assertEquals(r.complete, true);
  });
  assertEquals(stub.inserted[0].is_public, false);
});

Deno.test('the same effort already present under another source is skipped, not re-inserted', async () => {
  // The `metadata.strava_id` set only catches a re-import of the same Strava
  // activity. A Garmin watch that auto-uploaded to Strava arrives here as a
  // different id for a run the database already has.
  const start = iso(60_000);
  const stub = dbStub({ existingRuns: [{ id: 'existing', started_at: start, distance_m: 5000 }] });
  await walk(stub, [activity({ id: 1, start_date: start, distance: 5040 })], (r) => {
    assertEquals(r.skipped, 1);
    assertEquals(r.imported, 0);
  });
  assertEquals(stub.inserted.length, 0);
});

Deno.test('a different effort at a similar time is still imported', async () => {
  // The complement, so "skips everything" is not what makes the case above
  // pass: beyond the 5 % distance tolerance the two are different runs.
  const start = iso(60_000);
  const stub = dbStub({ existingRuns: [{ id: 'existing', started_at: start, distance_m: 5000 }] });
  await walk(stub, [activity({ id: 1, start_date: start, distance: 9000 })], (r) => {
    assertEquals(r.imported, 1);
    assertEquals(r.skipped, 0);
  });
});

Deno.test('a run that is on Strava twice is added once by the sync that first sees both', async () => {
  // A watch and a phone each uploaded it: two ids, neither here yet. The
  // second is compared with what this sync has just added.
  const stub = dbStub();
  const uploads = [
    activity({ id: 1, start_date: iso(0), distance: 5000, moving_time: 1800 }),
    activity({ id: 2, start_date: iso(20_000), distance: 5040, moving_time: 1790 }),
  ];
  await walk(stub, uploads, (r) => {
    assertEquals(r.imported, 1);
    assertEquals(r.skipped, 1);
  });
  assertEquals(stub.inserted.map((row) => row.external_id), ['strava:1']);
});

Deno.test('a run already here from Strava under another id is not added again', async () => {
  const stub = dbStub({
    existingRuns: [{ id: 'held', started_at: iso(0), distance_m: 5000, duration_s: 1800, source: 'strava' }],
  });
  await walk(stub, [activity({ id: 2, start_date: iso(20_000), distance: 5040, moving_time: 1790 })], (r) => {
    assertEquals(r.imported, 0);
    assertEquals(r.skipped, 1);
  });
});

Deno.test('a run saved by another writer since the history was read is compared before the insert', async () => {
  // The webhook, or another provider's import, saved it while this sync was
  // walking: the database names it instead of taking a second copy.
  const near = { id: 'late', started_at: iso(0), distance_m: 5000, duration_s: 1800 };
  const upload = activity({ id: 2, start_date: iso(20_000), distance: 5040, moving_time: 1790 });
  for (const source of ['strava', 'garmin']) {
    const stub = dbStub({ arrivedSince: [{ ...near, source }] });
    await walk(stub, [upload], (r) => assertEquals([r.imported, r.skipped, r.skipped_deleted, r.failed], [0, 1, 0, 0], source));
    assertEquals(stub.inserted.length, 0, source);
  }
  const other = dbStub({ arrivedSince: [{ ...near, distance_m: 9000, source: 'garmin' }] });
  await walk(other, [upload], (r) => assertEquals([r.imported, r.skipped, r.failed], [1, 0, 0]));
  assertEquals(
    other.rpcs.filter((r) => r.name === 'insert_strava_run').map((r) => [r.args.p_seen, r.args.p_tolerance_s]),
    [[[], 180], [['late'], 180]],
    'the run compared is named on the second ask',
  );
});

Deno.test('a run in Recently deleted is not added again from Strava, and costs no other run', async () => {
  const gone = { id: 'gone', started_at: iso(0), distance_m: 5000, duration_s: 1800, source: 'app', deleted: true };
  const cases = [
    { name: 'the same effort', deleted: gone, start: 20_000, distance: 5040, moving: 1790, added: 0 },
    { name: 'the same second', deleted: { ...gone, distance_m: 4000 }, start: 0, distance: 5040, moving: 1790, added: 0 },
    { name: 'a deleted false start', deleted: { ...gone, distance_m: 400, duration_s: 90 }, start: 60_000, distance: 5040, moving: 1790, added: 1 },
    { name: 'the lap after the deleted one', deleted: { ...gone, distance_m: 300, duration_s: 60 }, start: 90_000, distance: 300, moving: 60, added: 1 },
  ];
  for (const c of cases) {
    const stub = dbStub({ arrivedSince: [c.deleted] });
    const upload = activity({ id: 2, start_date: iso(c.start), distance: c.distance, moving_time: c.moving });
    await walk(stub, [upload], (r) =>
      assertEquals(
        [r.imported, r.skipped, r.skipped_deleted, r.failed],
        [c.added, 1 - c.added, 1 - c.added, 0],
        c.name,
      ));
    assertEquals(stub.inserted.length, c.added, c.name);
    assert(
      stub.rpcs.filter((r) => r.name === 'insert_strava_run').every((r) => r.args.p_with_deleted === true),
      'the deleted runs are asked for',
    );
  }
});

Deno.test('back-to-back repeats of a track session are all added', async () => {
  // Each repeat is its own activity: 400 m, 90 s, a minute's rest. They start
  // within the 180 s window and measure the same, and none is under way while
  // another is.
  const rep = (id: number, startS: number) =>
    activity({ id, start_date: iso(startS * 1000), distance: 400, moving_time: 90, elapsed_time: 90 });
  const stub = dbStub();
  await walk(stub, [rep(1, 0), rep(2, 150), rep(3, 300)], (r) => {
    assertEquals(r.imported, 3);
    assertEquals(r.skipped, 0);
  });
});

Deno.test('a repeat is added when the one before it came in on an earlier sync', async () => {
  const stub = dbStub({
    existingRuns: [{ id: 'rep-1', started_at: iso(0), distance_m: 400, duration_s: 90, source: 'strava' }],
  });
  const next = activity({ id: 2, start_date: iso(150_000), distance: 400, moving_time: 90, elapsed_time: 90 });
  await walk(stub, [next], (r) => {
    assertEquals(r.imported, 1);
    assertEquals(r.skipped, 0);
  });
});

Deno.test('a repeat that starts the second the one before it ended is its own run', async () => {
  const rep = (id: number, startS: number) =>
    activity({ id, start_date: iso(startS * 1000), distance: 400, moving_time: 90, elapsed_time: 90 });
  const stub = dbStub();
  await walk(stub, [rep(1, 0), rep(2, 90)], (r) => assertEquals(r.imported, 2));
});

Deno.test('a lap after one held from another provider is added, and a copy of it is not', async () => {
  const lap = (startS: number, duration_s: number | null) => ({
    id: 'garmin', started_at: iso(startS * 1000), distance_m: 400, duration_s, source: 'garmin',
  });
  const cases: Array<[string, ReturnType<typeof lap>, number]> = [
    ['it had ended', lap(0, 90), 1],
    ['it was still going', lap(100, 90), 0],
    ['it does not say how long it lasted', lap(0, null), 0],
  ];
  const next = activity({ id: 2, start_date: iso(150_000), distance: 400, moving_time: 90, elapsed_time: 90 });
  for (const [name, held, imported] of cases) {
    await walk(dbStub({ existingRuns: [held] }), [next], (r) => {
      assertEquals([r.imported, r.skipped], [imported, 1 - imported], `known when the sync began: ${name}`);
    });
    if (held.duration_s === null) continue;
    await walk(dbStub({ arrivedSince: [{ ...held, duration_s: held.duration_s }] }), [next], (r) => {
      assertEquals([r.imported, r.skipped], [imported, 1 - imported], `named by the database: ${name}`);
    });
  }
});

Deno.test('an activity the database kept no run for is not held against the next one', async () => {
  // A run in the trash takes no row, so its other upload has nothing here to
  // be a copy of; the database answers for that one too.
  const stub = dbStub({ notKept: (row) => row.external_id === 'strava:1' });
  const uploads = [
    activity({ id: 1, start_date: iso(0), distance: 5000, moving_time: 1800 }),
    activity({ id: 2, start_date: iso(20_000), distance: 5040, moving_time: 1790 }),
  ];
  await walk(stub, uploads, (r) => {
    assertEquals(r.imported, 1);
    assertEquals(r.skipped, 1);
    assertEquals(r.skipped_deleted, 1);
  });
  assertEquals(stub.inserted.length, 2);
});

Deno.test('the run-family filter decides the activity_type, and a ride reaches nothing', async () => {
  const cases: Array<[Partial<FakeActivity>, string | null]> = [
    [{ sport_type: 'Run' }, 'run'],
    [{ sport_type: 'TrailRun' }, 'run'],
    [{ sport_type: 'VirtualRun' }, 'run'],
    [{ sport_type: 'Walk' }, 'walk'],
    [{ sport_type: 'Hike' }, 'hike'],
    [{ sport_type: undefined, type: 'Run' }, 'run'],
    [{ sport_type: 'Ride' }, null],
    [{ sport_type: 'Swim' }, null],
    [{ sport_type: 'AlpineSki' }, null],
    [{ sport_type: '' }, null],
  ];
  for (const [over, want] of cases) {
    const stub = dbStub();
    await walk(stub, [activity({ id: 1, ...over })], () => {});
    if (want === null) {
      assertEquals(stub.inserted.length, 0, JSON.stringify(over));
    } else {
      assertEquals(stub.inserted.length, 1, JSON.stringify(over));
      assertEquals(stub.inserted[0].activity_type, want, JSON.stringify(over));
    }
  }
});

Deno.test('the inserted row carries the two dedupe keys the next sync reads back', async () => {
  // `metadata.strava_id` is what the next walk's `seen` set is built from and
  // `external_id` is the cross-source key. A row written without either is a
  // run that will be imported again on the very next sync.
  const stub = dbStub();
  await walk(stub, [activity({ id: 987654321, name: 'Hill reps', total_elevation_gain: 210.4 })], () => {});
  const row = stub.inserted[0];
  assertEquals(row.external_id, 'strava:987654321');
  assertEquals(row.source, 'strava');
  const metadata = row.metadata as Record<string, unknown>;
  assertEquals(metadata.strava_id, '987654321');
  assertEquals(typeof metadata.strava_id, 'string', 'a number here breaks every string reader');
  assertEquals(metadata.title, 'Hill reps');
  assertEquals(metadata.elevation_m, 210);
  // The promoted column the vert aggregates SUM, beside the jsonb key.
  assertEquals(row.elevation_gain_m, 210);
});

Deno.test('the backfill stores Strava\'s provenance on each run, and nothing when Strava gave none', async () => {
  // Boards read metadata.import_provenance (decisions § 2623): a manual,
  // trainer or flagged activity must arrive marked, and an activity whose
  // payload carries none of the three fields must arrive unmarked, so it keeps
  // counting as an unknown import rather than being called recorded.
  const stub = dbStub();
  await walk(
    stub,
    [
      activity({ id: 1, manual: false, trainer: false, flagged: false }),
      activity({ id: 2, manual: true, trainer: false, flagged: false }),
      activity({ id: 3, manual: false, trainer: true, flagged: false }),
      activity({ id: 4, manual: false, trainer: false, flagged: true }),
      activity({ id: 5 }),
    ],
    () => {},
  );
  const byId = new Map(
    stub.inserted.map((r) => [String(r.external_id), (r.metadata as Record<string, unknown>).import_provenance]),
  );
  assertEquals(byId.get('strava:1'), 'recorded');
  assertEquals(byId.get('strava:2'), 'manual');
  assertEquals(byId.get('strava:3'), 'trainer');
  assertEquals(byId.get('strava:4'), 'flagged');
  assertEquals(byId.has('strava:5'), true);
  assertEquals(byId.get('strava:5'), undefined, 'no provenance field, no key');
});

Deno.test('every page fetch carries the access token', async () => {
  // Nothing else in this suite reads the request headers, so a walk that
  // dropped the bearer would look identical to one that kept it until it met
  // Strava.
  const seen: Array<string | null> = [];
  const original = globalThis.fetch;
  globalThis.fetch = ((input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    const headers = new Headers(init?.headers);
    seen.push(headers.get('Authorization'));
    if (url.includes('/streams')) return Promise.resolve(new Response('{}', { status: 404 }));
    return Promise.resolve(
      new Response(JSON.stringify(seen.length === 1 ? [activity({ id: 1 })] : []), { status: 200 }),
    );
  }) as typeof fetch;
  try {
    await backfill(dbStub().client, 'u1', 'tok-abc', 90);
  } finally {
    globalThis.fetch = original;
  }
  assert(seen.length >= 2, 'the walk made at least two requests');
  for (const value of seen) assertEquals(value, 'Bearer tok-abc');
});

Deno.test('resumable and complete are never both true, on every exit', async () => {
  // `resumable` is an instruction ("syncing again picks up where it stopped")
  // and `complete` is its opposite. A response claiming both is a client
  // choosing arbitrarily between two contradictory sentences.
  const responders: Array<[string, () => Response]> = [
    ['end of window', () => new Response('[]', { status: 200 })],
    ['short page', () => new Response(JSON.stringify([activity({ id: 1 })]), { status: 200 })],
    ['throttle', () => new Response('', { status: 429 })],
    ['upstream error', () => new Response('', { status: 500 })],
    ['not an array', () => new Response('{"error":"nope"}', { status: 200 })],
    ['not json at all', () => new Response('<html>502</html>', { status: 200 })],
  ];
  for (const [label, responder] of responders) {
    const original = globalThis.fetch;
    globalThis.fetch = ((input: string | URL | Request) => {
      const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
      if (url.includes('/streams')) return Promise.resolve(new Response('{}', { status: 404 }));
      return Promise.resolve(responder());
    }) as typeof fetch;
    try {
      const r = await backfill(dbStub().client, 'u1', 'tok', 90);
      assert(!(r.complete && r.resumable), `${label} claimed both`);
      assert(!(r.rate_limited && r.complete), `${label} claimed a throttle and completeness`);
      if (label === 'throttle') assertEquals(r.rate_limited, true);
      else assertEquals(r.rate_limited, false, label);
    } finally {
      globalThis.fetch = original;
    }
  }
});

Deno.test('a transport failure keeps every run it had already ingested', async () => {
  // The activities are in the database either way; the only thing a thrown
  // fetch changes is whether the runner is told about them. Before § 768 this
  // exit propagated into `withSentry` and answered 500, so the counts were
  // discarded along with the report.
  const stub = dbStub();
  const original = globalThis.fetch;
  let page = 0;
  globalThis.fetch = ((input: string | URL | Request) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    if (url.includes('/streams')) return Promise.resolve(new Response('{}', { status: 404 }));
    page++;
    if (page === 1) {
      return Promise.resolve(
        new Response(
          JSON.stringify(Array.from({ length: 50 }, (_, i) => activity({ id: i + 1 }))),
          { status: 200 },
        ),
      );
    }
    return Promise.reject(new TypeError('connection reset'));
  }) as typeof fetch;
  try {
    const r = await backfill(stub.client, 'u1', 'tok', 90);
    assertEquals(r.imported, 50);
    assertEquals(r.complete, false);
    assertEquals(r.rate_limited, false);
  } finally {
    globalThis.fetch = original;
  }
  assertEquals(stub.inserted.length, 50);
});

Deno.test('imported runs are written through the writer client, reads through the caller', async () => {
  // The provenance lock (decisions § 2623, trigger runs_keep_import_provenance)
  // marks an import_provenance as server-written only when the server inserts
  // the row, so the walk must hand every run insert to the writer it was given
  // (the service role in index.ts) and never to the caller's own client.
  const reader = dbStub();
  const writer = dbStub();
  const original = globalThis.fetch;
  let pages = 0;
  globalThis.fetch = ((input: string | URL | Request) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    if (url.includes('/streams')) return Promise.resolve(new Response('{}', { status: 404 }));
    pages++;
    return Promise.resolve(
      new Response(JSON.stringify(pages === 1 ? [activity({ id: 900, flagged: true })] : []), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      }),
    );
  }) as typeof fetch;
  try {
    const r = await backfill(reader.client, 'u1', 'tok', 90, { client: writer.client, callerId: 'u1' });
    assertEquals(r.imported, 1);
  } finally {
    globalThis.fetch = original;
  }
  assertEquals(reader.inserted.length, 0, 'the caller-JWT client must insert no run');
  assertEquals(writer.inserted.length, 1, 'the writer inserts the imported run');
  assertEquals(writer.inserted[0].user_id, 'u1', 'the service-role insert still names the caller');
  assertEquals(
    (writer.inserted[0].metadata as Record<string, unknown>).import_provenance,
    'flagged',
    'the provenance Strava reported travels on the server-written row',
  );
  assert(reader.integrationPatches.length > 0, 'the walk bookkeeping stays on the caller client');
  assertEquals(writer.integrationPatches.length, 0);
});

Deno.test('a service-role writer bound to another caller throws before any read or write', async () => {
  // The test above is the positive control: with matching ids the same stubs
  // import through the writer.
  const reader = dbStub();
  const writer = dbStub();
  const original = globalThis.fetch;
  let fetched = 0;
  globalThis.fetch = (() => {
    fetched++;
    return Promise.resolve(new Response(JSON.stringify([activity({ id: 1 })]), { status: 200 }));
  }) as typeof fetch;
  try {
    await assertRejects(
      () => backfill(reader.client, 'u1', 'tok', 90, { client: writer.client, callerId: 'u2' }),
      Error,
      'not the signed-in caller',
    );
  } finally {
    globalThis.fetch = original;
  }
  assertEquals(fetched, 0, 'no Strava request was made');
  assertEquals(writer.inserted.length, 0, 'the service-role writer inserted nothing');
  assertEquals(reader.inserted.length, 0, "the caller's client inserted nothing");
  assertEquals(reader.integrationPatches.length + writer.integrationPatches.length, 0, 'no integration row was patched');
});

// ─────────────── owed tracks, shoes and visibility (decisions § 3018) ───────────────

/// A 5 km run's streams, one fix a second.
const streams = () => {
  const n = 1500;
  const latlng = Array.from({ length: n }, (_, i) => [10 + (i * 3.4) / 111195, 20]);
  return {
    latlng: { data: latlng },
    time: { data: latlng.map((_, i) => i) },
    distance: { data: latlng.map((_, i) => i * 3.5) },
  };
};

async function withStrava(
  answer: (url: string, streamCalls: number) => Response,
  run: (urls: string[]) => Promise<void>,
): Promise<void> {
  const urls: string[] = [];
  const original = globalThis.fetch;
  globalThis.fetch = ((input: string | URL | Request) => {
    const url = typeof input === 'string' ? input : input instanceof URL ? input.href : input.url;
    urls.push(url);
    return Promise.resolve(answer(url, urls.filter((u) => u.includes('/streams')).length));
  }) as typeof fetch;
  try {
    await run(urls);
  } finally {
    globalThis.fetch = original;
  }
}
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status });
const SPENT_TODAY = { 'X-ReadRateLimit-Limit': '100,1000', 'X-ReadRateLimit-Usage': '4,1000' };
const untilMidnightUtc = () => Math.ceil((86_400_000 - (Date.now() % 86_400_000)) / 1000);

Deno.test('a throttled track stops the sync, keeps every listed run as owed, and is never complete', async () => {
  // The reported loss: ten tracks in, Strava throttled the rest, and 39 runs
  // stayed without a track under "complete".
  const stub = dbStub({
    rpc: (name) =>
      name === 'strava_tracks_owed'
        ? {
          data: stub.inserted.slice(10).map((r, i) => ({
            run_id: `run_${i + 11}`, strava_id: '1', activity_type: 'run', started_at: r.started_at, marked: true,
          })),
          error: null,
        }
        : undefined,
  });
  await withStrava(
    (url, n) =>
      url.includes('/streams')
        ? n <= 10 ? reply(streams()) : new Response('{}', { status: 429, headers: SPENT_TODAY })
        : reply(Array.from({ length: 49 }, (_, i) => activity({ id: i + 1 }))),
    async (urls) => {
      const r = await backfill(stub.client, 'u1', 'tok', 90);
      assertEquals(r.imported, 49);
      assertEquals(r.rate_limited, true);
      assertEquals(r.complete, false);
      assertEquals(r.resumable, true);
      assertEquals(r.tracks_owed, 39);
      assert(Math.abs(r.retry_after_s! - untilMidnightUtc()) <= 2, `${r.retry_after_s} s is the time to midnight UTC`);
      assertEquals(urls.filter((u) => u.includes('/streams')).length, 11, 'nothing is asked for after the refusal');
    },
  );
  for (const row of stub.inserted) {
    assertEquals((row.metadata as Record<string, unknown>).strava_track, 'owed', 'marked before Strava is asked');
  }
  assertEquals(stub.rpcs.filter((r) => r.name === 'settle_strava_track').length, 10);
  assertEquals(stub.integrationPatches, [{ sync_cursor: null }], 'the window is done, but the sync is not stamped');
});

Deno.test('the next sync fills owed tracks, marked or not, and then completes', async () => {
  const owed = [
    { run_id: 'a', strava_id: '11', activity_type: 'run', started_at: iso(0), marked: true },
    { run_id: 'b', strava_id: '12', activity_type: 'run', started_at: iso(0), marked: false },
    { run_id: 'c', strava_id: '13', activity_type: 'run', started_at: iso(0), marked: true },
  ];
  const stub = dbStub({ rpc: (name) => (name === 'strava_tracks_owed' ? { data: owed, error: null } : undefined) });
  await withStrava(
    (url) => url.includes('/13/streams') ? reply({}, 404) : url.includes('/streams') ? reply(streams()) : reply([]),
    async () => {
      const r = await backfill(stub.client, 'u1', 'tok', 90);
      assertEquals(r.tracks_filled, 2);
      assertEquals(r.tracks_owed, 0);
      assertEquals(r.complete, true);
    },
  );
  const settled = stub.rpcs.filter((r) => r.name === 'settle_strava_track').map((r) => r.args);
  assertEquals(settled.map((a) => [a.p_run_id, a.p_track_url]), [
    ['a', 'u1/a.json.gz'],
    ['b', 'u1/b.json.gz'],
    ['c', null],
  ]);
  assert((settled[0].p_bests as Record<string, number>).fastest_5k_s > 0, 'with the best inside the track');
});

Deno.test('a throttle while filling an owed track is reported with its wait', async () => {
  const owed = [
    { run_id: 'a', strava_id: '11', activity_type: 'run', started_at: iso(0), marked: true },
    { run_id: 'b', strava_id: '12', activity_type: 'run', started_at: iso(0), marked: true },
  ];
  const stub = dbStub({ rpc: (name) => (name === 'strava_tracks_owed' ? { data: owed, error: null } : undefined) });
  await withStrava(
    (url) => url.includes('/streams') ? new Response('{}', { status: 429, headers: SPENT_TODAY }) : reply([]),
    async (urls) => {
      const r = await backfill(stub.client, 'u1', 'tok', 90);
      assertEquals([r.rate_limited, r.complete, r.resumable], [true, false, true]);
      assertEquals([r.tracks_owed, r.tracks_filled], [2, 0]);
      assert(Math.abs(r.retry_after_s! - untilMidnightUtc()) <= 2, `${r.retry_after_s} s is the time to midnight UTC`);
      assertEquals(urls.filter((u) => u.includes('/streams')).length, 1, 'the second track is not asked for');
    },
  );
  assertEquals(stub.rpcs.filter((r) => r.name === 'settle_strava_track'), []);
});

Deno.test('a track that fails for another reason keeps the sync incomplete', async () => {
  const owed = [{ run_id: 'a', strava_id: '11', activity_type: 'run', started_at: iso(0), marked: true }];
  const stub = dbStub({ rpc: (name) => (name === 'strava_tracks_owed' ? { data: owed, error: null } : undefined) });
  await withStrava((url) => url.includes('/streams') ? reply({}, 500) : reply([]), async () => {
    const r = await backfill(stub.client, 'u1', 'tok', 90);
    assertEquals([r.complete, r.rate_limited, r.tracks_owed, r.resumable], [false, false, 1, true]);
  });
});

Deno.test('an owed-track list that cannot be read is never reported as none owed', async () => {
  const stub = dbStub({
    rpc: (name) => (name === 'strava_tracks_owed' ? { data: null, error: { message: 'unavailable' } } : undefined),
  });
  await walk(stub, [], (r) => {
    assertEquals([r.complete, r.resumable, r.tracks_owed], [false, true, 0]);
  });
  assertEquals(stub.integrationPatches, [{ sync_cursor: null }], 'the sync is not stamped as finished');
});

Deno.test('a sync out of time stops asking Strava and leaves a resume point', async () => {
  const stub = dbStub();
  let t = Date.now();
  await withStrava(
    (url) => {
      if (url.includes('/streams')) {
        t += 30_000;
        return reply(streams());
      }
      return reply(Array.from({ length: 50 }, (_, i) => activity({ id: i + 1 })));
    },
    async (urls) => {
      const r = await backfill(stub.client, 'u1', 'tok', 90, undefined, () => t);
      assertEquals(urls.filter((u) => u.includes('/streams')).length, 4);
      assertEquals(r.imported, 50, 'the page already listed is still imported');
      assertEquals([r.complete, r.resumable, r.rate_limited], [false, true, false]);
    },
  );
  assert(typeof stub.integrationPatches[0].sync_cursor === 'string');
});

Deno.test('a run is never open to more people here than on Strava', async () => {
  const cases: Array<[string, Partial<FakeActivity>, [boolean, boolean]]> = [
    ['public', { visibility: 'everyone' }, [true, false]],
    ['public', { visibility: 'only_me', private: true }, [false, false]],
    ['public', { visibility: undefined, private: true }, [false, false]],
    ['public', { visibility: 'followers_only' }, [false, true]],
    ['public', { visibility: undefined, private: false }, [false, true]],
    ['public', { visibility: undefined, private: undefined }, [false, false]],
    ['public', { visibility: 'a_new_value' }, [false, false]],
    ['followers', { visibility: 'everyone' }, [false, true]],
    ['followers', { visibility: 'only_me' }, [false, false]],
    ['private', { visibility: 'everyone' }, [false, false]],
    ['private', { visibility: 'followers_only' }, [false, false]],
  ];
  for (const [pref, over, want] of cases) {
    const stub = dbStub({ prefs: { privacy_default: pref } });
    await walk(stub, [activity({ id: 1, ...over })], () => {});
    assertEquals([stub.inserted[0].is_public, stub.inserted[0].followers_only], want, `${pref} ${JSON.stringify(over)}`);
  }
});

Deno.test('a sync records the Strava audience of a held run that has none, and only of that one', async () => {
  const stub = dbStub({
    existingRuns: [
      { id: 'x', started_at: null, distance_m: 5000, external_id: 'strava:7', is_public: false, followers_only: false },
      { id: 'y', started_at: null, distance_m: 5000, external_id: 'strava:8', is_public: false, followers_only: false, strava_audience: 'followers' },
      { id: 'z', started_at: null, distance_m: 5000, external_id: 'strava:9', is_public: true, followers_only: false },
      { id: 'w', started_at: null, distance_m: 5000, external_id: 'strava:10', is_public: false, followers_only: false },
    ],
    heldRun: { id: 'x', is_public: false, followers_only: false, updated_at: 't0', metadata: { strava_id: '7', title: 'Long run' } },
  });
  await walk(stub, [
    activity({ id: 7 }),
    activity({ id: 8 }),
    activity({ id: 9, visibility: 'only_me', private: true }),
    activity({ id: 10, visibility: undefined }),
  ], (r) => {
    assertEquals([r.skipped, r.imported, r.wider_than_strava], [4, 0, 1]);
  });
  assertEquals(stub.heldReads.count, 1, 'a recorded audience, a wider run and an unstated audience cost no read');
  assertEquals(stub.runPatches, [{ metadata: { strava_id: '7', title: 'Long run', strava_audience: 'everyone' } }]);
});

Deno.test('a run already public here that Strava calls private is counted and left alone', async () => {
  const stub = dbStub({
    existingRuns: [
      { id: 'x', started_at: null, distance_m: 5000, external_id: 'strava:7', is_public: true, followers_only: false },
      { id: 'y', started_at: null, distance_m: 5000, external_id: 'strava:8', is_public: false, followers_only: false },
    ],
  });
  await walk(stub, [
    activity({ id: 7, visibility: 'only_me', private: true }),
    activity({ id: 8, visibility: 'only_me', private: true }),
  ], (r) => {
    assertEquals(r.skipped, 2, 'an archive import is known by its external_id');
    assertEquals(r.wider_than_strava, 1);
  });
  assertEquals(stub.inserted.length, 0);
});

Deno.test('each shoe is looked up once, and a run here without one is linked', async () => {
  const known = new Set<string>();
  const stub = dbStub({
    existingRuns: [
      { id: 'old', started_at: null, distance_m: 5000, external_id: 'strava:9', run_gear: [] },
      { id: 'has', started_at: null, distance_m: 5000, external_id: 'strava:10', run_gear: [{ gear_id: 'z' }] },
    ],
    rpc: (name, args) => {
      if (name !== 'link_strava_gear') return undefined;
      if (args.p_name) known.add(String(args.p_strava_gear_id));
      return { data: known.has(String(args.p_strava_gear_id)), error: null };
    },
  });
  await withStrava(
    (url) =>
      url.includes('/gear/') ? reply({ name: 'Daily', brand_name: 'Brand', model_name: 'One', retired: false })
        : url.includes('/streams') ? reply({}, 404)
        : reply([
          activity({ id: 1, gear_id: 'g5' }),
          activity({ id: 2, gear_id: 'g5' }),
          activity({ id: 3, gear_id: 'b5' }),
          activity({ id: 9, gear_id: 'g5' }),
          activity({ id: 10, gear_id: 'g5' }),
        ]),
    async (urls) => {
      await backfill(stub.client, 'u1', 'tok', 90, { client: stub.client, callerId: 'u1' });
      assertEquals(urls.filter((u) => u.includes('/gear/')).length, 1);
    },
  );
  const linked = stub.rpcs.filter((r) => r.name === 'link_strava_gear').map((r) => r.args.p_run_id);
  assertEquals(linked, ['run_1', 'run_1', 'run_2', 'old']);
});

Deno.test('a throttled shoe lookup carries its wait too', async () => {
  const stub = dbStub({
    rpc: (name) => name === 'link_strava_gear' ? { data: false, error: null } : undefined,
  });
  await withStrava(
    (url) =>
      url.includes('/gear/') ? new Response('{}', { status: 429, headers: SPENT_TODAY })
        : url.includes('/streams') ? reply({}, 404)
        : reply([activity({ id: 1, gear_id: 'g5' })]),
    async () => {
      const r = await backfill(stub.client, 'u1', 'tok', 90, { client: stub.client, callerId: 'u1' });
      assertEquals(r.rate_limited, true);
      assert(Math.abs(r.retry_after_s! - untilMidnightUtc()) <= 2, `${r.retry_after_s}`);
    },
  );
});

Deno.test('a run in Recently deleted is counted as skipped, and the sync still finishes', async () => {
  const stub = dbStub({ notKept: (row) => row.external_id === 'strava:1' });
  await withStrava(
    (url) => url.includes('/streams') ? reply({}, 404) : reply([activity({ id: 1 }), activity({ id: 2 })]),
    async () => {
      const res = await backfill(stub.client, 'u1', 'tok', 90, { client: stub.client, callerId: 'u1' });
      assertEquals([res.imported, res.skipped, res.failed, res.complete], [1, 1, 0, true]);
    },
  );
});
