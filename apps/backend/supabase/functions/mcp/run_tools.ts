/// The connector's one-run tool (issue #1672): the summary list_recent_runs
/// gives, the laps stored with the run, and its moving time and per-km and
/// per-mile splits. Those last two the job worker works out from the stored
/// track by the run page's own rule (decisions § 3123) and mcp_run_motion
/// returns only while they still describe the track, so the connector never
/// reads a track itself.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { reportFailure, type ReportFailure } from './failures.ts';
import { kmOf, type RunRow, summarizeRun } from './lib.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { dayContext, type TrainingPrefs, zoneFields } from './training.ts';
import type { ReadCanUndo } from './undoable.ts';

export interface RunDetailDeps {
  readTrainingPrefs: (token: string, userId: string) => Promise<TrainingPrefs | null>;
  /// The user's own run, or null; null too for a run whose source is left out.
  getRun: (token: string, userId: string, runId: string) => Promise<RunRow | null>;
  /// `metadata.laps` as stored, four keys a lap, in order.
  getRunLaps: (token: string, runId: string) => Promise<unknown[]>;
  /// Which of `runIds` were typed in rather than recorded.
  handEnteredRuns: (token: string, runIds: string[]) => Promise<Set<string>>;
  /// mcp_run_motion: the stored moving time and splits of those of `runIds`
  /// that have current ones. A run missing from the map has none.
  runMotion: (token: string, runIds: string[]) => Promise<Map<string, RunMotion>>;
  reportFailure?: ReportFailure;
}

/// Moving time and splits are an extra on a run that is already read, so a
/// failure there is reported and leaves them unknown instead of losing the run.
export async function readMotion(deps: RunDetailDeps, token: string, runIds: string[]): Promise<Map<string, RunMotion>> {
  try {
    return await deps.runMotion(token, runIds);
  } catch (e) {
    await reportFailure(deps.reportFailure, 'run motion', e);
    return new Map();
  }
}

export interface RunMotion {
  moving_time_s: number | null;
  splits_km: unknown;
  splits_mi: unknown;
}

export interface Split {
  split: number;
  distance_km: number;
  /// Elapsed clock time over the split's distance, per km even in the mile list.
  pace_s_per_km: number | null;
  elevation_m: number | null;
}

export interface Lap {
  lap: number;
  start_offset_s: number | null;
  distance_km: number;
  duration_s: number;
  pace_s_per_km: number | null;
}

const num = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) && v >= 0 ? v : null);

/// The bag has no schema, so a malformed lap is dropped, never passed through.
export function parseLaps(raw: readonly unknown[]): Lap[] {
  const out: Lap[] = [];
  for (const entry of raw) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) continue;
    const e = entry as Record<string, unknown>;
    const metres = num(e.distance_m);
    const seconds = num(e.duration_s);
    if (metres === null || seconds === null) continue;
    const offset = num(e.start_offset_s);
    out.push({
      lap: num(e.index) ?? out.length + 1,
      start_offset_s: offset === null ? null : Math.round(offset),
      distance_km: kmOf(metres),
      duration_s: Math.round(seconds),
      pace_s_per_km: metres >= 10 && seconds > 0 ? Math.round(seconds / (metres / 1000)) : null,
    });
  }
  return out;
}

const int = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? Math.round(v) : null);

/// The stored list as four keys a split; a malformed entry is dropped. Null
/// when there is no list at all, so "not worked out" never reads as "no splits".
export function parseSplits(raw: unknown): Split[] | null {
  if (!Array.isArray(raw)) return null;
  const out: Split[] = [];
  for (const entry of raw) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) continue;
    const e = entry as Record<string, unknown>;
    const metres = num(e.distance_m);
    if (metres === null) continue;
    const pace = num(e.pace_s_per_km);
    out.push({
      split: num(e.n) ?? out.length + 1,
      distance_km: kmOf(metres),
      pace_s_per_km: pace === null || pace === 0 ? null : Math.round(pace),
      elevation_m: int(e.elevation_m),
    });
  }
  return out;
}

/// Moving time and its pace for one run. Moving time is null, never 0, when
/// it is unknown; the pace needs both it and at least 10 m.
export function movingFields(motion: RunMotion | undefined, distanceM: number): {
  moving_time_s: number | null;
  moving_pace_s_per_km: number | null;
} {
  const moving = motion ? num(motion.moving_time_s) : null;
  const seconds = moving === null || moving === 0 ? null : Math.round(moving);
  return {
    moving_time_s: seconds,
    moving_pace_s_per_km: seconds !== null && distanceM >= 10 ? Math.round(seconds / (distanceM / 1000)) : null,
  };
}

type ToolContext = { http?: { authInfo?: { token: string; extra?: unknown } } };

export function registerRunTools(
  server: McpServer,
  deps: RunDetailDeps,
  now: () => number,
  authOf: (ctx: ToolContext) => { token: string; extra: { userId: string } },
  canUndoRuns: ReadCanUndo,
): void {
  server.registerTool(
    'get_run',
    {
      title: 'Run detail',
      description:
        'One of your runs or other activities: the same summary list_recent_runs gives, plus its moving time and splits and each lap you marked. duration_s and pace_s_per_km are elapsed and include every stop; moving_time_s and moving_pace_s_per_km leave the stops out, the figures the run page leads with, so a run with stops has a moving pace faster than its elapsed one. splits_km and splits_mi are the run page\'s splits, one per kilometre or mile (a last part-split when it is over 50 m): distance, pace per kilometre over the split\'s clock time (stops inside a split count), and its net climb in metres. Moving time and splits are null when the run has no timed GPS track (typed in, or a result with no track) or they have not been worked out yet, which happens shortly after a run is saved, or could not be read just now. laps are only the ones the runner marked during the run (distance, time, pace), or an empty list. "entry" is "by_hand" when the run was typed in, so its time and distance are what the runner remembers, not a measurement. "can_undo" is as in list_recent_runs: true only for a run you logged yourself that undo_manual_run would take back now. Takes a run_id from list_recent_runs.',
      inputSchema: fromJsonSchema<{ run_id: string }>({
        type: 'object',
        properties: { run_id: { type: 'string', pattern: UUID_PATTERN, description: "The run's run_id." } },
        required: ['run_id'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      const { token, extra: { userId } } = authOf(ctx);
      const refusal = (text: string) => ({ content: [{ type: 'text' as const, text }], isError: true });
      if (!isUuid(args.run_id)) return refusal('"run_id" is not a run id.');
      const row = await deps.getRun(token, userId, args.run_id);
      if (!row) {
        return refusal(
          `No run of yours that a connected app can read has run_id ${args.run_id}. Apple Health, Health Connect, Strava and Garmin activities are left out.`,
        );
      }
      const [prefs, laps, byHand, motions, canUndo] = await Promise.all([
        deps.readTrainingPrefs(token, userId),
        deps.getRunLaps(token, row.id),
        deps.handEnteredRuns(token, [row.id]),
        readMotion(deps, token, [row.id]),
        canUndoRuns(token, [row.id]),
      ]);
      const motion = motions.get(row.id);
      const day = dayContext(prefs, now());
      const timeZone = day.timeZone;
      const body = {
        ...zoneFields(day),
        run: {
          ...summarizeRun(row, timeZone, byHand.has(row.id)),
          ...movingFields(motion, row.distance_m),
          splits_km: motion ? parseSplits(motion.splits_km) : null,
          splits_mi: motion ? parseSplits(motion.splits_mi) : null,
          laps: parseLaps(laps),
          can_undo: canUndo(row.id),
        },
      };
      return { content: [{ type: 'text' as const, text: JSON.stringify(body) }], structuredContent: body };
    },
  );
}
