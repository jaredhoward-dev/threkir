/// The segment-match handler and its scoring pass, driven against a fake
/// service client (decisions § 2392). No stack, no network: the track is a
/// gzipped fixture served by the fake Storage, so the canonical matcher bundle
/// really runs and its result is what reaches `record_segment_match`.
///
/// Run with `cd apps/backend && deno test --allow-read --allow-env
/// supabase/functions/segment-match/handler.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { makeSegmentMatchHandler } from './handler.ts';
import { BACKFILL_BATCH, type RunResult, scoreRun, scoreRunCoverage } from './lib.ts';

const KEY = 'sb_secret_worker_key';
const RUN = '5b000000-0000-4000-8000-000000000001';
const OWNER = '5a000000-0000-4000-8000-0000000000a1';
const SEG = '5a5a0000-0000-4000-8000-0000000000d1';
const COURSE = '5a5a0000-0000-4000-8000-0000000000d2';
const TRACK_URL = `${OWNER}/${RUN}.json.gz`;

type Res = { data: unknown; error: { code: string } | null };

async function gzip(value: unknown): Promise<Blob> {
  const stream = new Blob([JSON.stringify(value)]).stream().pipeThrough(new CompressionStream('gzip'));
  return await new Response(stream).blob();
}

/// A straight run north along -77.5 from 37.5, one fix every 5 s and 11 m.
function track(): unknown[] {
  const t0 = Date.parse('2026-09-01T09:00:00Z');
  const out = [];
  for (let i = 0; i <= 60; i++) {
    out.push({ lat: 37.5 + i * 0.0001, lng: -77.5, ts: new Date(t0 + i * 5000).toISOString() });
  }
  return out;
}

function fakeClient(opts: {
  rpcs?: Record<string, Res | ((args: Record<string, unknown>) => Res)>;
  objects?: Record<string, Blob>;
  checkpoints?: Res;
  /// The `runs` row the physics check reads; a run by default.
  run?: Res;
}) {
  const calls: { name: string; args: Record<string, unknown> }[] = [];
  const inLists: unknown[] = [];
  const client = {
    rpc(name: string, args: Record<string, unknown>) {
      calls.push({ name, args });
      const r = opts.rpcs?.[name];
      const res = typeof r === 'function' ? r(args) : r;
      // A run holds no effort unless a test says so (decisions § 2944).
      if (!res && name === 'global_segments_held_by_run') return Promise.resolve({ data: [], error: null });
      // Nor does it link a route (decisions § 3011).
      if (!res && name === 'route_coverage_run_source') return Promise.resolve({ data: [], error: null });
      if (!res && name === 'clear_unseen_route_coverage') return Promise.resolve({ data: true, error: null });
      return Promise.resolve(res ?? { data: null, error: { code: 'unscripted' } });
    },
    storage: {
      from(_bucket: string) {
        return {
          download(path: string) {
            const blob = opts.objects?.[path];
            return Promise.resolve(blob ? { data: blob, error: null } : { data: null, error: { message: 'not found' } });
          },
        };
      },
    },
    from(_table: string) {
      const builder = {
        select() {
          return builder;
        },
        in(_col: string, ids: unknown) {
          inLists.push(ids);
          return Promise.resolve(opts.checkpoints ?? { data: [], error: null });
        },
        eq() {
          return builder;
        },
        maybeSingle() {
          return Promise.resolve(opts.run ?? { data: { activity_type: 'run' }, error: null });
        },
      };
      return builder;
    },
  };
  return { calls, inLists, client: client as unknown as DbClient };
}

function request(body: unknown, headers: Record<string, string> = { apikey: KEY }, method = 'POST'): Request {
  return new Request('http://localhost/segment-match', {
    method,
    headers: { 'content-type': 'application/json', ...headers },
    body: method === 'POST' ? JSON.stringify(body) : undefined,
  });
}

function handlerWith(
  client: DbClient,
  score?: (c: DbClient, id: string) => Promise<RunResult>,
  coverage?: (c: DbClient, id: string) => Promise<{ outcome: 'recorded' | 'unlinked' | 'missing' | 'stale' }>,
) {
  return makeSegmentMatchHandler({
    getEnv: (n) => (n === 'SUPABASE_SECRET_KEYS' ? JSON.stringify({ default: KEY }) : undefined),
    serviceClient: () => client,
    scoreRun: score,
    scoreRunCoverage: coverage,
  });
}

const SOURCE: Res = {
  data: [{ user_id: OWNER, track_url: TRACK_URL, track_version: 'v1', metadata: {} }],
  error: null,
};

const NEAR_SEGMENTS: Res = {
  data: [
    { id: SEG, waypoints: [{ lat: 37.501, lng: -77.5 }, { lat: 37.505, lng: -77.5 }], distance_m: 445 },
    { id: COURSE, waypoints: [{ lat: 37.501, lng: -77.5 }, { lat: 37.505, lng: -77.5 }], distance_m: 445 },
  ],
  error: null,
};

Deno.test('a full pass times the run with the matcher and records it for the bytes read', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
    // The course has a checkpoint 900 m east of the line: the run misses it.
    checkpoints: { data: [{ global_segment_id: COURSE, checkpoints: [{ lat: 37.503, lng: -77.49 }] }], error: null },
  });
  const result = await scoreRun(fake.client, RUN);
  assertEquals(result, { outcome: 'recorded', matched: 1 });

  const bbox = fake.calls.find((c) => c.name === 'global_segments_in_bbox')!.args;
  assertEquals([bbox.p_min_lat, bbox.p_max_lat, bbox.p_min_lng, bbox.p_max_lng], [37.5, 37.506, -77.5, -77.5]);
  assertEquals(fake.inLists, [[SEG, COURSE]]);

  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  assertEquals(rec.p_track_version, 'v1');
  assertEquals(rec.p_candidates, [SEG, COURSE]);
  const efforts = rec.p_efforts as {
    global_segment_id: string;
    time_seconds: number;
    started_at: string;
    matched_by: string;
  }[];
  assertEquals(efforts.length, 1);
  assertEquals(efforts[0].global_segment_id, SEG);
  assertEquals(efforts[0].matched_by, 'zone');
  // 445 m at 11.1 m per 5 s, from the 37.501 crossing at 09:00:50.
  assert(Math.abs(efforts[0].time_seconds - 200) < 1, `time ${efforts[0].time_seconds}`);
  assert(efforts[0].started_at.startsWith('2026-09-01T09:00:5'), efforts[0].started_at);
});

Deno.test('a segment with lines is timed by its crossings, off-track fixes excluded (decisions § 2402)', async () => {
  const gated = {
    id: SEG,
    waypoints: [{ lat: 37.501, lng: -77.5 }, { lat: 37.505, lng: -77.5 }],
    distance_m: 445,
    start_gate_lat: 37.501,
    start_gate_lng: -77.5,
    start_gate_bearing_deg: 0,
    start_gate_half_width_m: 15,
    end_gate_lat: 37.505,
    end_gate_lng: -77.5,
    end_gate_bearing_deg: 0,
    end_gate_half_width_m: 15,
  };
  // An off-track fix 300 m east mid-segment: read, it would add ~600 m and
  // break the length guard.
  const points = track() as Record<string, unknown>[];
  points.splice(30, 0, { lat: 37.503, lng: -77.4966, ts: '2026-09-01T09:02:27Z', offTrack: true });
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: { data: [gated], error: null },
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(points) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 1 });
  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  const [effort] = rec.p_efforts as { time_seconds: number; matched_by: string }[];
  assertEquals(effort.matched_by, 'gate');
  // Lines at 37.501 and 37.505, crossed 40 fixes (200 s) apart.
  assert(Math.abs(effort.time_seconds - 200) < 0.01, `time ${effort.time_seconds}`);
});

Deno.test('a segment the run holds an effort on is judged even when its line moved out of the pad (decisions § 2944)', async () => {
  // The stored effort was timed on this segment's old line; an OpenStreetMap
  // fix moved it ~1.1 km east, so the bbox lookup no longer finds it. The held
  // read does, the matcher times nothing on it, and record_segment_match is
  // told it was a candidate with no effort, which is what removes the row.
  const MOVED = '5a5a0000-0000-4000-8000-0000000000d3';
  const moved = { id: MOVED, waypoints: [{ lat: 37.501, lng: -77.4875 }, { lat: 37.505, lng: -77.4875 }], distance_m: 445 };
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: ONE_SEGMENT_NEAR,
      global_segments_held_by_run: (args) => {
        assertEquals(args, { p_run_id: RUN });
        // The near segment is held too: it must be scored once, not twice.
        return { data: [moved, (ONE_SEGMENT_NEAR.data as unknown[])[0]], error: null };
      },
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 1 });
  assertEquals(fake.inLists, [[SEG, MOVED]]);
  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  assertEquals(rec.p_candidates, [SEG, MOVED]);
  assertEquals((rec.p_efforts as { global_segment_id: string }[]).map((e) => e.global_segment_id), [SEG]);
});

Deno.test('a failed held-segment read is transient and writes nothing (decisions § 2944)', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: ONE_SEGMENT_NEAR,
      global_segments_held_by_run: { data: null, error: { code: '57014' } },
      record_segment_match: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  let threw = false;
  try {
    await scoreRun(fake.client, RUN);
  } catch (e) {
    threw = true;
    assertEquals((e as Error).message, 'held segment read failed (57014)');
  }
  assert(threw, 'a pass without the held segments must not write');
  assertEquals(fake.calls.some((c) => c.name === 'record_segment_match'), false);
  const res = await handlerWith(fake.client)(request({ run_id: RUN }));
  assertEquals([res.status, await res.json()], [500, { error: 'pass_failed' }], 'a failed read is retried');
});

const ONE_SEGMENT_NEAR: Res = {
  data: [{ id: SEG, waypoints: [{ lat: 37.501, lng: -77.5 }, { lat: 37.505, lng: -77.5 }], distance_m: 445 }],
  error: null,
};

/// A drive north along -77.5 from 37.5: one fix every 2.5 s and 55.6 m, 22 m/s.
function driveTrack(): unknown[] {
  const t0 = Date.parse('2026-09-01T09:00:00Z');
  const out = [];
  for (let i = 0; i <= 16; i++) {
    out.push({ lat: 37.5 + i * 0.0005, lng: -77.5, ts: new Date(t0 + i * 2500).toISOString() });
  }
  return out;
}

const ONE_SEGMENT: Res = {
  data: [{ id: SEG, waypoints: [{ lat: 37.501, lng: -77.5 }, { lat: 37.505, lng: -77.5 }], distance_m: 445 }],
  error: null,
};

Deno.test('the physics check refuses a run timed at 22 m/s, and the write removes any effort stored for it (#1455)', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: ONE_SEGMENT,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(driveTrack()) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 0 });
  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  // Still a candidate, so record_segment_match drops a stored effort on it.
  assertEquals(rec.p_candidates, [SEG]);
  assertEquals(rec.p_efforts, []);
});

Deno.test('the same 22 m/s on a ride is under the ride ceiling and recorded', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: ONE_SEGMENT,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(driveTrack()) },
    run: { data: { activity_type: 'cycle' }, error: null },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 1 });
  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  assertEquals(rec.p_activity_type, 'cycle', 'the write is told the type the physics check read');
});

Deno.test('every write of a pass that follows from the activity type names the one it read (decisions § 3381)', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: 'recorded', error: null },
      review_run_signal_quality: { data: 'none', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
    run: { data: { activity_type: 'hike' }, error: null },
  });
  const realInfo = console.info;
  console.info = () => {};
  try {
    await scoreRun(fake.client, RUN, { 1: ['fabricated_shape'] });
  } finally {
    console.info = realInfo;
  }
  const writes = fake.calls.filter((c) => /^(record_|review_)/.test(c.name));
  assertEquals(writes.map((c) => [c.name, c.args.p_activity_type]), [
    ['record_segment_match', 'hike'],
    ['record_park_course_attempts', 'hike'],
    ['record_run_signal_quality', 'hike'],
    ['review_run_signal_quality', 'hike'],
  ]);
});

Deno.test('a pass near no segment reads no activity type and names none (decisions § 3381)', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: { data: [], error: null },
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 0 });
  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  assertEquals(rec.p_activity_type, undefined);
});

Deno.test('one mocked fix inside the effort refuses it, and the write removes any effort stored for it (#1455)', async () => {
  const points = track() as Record<string, unknown>[];
  // 09:02:30, between the 37.501 and 37.505 crossings.
  points[30] = { ...points[30], mocked: true };
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: ONE_SEGMENT,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(points) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 0 });
  const rec = fake.calls.find((c) => c.name === 'record_segment_match')!.args;
  assertEquals(rec.p_candidates, [SEG]);
  assertEquals(rec.p_efforts, []);
});

Deno.test('a mocked fix outside the effort leaves it recorded', async () => {
  const points = track() as Record<string, unknown>[];
  // 09:05:00, the last fix, well past the 37.505 crossing and the fix after it.
  points[60] = { ...points[60], mocked: true };
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: ONE_SEGMENT,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(points) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 1 });
});

Deno.test('a failed activity read writes nothing and fails the pass', async () => {
  const fake = fakeClient({
    rpcs: { segment_match_run_source: SOURCE, global_segments_in_bbox: ONE_SEGMENT },
    objects: { [TRACK_URL]: await gzip(driveTrack()) },
    run: { data: null, error: { code: '57014' } },
  });
  let threw = false;
  try {
    await scoreRun(fake.client, RUN);
  } catch {
    threw = true;
  }
  assert(threw, 'without the activity the physics check cannot run, so the pass is retried');
  assert(!fake.calls.some((c) => c.name === 'record_segment_match'), 'nothing may be written');
});

Deno.test('a failed checkpoint read scores nothing and fails the pass', async () => {
  const fake = fakeClient({
    rpcs: { segment_match_run_source: SOURCE, global_segments_in_bbox: NEAR_SEGMENTS },
    objects: { [TRACK_URL]: await gzip(track()) },
    checkpoints: { data: null, error: { code: '57014' } },
  });
  let threw = false;
  try {
    await scoreRun(fake.client, RUN);
  } catch {
    threw = true;
  }
  assert(threw, 'a checkpoint read failure must throw (500, retried), never score without the rule');
  assert(!fake.calls.some((c) => c.name === 'record_segment_match'), 'nothing may be written');
});

Deno.test('every pass replaces the run\'s park course attempts after its efforts, and a failed write keeps the efforts', async () => {
  const ok = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals((await scoreRun(ok.client, RUN)).outcome, 'recorded');
  const att = ok.calls.find((c) => c.name === 'record_park_course_attempts')!.args;
  // Circle-matched candidates have no start box, so the run set out on none:
  // the write still goes, empty, so an attempt the run no longer has is gone.
  assertEquals(att, { p_run_id: RUN, p_track_version: 'v1', p_matcher_version: 4, p_attempts: [], p_activity_type: 'run' });

  const failing = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: null, error: { code: '23514' } },
      record_run_signal_quality: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  // The efforts are committed before the attempts, which only explain a
  // missing time: a failed attempts write is logged, never a failed pass, so
  // it cannot fail the job or stall a backfill batch on that run.
  const logged: unknown[][] = [];
  const realError = console.error;
  console.error = (...args: unknown[]) => logged.push(args);
  try {
    const result = await scoreRun(failing.client, RUN);
    const written = failing.calls.find((c) => c.name === 'record_segment_match')!.args.p_efforts as unknown[];
    assert(written.length > 0, 'the efforts were written');
    assertEquals(result, { outcome: 'recorded', matched: written.length });
  } finally {
    console.error = realError;
  }
  assertEquals(logged.length, 1);
  assert(String(logged[0][1]).includes('23514'), `logged ${JSON.stringify(logged)}`);

  const stale = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'stale', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals((await scoreRun(stale.client, RUN)).outcome, 'stale');
});

Deno.test('outcomes that leave nothing to score are final, and stale bytes retry', async () => {
  const missing = fakeClient({ rpcs: { segment_match_run_source: { data: [], error: null } } });
  assertEquals((await scoreRun(missing.client, RUN)).outcome, 'missing');

  const noUpload = fakeClient({
    rpcs: { segment_match_run_source: { data: [{ ...(SOURCE.data as object[])[0], track_version: null }], error: null } },
  });
  assertEquals((await scoreRun(noUpload.client, RUN)).outcome, 'track_not_uploaded');

  const notGzip = fakeClient({
    rpcs: { segment_match_run_source: SOURCE },
    objects: { [TRACK_URL]: new Blob(['not gzip']) },
  });
  assertEquals((await scoreRun(notGzip.client, RUN)).outcome, 'unreadable');

  const stale = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: { data: [], error: null },
      record_segment_match: { data: 'stale', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals((await scoreRun(stale.client, RUN)).outcome, 'stale');
  const res = await handlerWith(stale.client)(request({ run_id: RUN }));
  assertEquals(res.status, 503, 'stale bytes must defer the job');
  const ok = await handlerWith(missing.client)(request({ run_id: RUN }));
  assertEquals([ok.status, await ok.json()], [200, { outcome: 'missing', matched: 0 }]);
});

Deno.test('gates: method, server key, payload', async () => {
  const fake = fakeClient({
    rpcs: { check_rate_limit: { data: [{ allowed: true, retry_after_seconds: 0 }], error: null } },
  });
  const handler = handlerWith(fake.client, () => Promise.resolve({ outcome: 'recorded', matched: 0 }));
  assertEquals((await handler(request(null, { apikey: KEY }, 'GET'))).status, 405);
  assertEquals((await handler(request({ run_id: RUN }, {}))).status, 403);
  assertEquals((await handler(request({ run_id: RUN }, { apikey: 'sb_publishable_x' }))).status, 403);
  assertEquals(
    fake.calls.filter((c) => c.name === 'check_rate_limit').length,
    1,
    'the limiter is spent on the wrong key only, never on a missing one',
  );
  assertEquals((await handler(request({ run_id: 'x' }))).status, 400);
  assertEquals((await handler(request({ run_id: RUN }))).status, 200);

  const unconfigured = makeSegmentMatchHandler({ getEnv: () => undefined, serviceClient: () => fake.client });
  assertEquals((await unconfigured(request({ run_id: RUN }))).status, 503);
});

Deno.test('a full backfill batch scores each run and queues the next from its last id', async () => {
  const ids = Array.from({ length: BACKFILL_BATCH }, (_, i) => `5b000000-0000-4000-8000-${String(i).padStart(12, '0')}`);
  const fake = fakeClient({
    rpcs: {
      segment_backfill_runs: { data: ids.map((run_id) => ({ run_id })), error: null },
      enqueue_segment_backfill: { data: 77, error: null },
    },
  });
  const scored: string[] = [];
  const handler = handlerWith(fake.client, (_c, id) => {
    scored.push(id);
    return Promise.resolve({ outcome: 'recorded', matched: 1 });
  });
  const res = await handler(request({ segment_id: SEG }));
  assertEquals([res.status, await res.json()], [200, { scored: BACKFILL_BATCH, matched: BACKFILL_BATCH, next_job: 77 }]);
  assertEquals(scored, ids);
  assertEquals(fake.calls.find((c) => c.name === 'enqueue_segment_backfill')!.args, {
    p_segment_id: SEG,
    p_after_run_id: ids[ids.length - 1],
  });
});

Deno.test('a short batch ends the walk, and a failed run reruns the batch', async () => {
  const short = fakeClient({ rpcs: { segment_backfill_runs: { data: [{ run_id: RUN }], error: null } } });
  const res = await handlerWith(short.client, () => Promise.resolve({ outcome: 'stale', matched: 0 }))(
    request({ segment_id: SEG, after_run_id: RUN }),
  );
  assertEquals([res.status, await res.json()], [200, { scored: 1, matched: 0, next_job: null }]);
  assert(!short.calls.some((c) => c.name === 'enqueue_segment_backfill'));
  assertEquals(short.calls[0].args.p_after_run_id, RUN);

  const failing = await handlerWith(short.client, () => Promise.reject(new Error('down')))(
    request({ segment_id: SEG }),
  );
  assertEquals(failing.status, 500);
});

Deno.test('the checkpoint read is chunked at the in-filter bound', async () => {
  const many = Array.from({ length: 250 }, (_, i) => ({
    id: `5a5a0000-0000-4000-8000-${String(i).padStart(12, '0')}`,
    waypoints: [{ lat: 10, lng: 10 }, { lat: 10.001, lng: 10 }],
    distance_m: 111,
  }));
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: { data: many, error: null },
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  await scoreRun(fake.client, RUN);
  assertEquals(fake.inLists.map((l) => (l as string[]).length), [100, 100, 50]);
});

Deno.test('a pass near a segment records its signal-quality findings for the bytes read', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: {
        data: [{ user_id: OWNER, track_url: TRACK_URL, track_version: 'v1', metadata: { activity_type: 'run', steps: 100 } }],
        error: null,
      },
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const realInfo = console.info;
  console.info = () => {};
  try {
    assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 2 });
  } finally {
    console.info = realInfo;
  }
  const sq = fake.calls.find((c) => c.name === 'record_run_signal_quality')!.args;
  assertEquals(sq.p_run_id, RUN);
  assertEquals(sq.p_track_version, 'v1');
  assertEquals(sq.p_detector_version, 1);
  const findings = sq.p_findings as { cadence: { spm: number; source: string; checked: boolean } };
  // 100 steps over the fixture's 300 s.
  assertEquals(findings.cadence, { ...findings.cadence, spm: 20, source: 'steps', checked: true });
  // The fixture's 2.2 m/s is below the cadence check's speed, so no flag for
  // it; its invented 5 s fixes on a ruler-straight line trip the two shape
  // flags; version 1 sends neither to review, so nothing changes the efforts
  // written above.
  assertEquals(sq.p_flags, ['fabricated_shape']);
});

Deno.test('a failed signal-quality write is logged and never fails the pass', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: null, error: { code: '42501' } },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const logged: unknown[][] = [];
  const realError = console.error;
  const realInfo = console.info;
  console.error = (...args: unknown[]) => logged.push(args);
  console.info = () => {};
  try {
    const result = await scoreRun(fake.client, RUN);
    assertEquals(result.outcome, 'recorded');
    assert(result.matched > 0);
  } finally {
    console.error = realError;
    console.info = realInfo;
  }
  assertEquals(logged.length, 1);
  assert(String(logged[0][1]).includes('42501'), `logged ${JSON.stringify(logged)}`);
});

Deno.test('no review is asked for while the detector version sends no flag to review', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const realInfo = console.info;
  console.info = () => {};
  try {
    // The shipped table: version 1 is untuned and names no flag.
    await scoreRun(fake.client, RUN);
  } finally {
    console.info = realInfo;
  }
  assert(fake.calls.some((c) => c.name === 'record_run_signal_quality'));
  assert(!fake.calls.some((c) => c.name === 'review_run_signal_quality'));
});

Deno.test('a flag the version sends to review asks the database to hold the run, for the bytes read', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: 'recorded', error: null },
      review_run_signal_quality: { data: 'held', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const realInfo = console.info;
  console.info = () => {};
  try {
    assertEquals(await scoreRun(fake.client, RUN, { 1: ['fabricated_shape', 'weak_gnss'] }), { outcome: 'recorded', matched: 2 });
  } finally {
    console.info = realInfo;
  }
  const names = fake.calls.map((c) => c.name);
  assert(names.indexOf('review_run_signal_quality') > names.indexOf('record_run_signal_quality'));
  const args = fake.calls.find((c) => c.name === 'review_run_signal_quality')!.args;
  // Only the flags this run carries, narrowed to the version's set.
  assertEquals(args, { p_run_id: RUN, p_track_version: 'v1', p_detector_version: 1, p_review_flags: ['fabricated_shape'], p_activity_type: 'run' });
});

Deno.test('a stale signal-quality write asks for no review', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: 'stale', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const realInfo = console.info;
  console.info = () => {};
  try {
    assertEquals(await scoreRun(fake.client, RUN, { 1: ['fabricated_shape'] }), { outcome: 'recorded', matched: 2 });
  } finally {
    console.info = realInfo;
  }
  assert(fake.calls.some((c) => c.name === 'record_run_signal_quality'));
  assert(!fake.calls.some((c) => c.name === 'review_run_signal_quality'));
});

Deno.test('a failed review is logged and never fails the pass', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: NEAR_SEGMENTS,
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
      record_run_signal_quality: { data: 'recorded', error: null },
      review_run_signal_quality: { data: null, error: { code: '40P01' } },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const logged: unknown[][] = [];
  const realError = console.error;
  const realInfo = console.info;
  console.error = (...args: unknown[]) => logged.push(args);
  console.info = () => {};
  try {
    const result = await scoreRun(fake.client, RUN, { 1: ['fabricated_shape'] });
    assertEquals(result.outcome, 'recorded');
    assert(result.matched > 0);
  } finally {
    console.error = realError;
    console.info = realInfo;
  }
  assertEquals(logged.length, 1);
  assert(String(logged[0][0]).includes('review not applied'), `logged ${JSON.stringify(logged)}`);
  assert(String(logged[0][1]).includes('40P01'), `logged ${JSON.stringify(logged)}`);
});

Deno.test('a pass with no candidate segment records no signal-quality row', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      global_segments_in_bbox: { data: [], error: null },
      record_segment_match: { data: 'recorded', error: null },
      record_park_course_attempts: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRun(fake.client, RUN), { outcome: 'recorded', matched: 0 });
  assert(!fake.calls.some((c) => c.name === 'record_run_signal_quality'));
});

// ─────────────────────────── the linked route (decisions § 3011) ───────────────────────────

const ROUTE = '5c000000-0000-4000-8000-0000000000e1';
const SLICE_A = '5c5c0000-0000-4000-8000-0000000000f1';
const SLICE_B = '5c5c0000-0000-4000-8000-0000000000f2';

/// A route north along -77.5 from 37.5 for `toLat`, with two 200 m segments:
/// one inside the first 667 m the run covers, one from 500 m to 700 m.
function routeSource(toLat: number): Res {
  return {
    data: [{
      route_id: ROUTE,
      waypoints: [{ lat: 37.5, lng: -77.5 }, { lat: toLat, lng: -77.5 }],
      line_md5: 'line-1',
      segments: [
        { id: SLICE_A, start_distance_m: 100, end_distance_m: 300 },
        { id: SLICE_B, start_distance_m: '500', end_distance_m: '700' },
      ],
    }],
    error: null,
  };
}

Deno.test('a run that covers its linked route is an attempt, and its segments are timed by position', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      route_coverage_run_source: routeSource(37.506),
      record_route_coverage: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRunCoverage(fake.client, RUN), { outcome: 'recorded' });
  assert(!fake.calls.some((c) => c.name === 'record_segment_match'), 'the catalogue efforts are not touched');

  const rec = fake.calls.find((c) => c.name === 'record_route_coverage')!.args;
  assertEquals([rec.p_run_id, rec.p_track_version, rec.p_route_id, rec.p_line_md5], [RUN, 'v1', ROUTE, 'line-1']);
  assertEquals([rec.p_measure_version, rec.p_is_attempt, rec.p_reversed], [1, true, false]);
  assert(Math.abs((rec.p_route_m as number) - 667) < 1, `route ${rec.p_route_m}`);
  assert((rec.p_covered_m as number) > 650, `covered ${rec.p_covered_m}`);
  assertEquals(rec.p_segments, [SLICE_A, SLICE_B]);
  const efforts = rec.p_efforts as { segment_id: string; time_seconds: number; started_at: string }[];
  // The run stops at 667 m, 33 m short of the second segment's end.
  assertEquals(efforts.map((e) => e.segment_id), [SLICE_A]);
  // 200 m at 11.1 m per 5 s, from the 100 m mark at 09:00:45.
  assert(Math.abs(efforts[0].time_seconds - 90) < 1, `time ${efforts[0].time_seconds}`);
  assert(efforts[0].started_at.startsWith('2026-09-01T09:00:4'), efforts[0].started_at);
});

Deno.test('on a line that starts part of the way along its route, segments are read from where it starts', async () => {
  // The same 667 m of ground, as someone else's route whose first 400 m its
  // owner hides: the segments are measured along the whole route.
  const source = routeSource(37.506);
  const row = (source.data as Record<string, unknown>[])[0];
  row.line_start_m = 400;
  row.segments = [
    { id: SLICE_A, start_distance_m: 300, end_distance_m: 600 },
    { id: SLICE_B, start_distance_m: 500, end_distance_m: 700 },
  ];
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      route_coverage_run_source: source,
      record_route_coverage: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  await scoreRunCoverage(fake.client, RUN);
  const rec = fake.calls.find((c) => c.name === 'record_route_coverage')!.args;
  assertEquals(rec.p_segments, [SLICE_A, SLICE_B], 'a time held on the hidden one is still removed');
  const efforts = rec.p_efforts as { segment_id: string; time_seconds: number; started_at: string }[];
  assertEquals(efforts.map((e) => e.segment_id), [SLICE_B]);
  // From 100 m into the line the run follows, as in the first case.
  assert(efforts[0].started_at.startsWith('2026-09-01T09:00:4'), efforts[0].started_at);
});

Deno.test('a run that stops a third of the way along is scored and is no attempt', async () => {
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      route_coverage_run_source: routeSource(37.518),
      record_route_coverage: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRunCoverage(fake.client, RUN), { outcome: 'recorded' });
  const rec = fake.calls.find((c) => c.name === 'record_route_coverage')!.args;
  assertEquals(rec.p_is_attempt, false);
  assert(Math.abs((rec.p_covered_m as number) / (rec.p_route_m as number) - 1 / 3) < 0.02);
});

Deno.test('a route with no line to follow clears the score rather than guessing one', async () => {
  const source = routeSource(37.506);
  (source.data as { waypoints: unknown }[])[0].waypoints = [{ lat: 37.5, lng: -77.5 }];
  const fake = fakeClient({
    rpcs: {
      segment_match_run_source: SOURCE,
      route_coverage_run_source: source,
      record_route_coverage: { data: 'recorded', error: null },
    },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  await scoreRunCoverage(fake.client, RUN);
  const rec = fake.calls.find((c) => c.name === 'record_route_coverage')!.args;
  assertEquals(['p_route_m' in rec, 'p_covered_m' in rec, 'p_is_attempt' in rec, rec.p_efforts], [false, false, false, []]);
});

Deno.test('the track pass scores the linked route after the catalogue, and its failure reruns the pass', async () => {
  const rpcs = {
    segment_match_run_source: SOURCE,
    global_segments_in_bbox: { data: [], error: null },
    record_segment_match: { data: 'recorded', error: null },
    record_park_course_attempts: { data: 'recorded', error: null },
    route_coverage_run_source: routeSource(37.506),
  };
  const ok = fakeClient({
    rpcs: { ...rpcs, record_route_coverage: { data: 'recorded', error: null } },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRun(ok.client, RUN), { outcome: 'recorded', matched: 0 });
  const order = ok.calls.map((c) => c.name);
  assert(order.indexOf('record_route_coverage') > order.indexOf('record_segment_match'));

  const stale = fakeClient({
    rpcs: { ...rpcs, record_route_coverage: { data: 'stale', error: null } },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRun(stale.client, RUN), { outcome: 'stale', matched: 0 });

  const failing = fakeClient({
    rpcs: { ...rpcs, record_route_coverage: { data: null, error: { code: '57014' } } },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  const res = await handlerWith(failing.client)(request({ run_id: RUN }));
  assertEquals(res.status, 500);
  assert(failing.calls.some((c) => c.name === 'record_segment_match'), 'the catalogue efforts were written first');
});

Deno.test('a run with no link, no track or no row leaves nothing to score', async () => {
  const unlinked = fakeClient({
    rpcs: { segment_match_run_source: SOURCE },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRunCoverage(unlinked.client, RUN), { outcome: 'unlinked' });
  assert(!unlinked.calls.some((c) => c.name === 'record_route_coverage'));
  assertEquals(
    unlinked.calls.find((c) => c.name === 'clear_unseen_route_coverage')?.args,
    { p_run_id: RUN },
    'what was written for a route the runner can no longer see is removed',
  );

  const seenAgain = fakeClient({
    rpcs: { segment_match_run_source: SOURCE, clear_unseen_route_coverage: { data: false, error: null } },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals(await scoreRunCoverage(seenAgain.client, RUN), { outcome: 'stale' });

  const unclear = fakeClient({
    rpcs: { segment_match_run_source: SOURCE, clear_unseen_route_coverage: { data: null, error: { code: '57014' } } },
    objects: { [TRACK_URL]: await gzip(track()) },
  });
  assertEquals((await handlerWith(unclear.client)(request({ coverage_run_id: RUN }))).status, 500);

  const missing = fakeClient({ rpcs: { segment_match_run_source: { data: [], error: null } } });
  assertEquals(await scoreRunCoverage(missing.client, RUN), { outcome: 'missing' });
});

Deno.test('a coverage job answers the worker: recorded and unlinked finish, stale retries, a throw fails', async () => {
  const fake = fakeClient({});
  const answer = async (outcome: 'recorded' | 'unlinked' | 'stale') => {
    const res = await handlerWith(fake.client, undefined, () => Promise.resolve({ outcome }))(
      request({ coverage_run_id: RUN }),
    );
    return [res.status, await res.json()];
  };
  assertEquals(await answer('recorded'), [200, { outcome: 'recorded' }]);
  assertEquals(await answer('unlinked'), [200, { outcome: 'unlinked' }]);
  assertEquals(await answer('stale'), [503, { outcome: 'stale' }]);
  const thrown = await handlerWith(fake.client, undefined, () => Promise.reject(new Error('down')))(
    request({ coverage_run_id: RUN }),
  );
  assertEquals(thrown.status, 500);
});

Deno.test('a route re-score walks its runs a batch at a time and queues the next from its last id', async () => {
  const ids = Array.from({ length: BACKFILL_BATCH }, (_, i) => `5b000000-0000-4000-8000-${String(i).padStart(12, '0')}`);
  const full = fakeClient({
    rpcs: {
      route_coverage_runs: { data: ids, error: null },
      enqueue_route_coverage: { data: 91, error: null },
    },
  });
  const scored: string[] = [];
  const res = await handlerWith(full.client, undefined, (_c, id) => {
    scored.push(id);
    return Promise.resolve({ outcome: id === ids[0] ? 'stale' : 'recorded' });
  })(request({ coverage_route_id: ROUTE }));
  assertEquals([res.status, await res.json()], [200, {
    scored: BACKFILL_BATCH,
    recorded: BACKFILL_BATCH - 1,
    requeued: 0,
    next_job: 91,
  }]);
  assertEquals(scored, ids);
  assertEquals(full.calls.find((c) => c.name === 'enqueue_route_coverage')!.args, {
    p_route_id: ROUTE,
    p_after_run_id: ids[ids.length - 1],
  });

  const short = fakeClient({ rpcs: { route_coverage_runs: { data: [RUN], error: null } } });
  const last = await handlerWith(short.client, undefined, () => Promise.resolve({ outcome: 'recorded' }))(
    request({ coverage_route_id: ROUTE, after_run_id: RUN }),
  );
  assertEquals([last.status, await last.json()], [200, { scored: 1, recorded: 1, requeued: 0, next_job: null }]);
  assert(!short.calls.some((c) => c.name === 'enqueue_route_coverage'));
  assertEquals(short.calls[0].args.p_after_run_id, RUN);

  const unread = fakeClient({ rpcs: { route_coverage_runs: { data: null, error: { code: '57014' } } } });
  assertEquals((await handlerWith(unread.client)(request({ coverage_route_id: ROUTE }))).status, 500);
});

Deno.test('a run that always fails is queued on its own and holds up no other run on the route', async () => {
  const ids = Array.from({ length: BACKFILL_BATCH }, (_, i) => `5b000000-0000-4000-8000-${String(i).padStart(12, '0')}`);
  const rpcs = {
    route_coverage_runs: { data: ids, error: null },
    enqueue_route_coverage: { data: 91, error: null },
  };
  const walk = async (requeue: Res) => {
    const fake = fakeClient({ rpcs: { ...rpcs, enqueue_run_coverage: requeue } });
    const tried: string[] = [];
    const res = await handlerWith(fake.client, undefined, (_c, id) => {
      tried.push(id);
      return id === ids[3] ? Promise.reject(new Error('track read failed')) : Promise.resolve({ outcome: 'recorded' });
    })(request({ coverage_route_id: ROUTE }));
    return { fake, tried, status: res.status, body: await res.json() };
  };

  const ok = await walk({ data: 92, error: null });
  assertEquals(ok.tried, ids, 'every run after it is still scored');
  assertEquals([ok.status, ok.body], [200, {
    scored: BACKFILL_BATCH - 1,
    recorded: BACKFILL_BATCH - 1,
    requeued: 1,
    next_job: 91,
  }]);
  assertEquals(ok.fake.calls.filter((c) => c.name === 'enqueue_run_coverage').map((c) => c.args), [{ p_run_id: ids[3] }]);

  const lost = await walk({ data: null, error: { code: '57014' } });
  assertEquals([lost.status, lost.body], [500, { error: 'run_requeue_failed' }]);
  assert(!lost.fake.calls.some((c) => c.name === 'enqueue_route_coverage'), 'the batch reruns from the same cursor');
});
