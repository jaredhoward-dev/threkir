/// park-closures-sweep's handler driven with a fake service client and a fake
/// NPS that serves the recorded alerts answer: the cron gate, the unset key
/// doing nothing, the key in its header, a chunk per ten parks with a pause
/// between, paging, and a failed chunk that records nothing (so an outage
/// never reads as an alert gone). The schedule and its Vault guard are pinned
/// from the migration source and the gate from config.toml.
///
/// Run with `cd apps/backend && deno test --allow-read --allow-env
/// supabase/functions/park-closures-sweep/handler.test.ts`.

import { assert, assertEquals, assertMatch } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { CRON_SECRET_MIN_CHARS } from '../events-refund-sweep/lib.ts';
import { makeParkClosuresSweepHandler } from './handler.ts';
import { DESCRIPTION_MAX, NPS_ALERTS_URL, REQUEST_GAP_MS, type SweepCourse } from './lib.ts';

const SECRET = 's'.repeat(CRON_SECRET_MIN_CHARS);
const KEY = 'nps-test-key';
const RECORDED = Deno.readTextFileSync(new URL('./fixtures/nps_alerts_2026-11-10.json', import.meta.url));
const SQL = Deno.readTextFileSync(
  new URL('../../migrations/20271214131303_park_course_nps_alerts.sql', import.meta.url),
);
const CONFIG = Deno.readTextFileSync(new URL('../../config.toml', import.meta.url));

interface Target {
  park_id: string;
  nps_park_code: string;
  courses: SweepCourse[];
}

const SHEN: Target = { park_id: 'park-shen', nps_park_code: 'shen', courses: [{ id: 'big-meadows', name: 'Big Meadows Loop', trail_names: [] }] };
const PRWI: Target = { park_id: 'park-prwi', nps_park_code: 'prwi', courses: [{ id: 'mary-byrd', name: 'Mary Byrd Branch Trail', trail_names: [] }] };

function harness(opts: {
  targets?: Target[];
  env?: Record<string, string | undefined>;
  npsAnswer?: (url: URL, call: number) => Response | Promise<Response>;
  targetsError?: boolean;
  watched?: Target[];
  watchError?: boolean;
  settled?: { reopened: number; would_reopen: number };
  recordError?: boolean;
  settleError?: boolean;
  closed?: { closed: number; would_close: number };
  closeError?: boolean;
  now?: string;
} = {}) {
  const rpcs: Array<{ name: string; args: Record<string, unknown> }> = [];
  const requests: Array<{ url: URL; headers: Headers }> = [];
  const sleeps: number[] = [];
  const client = {
    rpc(name: string, args: Record<string, unknown> = {}) {
      rpcs.push({ name, args });
      if (name === 'park_nps_sweep_targets') {
        return Promise.resolve(
          opts.targetsError ? { data: null, error: { code: '57014' } } : { data: opts.targets ?? [SHEN, PRWI], error: null },
        );
      }
      if (name === 'park_alert_watch_targets') {
        return Promise.resolve(
          opts.watchError ? { data: null, error: { code: '57014' } } : { data: opts.watched ?? [], error: null },
        );
      }
      if (name === 'record_park_nps_alerts') {
        return Promise.resolve(
          opts.recordError ? { data: null, error: { code: '57014' } } : { data: [{ created: 0, seen: 0, gone: 0 }], error: null },
        );
      }
      if (name === 'close_park_courses_for_alerts') {
        return Promise.resolve(
          opts.closeError
            ? { data: null, error: { code: '57014' } }
            : { data: [opts.closed ?? { closed: 0, would_close: 0 }], error: null },
        );
      }
      if (name === 'settle_park_alert_closures') {
        return Promise.resolve(
          opts.settleError
            ? { data: null, error: { code: '57014' } }
            : { data: [opts.settled ?? { reopened: 0, would_reopen: 0 }], error: null },
        );
      }
      return Promise.resolve({ data: [{ allowed: true, retry_after_seconds: 0 }], error: null });
    },
  } as unknown as DbClient;
  const env: Record<string, string | undefined> = { CRON_SECRET: SECRET, NPS_API_KEY: KEY, ...(opts.env ?? {}) };
  const handler = makeParkClosuresSweepHandler({
    getEnv: (n) => env[n],
    serviceClient: () => client,
    fetch: (input: string, init?: RequestInit) => {
      const url = new URL(input);
      requests.push({ url, headers: new Headers(init?.headers) });
      if (!input.startsWith(NPS_ALERTS_URL)) return Promise.reject(new TypeError('no host'));
      return Promise.resolve(
        opts.npsAnswer ? opts.npsAnswer(url, requests.length) : new Response(RECORDED, { status: 200 }),
      );
    },
    sleep: (ms) => {
      sleeps.push(ms);
      return Promise.resolve();
    },
    upstreamTimeoutMs: 1_000,
    now: () => new Date(opts.now ?? '2026-12-24T11:41:00Z'),
  });
  const records = () => rpcs.filter((r) => r.name === 'record_park_nps_alerts');
  const settles = () => rpcs.filter((r) => r.name === 'settle_park_alert_closures');
  const closes = () => rpcs.filter((r) => r.name === 'close_park_courses_for_alerts');
  return { handler, rpcs, records, settles, closes, requests, sleeps };
}

const cron = (bearer = SECRET) =>
  new Request('http://x/', { method: 'POST', headers: { Authorization: `Bearer ${bearer}` } });

Deno.test('an unset cron secret is 503 and does no work', async () => {
  const h = harness({ env: { CRON_SECRET: undefined } });
  const res = await h.handler(cron());
  assertEquals(res.status, 503);
  assertEquals(h.rpcs.length, 0);
  assertEquals(h.requests.length, 0);
});

Deno.test('a wrong bearer is 403 after a rate-limit check, and a missing one is 403 without', async () => {
  const wrong = harness();
  assertEquals((await wrong.handler(cron('x'.repeat(CRON_SECRET_MIN_CHARS)))).status, 403);
  assertEquals(wrong.rpcs.map((r) => r.name), ['check_rate_limit']);
  const none = harness();
  assertEquals((await none.handler(new Request('http://x/', { method: 'POST' }))).status, 403);
  assertEquals(none.rpcs.length, 0);
  assertEquals(wrong.requests.length + none.requests.length, 0);
});

Deno.test('with no NPS key it asks nothing, flags nothing, and says so', async () => {
  for (const key of [undefined, '', '   ']) {
    const h = harness({ env: { NPS_API_KEY: key } });
    const logged: string[] = [];
    const log = console.log;
    console.log = (...args: unknown[]) => logged.push(args.join(' '));
    try {
      const res = await h.handler(cron());
      assertEquals(res.status, 200);
      assertEquals(await res.json(), { configured: false });
    } finally {
      console.log = log;
    }
    assertEquals(h.rpcs.map((r) => r.name), ['park_usfs_sweep_targets'], 'not even the NPS target list');
    assertEquals(h.requests.length, 0);
    assert(logged.some((l) => l.includes('NPS_API_KEY is not set')), 'the log says why');
  }
});

Deno.test('one request for both parks, the key in its header, each park recorded with its own alerts', async () => {
  const h = harness();
  const res = await h.handler(cron());
  assertEquals(res.status, 200);
  const body = await res.json();
  assertEquals(body, {
    configured: true,
    parks: 2,
    requests: 1,
    alerts: 11,
    flagged: 3,
    closed: 0,
    would_close: 0,
    reopened: 0,
    would_reopen: 0,
    failed_parks: 0,
    errors: 0,
  });
  assertEquals(h.requests.length, 1);
  assertEquals(h.requests[0].url.searchParams.get('parkCode'), 'shen,prwi');
  assertEquals(h.requests[0].headers.get('X-Api-Key'), KEY);
  assert(!h.requests[0].url.toString().includes(KEY), 'the key never rides in the URL');

  const [shen, prwi] = h.records();
  assertEquals(shen.args.p_park_id, 'park-shen');
  assertEquals(
    (shen.args.p_flags as Array<{ course_id: string; title: string }>).map((f) => f.title),
    ['Prescribed Fire in Big Meadows', 'Active Closure'],
  );
  assertEquals((shen.args.p_seen_alert_ids as string[]).length, 7, 'every Shenandoah alert counts as seen');
  assertEquals(prwi.args.p_park_id, 'park-prwi');
  assertEquals((prwi.args.p_flags as Array<{ course_id: string }>).map((f) => f.course_id), ['mary-byrd']);
  assertEquals((prwi.args.p_seen_alert_ids as string[]).length, 2);
});

Deno.test('ten parks a request, with a pause before each later one', async () => {
  const targets = Array.from({ length: 23 }, (_, i): Target => ({
    park_id: `p${i}`,
    nps_park_code: `pk${String(i).padStart(2, '0')}`,
    courses: [{ id: `c${i}`, name: 'Loop', trail_names: [] }],
  }));
  const h = harness({ targets, npsAnswer: () => Response.json({ total: '0', start: '0', data: [] }) });
  assertEquals((await h.handler(cron())).status, 200);
  assertEquals(h.requests.map((r) => r.url.searchParams.get('parkCode')!.split(',').length), [10, 10, 3]);
  assertEquals(h.sleeps, [REQUEST_GAP_MS, REQUEST_GAP_MS]);
  assertEquals(h.records().length, 23, 'a park with no alerts is still recorded, so its old flags go');
});

Deno.test('a chunk spread over two pages is read to its total', async () => {
  const page = (start: number, ids: string[]) =>
    Response.json({
      total: '3',
      start: String(start),
      data: ids.map((id) => ({ id, parkCode: 'shen', title: 'Big Meadows closed', category: 'Park Closure' })),
    });
  const h = harness({
    targets: [SHEN],
    npsAnswer: (url) => (url.searchParams.get('start') === '2' ? page(2, ['C']) : page(0, ['A', 'B'])),
  });
  assertEquals((await h.handler(cron())).status, 200);
  assertEquals(h.requests.map((r) => r.url.searchParams.get('start')), [null, '2']);
  assertEquals(h.records()[0].args.p_seen_alert_ids, ['A', 'B', 'C']);
});

Deno.test('an alert this side cannot read still counts as listed, so its flags never go gone', async () => {
  const h = harness({
    npsAnswer: () =>
      Response.json({
        total: '3',
        start: '0',
        data: [
          { id: 'SHEN-OK', parkCode: 'shen', title: 'Big Meadows closed', category: 'Park Closure' },
          { id: 'SHEN-NO-TITLE', parkCode: 'shen', title: '' },
          { id: 'NO-PARK', title: 'Something' },
        ],
      }),
  });
  assertEquals((await h.handler(cron())).status, 200);
  const [shen, prwi] = h.records();
  assertEquals(shen.args.p_seen_alert_ids, ['SHEN-OK', 'SHEN-NO-TITLE', 'NO-PARK']);
  assertEquals(prwi.args.p_seen_alert_ids, ['NO-PARK'], 'an entry naming no park counts for every park');
  assertEquals((shen.args.p_flags as Array<{ alert_id: string }>).map((f) => f.alert_id), ['SHEN-OK']);
});

Deno.test('a failed chunk records nothing for its parks and answers 502, so no flag reads as gone', async () => {
  const answers: Array<() => Response> = [
    () => new Response('rate limited', { status: 429 }),
    () => Response.json({ error: { code: 'OVER_RATE_LIMIT' } }),
    () => new Response('<html>', { status: 200, headers: { 'Content-Type': 'text/html' } }),
  ];
  for (const answer of answers) {
    const h = harness({ npsAnswer: answer });
    const res = await h.handler(cron());
    assertEquals(res.status, 502);
    assertMatch(JSON.stringify(await res.json()), /"failed_parks":2/);
    assertEquals(h.records().length, 0);
    assertEquals(h.settles().length, 0, 'a failed read never settles a closure');
  }
  const down = harness({ npsAnswer: () => Promise.reject(new TypeError('connection refused')) });
  assertEquals((await down.handler(cron())).status, 502);
  assertEquals(down.records().length, 0);
  assertEquals(down.settles().length, 0);
});

const alert = (id: string, parkCode: string, title = 'Big Meadows closed') => ({ id, parkCode, title, category: 'Park Closure' });
const answer = (data: unknown[], total = data.length) => () => Response.json({ total: String(total), start: '0', data });

Deno.test('a complete read settles each park with the alerts still listed', async () => {
  const h = harness({
    npsAnswer: answer([alert('A', 'shen'), alert('B', 'prwi')]),
    settled: { reopened: 1, would_reopen: 2 },
  });
  const res = await h.handler(cron());
  assertEquals(res.status, 200);
  const text = { title: 'Big Meadows closed', description: '', category: 'Park Closure' };
  assertEquals(h.settles().map((s) => s.args), [
    { p_park_id: 'park-shen', p_seen_alert_ids: ['A'], p_complete: true, p_alerts: [{ id: 'A', ...text }] },
    { p_park_id: 'park-prwi', p_seen_alert_ids: ['B'], p_complete: true, p_alerts: [{ id: 'B', ...text }] },
  ]);
  const body = await res.json();
  assertEquals([body.reopened, body.would_reopen], [2, 4]);
});

Deno.test('a park whose last alert went is settled on an answer that listed its neighbour\'s', async () => {
  const h = harness({ npsAnswer: answer([alert('B', 'prwi')]) });
  await h.handler(cron());
  assertEquals(h.settles()[0].args, {
    p_park_id: 'park-shen',
    p_seen_alert_ids: [],
    p_complete: true,
    p_alerts: [],
  });
});

Deno.test('an alert that no longer names any course is settled with its new text, clipped as a flag is', async () => {
  const description = 'x'.repeat(DESCRIPTION_MAX + 5);
  const h = harness({
    targets: [SHEN],
    npsAnswer: answer([{ ...alert('A', 'shen', 'Closed until July 15'), description }, { id: 'B', parkCode: 'shen', title: '' }]),
  });
  await h.handler(cron());
  assertEquals(h.records()[0].args.p_flags, []);
  assertEquals(h.settles()[0].args.p_seen_alert_ids, ['A', 'B']);
  assertEquals(h.settles()[0].args.p_alerts, [
    { id: 'A', title: 'Closed until July 15', description: 'x'.repeat(DESCRIPTION_MAX), category: 'Park Closure' },
  ], 'one it cannot read is listed as seen, with no text');
});

Deno.test('an empty, short or unreadable-entry answer is never a complete read', async () => {
  const cases: Array<[string, () => Response]> = [
    ['nothing listed', answer([])],
    ['nothing listed against a total', answer([], 4)],
    ['an entry with no id', answer([alert('A', 'shen'), { parkCode: 'shen', title: 'Big Meadows closed' }])],
    ['the same alert twice, so another was missed', answer([alert('A', 'shen'), alert('A', 'shen')])],
  ];
  for (const [name, npsAnswer] of cases) {
    const h = harness({ npsAnswer });
    assertEquals((await h.handler(cron())).status, 200, name);
    assertEquals(h.settles().map((s) => s.args.p_complete), [false, false], name);
  }
});

Deno.test('a read that stops short of its total on a later page is not complete', async () => {
  const h = harness({
    targets: [SHEN],
    npsAnswer: (url) =>
      url.searchParams.get('start') === '1'
        ? Response.json({ total: '3', start: '1', data: [] })
        : Response.json({ total: '3', start: '0', data: [alert('A', 'shen')] }),
  });
  await h.handler(cron());
  assertEquals([h.settles()[0].args.p_seen_alert_ids, h.settles()[0].args.p_complete], [['A'], false]);
});

Deno.test('a course closed for an alert is still read and still flagged, its park listed or not', async () => {
  const closed = { id: 'closed-one', name: 'Closed Ridge Loop', trail_names: [] };
  const h = harness({
    targets: [SHEN],
    watched: [{ ...SHEN, courses: [closed] }, { ...PRWI, courses: [closed] }],
    npsAnswer: answer([alert('A', 'shen', 'Closed Ridge washed out'), alert('B', 'prwi', 'Closed Ridge washed out')]),
  });
  const body = await (await h.handler(cron())).json();
  assertEquals(body.parks, 2);
  assertEquals(h.requests[0].url.searchParams.get('parkCode'), 'shen,prwi');
  assertEquals(
    h.records().map((r) => (r.args.p_flags as Array<{ course_id: string }>).map((f) => f.course_id)),
    [['closed-one'], ['closed-one']],
  );
  assertEquals(h.settles().length, 2);
});

Deno.test('a park whose flags could not be recorded is not settled', async () => {
  const h = harness({ recordError: true });
  assertEquals((await h.handler(cron())).status, 502);
  assertEquals(h.settles().length, 0, 'a second alert it failed to record could be holding the course');
});

Deno.test('a failed settle is a 502 that still tries the next park', async () => {
  const h = harness({ settleError: true });
  const res = await h.handler(cron());
  assertEquals(res.status, 502);
  assertEquals((await res.json()).errors, 2);
  assertEquals(h.settles().length, 2);
});

Deno.test('a failed watch list is 500 and asks NPS nothing', async () => {
  const h = harness({ watchError: true });
  assertEquals((await h.handler(cron())).status, 500);
  assertEquals(h.requests.length, 0);
});

Deno.test('a failed target list is 500 and asks NPS nothing', async () => {
  const h = harness({ targetsError: true });
  assertEquals((await h.handler(cron())).status, 500);
  assertEquals(h.requests.length, 0);
});

Deno.test('no NPS park with a course is a quiet 200 with no request', async () => {
  const h = harness({ targets: [] });
  const res = await h.handler(cron());
  assertEquals(res.status, 200);
  assertEquals((await res.json()).parks, 0);
  assertEquals(h.requests.length, 0);
});

Deno.test('the schedule is daily, fail-closed on its Vault entries, and the gate is the handler\'s own', () => {
  assertMatch(SQL, /cron\.schedule\(\s*'park-closures-sweep',\s*'41 11 \* \* \*'/);
  assertMatch(SQL, /name = 'park_closures_sweep_url'/);
  assertMatch(SQL, /if v_url is null or v_secret is null then\s+return null;/);
  assertMatch(CONFIG, /\[functions\.park-closures-sweep\]\s+verify_jwt = false/);
});

const LIMBERLOST: Target = {
  park_id: 'park-shen',
  nps_park_code: 'shen',
  courses: [
    { id: 'limberlost', name: 'Shenandoah National Park, Limberlost 5 km', trail_names: ['Limberlost Trail'] },
    { id: 'stony-man', name: 'Shenandoah National Park, Stony Man 5 km', trail_names: ['Stony Man Trail'] },
  ],
};
const closure = (id: string, title: string, description = '', category = 'Park Closure') => ({ id, parkCode: 'shen', title, description, category });

Deno.test('only a flag that leaves nothing to weigh is sent to be closed, after it is recorded and before the park is settled', async () => {
  const h = harness({
    targets: [LIMBERLOST],
    npsAnswer: answer([
      closure('A', 'Limberlost Trail closed through March 14, 2027'),
      closure('B', 'Trail closure', 'The Stony Man Trail is closed until further notice.'),
    ]),
    closed: { closed: 1, would_close: 0 },
  });
  const res = await h.handler(cron());
  assertEquals(res.status, 200);
  const recorded = h.records()[0].args.p_flags as Array<{ course_id: string; match: string }>;
  assertEquals(recorded.map((f) => [f.course_id, f.match]), [
    ['limberlost', 'trail'],
    ['stony-man', 'trail'],
  ]);
  assertEquals(h.closes().map((c) => c.args), [
    { p_park_id: 'park-shen', p_closes: [{ course_id: 'limberlost', alert_id: 'A' }] },
  ]);
  assertEquals(
    h.rpcs.map((r) => r.name).filter((n) => !['park_nps_sweep_targets', 'park_alert_watch_targets', 'park_usfs_sweep_targets'].includes(n)),
    ['record_park_nps_alerts', 'close_park_courses_for_alerts', 'settle_park_alert_closures'],
  );
  const body = await res.json();
  assertEquals([body.flagged, body.closed, body.would_close], [2, 1, 0]);
});

Deno.test('a sweep with nothing to close never calls the close, and the recorded answer has nothing to close', async () => {
  const h = harness();
  const res = await h.handler(cron());
  assertEquals(res.status, 200);
  assert(h.records().length > 0);
  assertEquals(h.closes().length, 0);
});

Deno.test('with the switch off the sweep reports what it would have closed', async () => {
  const h = harness({
    targets: [LIMBERLOST],
    npsAnswer: answer([closure('A', 'Limberlost Trail closed through March 14, 2027')]),
    closed: { closed: 0, would_close: 1 },
  });
  const body = await (await h.handler(cron())).json();
  assertEquals([body.closed, body.would_close], [0, 1]);
});

Deno.test('a close that fails is an error, and the park is still settled with its flags in the queue', async () => {
  const h = harness({
    targets: [LIMBERLOST],
    npsAnswer: answer([closure('A', 'Limberlost Trail closed through March 14, 2027')]),
    closeError: true,
  });
  const res = await h.handler(cron());
  assertEquals(res.status, 502);
  const body = await res.json();
  assertEquals([body.errors, body.closed, body.flagged], [1, 0, 1]);
  assertEquals(h.settles().length, 1);
});

Deno.test('a park whose flags could not be recorded closes nothing', async () => {
  const h = harness({
    targets: [LIMBERLOST],
    npsAnswer: answer([closure('A', 'Limberlost Trail closed through March 14, 2027')]),
    recordError: true,
  });
  await h.handler(cron());
  assertEquals(h.closes().length, 0);
});

Deno.test('the sweep reads the rule on its own day: a closure dated behind it is not sent', async () => {
  const h = harness({
    targets: [LIMBERLOST],
    npsAnswer: answer([closure('A', 'Limberlost Trail closed through March 14, 2027')]),
    now: '2027-03-15T11:41:00Z',
  });
  await h.handler(cron());
  assertEquals(h.records().length, 1);
  assertEquals(h.closes().length, 0);
});
