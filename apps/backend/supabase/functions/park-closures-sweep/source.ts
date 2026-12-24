/// The shape every closure source after NPS takes (issue #1647, decisions
/// § 3199 and § 3277): pick the parks, read the source, record what may
/// affect a course. A source owns its own request shape, paging and pacing
/// and hands back flags built by the shared matching (./lib.ts). Recording
/// goes through the same RPC and the same review queue as an NPS alert, and a
/// source never closes a course. A course an admin closed for one of its
/// alerts is settled as an NPS one is (`settle_park_alert_closures`).
///
/// Fail-closed: a park whose read failed is counted and has nothing recorded,
/// so an outage never reads as "the closure is over".

import type { DbClient } from '../_shared/database.ts';
import type { CourseFlag, SweepCourse } from './lib.ts';

export interface SourcePark {
  park_id: string;
  courses: SweepCourse[];
}

export interface ParkRead {
  park_id: string;
  flags: CourseFlag[];
  /// The id of every alert the source still lists for the park.
  seen: string[];
  /// Whether the read can count toward an alert being over.
  complete: boolean;
  /// The listed text of each alert, as `settle_park_alert_closures` takes it.
  alerts: Array<{ id: string; title: string; description: string; category: string }>;
}

export interface SourceIo {
  fetch: (input: string, init?: RequestInit) => Promise<Response>;
  sleep: (ms: number) => Promise<void>;
  upstreamTimeoutMs?: number;
  budget: AbortSignal;
}

export interface SourceRead {
  reads: ParkRead[];
  failedParks: number;
  requests: number;
}

export interface ClosureSource<P extends SourcePark> {
  key: string;
  /// The source's own target-list RPC. It returns nothing while the source's
  /// switch is off, so an unarmed source asks nobody anything.
  targets: (db: DbClient) => PromiseLike<{ data: unknown; error: { code?: string } | null }>;
  /// The rows of `targets` this source can use; a row it cannot is dropped.
  parks: (rows: unknown) => P[];
  read: (parks: P[], io: SourceIo) => Promise<SourceRead>;
}

export interface SourceSummary {
  source: string;
  parks: number;
  requests: number;
  flagged: number;
  reopened: number;
  would_reopen: number;
  failed_parks: number;
  errors: number;
}

export const SOURCE_BUDGET_MS = 25_000;

/// What a source's record and settle calls are left after its reads, and the
/// least a source may be started with: with less, it reads nothing.
export const SOURCE_RESERVE_MS = 5_000;

export interface SourceDeps {
  serviceClient: () => DbClient;
  fetch: SourceIo['fetch'];
  sleep: SourceIo['sleep'];
  upstreamTimeoutMs?: number;
}

/// One source's whole run, or null when it has no park to read. It runs
/// after the NPS half, inside what is left of the request's wall clock
/// (`remainingMs`): with too little left it reads and records nothing and
/// counts every park as failed.
export async function sweepSource<P extends SourcePark>(
  source: ClosureSource<P>,
  deps: SourceDeps,
  remainingMs: number,
): Promise<SourceSummary | null> {
  const db = deps.serviceClient();
  const summary: SourceSummary = {
    source: source.key,
    parks: 0,
    requests: 0,
    flagged: 0,
    reopened: 0,
    would_reopen: 0,
    failed_parks: 0,
    errors: 0,
  };
  const { data, error } = await source.targets(db);
  if (error) {
    console.error('park-closures-sweep: source target list failed', { source: source.key, code: error.code });
    return { ...summary, errors: 1 };
  }
  const parks = source.parks(data);
  if (parks.length === 0) return null;
  summary.parks = parks.length;

  const readMs = Math.min(SOURCE_BUDGET_MS, remainingMs - SOURCE_RESERVE_MS);
  if (readMs < SOURCE_RESERVE_MS) {
    console.error('park-closures-sweep: no time left for a source', { source: source.key, parks: parks.length });
    return { ...summary, failed_parks: parks.length };
  }
  const read = await source.read(parks, {
    fetch: deps.fetch,
    sleep: deps.sleep,
    upstreamTimeoutMs: deps.upstreamTimeoutMs,
    budget: AbortSignal.timeout(readMs),
  });
  summary.requests = read.requests;
  summary.failed_parks = read.failedParks;
  for (const park of read.reads) {
    const { error: recordError } = await db.rpc('record_park_nps_alerts', {
      p_park_id: park.park_id,
      p_flags: park.flags,
      p_seen_alert_ids: [...new Set(park.seen)],
    });
    if (recordError) {
      console.error('park-closures-sweep: source record failed', { source: source.key, code: recordError.code });
      summary.errors++;
      continue;
    }
    summary.flagged += park.flags.length;
    const { data: settled, error: settleError } = await db.rpc('settle_park_alert_closures', {
      p_park_id: park.park_id,
      p_seen_alert_ids: [...new Set(park.seen)],
      p_complete: park.complete,
      p_alerts: park.alerts,
    });
    if (settleError) {
      console.error('park-closures-sweep: source settle failed', { source: source.key, code: settleError.code });
      summary.errors++;
      continue;
    }
    summary.reopened += settled?.[0]?.reopened ?? 0;
    summary.would_reopen += settled?.[0]?.would_reopen ?? 0;
  }
  return summary;
}

/// The sweep's answer with a source's summary beside the NPS one: 502 when
/// either half failed.
export function sweepResponse(body: Record<string, unknown>, failed: boolean, extra: SourceSummary | null): Response {
  const extraFailed = extra !== null && (extra.failed_parks > 0 || extra.errors > 0);
  return Response.json(extra ? { ...body, [extra.source]: extra } : body, { status: failed || extraFailed ? 502 : 200 });
}
