/// Input shapes and error mapping for the connector's training writes (issue
/// #1650, decisions § 3045): log_manual_run and move_planned_workout.
///
/// As with the session plan writes (session_writes.ts), the connector role
/// holds no table write privilege: each tool calls one SECURITY DEFINER
/// function (migrations 20280221110000, 20280310110000) that checks the grant's session, the
/// `mcp_training_write` flag, ownership and every rule the app's own form
/// applies. This file shapes what goes in and turns the function's refusals
/// into the text Claude reads.

export const MANUAL_RUN_ACTIVITY_TYPES = ['run', 'walk', 'hike', 'cycle', 'stroller'] as const;
export type ManualRunActivityType = (typeof MANUAL_RUN_ACTIVITY_TYPES)[number];

/// MAX_RUN_DURATION_S (web runs/run_duration.ts), an exclusive bound: the web
/// form refuses a total of 864000 s or more, because exactly 864000 s is the
/// placeholder a repaired run carries (decisions § 2464).
export const MANUAL_RUN_MAX_DURATION_S = 864_000;
/// The function's bound on a single activity (decisions § 3045).
export const MANUAL_RUN_MAX_DISTANCE_M = 2_000_000;
export const MANUAL_RUN_MAX_ELEVATION_M = 20_000;
export const MANUAL_RUNS_A_DAY = 30;

/// A caller-chosen id for one logical write, stored as `mcp:<request_id>` in
/// external_id so a retried call returns the first write (decisions § 3045).
export const REQUEST_ID_PATTERN = '^[A-Za-z0-9_-]{8,64}$';
export const REQUEST_ID_SCHEMA = {
  type: 'string',
  pattern: REQUEST_ID_PATTERN,
  description:
    'A new UUID you make up for this one write. Send the same request_id again only to retry the same write (after a timeout or a lost reply): a repeat returns the first result and adds nothing.',
} as const;

// Type aliases rather than interfaces: a payload must pass as supabase-js
// `Json` and a result as a tool's structuredContent (session_writes.ts).

export type ManualRunPayload = {
  activity_type?: ManualRunActivityType;
  started_at: string;
  distance_m: number;
  duration_s: number;
  elevation_gain_m?: number | null;
  request_id?: string;
};

export type RunVisibility = 'public' | 'followers' | 'private';

export type ManualRunResult = {
  run_id: string;
  started_at: string;
  visibility: RunVisibility;
  /// True when an earlier call with the same request_id logged this run.
  repeated: boolean;
};

export type MoveWorkoutResult = {
  workout_id: string;
  from_date: string;
  to_date: string;
  /// The workout that was on `to_date` and took `from_date`, or null.
  swapped_workout_id: string | null;
};

export class TrainingWriteError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

/// The SQLSTATEs migration 20280221110000 raises: invalid, not the caller's,
/// writes off or the session gone, the daily create cap.
export const TRAINING_WRITE_CODES = ['MCPV1', 'MCPN1', 'MCPF1', 'MCPL1'] as const;

/// A refusal the functions raised on purpose becomes a TrainingWriteError;
/// anything else stays an infrastructure failure named by its code, never by
/// its message.
export function trainingWriteFailure(error: { code?: string; message: string }, fallback: string): Error {
  if (error.code && (TRAINING_WRITE_CODES as readonly string[]).includes(error.code)) {
    return new TrainingWriteError(error.code, error.message);
  }
  return new Error(error.code ?? fallback);
}

export type TrainingWriteTool = 'log_manual_run' | 'move_planned_workout';

/// The text Claude gets for a refusal, or null for anything else, which the
/// tool rethrows rather than dress up.
export function trainingWriteErrorText(err: unknown, tool: TrainingWriteTool): string | null {
  if (!(err instanceof TrainingWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return tool === 'log_manual_run' ? `The run was not logged: ${err.message}` : `The workout was not moved: ${err.message}`;
    case 'MCPN1':
      return `${err.message} Call get_training_plan for the workout_id of each planned workout; only your own plans can be changed.`;
    case 'MCPF1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

/// A timestamp with its offset: a bare local time would be read in the
/// server's zone and land the entry on the wrong day. The source doubles as a
/// tool schema's `pattern`.
export const TIMESTAMP_WITH_OFFSET_PATTERN = '^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}(:\\d{2}(\\.\\d+)?)?(Z|[+-]\\d{2}:\\d{2})$';
const ISO_WITH_OFFSET = new RegExp(TIMESTAMP_WITH_OFFSET_PATTERN);
export const isTimestampWithOffset = (v: string): boolean => ISO_WITH_OFFSET.test(v) && !Number.isNaN(Date.parse(v));

const ISO_DATE = /^(\d{4})-(\d{2})-(\d{2})$/;
export function isIsoDate(v: string): boolean {
  const m = ISO_DATE.exec(v);
  if (!m) return false;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])));
  return d.toISOString().slice(0, 10) === v;
}

/// Only the fields the function reads; an absent activity type is a run, as
/// the app's form defaults it.
export function manualRunPayload(args: ManualRunPayload): ManualRunPayload {
  return {
    activity_type: args.activity_type ?? 'run',
    started_at: args.started_at,
    distance_m: args.distance_m,
    duration_s: args.duration_s,
    ...(args.elevation_gain_m === undefined || args.elevation_gain_m === null
      ? {}
      : { elevation_gain_m: args.elevation_gain_m }),
    ...(args.request_id === undefined ? {} : { request_id: args.request_id }),
  };
}

export function runVisibility(isPublic: boolean, followersOnly: boolean): RunVisibility {
  if (isPublic) return 'public';
  return followersOnly ? 'followers' : 'private';
}

const VISIBILITY_TEXT: Record<RunVisibility, string> = {
  public: 'It is public, as your default visibility for new runs says.',
  followers: 'It is visible to your followers, as your default visibility for new runs says.',
  private: 'Only you can see it.',
};

export function manualRunText(r: ManualRunResult): string {
  if (r.repeated) {
    return `Run ${r.run_id} was already logged by an earlier call with this request_id; nothing new was added. ${VISIBILITY_TEXT[r.visibility]}`;
  }
  return `Logged run ${r.run_id}. ${VISIBILITY_TEXT[r.visibility]}`;
}

export function moveText(r: MoveWorkoutResult): string {
  if (r.from_date === r.to_date) return `That workout is already on ${r.to_date}; nothing changed.`;
  return `Moved the workout from ${r.from_date} to ${r.to_date}.` +
    (r.swapped_workout_id ? ` The workout that was on ${r.to_date} (${r.swapped_workout_id}) moved to ${r.from_date}.` : '');
}
