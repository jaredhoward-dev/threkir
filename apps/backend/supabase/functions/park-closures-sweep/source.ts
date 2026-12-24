/// The shape every closure source after NPS takes (issue #1647, decisions
/// § 3199 and § 3277): pick the parks, read the source, record what may
/// affect a course. A source owns its own request shape, paging and pacing
/// and hands back flags built by the shared matching (./lib.ts). Recording
/// goes through the same RPC and the same review queue as an NPS alert, and a
/// source never closes a course.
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
  failed_parks: number;
  errors: number;
}

export const SOURCE_BUDGET_MS = 25_000;

export interface SourceDeps {
  serviceClient: () => DbClient;
  fetch: SourceIo['fetch'];
  sleep: SourceIo['sleep'];
  upstreamTimeoutMs?: number;
}

/// One source's whole run, or null when it has no park to read.
export async function sweepSource<P extends SourcePark>(
  source: ClosureSource<P>,
  deps: SourceDeps,
): Promise<SourceSummary | null> {
  const db = deps.serviceClient();
  const summary: SourceSummary = { source: source.key, parks: 0, requests: 0, flagged: 0, failed_parks: 0, errors: 0 };
  const { data, error } = await source.targets(db);
  if (error) {
    console.error('park-closures-sweep: source target list failed', { source: source.key, code: error.code });
    return { ...summary, errors: 1 };
  }
  const parks = source.parks(data);
  if (parks.length === 0) return null;
  summary.parks = parks.length;

  const read = await source.read(parks, {
    fetch: deps.fetch,
    sleep: deps.sleep,
    upstreamTimeoutMs: deps.upstreamTimeoutMs,
    budget: AbortSignal.timeout(SOURCE_BUDGET_MS),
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
  }
  return summary;
}

/// The sweep's answer with a source's summary beside the NPS one: 502 when
/// either half failed.
export function sweepResponse(body: Record<string, unknown>, failed: boolean, extra: SourceSummary | null): Response {
  const extraFailed = extra !== null && (extra.failed_parks > 0 || extra.errors > 0);
  return Response.json(extra ? { ...body, [extra.source]: extra } : body, { status: failed || extraFailed ? 502 : 200 });
}
