/// Input shapes and error mapping for the connector's session plan writes
/// (issue #1658, decisions § 3042): create_session_plan,
/// update_session_plan and delete_session_plan.
///
/// The connector role holds no table write privilege. Each tool calls one
/// SECURITY DEFINER function (migration 20280220110000) that checks the grant's
/// session, the `mcp_plan_write` flag, ownership and every payload rule, so
/// this file only shapes what goes in and turns the function's errors into the
/// text Claude reads. The tools exist only while the flag is on; the functions
/// read the same flag, so one switch governs both.

export const PLAN_WRITE_MAX_BLOCKS = 20;
export const PLAN_WRITE_MAX_ITEMS = 100;

export type PlanItemKind = 'hold' | 'reps' | 'flow' | 'rest';

// Type aliases rather than interfaces throughout: a payload must pass as
// supabase-js `Json` and a result as a tool's structuredContent, and only an
// alias gets the implicit index signature both need.

export type PlanWriteItem = {
  movement_name: string;
  kind: PlanItemKind;
  duration_s?: number | null;
  reps?: number | null;
  per_side?: boolean | null;
  cue?: string | null;
  tempo?: string | null;
};

export type PlanWriteBlock = {
  name?: string | null;
  rounds?: number | null;
  rest_between_s?: number | null;
  rest_between_rounds_s?: number | null;
  items: PlanWriteItem[];
};

export type PlanWritePayload = {
  title: string;
  discipline?: string | null;
  equipment?: string | null;
  wait_between_steps?: boolean | null;
  blocks: PlanWriteBlock[];
};

/// `plan_id`, as every read tool names it, so Claude passes it straight back.
export type PlanWriteResult = {
  plan_id: string;
  updated_at: string;
};

export type PlanDeleteResult = {
  plan_id: string;
  title: string;
  sessions_kept: number;
};

/// An error the write functions raised on purpose; `code` is its SQLSTATE.
export class PlanWriteError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

/// The SQLSTATEs migration 20280220110000 raises: an invalid payload, a stale
/// `updated_at`, no such own personal plan, writes off or the session gone.
export const PLAN_WRITE_CODES = ['MCPV1', 'MCPC1', 'MCPN1', 'MCPF1'] as const;

/// What index.ts throws for a failed write call: a refusal the functions
/// raised on purpose becomes a PlanWriteError, anything else stays an
/// infrastructure failure named by its code, never by its message.
export function planWriteFailure(error: { code?: string; message: string }, fallback: string): Error {
  if (error.code && (PLAN_WRITE_CODES as readonly string[]).includes(error.code)) {
    return new PlanWriteError(error.code, error.message);
  }
  return new Error(error.code ?? fallback);
}

/// The text Claude gets for a refusal, or null for anything else (an
/// infrastructure failure, which the tool rethrows rather than dress up).
export function planWriteErrorText(err: unknown): string | null {
  if (!(err instanceof PlanWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `The plan was not saved: ${err.message}`;
    case 'MCPC1':
      return `${err.message} Call get_session_plan for the current version and its updated_at.`;
    case 'MCPN1':
      return `${err.message} Only your own personal session plans can be changed; club plans cannot.`;
    case 'MCPF1':
      return err.message;
    default:
      return null;
  }
}

/// The payload the functions take: only the fields they read, so anything
/// else Claude sends along (an item_id copied from get_session_plan) stays out.
export function planPayload(args: PlanWritePayload): PlanWritePayload {
  return {
    title: args.title,
    discipline: args.discipline ?? null,
    equipment: args.equipment ?? null,
    ...(args.wait_between_steps === undefined || args.wait_between_steps === null
      ? {}
      : { wait_between_steps: args.wait_between_steps }),
    blocks: args.blocks.map((b) => ({
      name: b.name ?? null,
      rounds: b.rounds ?? null,
      rest_between_s: b.rest_between_s ?? null,
      rest_between_rounds_s: b.rest_between_rounds_s ?? null,
      items: b.items.map((i) => ({
        movement_name: i.movement_name,
        kind: i.kind,
        duration_s: i.duration_s ?? null,
        reps: i.reps ?? null,
        per_side: i.per_side ?? false,
        cue: i.cue ?? null,
        tempo: i.tempo ?? null,
      })),
    })),
  };
}

const ITEM_SCHEMA = {
  type: 'object',
  properties: {
    movement_name: { type: 'string', minLength: 1, maxLength: 120, description: 'What to do, e.g. "Side plank".' },
    kind: {
      type: 'string',
      enum: ['hold', 'reps', 'flow', 'rest'],
      description: 'rest needs duration_s; hold and flow take duration_s, or run until Done without one; reps needs reps.',
    },
    duration_s: { type: 'integer', minimum: 1, maximum: 3600, description: 'Seconds, for hold, flow and rest (required for rest).' },
    reps: { type: 'integer', minimum: 1, maximum: 1000, description: 'Repetitions, for reps.' },
    per_side: { type: 'boolean', description: 'Done once on each side (never for a rest). Default false.' },
    cue: { type: 'string', maxLength: 300, description: 'A short coaching cue.' },
    tempo: { type: 'string', maxLength: 60 },
  },
  required: ['movement_name', 'kind'],
} as const;

const BLOCK_SCHEMA = {
  type: 'object',
  properties: {
    name: { type: 'string', maxLength: 80, description: 'e.g. "Warm-up".' },
    rounds: { type: 'integer', minimum: 1, maximum: 10, description: 'How many times the block repeats. Default 1.' },
    rest_between_s: { type: 'integer', minimum: 0, maximum: 600, description: 'Rest between items, seconds.' },
    rest_between_rounds_s: {
      type: 'integer',
      minimum: 0,
      maximum: 1800,
      description: 'Rest between rounds, seconds. Absent: the same as rest_between_s; 0: none.',
    },
    items: { type: 'array', minItems: 1, maxItems: PLAN_WRITE_MAX_ITEMS, items: ITEM_SCHEMA },
  },
  required: ['items'],
} as const;

/// The plan fields create and update share.
export const PLAN_PROPERTIES = {
  title: { type: 'string', minLength: 1, maxLength: 120 },
  discipline: { type: 'string', maxLength: 60, description: 'e.g. yoga, pilates, mobility.' },
  equipment: { type: 'string', maxLength: 120 },
  wait_between_steps: {
    type: 'boolean',
    description: 'Wait for Start between steps in the follow-along runner. Default true.',
  },
  blocks: {
    type: 'array',
    minItems: 1,
    maxItems: PLAN_WRITE_MAX_BLOCKS,
    items: BLOCK_SCHEMA,
    description: `The whole plan, in order. At most ${PLAN_WRITE_MAX_ITEMS} items in all.`,
  },
} as const;
