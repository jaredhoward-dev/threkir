/// Changing planned workouts by draft, save and undo (issue #1672, decisions
/// § 3113). The database does the work (migration 20280309100000): it works
/// the change out, grades it and writes it. This file describes the tools and
/// turns the answer into what Claude shows the runner.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { UUID_PATTERN } from './sessions.ts';
import { TrainingWriteError } from './training_writes.ts';

export const PLAN_CHANGE_MAX_OPERATIONS = 20;
export const PLANNED_KINDS = ['easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'walk_run', 'rest'] as const;

/// `refused` is answered and never stored; the other three are
/// plan_change_drafts.verdict.
export type PlanChangeVerdict = 'ok' | 'confirm' | 'unknown' | 'refused';

export type PlanChangeOperation = {
  op: 'move' | 'change' | 'add' | 'skip' | 'unskip';
  workout_id?: string;
  date?: string;
  kind?: (typeof PLANNED_KINDS)[number];
  distance_m?: number | null;
  duration_s?: number | null;
  pace_sec_per_km?: number | null;
  pace_tolerance_s?: number | null;
  notes?: string | null;
  structure?: Record<string, unknown> | null;
};

export type PlanChangeReason = {
  code: string;
  level: 'refused' | 'confirm' | 'unknown';
  date?: string;
  from?: string;
  to?: string;
  kind?: string;
  dates?: string[];
  week?: number;
  week_start?: string;
  message?: string;
};

/// A row as private.plan_workout_image returns it.
type RowImage = Record<string, unknown>;
export type RowChange = { id: string; before: RowImage | null; after: RowImage | null };

export type DraftReply = {
  draft_id: string | null;
  expires_at: string | null;
  plan_id: string;
  verdict: PlanChangeVerdict;
  reasons: PlanChangeReason[];
  changes: RowChange[];
  hidden_activities: number;
  has_coach: boolean;
  coach_can_be_sent_it: boolean;
  replaces_request: boolean;
};

export type SaveReply = {
  outcome: 'saved' | 'sent_to_coach';
  change_id: string | null;
  plan_id: string;
  changes: RowChange[];
  coach_told: boolean;
};

export type UndoReply = { change_id: string; plan_id: string; changes: RowChange[] };

export interface PlanChangeDeps {
  /// Each calls its SECURITY DEFINER function as the user and throws a
  /// TrainingWriteError for a refusal it raised.
  draft: (token: string, operations: PlanChangeOperation[], planId: string | null) => Promise<DraftReply>;
  save: (token: string, draftId: string, opts: { confirmed: boolean; applyWithoutCoach: boolean }) => Promise<SaveReply>;
  undo: (token: string, changeId: string) => Promise<UndoReply>;
}

export type PlannedWorkoutView = {
  date: string;
  kind: string;
  distance_m: number | null;
  duration_s: number | null;
  pace_sec_per_km: number | null;
  pace_tolerance_s: number | null;
  notes: string | null;
  structure: unknown;
  skipped: boolean;
};

export type ChangeView = {
  workout_id: string | null;
  before: PlannedWorkoutView | null;
  after: PlannedWorkoutView | null;
  summary: string;
};

function viewOf(row: RowImage | null): PlannedWorkoutView | null {
  if (row === null) return null;
  const num = (k: string) => (typeof row[k] === 'number' ? row[k] as number : null);
  return {
    date: String(row.scheduled_date),
    kind: String(row.kind),
    distance_m: num('target_distance_m'),
    duration_s: num('target_duration_seconds'),
    pace_sec_per_km: num('target_pace_sec_per_km'),
    pace_tolerance_s: num('target_pace_tolerance_sec'),
    notes: typeof row.notes === 'string' ? row.notes : null,
    structure: row.structure ?? null,
    skipped: row.skipped_at !== null && row.skipped_at !== undefined,
  };
}

function sizeText(w: PlannedWorkoutView): string {
  const parts = [w.kind.replaceAll('_', ' ')];
  if (w.distance_m !== null) parts.push(`${Math.round(w.distance_m / 10) / 100} km`);
  if (w.duration_s !== null) parts.push(`${Math.round(w.duration_s / 6) / 10} min`);
  if (w.pace_sec_per_km !== null) {
    const s = Math.round(w.pace_sec_per_km);
    parts.push(`at ${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')} /km`);
  }
  return parts.join(' ');
}

const same = (a: unknown, b: unknown) => JSON.stringify(a) === JSON.stringify(b);

export function changeView(c: RowChange): ChangeView {
  const before = viewOf(c.before);
  const after = viewOf(c.after);
  const parts: string[] = [];
  if (before === null && after !== null) parts.push(`${after.date}: adds ${sizeText(after)}`);
  else if (after === null && before !== null) parts.push(`${before.date}: removes ${sizeText(before)}`);
  else if (before !== null && after !== null) {
    const what = [];
    if (before.date !== after.date) what.push(`moves to ${after.date}`);
    if (sizeText(before) !== sizeText(after)) what.push(`becomes ${sizeText(after)}`);
    else if (before.pace_tolerance_s !== after.pace_tolerance_s) what.push('gets a new pace tolerance');
    if (!before.skipped && after.skipped) what.push('is skipped');
    if (before.skipped && !after.skipped) what.push('is no longer skipped');
    if (!same(before.structure, after.structure)) what.push(after.structure === null ? 'loses its steps' : 'gets new steps');
    if (before.notes !== after.notes) what.push(after.notes === null ? 'loses its notes' : 'gets new notes');
    parts.push(`${before.date}: ${sizeText(before)} ${what.length > 0 ? what.join(', ') : 'changes'}`);
  }
  return { workout_id: c.id.startsWith('new:') ? null : c.id, before, after, summary: parts.join('') };
}

export function reasonText(r: PlanChangeReason): string {
  switch (r.code) {
    case 'workout_invalid':
      return `${r.date}: ${r.message}`;
    case 'outside_plan':
      return `${r.date} is outside that workout's week of the plan.`;
    case 'week_load_high':
      return `Week ${r.week} (from ${r.week_start}) would be 1.5 times or more the four weeks before it, which is past the safe limit. Make that week smaller in the same draft.`;
    case 'week_load_elevated':
      return `Week ${r.week} (from ${r.week_start}) would be a big step up: between 1.3 and 1.5 times the four weeks before it.`;
    case 'hard_days_adjacent':
      return `Two hard sessions would be back to back or on the same day: ${r.dates?.join(' and ')}.`;
    case 'pushed_into_past':
      return `The ${r.kind?.replaceAll('_', ' ')} workout planned for ${r.from} would move to ${r.to}, which is already past, so it would count as missed.`;
    case 'race_moved':
      return `A race would move from ${r.from} to ${r.to}.`;
    case 'race_dropped':
      return `The race on ${r.date} would be skipped or removed.`;
    case 'more_near_race':
      return `${r.date} is in the easier days around a race, and this adds running there.`;
    case 'history_too_short':
      return 'There is too little recent running in Threkir to say whether this is a safe amount. Do not call it safe.';
    default:
      return `Threkir raised a warning it has no text for (${r.code}).`;
  }
}

function hiddenText(n: number): string {
  if (n === 0) return '';
  return ` The check counted ${n} recent ${n === 1 ? 'activity' : 'activities'} that Claude cannot see.`;
}

export function draftResult(r: DraftReply) {
  const changes = r.changes.map(changeView);
  const warnings = r.reasons.map(reasonText);
  const list = changes.map((c) => `- ${c.summary}`).join('\n');
  const warned = warnings.length > 0 ? `\nWarnings:\n${warnings.map((w) => `- ${w}`).join('\n')}` : '';
  let next: string;
  if (r.verdict === 'refused' || r.draft_id === null) {
    next = 'Refused: nothing was drafted and the plan has not changed. Tell the runner why, and draft something smaller if they want it.';
  } else {
    next = `Nothing has changed yet. Show the runner these changes${warnings.length > 0 ? ' and every warning' : ''}, and save draft ${r.draft_id} only after they say yes.`;
    if (r.has_coach && r.coach_can_be_sent_it) {
      next += ' This plan is from their coach, so saving sends it to the coach to approve.';
      if (r.replaces_request) next += ' It replaces the request already waiting for the coach.';
    } else if (r.has_coach) {
      next += ' This plan is from their coach, and this kind of change cannot be sent to the coach from here: the runner can talk to the coach, or apply it themselves, and the coach is told.';
    }
  }
  return {
    text: `${list}${warned}\n${next}${hiddenText(r.hidden_activities)}`,
    body: {
      draft_id: r.draft_id,
      expires_at: r.expires_at,
      plan_id: r.plan_id,
      verdict: r.verdict,
      warnings,
      changes,
      hidden_activities: r.hidden_activities,
      goes_to_coach: r.has_coach && r.coach_can_be_sent_it,
      has_coach: r.has_coach,
    },
  };
}

export function saveResult(r: SaveReply) {
  const changes = r.changes.map(changeView);
  const list = changes.map((c) => `- ${c.summary}`).join('\n');
  const text = r.outcome === 'sent_to_coach'
    ? `Sent to the coach to approve. The plan has not changed yet:\n${list}\nThe runner can withdraw it, or apply it themselves, in the Threkir app.`
    : `Saved to the plan:\n${list}\n${r.coach_told ? 'The coach was told. ' : ''}To undo it, call undo_plan_change with change_id ${r.change_id}.`;
  return { text, body: { outcome: r.outcome, change_id: r.change_id, plan_id: r.plan_id, coach_told: r.coach_told, changes } };
}

export function undoResult(r: UndoReply) {
  const changes = r.changes.map(changeView);
  return {
    text: `Undone; the plan is back as it was:\n${changes.map((c) => `- ${c.summary}`).join('\n')}`,
    body: { change_id: r.change_id, plan_id: r.plan_id, changes },
  };
}

type PlanChangeTool = 'draft_plan_change' | 'save_plan_change' | 'undo_plan_change';

const NOT_DONE: Record<PlanChangeTool, string> = {
  draft_plan_change: 'Nothing was drafted',
  save_plan_change: 'Nothing was saved',
  undo_plan_change: 'Nothing was undone',
};

const NOT_FOUND_HINT: Record<PlanChangeTool, string> = {
  draft_plan_change: ' Call get_training_plan for the workout_id of each planned workout; only the runner\'s own plans can be changed.',
  save_plan_change: ' Use the draft_id that draft_plan_change returned.',
  undo_plan_change: ' Use the change_id that save_plan_change returned.',
};

export function planChangeErrorText(err: unknown, tool: PlanChangeTool): string | null {
  if (!(err instanceof TrainingWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `${NOT_DONE[tool]}: ${err.message}`;
    case 'MCPN1':
      return `${NOT_DONE[tool]}: ${err.message}${NOT_FOUND_HINT[tool]}`;
    case 'MCPF1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

async function call<R, B extends Record<string, unknown>>(
  tool: PlanChangeTool,
  run: () => Promise<R>,
  shape: (r: R) => { text: string; body: B },
) {
  try {
    const { text, body } = shape(await run());
    return { content: [{ type: 'text' as const, text }], structuredContent: body };
  } catch (err) {
    const text = planChangeErrorText(err, tool);
    if (text === null) throw err;
    return { content: [{ type: 'text' as const, text }], isError: true };
  }
}

const DATE = { type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$' } as const;
const WRITE = { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false } as const;

const OPERATION_SCHEMA = {
  type: 'object',
  properties: {
    op: {
      type: 'string',
      enum: ['move', 'change', 'add', 'skip', 'unskip'],
      description:
        'move: workout_id and date. change: workout_id and the fields to change. add: date, kind and the workout\'s fields, on a day with nothing but rest. skip and unskip: workout_id.',
    },
    workout_id: { type: 'string', pattern: UUID_PATTERN, description: 'From get_training_plan.' },
    date: { ...DATE, description: 'YYYY-MM-DD, today or later.' },
    kind: { type: 'string', enum: [...PLANNED_KINDS], description: 'rest clears the workout. A race is added in the app.' },
    distance_m: { type: ['number', 'null'], exclusiveMinimum: 0, description: 'Metres; null clears it.' },
    duration_s: { type: ['integer', 'null'], minimum: 1, description: 'Seconds; null clears it.' },
    pace_sec_per_km: { type: ['integer', 'null'], minimum: 1, description: 'Target pace in seconds per km; null clears it.' },
    pace_tolerance_s: { type: ['integer', 'null'], minimum: 0, description: 'Seconds per km either side of the pace.' },
    notes: { type: ['string', 'null'], maxLength: 2000, description: 'Instructions the runner reads; null clears them.' },
    structure: {
      type: ['object', 'null'],
      description:
        'The steps to follow, in metres or seconds: {warmup: {distance_m or duration_s, pace: "easy"}, repeats: {count, distance_m or duration_s, pace_sec_per_km, recovery_distance_m or recovery_duration_s, recovery_pace: "easy" | "jog" | "walk"}, steady: {distance_m or duration_s, pace_sec_per_km}, cooldown: {distance_m or duration_s, pace: "easy"}}. Null clears them.',
    },
  },
  required: ['op'],
  additionalProperties: false,
} as const;

export function registerPlanChangeTools(
  server: McpServer,
  deps: PlanChangeDeps,
  tokenOf: (authInfo: unknown) => string,
): void {
  server.registerTool(
    'draft_plan_change',
    {
      title: 'Draft a change to planned workouts',
      description:
        'Works out a change to one or more workouts in the runner\'s training plan and checks it, without changing the plan. Use it whenever the runner wants a planned workout moved, changed, added, skipped or brought back; a run never belongs in a follow-along session. Call get_training_plan first for the workout ids and the days around them. Put everything the runner asked for in one draft: operations apply in order, and one draft changes one plan. Moving onto a day that holds a workout trades the two days, so to fit a missed workout in today, move today\'s workout on first. A workout moves only within its own plan week. When a change no longer fits a workout\'s steps or notes, send new ones, or null to clear them. The reply lists what would change and any warnings: show the runner both, ask for a yes, then call save_plan_change. A refused change cannot be saved. A draft lasts 24 hours, and a new draft for the same plan replaces it.',
      inputSchema: fromJsonSchema<{ operations: PlanChangeOperation[]; plan_id?: string }>({
        type: 'object',
        properties: {
          operations: { type: 'array', minItems: 1, maxItems: PLAN_CHANGE_MAX_OPERATIONS, items: OPERATION_SCHEMA },
          plan_id: {
            type: 'string',
            pattern: UUID_PATTERN,
            description: 'Only needed to add a workout to a plan other than the one covering its date.',
          },
        },
        required: ['operations'],
        additionalProperties: false,
      }),
      annotations: WRITE,
    },
    (args, ctx) =>
      call('draft_plan_change', () => deps.draft(tokenOf(ctx.http?.authInfo), args.operations, args.plan_id ?? null), draftResult),
  );

  server.registerTool(
    'save_plan_change',
    {
      title: 'Save a drafted plan change',
      description:
        'Saves a draft from draft_plan_change to the runner\'s plan. Call it only after showing the runner the draft and getting a yes to that draft. If the draft had warnings, set confirmed to true only when the runner has seen each warning and clearly agreed. For a plan from the runner\'s coach the change goes to the coach to approve; set apply_without_coach only when the runner says they want to apply it themselves, and tell them the coach is told. It is refused when the draft expired, was already used, or the plan changed since: draft it again.',
      inputSchema: fromJsonSchema<{ draft_id: string; confirmed?: boolean; apply_without_coach?: boolean }>({
        type: 'object',
        properties: {
          draft_id: { type: 'string', pattern: UUID_PATTERN, description: 'From draft_plan_change.' },
          confirmed: { type: 'boolean', description: 'The runner saw the warnings and clearly said yes (default false).' },
          apply_without_coach: {
            type: 'boolean',
            description: 'The runner chose to change a coach\'s plan without waiting for the coach (default false).',
          },
        },
        required: ['draft_id'],
        additionalProperties: false,
      }),
      annotations: WRITE,
    },
    (args, ctx) =>
      call(
        'save_plan_change',
        () =>
          deps.save(tokenOf(ctx.http?.authInfo), args.draft_id, {
            confirmed: args.confirmed === true,
            applyWithoutCoach: args.apply_without_coach === true,
          }),
        saveResult,
      ),
  );

  server.registerTool(
    'undo_plan_change',
    {
      title: 'Undo a saved plan change',
      description:
        'Puts the plan back exactly as it was before a change saved with save_plan_change. Use it when the runner asks for that. It is refused when one of those workouts was done or changed again since; then draft a new change instead.',
      inputSchema: fromJsonSchema<{ change_id: string }>({
        type: 'object',
        properties: { change_id: { type: 'string', pattern: UUID_PATTERN, description: 'From save_plan_change.' } },
        required: ['change_id'],
        additionalProperties: false,
      }),
      annotations: WRITE,
    },
    (args, ctx) => call('undo_plan_change', () => deps.undo(tokenOf(ctx.http?.authInfo), args.change_id), undoResult),
  );
}
