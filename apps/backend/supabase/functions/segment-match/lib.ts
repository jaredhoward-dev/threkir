/// The `segment-match` processor (issue #1313 Phase 1, decisions § 2392):
/// score one run's stored track against the catalogue segments near it, or
/// one batch of a launch backfill, and write the efforts, and why each park
/// course the run set out on got no time (issue #1446), as the service role.
/// The same pass, and two payloads of its own, score how much of its linked
/// route a run covered and time that route's segments by position (issue
/// #1636, decisions § 3011).
///
/// The timing rule is the canonical web matcher, bundled into
/// `_shared/segment_matcher.generated.js` (scripts/gen_edge_segment_matcher.mjs),
/// so the server, the web and the phone apply one rule. This file holds the
/// gate, the payload grammar and the scoring pass behind an injected client;
/// handler.ts maps outcomes to responses and index.ts wires the real client.

import type { DbClient } from '../_shared/database.ts';
import { timingSafeEqual } from '../_shared/webhook_security.ts';
import { gunzipCapped } from '../_shared/gunzip_capped.ts';
import {
  mergeSmoothedSidecar,
  needsSmoothedSidecar,
  sha256Hex,
  sidecarNamedFor,
  smoothedSidecarPath,
} from '../_shared/smoothed_sidecar.ts';
import {
  computeGlobalSegmentEfforts,
  diagnoseGlobalSegmentAttempts,
  GLOBAL_SEGMENT_MATCHER_VERSION,
  globalSegmentEffortPhysicsRefusal,
  globalSegmentGeometry,
  parseCourseCheckpoints,
  ROUTE_COVERAGE_VERSION,
  coversRoute,
  routeCoverage,
  routeSliceEfforts,
  trackExtent,
} from '../_shared/segment_matcher.generated.js';
import { assessSignalQuality, reviewFlags, SIGNAL_QUALITY_REVIEW_FLAGS, type SignalFlag } from './signal_quality.ts';

/// Runs one backfill batch scores. Each costs a track download and a matcher
/// pass, so 20 keeps a batch well inside the request clock; the next batch is
/// a job of its own.
export const BACKFILL_BATCH = 20;

/// The pad, in metres, around the track's extent when asking for candidates.
/// Above the matcher's 35 m tolerance, so no segment it could time is missed.
export const CANDIDATE_PAD_M = 50;

/// Candidate cap per run. A track meets a handful of segments; the cap is only
/// a bound on a pathological catalogue, and the RPC orders by id so a capped
/// read is the same set every time.
export const CANDIDATE_LIMIT = 1000;

/// Ids per `in` filter, the web's FEED_FOLLOWEE_CHUNK (decisions § 653).
export const IN_FILTER_CHUNK = 100;

/// The same compressed-size bound clip-public-track holds a track to.
export const MAX_TRACK_GZ_BYTES = 5 * 1024 * 1024;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

// ─────────────────────────── the caller gate ───────────────────────────

/// Every server key this project accepts, from the function's own env: each
/// value of SUPABASE_SECRET_KEYS (a JSON object keyed by key name) plus the
/// legacy SUPABASE_SERVICE_ROLE_KEY. The job worker presents one of them,
/// whichever it was deployed with, so the gate needs no secret of its own.
export function serviceKeys(getEnv: (name: string) => string | undefined): string[] {
  const keys: string[] = [];
  const raw = getEnv('SUPABASE_SECRET_KEYS');
  if (raw) {
    try {
      const parsed: unknown = JSON.parse(raw);
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) {
        for (const v of Object.values(parsed as Record<string, unknown>)) {
          if (typeof v === 'string' && v.length > 0) keys.push(v);
        }
      }
    } catch {
      // An unreadable variable contributes nothing; the legacy key may still.
    }
  }
  const legacy = getEnv('SUPABASE_SERVICE_ROLE_KEY');
  if (legacy) keys.push(legacy);
  return keys;
}

export type ServiceGate = 'not_configured' | 'no_key' | 'mismatch' | 'ok';

/// The key the caller presented: `apikey` (where both key generations travel,
/// internal/supakey) or else an `Authorization: Bearer`. Compared in constant
/// time against every accepted key, and never logged.
export function serviceGate(
  keys: readonly string[],
  apikey: string | null,
  authorization: string | null,
): ServiceGate {
  if (keys.length === 0) return 'not_configured';
  const auth = authorization ?? '';
  const presented = apikey || (auth.startsWith('Bearer ') ? auth.slice(7) : '');
  if (!presented) return 'no_key';
  let ok = false;
  for (const k of keys) {
    if (timingSafeEqual(presented, k)) ok = true;
  }
  return ok ? 'ok' : 'mismatch';
}

// ─────────────────────────── the payload ───────────────────────────

export type SegmentMatchPayload =
  | { kind: 'run'; runId: string }
  | { kind: 'backfill'; segmentId: string; afterRunId: string | null }
  | { kind: 'coverage_run'; runId: string }
  | { kind: 'coverage_route'; routeId: string; afterRunId: string | null };

/// The shapes the queue carries: `{run_id}` or `{segment_id, after_run_id?}`
/// (migration 20271117002392), and `{coverage_run_id}` or
/// `{coverage_route_id, after_run_id?}` (migration 20280216110000): exactly one
/// selector, with `after_run_id` only beside one that walks runs, and any other
/// key ignored. Anything else is null, a permanent refusal. The job worker
/// checks the same thing first (handler_segment_match.go); both replay
/// `fixtures/segment_match_payloads.json`.
export function parsePayload(body: unknown): SegmentMatchPayload | null {
  if (!body || typeof body !== 'object' || Array.isArray(body)) return null;
  const b = body as Record<string, unknown>;
  const isId = (v: unknown): v is string => typeof v === 'string' && UUID.test(v);
  const selectors = (['run_id', 'segment_id', 'coverage_run_id', 'coverage_route_id'] as const).filter((k) => k in b);
  if (selectors.length !== 1) return null;
  const selector = selectors[0];
  const id = b[selector];
  if (!isId(id)) return null;
  if (selector === 'run_id' || selector === 'coverage_run_id') {
    if ('after_run_id' in b) return null;
    return { kind: selector === 'run_id' ? 'run' : 'coverage_run', runId: id };
  }
  const after = b.after_run_id ?? null;
  if (after !== null && !isId(after)) return null;
  return selector === 'segment_id'
    ? { kind: 'backfill', segmentId: id, afterRunId: after }
    : { kind: 'coverage_route', routeId: id, afterRunId: after };
}

// ─────────────────────────── the track ───────────────────────────

type StoredPoint = { lat: number; lng: number; [k: string]: unknown };

function finite(v: unknown): v is number {
  return typeof v === 'number' && Number.isFinite(v);
}

/// The stored track as the matcher reads it, or null when any element is not
/// a point with finite lat and lng. The matcher times nothing over such a
/// track (a null element throws, a non-numeric coordinate measures NaN), and
/// null keeps that outcome as a final `unreadable`.
export function readPoints(raw: unknown): StoredPoint[] | null {
  if (!Array.isArray(raw)) return null;
  for (const p of raw) {
    if (!p || typeof p !== 'object' || !finite((p as StoredPoint).lat) || !finite((p as StoredPoint).lng)) {
      return null;
    }
  }
  return raw as StoredPoint[];
}

// ─────────────────────────── the catalogue ───────────────────────────

export interface CandidateRow {
  id: string;
  waypoints: unknown;
  distance_m: number | string;
  start_gate_lat?: number | null;
  start_gate_lng?: number | null;
  start_gate_bearing_deg?: number | null;
  start_gate_half_width_m?: number | null;
  end_gate_lat?: number | null;
  end_gate_lng?: number | null;
  end_gate_bearing_deg?: number | null;
  end_gate_half_width_m?: number | null;
}

export interface CheckpointRow {
  /// The park course's own id, which its attempts are keyed by.
  id?: string;
  global_segment_id: string;
  checkpoints: unknown;
}

export type Geometry = ReturnType<typeof globalSegmentGeometry>;

/// The candidates one pass scores: the segments near the track's extent, and
/// every segment the run already holds an effort on (`global_segments_held_by_run`,
/// decisions § 2944), once each, ordered by id as both lookups are. A course
/// line can move further from the track than the extent pad reaches; its
/// stored effort is then judged against the new line, and the write removes
/// it when the new line no longer times it, rather than the pass leaving it
/// untouched on the board.
export function withHeldSegments<T extends { id: string }>(near: readonly T[], held: readonly T[]): T[] {
  const byId = new Map<string, T>();
  for (const row of near) byId.set(row.id, row);
  for (const row of held) if (!byId.has(row.id)) byId.set(row.id, row);
  return [...byId.values()].sort((a, b) => (a.id < b.id ? -1 : a.id > b.id ? 1 : 0));
}

/// The candidates the matcher may score, each with its geometry built by the
/// web module's own `globalSegmentGeometry` (polyline, length and the start
/// and end lines, decisions § 2402). A park course's checkpoints are part of
/// its rule, so a course whose list `parseCourseCheckpoints` cannot read is
/// left out — not scored, and so not a candidate whose effort the write may
/// remove.
export function scorableGeometries(
  candidates: readonly CandidateRow[],
  checkpointRows: readonly CheckpointRow[],
): { ids: string[]; geometries: Geometry[] } {
  const checkpoints = new Map<string, { lat: number; lng: number }[] | null>();
  for (const row of checkpointRows) {
    checkpoints.set(row.global_segment_id, parseCourseCheckpoints(row.checkpoints));
  }
  const ids: string[] = [];
  const geometries: Geometry[] = [];
  for (const seg of candidates) {
    const cps = checkpoints.get(seg.id);
    if (cps === null) continue;
    ids.push(seg.id);
    geometries.push(globalSegmentGeometry(seg, cps));
  }
  return { ids, geometries };
}

// ─────────────────────────── why no time ───────────────────────────

/// One `diagnoseGlobalSegmentAttempts` result (the web `CourseAttempt`).
export type Attempt = {
  outcome: string;
  progressM: number;
  courseM: number;
  missedCheckpoint: number | null;
  checkpointCount: number;
  startedAt: string;
} | null;

// A type alias, not an interface: only an alias gets the implicit index
// signature that lets the rows pass as the RPC's `Json` argument.
export type AttemptRow = {
  park_course_id: string;
  outcome: string;
  progress_m: number;
  course_m: number;
  missed_checkpoint: number | null;
  checkpoint_count: number;
  started_at: string;
};

/// The `record_park_course_attempts` payload (issue #1446): one row per
/// scored candidate that is a park course and that the run set out on without
/// a time. A catalogue segment that is no park course has no attempt to keep.
/// The database keeps a row only for a course the run chose (decisions § 3095),
/// reading `started_at` against the group-run window as it reads an effort's.
export function attemptRows(
  ids: readonly string[],
  attempts: readonly Attempt[],
  checkpointRows: readonly CheckpointRow[],
): AttemptRow[] {
  const courseOf = new Map<string, string>();
  for (const row of checkpointRows) {
    if (typeof row.id === 'string') courseOf.set(row.global_segment_id, row.id);
  }
  const rows: AttemptRow[] = [];
  for (let i = 0; i < ids.length; i++) {
    const a = attempts[i];
    const course = courseOf.get(ids[i]);
    if (!a || !course) continue;
    rows.push({
      park_course_id: course,
      outcome: a.outcome,
      progress_m: a.progressM,
      course_m: a.courseM,
      missed_checkpoint: a.missedCheckpoint,
      checkpoint_count: a.checkpointCount,
      started_at: a.startedAt,
    });
  }
  return rows;
}

/// Fills in a `mocked_location` attempt for each course whose completed effort
/// the physics check refused for a mocked fix (decisions § 2629). The runner
/// reached the finish, so the progress is the whole course; the length and
/// checkpoint count are the diagnosis's own (`Math.max(1, round(distance_m))`).
export function withMockedAttempts(
  attempts: readonly Attempt[],
  mocked: readonly boolean[],
  efforts: readonly ({ started_at: string } | null)[],
  geometries: readonly { distance_m: number; checkpoints?: readonly unknown[] | null }[],
): Attempt[] {
  return attempts.map((a, i) => {
    const effort = efforts[i];
    if (!mocked[i] || !effort) return a;
    const courseM = Math.max(1, Math.round(geometries[i].distance_m));
    return {
      outcome: 'mocked_location',
      progressM: courseM,
      courseM,
      missedCheckpoint: null,
      checkpointCount: geometries[i].checkpoints?.length ?? 0,
      startedAt: effort.started_at,
    };
  });
}

// ─────────────────────────── one run ───────────────────────────

export type RunOutcome =
  /// Efforts written for the stored bytes.
  | 'recorded'
  /// The run is gone, or has no track: nothing to score, nothing to retry.
  | 'missing'
  | 'no_track'
  /// The stored object is not a readable track (too large, not gzip, not a
  /// point array). Retrying reads the same bytes, so this is final.
  | 'unreadable'
  /// The row names a track whose bytes are not uploaded yet. Final: the
  /// upload's own trigger on storage.objects queues the run again.
  | 'track_not_uploaded'
  /// The bytes changed under the pass and the write was refused. Transient:
  /// the rewrite queued a fresh job too, and retrying this one costs a pass.
  | 'stale';

export interface RunResult {
  outcome: RunOutcome;
  matched: number;
}

interface RunSource {
  user_id: string;
  track_url: string;
  track_version: string;
  metadata: unknown;
}

/// A run's stored line as every pass reads it, or the final outcome that
/// leaves nothing to score. Throws on a failed database or Storage read.
async function loadRunTrack(
  client: DbClient,
  runId: string,
): Promise<{ src: RunSource; points: StoredPoint[] } | RunOutcome> {
  const { data: sources, error: srcErr } = await client.rpc('segment_match_run_source', {
    p_run_id: runId,
  });
  if (srcErr) throw new Error(`run source read failed (${srcErr.code ?? 'unknown'})`);
  const src = Array.isArray(sources) ? sources[0] : undefined;
  if (!src) return 'missing';
  if (!src.track_url) return 'no_track';
  if (!src.track_version) return 'track_not_uploaded';

  const { data: blob, error: dlErr } = await client.storage.from('runs').download(src.track_url);
  if (dlErr || !blob) {
    // The object row exists (it has a version), so a failed download is the
    // Storage API, not a missing upload: transient.
    throw new Error('track download failed');
  }
  const gz = new Uint8Array(await blob.arrayBuffer());
  if (gz.byteLength > MAX_TRACK_GZ_BYTES) return 'unreadable';

  let trackBytes: Uint8Array<ArrayBuffer>;
  let parsed: unknown;
  try {
    trackBytes = await gunzipCapped(gz);
    parsed = JSON.parse(new TextDecoder().decode(trackBytes));
  } catch {
    // Not gzip, past the inflated-size cap (InflateLimitError), or not JSON.
    return 'unreadable';
  }
  let points = readPoints(parsed);
  if (!points) return 'unreadable';

  // The owner's run-detail line merges the job worker's smoothed sidecar when
  // the run names it for these exact bytes (data.ts fetchOwnerTrack), so the
  // server scores that same line. Any failure to read it leaves the raw line.
  if (needsSmoothedSidecar(points)) {
    try {
      const sha256 = await sha256Hex(trackBytes);
      if (sidecarNamedFor(src.metadata, sha256)) {
        const { data: sc, error: scErr } = await client.storage
          .from('runs')
          .download(smoothedSidecarPath(src.user_id, runId));
        if (!scErr && sc) {
          const scGz = new Uint8Array(await sc.arrayBuffer());
          if (scGz.byteLength <= MAX_TRACK_GZ_BYTES) {
            const sidecar = JSON.parse(new TextDecoder().decode(await gunzipCapped(scGz)));
            points = mergeSmoothedSidecar(points, sidecar, { points: points.length, sha256 });
          }
        }
      }
    } catch {
      // auxiliary: the raw line stands
    }
  }
  return { src: src as RunSource, points };
}

// ─────────────────────────── the linked route ───────────────────────────

export type CoverageOutcome =
  /// The coverage and the route's segment efforts are written for these bytes.
  | 'recorded'
  /// The run links no route its runner can see: nothing to score.
  | 'unlinked'
  | 'missing'
  /// The track or the route's line changed under the pass. Transient.
  | 'stale';

interface RouteSegmentRow {
  id: string;
  start_distance_m: number | string;
  end_distance_m: number | string;
}

/// Score a run's line against the route it is linked to: how much of the
/// route it covered, in order, and the time over each of the route's segments
/// read at the run's position on the line (issue #1636, decisions § 3011).
/// The line is the one the runner can see, so for someone else's route it may
/// begin `line_start_m` into the route the segments are measured along; a
/// segment that starts before it or ends past it is not timed.
/// Throws on a failed read or write.
export async function scoreRouteCoverage(
  client: DbClient,
  runId: string,
  points: readonly StoredPoint[],
  trackVersion: string,
): Promise<CoverageOutcome> {
  const { data: sources, error: srcErr } = await client.rpc('route_coverage_run_source', { p_run_id: runId });
  if (srcErr) throw new Error(`route source read failed (${srcErr.code ?? 'unknown'})`);
  const src = Array.isArray(sources) ? sources[0] : undefined;
  if (!src) {
    // No link, or one to a route the runner can no longer see. What an earlier
    // pass wrote for such a route would go on ranking, so it goes.
    const { data: cleared, error: clearErr } = await client.rpc('clear_unseen_route_coverage', { p_run_id: runId });
    if (clearErr) throw new Error(`route coverage clear failed (${clearErr.code ?? 'unknown'})`);
    return cleared === false ? 'stale' : 'unlinked';
  }

  const line = readPoints(src.waypoints);
  const lineStartM = Number(src.line_start_m ?? 0);
  const segments: RouteSegmentRow[] = Array.isArray(src.segments)
    ? src.segments as unknown as RouteSegmentRow[]
    : [];
  const coverage = line ? routeCoverage(line, points) : null;
  const timed = line
    ? routeSliceEfforts(
      line,
      points,
      segments.map((s) => ({
        startM: Number(s.start_distance_m) - lineStartM,
        endM: Number(s.end_distance_m) - lineStartM,
      })),
    )
    : segments.map(() => null);
  const efforts: { segment_id: string; time_seconds: number; started_at: string }[] = [];
  for (let i = 0; i < segments.length; i++) {
    const eff = timed[i];
    if (eff) efforts.push({ segment_id: segments[i].id, time_seconds: eff.timeSeconds, started_at: eff.startedAt });
  }

  const { data: status, error: recErr } = await client.rpc('record_route_coverage', {
    p_run_id: runId,
    p_track_version: trackVersion,
    p_route_id: src.route_id,
    p_line_md5: src.line_md5,
    p_measure_version: ROUTE_COVERAGE_VERSION,
    p_segments: segments.map((s) => s.id),
    p_efforts: efforts,
    // Left out when there was nothing to judge: the write then clears the score.
    ...(coverage
      ? {
        p_route_m: coverage.routeM,
        p_covered_m: coverage.coveredM,
        p_reversed: coverage.reversed,
        p_is_attempt: coversRoute(coverage),
      }
      : {}),
  });
  if (recErr) throw new Error(`route coverage write failed (${recErr.code ?? 'unknown'})`);
  if (status === 'recorded' || status === 'unlinked' || status === 'missing' || status === 'stale') return status;
  throw new Error('route coverage write answered nothing');
}

/// Score only a run's linked route, for a run whose link, route line or route
/// segments changed while its track did not. The catalogue efforts are not
/// touched: re-scoring those is its own decision (decisions § 2621).
export async function scoreRunCoverage(
  client: DbClient,
  runId: string,
): Promise<{ outcome: CoverageOutcome | RunOutcome }> {
  const loaded = await loadRunTrack(client, runId);
  if (typeof loaded === 'string') return { outcome: loaded };
  return { outcome: await scoreRouteCoverage(client, runId, loaded.points, loaded.src.track_version) };
}

/// Score one run. Throws on a failed database or Storage read, which the
/// handler reports as a transient failure (the job is retried); every other
/// outcome is returned.
export async function scoreRun(
  client: DbClient,
  runId: string,
  reviewTable: Readonly<Record<number, readonly SignalFlag[]>> = SIGNAL_QUALITY_REVIEW_FLAGS,
): Promise<RunResult> {
  const none = (outcome: RunOutcome): RunResult => ({ outcome, matched: 0 });

  const loaded = await loadRunTrack(client, runId);
  if (typeof loaded === 'string') return none(loaded);
  const { src, points } = loaded;

  // The web module's extent (segments/track_extent.ts), from the bundle.
  const extent = trackExtent(points);
  if (!extent) return none('unreadable');

  const { data: candidates, error: candErr } = await client.rpc('global_segments_in_bbox', {
    p_min_lat: extent.minLat,
    p_min_lng: extent.minLng,
    p_max_lat: extent.maxLat,
    p_max_lng: extent.maxLng,
    p_pad_m: CANDIDATE_PAD_M,
    p_limit: CANDIDATE_LIMIT,
  });
  if (candErr) throw new Error(`candidate read failed (${candErr.code ?? 'unknown'})`);
  // Fail closed: without the held segments a moved line's stale effort would
  // stay on the board, so the job retries instead.
  const { data: held, error: heldErr } = await client.rpc('global_segments_held_by_run', { p_run_id: runId });
  if (heldErr) throw new Error(`held segment read failed (${heldErr.code ?? 'unknown'})`);
  const rows = withHeldSegments((candidates ?? []) as CandidateRow[], (held ?? []) as CandidateRow[]);

  const checkpointRows: CheckpointRow[] = [];
  if (rows.length > 0) {
    // Chunked: up to CANDIDATE_LIMIT ids is past the in-filter bound, where a
    // gateway can answer an empty match.
    const ids = rows.map((r) => r.id);
    for (let i = 0; i < ids.length; i += IN_FILTER_CHUNK) {
      const { data: cps, error: cpErr } = await client
        .from('park_courses')
        .select('id, global_segment_id, checkpoints')
        .in('global_segment_id', ids.slice(i, i + IN_FILTER_CHUNK));
      // Fail closed: without the checkpoints a course would time a run that
      // cut it.
      if (cpErr) throw new Error(`checkpoint read failed (${cpErr.code ?? 'unknown'})`);
      checkpointRows.push(...((cps ?? []) as CheckpointRow[]));
    }
  }

  const { ids, geometries } = scorableGeometries(rows, checkpointRows);
  const results = computeGlobalSegmentEfforts(points, geometries);

  // The physics check (issue #1455) reads the run's activity: a ride is held
  // to its own ceiling and not to the on-foot world bests. Read only for a
  // run near a segment, and fail closed: without it nothing is
  // written and the job retries. Every write below that follows from the type
  // refuses one the owner has changed since (decisions § 3381).
  let activityType: string | null = null;
  if (ids.length > 0) {
    const { data: run, error: runErr } = await client
      .from('runs')
      .select('activity_type')
      .eq('id', runId)
      .maybeSingle();
    if (runErr) throw new Error(`run activity read failed (${runErr.code ?? 'unknown'})`);
    if (!run) return none('missing');
    activityType = run.activity_type;
  }

  const efforts: { global_segment_id: string; time_seconds: number; started_at: string; matched_by: string }[] = [];
  const refused = ids.map(() => false);
  const mocked = ids.map(() => false);
  for (let i = 0; i < ids.length; i++) {
    const eff = results[i];
    // A refused effort is left out of the efforts while its segment stays a
    // candidate, so record_segment_match also removes one stored for it, and
    // the refusal reason goes to the log. Its span is not a timed one to the
    // diagnosis below, so it hides no other course's attempt. A mocked fix is
    // the one refusal the runner is told about (`mocked_location`, decisions
    // § 2629): they fix it by recording again. The speed refusals stay
    // log-only until the review state can hold them instead.
    const refusal = eff ? globalSegmentEffortPhysicsRefusal(points, eff, geometries[i].distance_m, activityType) : null;
    if (refusal) {
      refused[i] = true;
      mocked[i] = refusal === 'mocked_location';
      console.warn(`segment-match: effort refused by the physics check (${refusal}) on segment ${ids[i]}`);
      continue;
    }
    if (eff) {
      efforts.push({
        global_segment_id: ids[i],
        time_seconds: eff.time_seconds,
        started_at: eff.started_at,
        matched_by: eff.matched_by,
      });
    }
  }

  const readActivityType = activityType ?? undefined;
  const { data: status, error: recErr } = await client.rpc('record_segment_match', {
    p_run_id: runId,
    p_track_version: src.track_version,
    p_min_lat: extent.minLat,
    p_min_lng: extent.minLng,
    p_max_lat: extent.maxLat,
    p_max_lng: extent.maxLng,
    p_candidates: ids,
    p_efforts: efforts,
    p_activity_type: readActivityType,
  });
  if (recErr) throw new Error(`effort write failed (${recErr.code ?? 'unknown'})`);
  if (status === 'stale') return none('stale');
  if (status === 'missing') return none('missing');

  // Every pass replaces the run's attempts, an empty list included, so a run
  // re-scored onto a time (or off a moved course) keeps none it no longer has.
  // The efforts are committed by now and the attempts only explain a missing
  // time, so a failure here is logged and the pass still counts as recorded:
  // it must never cost the run its times (layered resilience).
  try {
    const attempts = attemptRows(
      ids,
      withMockedAttempts(diagnoseGlobalSegmentAttempts(points, geometries, undefined, refused), mocked, results, geometries),
      checkpointRows,
    );
    const { data: attStatus, error: attErr } = await client.rpc('record_park_course_attempts', {
      p_run_id: runId,
      p_track_version: src.track_version,
      p_matcher_version: GLOBAL_SEGMENT_MATCHER_VERSION,
      p_attempts: attempts,
      p_activity_type: readActivityType,
    });
    if (attErr) throw new Error(`attempt write failed (${attErr.code ?? 'unknown'})`);
    if (attStatus === 'stale') return none('stale');
    if (attStatus === 'missing') return none('missing');
  } catch (e) {
    console.error('segment-match: park course attempts not recorded:', e instanceof Error ? e.message : 'unknown');
  }

  // Signal-quality findings (issue #1455, decisions § 2640), logged for
  // tuning. Only for a run near a catalogue segment, and an auxiliary write
  // like the attempts above, so a failure here never costs the run its times.
  // A flag its version's review set names then asks the database to hold the
  // run's undecided times for a person (§ 2694); the database reads the flags
  // from the row just stored and does nothing while its gate is off.
  if (ids.length > 0) {
    try {
      const quality = assessSignalQuality(points, src.metadata, activityType);
      const { data: sqStatus, error: sqErr } = await client.rpc('record_run_signal_quality', {
        p_run_id: runId,
        p_track_version: src.track_version,
        p_detector_version: quality.version,
        p_findings: quality.findings,
        p_flags: quality.flags,
        p_activity_type: readActivityType,
      });
      if (sqErr) throw new Error(`signal quality write failed (${sqErr.code ?? 'unknown'})`);
      if (quality.flags.length > 0) {
        console.info(`segment-match: signal-quality flags: ${quality.flags.join(',')}`);
      }
      const review = reviewFlags(quality, reviewTable);
      if (sqStatus === 'recorded' && review.length > 0) {
        try {
          const { data: held, error: holdErr } = await client.rpc('review_run_signal_quality', {
            p_run_id: runId,
            p_track_version: src.track_version,
            p_detector_version: quality.version,
            p_review_flags: review,
            p_activity_type: readActivityType,
          });
          if (holdErr) throw new Error(`signal quality review failed (${holdErr.code ?? 'unknown'})`);
          if (held === 'held') console.info(`segment-match: times held for review on ${review.join(',')}`);
        } catch (e) {
          console.error('segment-match: signal quality review not applied:', e instanceof Error ? e.message : 'unknown');
        }
      }
    } catch (e) {
      console.error('segment-match: signal quality not recorded:', e instanceof Error ? e.message : 'unknown');
    }
  }

  // The run's linked route, scored last so nothing above waits on it. The
  // catalogue efforts are committed by now; a failure here fails the pass so
  // the job runs again, and every write above is the same on the second run.
  const coverage = await scoreRouteCoverage(client, runId, points, src.track_version);
  if (coverage === 'stale') return none('stale');
  return { outcome: 'recorded', matched: efforts.length };
}
