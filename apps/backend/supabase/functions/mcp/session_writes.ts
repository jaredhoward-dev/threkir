/// Input shapes and error mapping for the connector's session plan writes
/// (issue #1658, decisions § 3042, § 3110): create_session_plan,
/// update_session_plan and delete_session_plan.
///
/// The connector role holds no table write privilege. Each tool calls one
/// SECURITY DEFINER function (migration 20280306110000) that checks the grant's
/// session, the `mcp_plan_write` flag, ownership and every payload rule, so
/// this file only shapes what goes in and turns the function's errors into the
/// text Claude reads. The tools exist only while the flag is on; the functions
/// read the same flag, so one switch governs both.

import { PLAN_MAX_ITEMS, UUID_PATTERN } from './sessions.ts';
import { REQUEST_ID_SCHEMA } from './training_writes.ts';

export const PLAN_WRITE_MAX_BLOCKS = 20;
export const PLAN_WRITE_MAX_ITEMS = 100;

export type PlanItemKind = 'hold' | 'reps' | 'flow' | 'rest';

// Type aliases rather than interfaces throughout: a payload must pass as
// supabase-js `Json` and a result as a tool's structuredContent, and only an
// alias gets the implicit index signature both need.

export type PlanWriteItem = {
  /// Update only: the item_id get_session_plan returned, kept so the
  /// follow-along runner can still resume the plan (decisions § 3040).
  item_id?: string | null;
  movement_name: string;
  kind: PlanItemKind;
  duration_s?: number | null;
  reps?: number | null;
  per_side?: boolean | null;
  cue?: string | null;
  tempo?: string | null;
};

export type PlanWriteBlock = {
  /// Update only: the block_id get_session_plan returned.
  block_id?: string | null;
  name?: string | null;
  rounds?: number | null;
  rest_between_s?: number | null;
  rest_between_rounds_s?: number | null;
  items: PlanWriteItem[];
};

export type PlanCreatePayload = {
  title: string;
  discipline?: string | null;
  equipment?: string | null;
  wait_between_steps?: boolean | null;
  blocks: PlanWriteBlock[];
  request_id: string;
};

/// A field left out keeps its stored value; null clears it.
export type PlanUpdatePayload = Partial<Omit<PlanCreatePayload, 'request_id'>>;

/// `plan_id`, as every read tool names it, so Claude passes it straight back.
export type PlanWriteResult = {
  plan_id: string;
  updated_at: string;
};

export type PlanCreateResult = PlanWriteResult & {
  /// True when an earlier call with the same request_id created this plan.
  repeated: boolean;
};

export type PlanDeleteResult = {
  plan_id: string;
  title: string;
  sessions_kept: number;
  /// trash.ts: null when the plan is gone for good.
  restorable_until: string | null;
};

/// An error the write functions raised on purpose; `code` is its SQLSTATE.
export class PlanWriteError extends Error {
  constructor(readonly code: string, message: string) {
    super(message);
  }
}

/// The SQLSTATEs migration 20280220110000 raises: an invalid payload, a stale
/// `updated_at`, no such own personal plan, writes off or the session gone, a
/// public plan or one a club class follows, a create limit reached.
export const PLAN_WRITE_CODES = ['MCPV1', 'MCPC1', 'MCPN1', 'MCPF1', 'MCPP1', 'MCPL1'] as const;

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
    case 'MCPP1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

/// A new plan gets its own ids, so any copied from the plan it is based on go.
export function planCreatePayload(args: PlanCreatePayload): PlanCreatePayload {
  return {
    ...args,
    blocks: args.blocks.map(({ block_id: _block, ...b }) => ({
      ...b,
      items: b.items.map(({ item_id: _item, ...i }) => i),
    })),
  };
}

const ITEM_SCHEMA = {
  type: 'object',
  properties: {
    item_id: {
      type: ['string', 'null'],
      pattern: UUID_PATTERN,
      description: 'Update: the item_id get_session_plan returned, to keep this item; leave it out for a new one. Create ignores it.',
    },
    movement_name: { type: 'string', maxLength: 120, description: 'What to do, e.g. "Side plank". Only a rest may be unnamed ("").' },
    kind: {
      type: 'string',
      enum: ['hold', 'reps', 'flow', 'rest'],
      description: 'rest needs duration_s; hold and flow take duration_s, or run until Done without one; reps needs reps.',
    },
    duration_s: { type: ['integer', 'null'], description: 'Seconds, 1 to 3600, for hold, flow and rest (required for rest).' },
    reps: { type: ['integer', 'null'], description: 'Repetitions, 1 to 1000, for reps.' },
    per_side: { type: ['boolean', 'null'], description: 'Done once on each side (never for a rest). A new item: default false.' },
    cue: { type: ['string', 'null'], maxLength: 500, description: 'A short coaching cue.' },
    tempo: { type: ['string', 'null'], maxLength: 16, description: 'e.g. "3-1-1".' },
  },
  required: ['movement_name', 'kind'],
  additionalProperties: false,
} as const;

const BLOCK_SCHEMA = {
  type: 'object',
  properties: {
    block_id: {
      type: ['string', 'null'],
      pattern: UUID_PATTERN,
      description:
        'Update: the block_id get_session_plan returned, to keep this block; leave it out for a new one. null is the last group of items that sit in no block, as get_session_plan returns it. Create ignores it.',
    },
    name: { type: ['string', 'null'], maxLength: 120, description: 'e.g. "Warm-up".' },
    rounds: { type: ['integer', 'null'], minimum: 1, maximum: 10, description: 'How many times the block repeats. A new block: default 1.' },
    rest_between_s: { type: ['integer', 'null'], minimum: 0, maximum: 600, description: 'Rest between items, seconds.' },
    rest_between_rounds_s: {
      type: ['integer', 'null'],
      minimum: 0,
      maximum: 1800,
      description: 'Rest between rounds, seconds. null: the same as rest_between_s; 0: none.',
    },
    items: { type: 'array', minItems: 1, maxItems: PLAN_WRITE_MAX_ITEMS, items: ITEM_SCHEMA },
  },
  required: ['items'],
  additionalProperties: false,
} as const;

/// An update may send back what get_session_plan returned: a block the editor
/// saved with no moves, and a plan past create's limits, up to what the read
/// returns whole (the function holds the real bounds).
const BLOCK_UPDATE_SCHEMA = {
  ...BLOCK_SCHEMA,
  properties: {
    ...BLOCK_SCHEMA.properties,
    items: { type: 'array', minItems: 0, maxItems: PLAN_MAX_ITEMS, items: ITEM_SCHEMA },
  },
} as const;

const PLAN_PROPERTIES = {
  title: {
    type: 'string',
    minLength: 1,
    maxLength: 120,
    description:
      'What the routine is, e.g. "Hip mobility, 15 min". A plan has no date and can be followed any day, so never put a date, a weekday or "tomorrow" in the title.',
  },
  discipline: { type: ['string', 'null'], maxLength: 60, description: 'e.g. yoga, pilates, mobility.' },
  equipment: { type: ['string', 'null'], maxLength: 500 },
  wait_between_steps: {
    type: ['boolean', 'null'],
    description: 'Wait for Start between steps in the follow-along runner. A new plan: default true.',
  },
  blocks: {
    type: 'array',
    minItems: 1,
    maxItems: PLAN_WRITE_MAX_BLOCKS,
    items: BLOCK_SCHEMA,
    description: `The whole plan, in order. At most ${PLAN_WRITE_MAX_ITEMS} items in all.`,
  },
} as const;

export const PLAN_CREATE_SCHEMA = {
  type: 'object',
  properties: { ...PLAN_PROPERTIES, request_id: REQUEST_ID_SCHEMA },
  required: ['title', 'blocks', 'request_id'],
  additionalProperties: false,
} as const;

export const PLAN_UPDATE_SCHEMA = {
  type: 'object',
  properties: {
    plan_id: { type: 'string', pattern: UUID_PATTERN, description: 'The plan id from list_session_plans.' },
    updated_at: { type: 'string', minLength: 1, description: 'The plan\'s updated_at, exactly as get_session_plan returned it.' },
    ...PLAN_PROPERTIES,
    blocks: {
      type: 'array',
      minItems: 0,
      maxItems: PLAN_MAX_ITEMS + 1,
      items: BLOCK_UPDATE_SCHEMA,
      description:
        `Every block and item, in order: one not listed is deleted. Leave blocks out to keep the sequence as it is. A block may be empty, as the editor allows. At most ${PLAN_WRITE_MAX_ITEMS} items and ${PLAN_WRITE_MAX_BLOCKS} blocks, or as many as the plan already has when that is more (up to ${PLAN_MAX_ITEMS}).`,
    },
  },
  required: ['plan_id', 'updated_at'],
  additionalProperties: false,
} as const;

export const PLAN_CREATE_DESCRIPTION =
  'Creates a new personal session plan (a yoga, pilates, mobility or circuit routine to follow along) in Threkir: blocks that each repeat "rounds" times, with timed items (hold, flow, rest: duration_s) or counted ones (reps: reps). Check list_session_plans first and reuse or change a plan that already fits. Never use it for a run: following a plan records no run and completes no planned workout, so a planned run belongs in the training plan, where it is tracked (a short warm-up jog inside a routine is fine). Never use it for a lifting session with loads: a plan cannot record weights, and a load written into a name or cue is lost; use create_gym_routine for those when you have it. A plan that is really either of those is refused. If you have no tool that can do what the runner asked, say so instead of saving a plan in its place. Send a fresh request_id with every new plan (it is required), so that retrying a call whose reply was lost returns the first plan instead of making a second. Returns the plan id and its updated_at. Connected apps can create at most 50 plans a day, and none once the runner has 200 personal plans.';

export const PLAN_UPDATE_DESCRIPTION =
  'Changes one of your own personal session plans. Anything you leave out keeps its value, so a rename needs only plan_id, updated_at and title; null clears a field. "blocks", when you send it, is the whole sequence: a block or item you do not list is deleted. The "plan" get_session_plan returns can be edited and sent back as these arguments; keep the block_id and item_id of everything you keep, so a session in progress on the plan can still resume. Within a block or item you send with its id, a field left out also keeps its value. When about.blocks_editable is false the plan is too large to send back whole: leave blocks out and change only its title, discipline, equipment or wait_between_steps. Pass the updated_at that get_session_plan returned; if the plan changed since, nothing is saved and you should read it again. Do not turn a plan into a run or a lifting session with loads (see create_session_plan). Club plans, plans shared publicly and plans a club class follows cannot be changed.';
