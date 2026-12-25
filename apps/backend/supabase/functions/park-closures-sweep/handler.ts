/// `park-closures-sweep`: the daily read of NPS alerts for every active
/// National Park Service park with a course (issue #1313 Phase 6, decisions
/// § 2454). pg_cron (`invoke_park_closures_sweep`, through pg_net) calls it
/// with the CRON_SECRET bearer.
///
/// Each alert that may affect a course (./lib.ts) is written by
/// `record_park_nps_alerts` as a flag for operator review, read at
/// /admin/park-alerts, where the operator closes the course from the admin
/// queue if the alert really shuts it.
///
/// The few flags whose words leave nothing to weigh (./close.ts) then go to
/// `close_park_courses_for_alerts`, which closes the course, or only records
/// that it would while the `park_course_alert_close` flag is off (decisions
/// § 3268). Every other flag stays in the queue.
///
/// A course closed for an alert stays in the sweep (`park_alert_watch_targets`)
/// until it reopens. After each park's read `settle_park_alert_closures`
/// decides whether the alert is over and reopens the course, or only records
/// that it would while the `park_course_alert_reopen` flag is off (decisions
/// § 3207). Only a complete read counts toward an alert being over: every
/// entry NPS said it had, each with an id, and at least one of them.
///
/// Gates, fail-closed, in order:
///   1. the cron bearer: 503 when CRON_SECRET is unset or short, 403 on a
///      missing or wrong bearer (rate-limited per IP only on a wrong one);
///   2. the NPS key: with NPS_API_KEY unset it asks NPS nothing, writes
///      nothing, says so in its log, and answers 200 `{ configured: false }`
///      so arming the schedule before the key exists is not an error;
///   3. each chunk of parks: a request that fails, times out or returns
///      something other than the alerts envelope records nothing for those
///      parks, so an outage never reads as "the alert is gone". The answer is
///      502 when any chunk failed, with the summary.
///
/// The key goes in the `X-Api-Key` header. Requests are sequential with a
/// pause between them (`REQUEST_GAP_MS`), ten parks a request.

import type { DbClient } from '../_shared/database.ts';
import { discardBody } from '../_shared/body_limit.ts';
import { checkRateLimit, ipBucketKey } from '../_shared/rate_limit.ts';
import { cronGate } from '../events-refund-sweep/lib.ts';
import { UPSTREAM_TIMEOUT_MS } from '../_shared/upstream_deadline.ts';
import { closesFor } from './close.ts';
import {
  type AlertsPage,
  alertsUrl,
  CATEGORY_MAX,
  chunk,
  DESCRIPTION_MAX,
  flagsForPark,
  MAX_PAGES,
  type NpsAlert,
  PARKS_PER_REQUEST,
  parseAlertsPage,
  REQUEST_GAP_MS,
  type SweepCourse,
  TITLE_MAX,
} from './lib.ts';
import { sweepResponse, sweepSource } from './source.ts';
import { usfsSites } from './usfs.ts';

/// The whole run's budget, inside the Edge runtime's 150 s wall clock, so a
/// slow NPS cannot get the request killed with nothing recorded.
export const SWEEP_BUDGET_MS = 120_000;

/// What the NPS half and the sources after it share, under the same wall
/// clock: a source starts only inside what the NPS half left of it.
export const SWEEP_LIMIT_MS = 140_000;

export interface ParkClosuresSweepDeps {
  getEnv: (name: string) => string | undefined;
  serviceClient: () => DbClient;
  fetch: (input: string, init?: RequestInit) => Promise<Response>;
  sleep: (ms: number) => Promise<void>;
  /// The clock the close rule reads the day of the sweep from, and the wall
  /// clock the sources after the NPS half share; the real one when absent.
  now?: () => Date;
  /// Overrides the per-request and whole-run bounds in tests.
  upstreamTimeoutMs?: number;
  budgetMs?: number;
}

interface Target {
  park_id: string;
  nps_park_code: string;
  courses: SweepCourse[];
}

export function makeParkClosuresSweepHandler(
  deps: ParkClosuresSweepDeps,
): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    discardBody(req);

    const gate = cronGate(deps.getEnv('CRON_SECRET'), req.headers.get('Authorization'));
    if (gate === 'not_configured') return Response.json({ error: 'cron_not_configured' }, { status: 503 });
    if (gate !== 'ok') {
      if (gate === 'mismatch') {
        const denied = await checkRateLimit(
          deps.serviceClient(),
          await ipBucketKey(req),
          'park-closures-sweep:anon',
          60,
          3600,
          { failClosed: true },
        );
        if (denied) return denied;
      }
      return Response.json({ error: 'forbidden' }, { status: 403 });
    }

    const now = () => (deps.now?.() ?? new Date()).getTime();
    const started = now();
    const usfs = () => sweepSource(usfsSites, deps, SWEEP_LIMIT_MS - (now() - started));

    const apiKey = deps.getEnv('NPS_API_KEY')?.trim();
    if (!apiKey) {
      console.log('park-closures-sweep: NPS_API_KEY is not set; no park was checked and nothing was flagged');
      return sweepResponse({ configured: false }, false, await usfs());
    }

    const db = deps.serviceClient();
    const { data, error } = await db.rpc('park_nps_sweep_targets');
    if (error) {
      console.error('park-closures-sweep: target list failed', { code: error.code });
      return Response.json({ error: 'targets_failed' }, { status: 500 });
    }
    const watched = await db.rpc('park_alert_watch_targets');
    if (watched.error) {
      console.error('park-closures-sweep: watch list failed', { code: watched.error.code });
      return Response.json({ error: 'targets_failed' }, { status: 500 });
    }
    const targets = mergeTargets(
      (data ?? []) as unknown as Target[],
      (watched.data ?? []) as unknown as Target[],
    );
    const summary = {
      configured: true,
      parks: targets.length,
      requests: 0,
      alerts: 0,
      flagged: 0,
      closed: 0,
      would_close: 0,
      reopened: 0,
      would_reopen: 0,
      failed_parks: 0,
      errors: 0,
    };
    if (targets.length === 0) return sweepResponse(summary, false, await usfs());

    const budget = AbortSignal.timeout(deps.budgetMs ?? SWEEP_BUDGET_MS);
    const chunks = chunk(targets, PARKS_PER_REQUEST);
    for (const [i, parks] of chunks.entries()) {
      if (i > 0) await deps.sleep(REQUEST_GAP_MS);
      const codes = parks.map((p) => p.nps_park_code);
      const read = await fetchChunk(deps, apiKey, codes, budget, summary);
      if (read === null) {
        summary.failed_parks += parks.length;
        continue;
      }
      summary.alerts += read.alerts.length;
      for (const park of parks) {
        const own = read.alerts.filter((a) => a.parkCode === park.nps_park_code);
        const flags = flagsForPark(own, park.courses);
        const seen = read.seen.filter((e) => e.parkCode === null || e.parkCode === park.nps_park_code).map((e) => e.id);
        const { error: recordError } = await db.rpc('record_park_nps_alerts', {
          p_park_id: park.park_id,
          p_flags: flags,
          p_seen_alert_ids: [...new Set(seen)],
        });
        if (recordError) {
          console.error('park-closures-sweep: record failed', { code: recordError.code });
          summary.errors++;
          continue;
        }
        summary.flagged += flags.length;
        const closes = closesFor(flags, (deps.now?.() ?? new Date()).toISOString().slice(0, 10));
        if (closes.length > 0) {
          const { data: closed, error: closeError } = await db.rpc('close_park_courses_for_alerts', {
            p_park_id: park.park_id,
            p_closes: closes,
          });
          // The flags are recorded and wait for a person, so the park is still settled.
          if (closeError) {
            console.error('park-closures-sweep: close failed', { code: closeError.code });
            summary.errors++;
          } else {
            summary.closed += closed?.[0]?.closed ?? 0;
            summary.would_close += closed?.[0]?.would_close ?? 0;
          }
        }
        const { data: settled, error: settleError } = await db.rpc('settle_park_alert_closures', {
          p_park_id: park.park_id,
          p_seen_alert_ids: [...new Set(seen)],
          p_complete: read.complete,
          p_alerts: own.map(alertText),
        });
        if (settleError) {
          console.error('park-closures-sweep: settle failed', { code: settleError.code });
          summary.errors++;
          continue;
        }
        summary.reopened += settled?.[0]?.reopened ?? 0;
        summary.would_reopen += settled?.[0]?.would_reopen ?? 0;
      }
    }
    const failed = summary.failed_parks > 0 || summary.errors > 0;
    return sweepResponse(summary, failed, await usfs());
  };
}

/// An alert's text, clipped as `flagsForPark` clips it, so the stored text and
/// the listed one compare equal until NPS changes it.
function alertText(alert: NpsAlert) {
  return {
    id: alert.id,
    title: alert.title.slice(0, TITLE_MAX),
    description: alert.description.slice(0, DESCRIPTION_MAX),
    category: alert.category.slice(0, CATEGORY_MAX),
  };
}

/// The sweep's parks, with the closed courses still waiting on an alert added
/// to theirs, so a second alert on a closed course is flagged like any other.
function mergeTargets(open: Target[], watched: Target[]): Target[] {
  const byPark = new Map(open.map((t) => [t.park_id, { ...t, courses: [...t.courses] }]));
  for (const w of watched) {
    const park = byPark.get(w.park_id);
    if (park) park.courses.push(...w.courses);
    else byPark.set(w.park_id, w);
  }
  return [...byPark.values()];
}

/// Every page of one chunk's alerts and the ids NPS listed, or null when any
/// page failed. `complete` is false when NPS listed nothing, listed fewer
/// alerts than its own total, or listed one with no id: such an answer still
/// says which alerts are up, but not that any other is over.
async function fetchChunk(
  deps: ParkClosuresSweepDeps,
  apiKey: string,
  codes: string[],
  budget: AbortSignal,
  summary: { requests: number },
): Promise<{ alerts: NpsAlert[]; seen: AlertsPage['seen']; complete: boolean } | null> {
  const out: NpsAlert[] = [];
  const seen: AlertsPage['seen'] = [];
  let start = 0;
  let entries = 0;
  for (let page = 0; page < MAX_PAGES; page++) {
    if (page > 0) await deps.sleep(REQUEST_GAP_MS);
    if (budget.aborted) {
      console.error('park-closures-sweep: run budget spent before a chunk', { parks: codes.length });
      return null;
    }
    const signal = AbortSignal.any([budget, AbortSignal.timeout(deps.upstreamTimeoutMs ?? UPSTREAM_TIMEOUT_MS)]);
    let res: Response;
    summary.requests++;
    try {
      res = await deps.fetch(alertsUrl(codes, start), { headers: { 'X-Api-Key': apiKey, Accept: 'application/json' }, signal });
    } catch (err) {
      console.error('park-closures-sweep: NPS unreachable', { name: (err as Error)?.name ?? 'error' });
      return null;
    }
    if (!res.ok) {
      res.body?.cancel().catch(() => {});
      console.error('park-closures-sweep: NPS answered', { status: res.status });
      return null;
    }
    let payload: unknown;
    try {
      payload = await res.json();
    } catch (err) {
      console.error('park-closures-sweep: NPS body unreadable', { name: (err as Error)?.name ?? 'error' });
      return null;
    }
    const parsed = parseAlertsPage(payload);
    if (parsed === null) {
      console.error('park-closures-sweep: NPS body is not an alerts page');
      return null;
    }
    out.push(...parsed.alerts);
    seen.push(...parsed.seen);
    start = parsed.start + parsed.count;
    entries += parsed.count;
    if (parsed.count === 0 || start >= parsed.total) {
      const ids = new Set(seen.map((e) => e.id)).size;
      return { alerts: out, seen, complete: ids > 0 && ids === entries && ids >= parsed.total };
    }
  }
  console.error('park-closures-sweep: a chunk ran past its page cap', { parks: codes.length });
  return null;
}
