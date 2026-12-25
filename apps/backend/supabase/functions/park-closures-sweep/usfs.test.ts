/// The Forest Service source on the layer's recorded answer (fetched
/// 2026-12-24, cut down to the areas near four Virginia parks, records
/// unaltered): reading it, turning a closed site into a flag by the shared
/// matching, and every way a bad answer must change nothing. The migration's
/// default-off switch and grants are pinned from its source.
///
/// Run with `cd apps/backend && deno test --allow-read --allow-env
/// supabase/functions/park-closures-sweep/usfs.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import type { DbClient } from '../_shared/database.ts';
import { CRON_SECRET_MIN_CHARS } from '../events-refund-sweep/lib.ts';
import { makeParkClosuresSweepHandler, SWEEP_LIMIT_MS } from './handler.ts';
import { SOURCE_RESERVE_MS, sweepResponse, sweepSource } from './source.ts';
import {
  alertId,
  isParkSite,
  NEAR_DEG,
  parseRecAreas,
  recAreasUrl,
  USFS_REC_AREAS_URL,
  USFS_REQUEST_GAP_MS,
  usfsFlags,
  type UsfsPark,
  usfsParks,
  usfsSites,
} from './usfs.ts';

const RECORDED = Deno.readTextFileSync(new URL('./fixtures/usfs_rec_areas_2026-12-24.json', import.meta.url));
const SQL = Deno.readTextFileSync(
  new URL('../../migrations/20280607100000_park_closures_usfs_sites.sql', import.meta.url),
);
const OPS = JSON.parse(Deno.readTextFileSync(new URL('../../../ops/prod_config.json', import.meta.url)));

const MOOMAW: UsfsPark = {
  park_id: 'park-moomaw',
  name: 'Lake Moomaw (Bolar Mountain)',
  centroid_lat: 37.98,
  centroid_lng: -79.97,
  courses: [{ id: 'moomaw-5k', name: 'Lake Moomaw Bolar Mountain, 5 km', trail_names: ['Grouse Point Trail'] }],
};
const PANDAPAS: UsfsPark = {
  park_id: 'park-pandapas',
  name: 'Pandapas Pond and Poverty Creek',
  centroid_lat: 37.28,
  centroid_lng: -80.47,
  courses: [{ id: 'pandapas-5k', name: 'Pandapas Pond Poverty Creek, 5 km', trail_names: ['Poverty Creek Trail'] }],
};

Deno.test('the recorded answer: only closed sites are alerts, and every one of them is seen', () => {
  const parsed = parseRecAreas(JSON.parse(RECORDED));
  assert(parsed !== null);
  const names = parsed.areas.map((a) => a.name);
  assert(names.includes('Bolar Mountain Recreation Area'));
  assert(names.includes('Morris Hill Campground'));
  assert(!names.includes('Pandapas Pond Day Use Area'));
  assert(!names.includes('Eastern Divide Ranger District'));
  assert(parsed.areas.every((a) => a.status === 'closed' || a.status === 'temporarily closed'));
  assertEquals(parsed.seen.sort(), parsed.areas.map((a) => alertId(a.id)).sort());
  assertEquals(names.find((n) => n.startsWith('Lake Sherwood')), 'Lake Sherwood Recreation Area and Campground');
  const bolar = parsed.areas.find((a) => a.id === 73609)!;
  assertEquals(bolar.url, 'https://www.fs.usda.gov/recarea/gwj/recarea/?recid=73609');
});

Deno.test('a closed site that is the park\'s own flags each of its courses for review, in this side\'s words', () => {
  const parsed = parseRecAreas(JSON.parse(RECORDED))!;
  const flags = usfsFlags(MOOMAW, parsed.areas);
  assertEquals(flags.map((f) => [f.course_id, f.alert_id, f.match]), [['moomaw-5k', 'usfs-recarea-73609', 'park_wide']]);
  assertEquals(flags[0].title, 'Bolar Mountain Recreation Area: marked closed by the Forest Service');
  assertEquals(flags[0].category, 'Site status');
  assertEquals(flags[0].description, '');
  assert(!RECORDED.includes(flags[0].title));
});

Deno.test('a closed site nearby that is not the park\'s own flags nothing, and an open park flags nothing', () => {
  const parsed = parseRecAreas(JSON.parse(RECORDED))!;
  const others = parsed.areas.filter((a) => a.id !== 73609);
  assert(others.length > 0);
  assertEquals(usfsFlags(MOOMAW, others), []);
  assertEquals(usfsFlags(PANDAPAS, parsed.areas), []);
});

Deno.test('a closed site that names a trail a course walks is matched by the shared trail rule', () => {
  const park: UsfsPark = {
    ...PANDAPAS,
    courses: [{ id: 'walks-it', name: 'Ridge 5 km', trail_names: ['Beartree Lake Trail'] }, {
      id: 'elsewhere',
      name: 'Other 5 km',
      trail_names: ['Poverty Creek Trail'],
    }],
  };
  const flags = usfsFlags(park, [{
    id: 1,
    name: 'Beartree Lake Trail',
    status: 'closed',
    seasonStart: 'Mid-May',
    seasonEnd: 'late-October',
    url: null,
  }]);
  assertEquals(flags.length, 1);
  assertEquals(flags[0].course_id, 'walks-it');
  assert(flags[0].match === 'trail' || flags[0].match === 'trail_unclear');
  assertEquals(flags[0].matched_trail, 'Beartree Lake Trail');
  assertEquals(flags[0].description, 'Open season as listed: Mid-May to late-October.');
});

Deno.test('the park\'s own site: the name without its kind, whole, two words or more', () => {
  assert(isParkSite('Bolar Mountain Recreation Area', 'Lake Moomaw (Bolar Mountain)'));
  assert(isParkSite('Elizabeth Furnace Recreation Area', 'Elizabeth Furnace and Signal Knob'));
  assert(isParkSite('Pandapas Pond Day Use Area', 'Pandapas Pond and Poverty Creek'));
  assert(!isParkSite('Bolar Flat Marina', 'Lake Moomaw (Bolar Mountain)'));
  assert(!isParkSite('Morris Hill Campground', 'Lake Moomaw (Bolar Mountain)'));
  assert(!isParkSite('Pond Day Use Area', 'Pandapas Pond and Poverty Creek'));
  assert(!isParkSite('Furnace Recreation Area', 'Elizabeth Furnace and Signal Knob'));
});

Deno.test('a malformed answer is null, never an empty list', () => {
  for (
    const bad of [
      null,
      'closed',
      [],
      {},
      { features: 'none' },
      { error: { code: 400, message: 'Invalid or missing input parameters.' } },
      { error: { code: 500 }, features: [] },
      { features: [], exceededTransferLimit: true },
      { features: [{ attributes: { recareaid: 1, recareaname: 'A', openstatus: 'open' } }, null] },
      { features: [{ geometry: { x: 1, y: 2 } }] },
    ]
  ) {
    assertEquals(parseRecAreas(bad), null);
  }
  assertEquals(parseRecAreas({ features: [] }), { areas: [], seen: [], listed: 0, unusable: 0 });
});

Deno.test('a site whose status cannot be read stays seen, so its closure is not read as over', () => {
  const parsed = parseRecAreas({
    features: [
      { attributes: { recareaid: 1, recareaname: 'Was Closed', openstatus: 'unknown' } },
      { attributes: { recareaid: 2, recareaname: 'No Status', openstatus: null } },
      { attributes: { recareaid: 3, recareaname: null, openstatus: 'closed' } },
      { attributes: { recareaid: 4, recareaname: 'Open Again', openstatus: 'open' } },
      { attributes: { recareaid: 5, recareaname: 'Unlisted', openstatus: 'none' } },
      { attributes: { recareaid: 'six', recareaname: 'Bad Id', openstatus: 'closed' } },
      { attributes: { recareaid: 7, recareaname: 'Shut', openstatus: 'Temporarily Closed', recareaurl: 'http://example.com/x' } },
    ],
  });
  assertEquals(parsed, {
    areas: [{ id: 7, name: 'Shut', status: 'temporarily closed', seasonStart: null, seasonEnd: null, url: null }],
    seen: ['usfs-recarea-1', 'usfs-recarea-2', 'usfs-recarea-3', 'usfs-recarea-7'],
    listed: 7,
    unusable: 1,
  });
});

Deno.test('the request: a box round the centroid, no key, no geometry', () => {
  const u = new URL(recAreasUrl(37.98, -79.97));
  assertEquals(u.origin + u.pathname, USFS_REC_AREAS_URL);
  assertEquals(u.searchParams.get('geometry'), '-80.07000,37.88000,-79.87000,38.08000');
  assertEquals(NEAR_DEG, 0.1);
  assertEquals(u.searchParams.get('f'), 'json');
  assertEquals(u.searchParams.get('returnGeometry'), 'false');
  assert(!u.searchParams.get('outFields')!.includes('restrictions'));
});

Deno.test('target rows that are not a park with a centroid are dropped', () => {
  assertEquals(usfsParks(null), []);
  assertEquals(usfsParks([{ allowed: true, retry_after_seconds: 0 }]), []);
  assertEquals(usfsParks([{ ...MOOMAW, centroid_lat: null }, { ...MOOMAW, centroid_lng: '1' }, MOOMAW]), [MOOMAW]);
});

function harness(opts: {
  targets?: unknown;
  targetsError?: boolean;
  recordError?: boolean;
  settleError?: boolean;
  settled?: { reopened: number; would_reopen: number };
  remainingMs?: number;
  answer?: (url: URL, call: number) => Response | Promise<Response>;
} = {}) {
  const rpcs: Array<{ name: string; args: Record<string, unknown> }> = [];
  const requests: Array<{ url: URL; headers: Headers }> = [];
  const sleeps: number[] = [];
  const client = {
    rpc(name: string, args: Record<string, unknown> = {}) {
      rpcs.push({ name, args });
      if (name === 'park_usfs_sweep_targets') {
        return Promise.resolve(
          opts.targetsError ? { data: null, error: { code: '57014' } } : { data: opts.targets ?? [MOOMAW, PANDAPAS], error: null },
        );
      }
      if (name === 'settle_park_alert_closures') {
        return Promise.resolve(
          opts.settleError
            ? { data: null, error: { code: '57014' } }
            : { data: [opts.settled ?? { reopened: 0, would_reopen: 0 }], error: null },
        );
      }
      return Promise.resolve(
        opts.recordError ? { data: null, error: { code: '57014' } } : { data: [{ created: 0, seen: 0, gone: 0 }], error: null },
      );
    },
  } as unknown as DbClient;
  const run = () =>
    sweepSource(usfsSites, {
      serviceClient: () => client,
      fetch: (input, init) => {
        requests.push({ url: new URL(input), headers: new Headers(init?.headers) });
        return Promise.resolve((opts.answer ?? (() => new Response(RECORDED)))(new URL(input), requests.length));
      },
      sleep: (ms) => {
        sleeps.push(ms);
        return Promise.resolve();
      },
    }, opts.remainingMs ?? 60_000);
  return { run, rpcs, requests, sleeps };
}

const records = (rpcs: Array<{ name: string; args: Record<string, unknown> }>) =>
  rpcs.filter((r) => r.name === 'record_park_nps_alerts');

Deno.test('the run: a request a park with a pause between, flags recorded through the NPS queue', async () => {
  const h = harness();
  const summary = await h.run();
  assertEquals(summary, { source: 'usfs', parks: 2, requests: 2, flagged: 1, reopened: 0, would_reopen: 0, failed_parks: 0, errors: 0 });
  assertEquals(h.sleeps, [USFS_REQUEST_GAP_MS]);
  assertEquals(h.requests.length, 2);
  assert(h.requests.every((r) => !r.headers.has('X-Api-Key') && !r.headers.has('Authorization')));
  const recorded = records(h.rpcs);
  assertEquals(recorded.map((r) => r.args.p_park_id), ['park-moomaw', 'park-pandapas']);
  const flags = recorded[0].args.p_flags as Array<{ alert_id: string }>;
  assertEquals(flags.map((f) => f.alert_id), ['usfs-recarea-73609']);
  assert((recorded[0].args.p_seen_alert_ids as string[]).includes('usfs-recarea-73609'));
  assertEquals(recorded[1].args.p_flags, []);
  const settled = h.rpcs.filter((r) => r.name === 'settle_park_alert_closures');
  assertEquals(settled.map((r) => [r.args.p_park_id, r.args.p_complete]), [['park-moomaw', true], ['park-pandapas', true]]);
  assertEquals(settled[0].args.p_seen_alert_ids, recorded[0].args.p_seen_alert_ids);
  assert((settled[0].args.p_alerts as Array<{ id: string; title: string }>).some((a) =>
    a.id === 'usfs-recarea-73609' && a.title === 'Bolar Mountain Recreation Area: marked closed by the Forest Service'
  ));
});

Deno.test('with the switch off the target list is empty: nothing is asked and nothing is recorded', async () => {
  const h = harness({ targets: [] });
  assertEquals(await h.run(), null);
  assertEquals(h.requests.length, 0);
  assertEquals(records(h.rpcs).length, 0);
});

Deno.test('a failed, refused, unreadable or malformed read records nothing for that park', async () => {
  const bad: Array<() => Response | Promise<Response>> = [
    () => Promise.reject(new TypeError('network')),
    () => new Response('forbidden', { status: 403 }),
    () => new Response('<html>', { status: 200 }),
    () => Response.json({ error: { code: 400, message: 'Unable to complete operation.' } }),
    () => Response.json({ features: [], exceededTransferLimit: true }),
  ];
  for (const answer of bad) {
    const h = harness({ answer: (_url, call) => (call === 1 ? answer() : new Response(RECORDED)) });
    const summary = await h.run();
    assertEquals(summary, { source: 'usfs', parks: 2, requests: 2, flagged: 0, reopened: 0, would_reopen: 0, failed_parks: 1, errors: 0 });
    assertEquals(records(h.rpcs).map((r) => r.args.p_park_id), ['park-pandapas']);
    assertEquals(sweepResponse({ configured: false }, false, summary).status, 502);
  }
});

Deno.test('a failed target list or record is an error, and the answer says so', async () => {
  const noTargets = harness({ targetsError: true });
  assertEquals(await noTargets.run(), { source: 'usfs', parks: 0, requests: 0, flagged: 0, reopened: 0, would_reopen: 0, failed_parks: 0, errors: 1 });
  assertEquals(noTargets.requests.length, 0);
  const noRecord = harness({ recordError: true });
  assertEquals(await noRecord.run(), { source: 'usfs', parks: 2, requests: 2, flagged: 0, reopened: 0, would_reopen: 0, failed_parks: 0, errors: 2 });
});

Deno.test('the answer carries the source beside the NPS summary only when it ran', async () => {
  const quiet = sweepResponse({ configured: false }, false, null);
  assertEquals([quiet.status, await quiet.json()], [200, { configured: false }]);
  const summary = { source: 'usfs', parks: 1, requests: 1, flagged: 0, reopened: 0, would_reopen: 0, failed_parks: 0, errors: 0 };
  const ran = sweepResponse({ configured: false }, false, summary);
  assertEquals([ran.status, await ran.json()], [200, { configured: false, usfs: summary }]);
  assertEquals(sweepResponse({ configured: true }, true, summary).status, 502);
});

const reopened = () => {
  const answer = JSON.parse(RECORDED);
  for (const f of answer.features) if (f.attributes.recareaid === 73609) f.attributes.openstatus = 'open';
  return answer;
};

Deno.test('a site that reopened is no longer seen, on a complete read, so its closure can be settled', async () => {
  const h = harness({ targets: [MOOMAW], answer: () => Response.json(reopened()), settled: { reopened: 1, would_reopen: 0 } });
  const summary = await h.run();
  assertEquals(summary, {
    source: 'usfs',
    parks: 1,
    requests: 1,
    flagged: 0,
    reopened: 1,
    would_reopen: 0,
    failed_parks: 0,
    errors: 0,
  });
  const [record] = records(h.rpcs);
  assertEquals(record.args.p_flags, []);
  assert(!(record.args.p_seen_alert_ids as string[]).includes('usfs-recarea-73609'));
  const settle = h.rpcs.find((r) => r.name === 'settle_park_alert_closures')!;
  assertEquals(settle.args.p_complete, true);
  assert(!(settle.args.p_seen_alert_ids as string[]).includes('usfs-recarea-73609'));
  assert(!(settle.args.p_alerts as Array<{ id: string }>).some((a) => a.id === 'usfs-recarea-73609'));
});

Deno.test('an answer that lists no area at all is recorded but never counts toward a closure being over', async () => {
  const h = harness({ targets: [MOOMAW], answer: () => Response.json({ features: [] }) });
  await h.run();
  assertEquals(h.rpcs.find((r) => r.name === 'settle_park_alert_closures')!.args.p_complete, false);
});

Deno.test('areas with no integer id are counted, and a numeric string is not taken as an id', () => {
  const renamed = JSON.parse(RECORDED);
  for (const f of renamed.features) {
    f.attributes.RECAREAID = f.attributes.recareaid;
    delete f.attributes.recareaid;
  }
  assertEquals(parseRecAreas(renamed), { areas: [], seen: [], listed: 21, unusable: 21 });
  const strings = JSON.parse(RECORDED);
  for (const f of strings.features) f.attributes.recareaid = String(f.attributes.recareaid);
  assertEquals(parseRecAreas(strings), { areas: [], seen: [], listed: 21, unusable: 21 });
  assertEquals(parseRecAreas(JSON.parse(RECORDED))!.unusable, 0);
  assertEquals(parseRecAreas({ features: [{ attributes: { recareaid: 1.5, openstatus: 'closed', recareaname: 'A' } }] })!.unusable, 1);
});

Deno.test('an answer whose areas have no usable id is not a complete read, so no closure is settled as over', async () => {
  const strings = JSON.parse(RECORDED);
  for (const f of strings.features) f.attributes.recareaid = String(f.attributes.recareaid);
  const h = harness({ targets: [MOOMAW], answer: () => Response.json(strings) });
  const summary = await h.run();
  assertEquals([summary!.flagged, summary!.reopened, summary!.would_reopen], [0, 0, 0]);
  const settle = h.rpcs.filter((r) => r.name === 'settle_park_alert_closures');
  assertEquals(settle.map((r) => [r.args.p_complete, r.args.p_seen_alert_ids, r.args.p_alerts]), [[false, [], []]]);
});

Deno.test('an answer with some usable ids and some not is not a complete read either', async () => {
  const mixed = reopened();
  mixed.features[0].attributes.recareaid = String(mixed.features[0].attributes.recareaid);
  assert(mixed.features[0].attributes.recareaid !== '73609');
  const h = harness({ targets: [MOOMAW], answer: () => Response.json(mixed) });
  await h.run();
  const settle = h.rpcs.find((r) => r.name === 'settle_park_alert_closures')!;
  assertEquals(settle.args.p_complete, false);
  assert((settle.args.p_seen_alert_ids as string[]).length > 0);

  const whole = harness({ targets: [MOOMAW], answer: () => Response.json(reopened()) });
  await whole.run();
  assertEquals(whole.rpcs.find((r) => r.name === 'settle_park_alert_closures')!.args.p_complete, true);
});

Deno.test('a failed read settles nothing, and a failed settle is an error', async () => {
  const down = harness({ targets: [MOOMAW], answer: () => new Response('no', { status: 503 }) });
  await down.run();
  assert(!down.rpcs.some((r) => r.name === 'settle_park_alert_closures'));
  const h = harness({ targets: [MOOMAW], settleError: true });
  assertEquals((await h.run())!.errors, 1);
});

Deno.test('with too little time left the source reads and records nothing, and says its parks failed', async () => {
  for (const remainingMs of [SOURCE_RESERVE_MS * 2 - 1, 0, -30_000]) {
    const h = harness({ remainingMs });
    const summary = await h.run();
    assertEquals(summary, {
      source: 'usfs',
      parks: 2,
      requests: 0,
      flagged: 0,
      reopened: 0,
      would_reopen: 0,
      failed_parks: 2,
      errors: 0,
    });
    assertEquals(h.requests.length, 0);
    assertEquals(h.rpcs.map((r) => r.name), ['park_usfs_sweep_targets']);
    assertEquals(sweepResponse({ configured: true }, false, summary).status, 502);
  }
  const enough = harness({ remainingMs: SOURCE_RESERVE_MS * 2 });
  assertEquals((await enough.run())!.requests, 2);
  const off = harness({ targets: [], remainingMs: 0 });
  assertEquals(await off.run(), null);
});

Deno.test('the source runs after the NPS half, inside what the NPS half left of the wall clock', async () => {
  const secret = 's'.repeat(CRON_SECRET_MIN_CHARS);
  const nps = { park_id: 'park-shen', nps_park_code: 'shen', courses: [{ id: 'c', name: 'Big Meadows Loop', trail_names: [] }] };
  const run = async (npsTookMs: number) => {
    const calls: string[] = [];
    let clock = 1_000;
    const client = {
      rpc: (name: string) => {
        calls.push(name);
        const data = name === 'park_nps_sweep_targets'
          ? [nps]
          : name === 'park_usfs_sweep_targets'
          ? [MOOMAW]
          : name === 'park_alert_watch_targets'
          ? []
          : [{ created: 0, seen: 0, gone: 0, reopened: 0, would_reopen: 0 }];
        return Promise.resolve({ data, error: null });
      },
    } as unknown as DbClient;
    const handler = makeParkClosuresSweepHandler({
      getEnv: (name) => (name === 'CRON_SECRET' ? secret : name === 'NPS_API_KEY' ? 'key' : undefined),
      serviceClient: () => client,
      fetch: (input) => {
        if (input.startsWith(USFS_REC_AREAS_URL)) {
          calls.push('fetch:usfs');
          return Promise.resolve(new Response(RECORDED));
        }
        calls.push('fetch:nps');
        clock += npsTookMs;
        return Promise.resolve(Response.json({ total: '0', limit: '500', start: '0', data: [] }));
      },
      sleep: () => Promise.resolve(),
      now: () => new Date(clock),
    });
    const error = console.error;
    console.error = () => {};
    try {
      const res = await handler(new Request('https://x.test/', { method: 'POST', headers: { Authorization: `Bearer ${secret}` } }));
      return { calls, status: res.status, body: await res.json() };
    } finally {
      console.error = error;
    }
  };

  const quick = await run(2_000);
  assertEquals(quick.status, 200);
  assert(quick.calls.indexOf('fetch:nps') < quick.calls.indexOf('park_usfs_sweep_targets'));
  assert(quick.calls.lastIndexOf('settle_park_alert_closures') > quick.calls.indexOf('fetch:usfs'));
  assertEquals(quick.calls.filter((c) => c === 'record_park_nps_alerts').length, 2);
  assertEquals(quick.body.usfs.requests, 1);

  const slow = await run(SWEEP_LIMIT_MS - SOURCE_RESERVE_MS);
  assertEquals(slow.status, 502);
  assert(!slow.calls.includes('fetch:usfs'));
  assertEquals(slow.calls.filter((c) => c === 'record_park_nps_alerts').length, 1);
  assertEquals(slow.body.usfs, {
    source: 'usfs',
    parks: 1,
    requests: 0,
    flagged: 0,
    reopened: 0,
    would_reopen: 0,
    failed_parks: 1,
    errors: 0,
  });
});

Deno.test('the sweep reads the Forest Service source whether or not NPS has its key', async () => {
  const secret = 's'.repeat(CRON_SECRET_MIN_CHARS);
  const urls: string[] = [];
  let client: DbClient | undefined;
  const handler = makeParkClosuresSweepHandler({
    getEnv: (name) => (name === 'CRON_SECRET' ? secret : undefined),
    serviceClient: () => client ??= {
      rpc: (name: string) =>
        Promise.resolve({ data: name === 'park_usfs_sweep_targets' ? [MOOMAW] : [{ created: 1, seen: 0, gone: 0 }], error: null }),
    } as unknown as DbClient,
    fetch: (input) => {
      urls.push(input);
      return Promise.resolve(new Response(RECORDED));
    },
    sleep: () => Promise.resolve(),
  });
  const log = console.log;
  console.log = () => {};
  let res: Response;
  try {
    res = await handler(new Request('https://x.test/', { method: 'POST', headers: { Authorization: `Bearer ${secret}` } }));
  } finally {
    console.log = log;
  }
  assertEquals(res.status, 200);
  assertEquals(await res.json(), {
    configured: false,
    usfs: { source: 'usfs', parks: 1, requests: 1, flagged: 1, reopened: 0, would_reopen: 0, failed_parks: 0, errors: 0 },
  });
  assertEquals(urls.length, 1);
  assert(urls[0].startsWith(USFS_REC_AREAS_URL));
});

Deno.test('the switch is default off, in the migration and in the production config', () => {
  assert(/insert into private\.feature_flags \(name, enabled\)\s+values \('park_closures_usfs_sites', false\)/.test(SQL));
  assert(/where f\.name = 'park_closures_usfs_sites'\), false\)/.test(SQL));
  assert(SQL.includes("or exists (select 1 from park_course_alert_closures c"));
  assert(SQL.includes("p.agency in ('nps', 'usfs') and p.is_active"));
  assertEquals(OPS.feature_flags.park_closures_usfs_sites, { enabled: false });
  assert(SQL.includes('revoke execute on function public.park_usfs_sweep_targets() from public, anon, authenticated;'));
  assert(SQL.includes('grant execute on function public.park_usfs_sweep_targets() to service_role;'));
  assert(SQL.includes("agency in ('nps', 'usfs')"));
});
