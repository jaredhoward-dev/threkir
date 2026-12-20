/// The connector's one-run tool (issue #1672): the summary list_recent_runs
/// gives plus the laps stored with the run. Moving time and per-kilometre
/// splits are not stored anywhere: every client works them out from the GPS
/// track, which the connector never reads.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { kmOf, type RunRow, summarizeRun } from './lib.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { dayContext, type TrainingPrefs, zoneFields } from './training.ts';

export interface RunDetailDeps {
  readTrainingPrefs: (token: string, userId: string) => Promise<TrainingPrefs | null>;
  /// The user's own run, or null; null too for a run whose source is left out.
  getRun: (token: string, userId: string, runId: string) => Promise<RunRow | null>;
  /// `metadata.laps` as stored, four keys a lap, in order.
  getRunLaps: (token: string, runId: string) => Promise<unknown[]>;
  /// Which of `runIds` were typed in rather than recorded.
  handEnteredRuns: (token: string, runIds: string[]) => Promise<Set<string>>;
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

type ToolContext = { http?: { authInfo?: { token: string; extra?: unknown } } };

export function registerRunTools(
  server: McpServer,
  deps: RunDetailDeps,
  now: () => number,
  authOf: (ctx: ToolContext) => { token: string; extra: { userId: string } },
): void {
  server.registerTool(
    'get_run',
    {
      title: 'Run detail',
      description:
        'One of your runs or other activities with its laps: the same summary list_recent_runs gives, plus each lap you marked (distance, time, pace), or an empty list when none were. Laps are only the ones marked during the run, not a split per kilometre or mile. Threkir cannot give Claude moving time or per-kilometre splits, so duration_s and every pace here are elapsed and include any stops: a slow pace may just be a run with stops in it. "entry" is "by_hand" when the run was typed in, so its time and distance are what the runner remembers, not a measurement. Takes a run_id from list_recent_runs.',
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
          `No run of yours that Claude can read has run_id ${args.run_id}. Apple Health, Health Connect, Strava and Garmin activities are left out.`,
        );
      }
      const [prefs, laps, byHand] = await Promise.all([
        deps.readTrainingPrefs(token, userId),
        deps.getRunLaps(token, row.id),
        deps.handEnteredRuns(token, [row.id]),
      ]);
      const day = dayContext(prefs, now());
      const timeZone = day.timeZone;
      const body = {
        ...zoneFields(day),
        run: { ...summarizeRun(row, timeZone, byHand.has(row.id)), laps: parseLaps(laps) },
      };
      return { content: [{ type: 'text' as const, text: JSON.stringify(body) }], structuredContent: body };
    },
  );
}
