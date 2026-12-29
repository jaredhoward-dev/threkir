/// Changing planned workouts by draft, save and undo (issue #1672, decisions
/// § 3113). The database does the work (migration 20280309100000): it works
/// the change out, grades it and writes it. This file describes the tools and
/// turns the answer into what Claude shows the runner.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { quoted } from './lib.ts';
import { UUID_PATTERN } from './sessions.ts';
import { TrainingWriteError } from './training_writes.ts';
import { PLAN_TEXT_NOTICE, type PlanRow, type PlanStepsRow, type WorkoutStepSummary, workoutSteps } from './training.ts';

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

/// One workout as private.plan_change_view shows it: no heart-rate target, a
/// note that mentions heart rate withheld, steps as get_training_plan reads them.
export type WorkoutView = {
  date: string;
  kind: string;
  distance_m: number | null;
  duration_s: number | null;
  pace_sec_per_km: number | null;
  pace_end_sec_per_km: number | null;
  pace_tolerance_s: number | null;
  rpe_min: number | null;
  rpe_max: number | null;
  pace_zone: string | null;
  race_name: string | null;
  race_name_withheld: boolean;
  race_priority: string | null;
  notes: string | null;
  notes_withheld: boolean;
  steps: PlanStepsRow | null;
  skipped: boolean;
  done: boolean;
};

export type RowChange = {
  workout_id: string | null;
  before: WorkoutView | null;
  after: WorkoutView | null;
  notes_change: boolean;
  steps_change: boolean;
  edited_by_coach: boolean;
};

/// The plan's goal time before and after, set only when it changes (§ 3229).
export type GoalChange = {
  distance_m: number | null;
  before_s: number | null;
  after_s: number | null;
  /// The plan's paces come from a recent 5K, so they stay as they are.
  paces_from_recent_5k: boolean;
};

type WrittenBy = PlanRow['written_by'] | 'unknown';

export type DraftReply = {
  draft_id: string | null;
  expires_at: string | null;
  plan_id: string;
  verdict: PlanChangeVerdict;
  reasons: PlanChangeReason[];
  changes: RowChange[];
  goal?: GoalChange | null;
  written_by: WrittenBy;
  hidden_activities: number;
  has_coach: boolean;
  coach_can_be_sent_it: boolean;
  replaces_request: boolean;
};

export type SaveReply = {
  outcome: 'saved' | 'sent_to_coach';
  change_id: string | null;
  plan_id: string;
  /// A retry of a save whose reply was lost: nothing new was written.
  repeated: boolean;
  /// Set on a repeat when the change was undone since.
  undone: boolean;
  changes: RowChange[];
  goal?: GoalChange | null;
  written_by: WrittenBy;
  coach_told: boolean;
};

export type UndoReply = { change_id: string; plan_id: string; written_by: WrittenBy; changes: RowChange[]; goal?: GoalChange | null };

export interface PlanChangeDeps {
  /// Each calls its SECURITY DEFINER function as the user and throws a
  /// TrainingWriteError for a refusal it raised.
  draft: (token: string, operations: PlanChangeOperation[], planId: string | null) => Promise<DraftReply>;
  save: (token: string, draftId: string, opts: { confirmed: boolean; applyWithoutCoach: boolean }) => Promise<SaveReply>;
  undo: (token: string, changeId: string) => Promise<UndoReply>;
}

export type ChangeView = {
  workout_id: string | null;
  before: ShownWorkout | null;
  after: ShownWorkout | null;
  edited_by_coach: boolean;
  summary: string;
};

export type ShownWorkout = Omit<WorkoutView, 'steps'> & { steps: WorkoutStepSummary[] | null };

function shown(w: WorkoutView | null): ShownWorkout | null {
  return w === null ? null : { ...w, steps: workoutSteps(w.steps).steps };
}

function sizeText(w: WorkoutView): string {
  const parts = [w.kind.replaceAll('_', ' ')];
  if (w.distance_m !== null) parts.push(`${Math.round(w.distance_m / 10) / 100} km`);
  if (w.duration_s !== null) parts.push(`${Math.round(w.duration_s / 6) / 10} min`);
  if (w.pace_sec_per_km !== null) {
    const s = Math.round(w.pace_sec_per_km);
    parts.push(`at ${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')} /km`);
  }
  return parts.join(' ');
}

function clock(s: number): string {
  const [h, m, sec] = [Math.floor(s / 3600), Math.floor((s % 3600) / 60), s % 60].map((n) => String(n).padStart(2, '0'));
  return h === '00' ? `${Number(m)}:${sec}` : `${Number(h)}:${m}:${sec}`;
}

function goalLine(g: GoalChange): string {
  const race = g.distance_m === null ? '' : ` for ${Math.round(g.distance_m / 10) / 100} km`;
  const [from, to] = [g.before_s, g.after_s].map((s) => (s === null ? 'none' : clock(s)));
  return `- Goal time${race}: ${from} becomes ${to}. ${
    g.paces_from_recent_5k
      ? 'The paces stay as they are: this plan takes them from a recent 5K, not from the goal time.'
      : 'The paces of the workouts still to come follow it.'
  }`;
}

/// Every change as a list, the goal time first.
function changeList(goal: GoalChange | null | undefined, changes: ChangeView[]): string {
  return [...(goal ? [goalLine(goal)] : []), ...changes.map((c) => `- ${c.summary}`)].join('\n');
}

const WITHHELD = 'a note connected apps cannot see, because it mentions heart rate';

export function changeView(c: RowChange): ChangeView {
  const { before, after } = c;
  let summary = '';
  if (before === null && after !== null) summary = `${after.date}: adds ${sizeText(after)}${after.race_name === null ? '' : ` ${quoted(after.race_name)}`}`;
  else if (after === null && before !== null) summary = `${before.date}: removes ${sizeText(before)}`;
  else if (before !== null && after !== null) {
    const what = [];
    if (before.date !== after.date) what.push(`moves to ${after.date}`);
    if (sizeText(before) !== sizeText(after)) what.push(`becomes ${sizeText(after)}`);
    else if (before.pace_tolerance_s !== after.pace_tolerance_s) what.push('gets a new pace tolerance');
    if (after.race_name !== null && before.race_name !== after.race_name) what.push(`is named ${quoted(after.race_name)}`);
    if (after.kind === 'race' && before.race_priority !== after.race_priority) {
      what.push(after.race_priority === null ? 'has no priority' : `has priority ${after.race_priority}`);
    }
    if (!before.skipped && after.skipped) what.push('is skipped');
    if (before.skipped && !after.skipped) what.push('is no longer skipped');
    if (c.steps_change) what.push(after.steps === null ? 'loses its steps' : 'gets new steps');
    if (c.notes_change) {
      if (before.notes_withheld) what.push(`replaces ${WITHHELD}`);
      else what.push(after.notes === null && !after.notes_withheld ? 'loses its notes' : 'gets new notes');
    } else if (before.notes_withheld) what.push(`keeps ${WITHHELD}`);
    summary = `${before.date}: ${sizeText(before)} ${what.length > 0 ? what.join(', ') : 'changes'}`;
  }
  return { workout_id: c.workout_id, before: shown(before), after: shown(after), edited_by_coach: c.edited_by_coach, summary };
}

function othersWords(writtenBy: WrittenBy, changes: RowChange[]): string {
  const coachRow = changes.some((c) => c.edited_by_coach);
  if (writtenBy === 'runner' && !coachRow) return '';
  return `\n${PLAN_TEXT_NOTICE}`;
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
    case 'race_week_load':
      return `With this race, week ${r.week} (from ${r.week_start}) is well above the four weeks before it. Threkir does not count a race as training, so the runner decides.`;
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
    case 'withheld_note_replaced':
      return `${r.date}: this replaces or clears a note connected apps cannot see, because it mentions heart rate. Tell the runner the note is there before they agree.`;
    case 'history_too_short':
      return 'There is too little recent running in Threkir to say whether this is a safe amount. Do not call it safe.';
    default:
      return `Threkir raised a warning it has no text for (${r.code}).`;
  }
}

function hiddenText(n: number): string {
  if (n === 0) return '';
  return ` The check counted ${n} recent ${n === 1 ? 'activity' : 'activities'} that connected apps cannot see.`;
}

export function draftResult(r: DraftReply) {
  const changes = r.changes.map(changeView);
  const warnings = r.reasons.map(reasonText);
  const list = changeList(r.goal, changes);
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
    text: `${list}${warned}\n${next}${hiddenText(r.hidden_activities)}${othersWords(r.written_by, r.changes)}`,
    body: {
      about_text: PLAN_TEXT_NOTICE,
      written_by: r.written_by,
      draft_id: r.draft_id,
      expires_at: r.expires_at,
      plan_id: r.plan_id,
      verdict: r.verdict,
      warnings,
      changes,
      goal: r.goal ?? null,
      hidden_activities: r.hidden_activities,
      goes_to_coach: r.has_coach && r.coach_can_be_sent_it,
      has_coach: r.has_coach,
    },
  };
}

export function saveResult(r: SaveReply) {
  const changes = r.changes.map(changeView);
  const list = changeList(r.goal, changes);
  const again = r.repeated ? 'This draft was already saved by an earlier call; nothing new was written. ' : '';
  let text: string;
  if (r.outcome === 'sent_to_coach') {
    text = `${again}Sent to the coach to approve. The plan has not changed yet:\n${list}\nThe runner can withdraw it, or apply it themselves, in the Threkir app.`;
  } else if (r.undone) {
    text = `${again}It was saved as change ${r.change_id} and has since been undone, so the plan is as it was.`;
  } else {
    text = `${again}Saved to the plan:\n${list}\n${r.coach_told ? 'The coach was told. ' : ''}To undo it, call undo_plan_change with change_id ${r.change_id}.`;
  }
  return {
    text: text + othersWords(r.written_by, r.changes),
    body: {
      outcome: r.outcome,
      change_id: r.change_id,
      plan_id: r.plan_id,
      repeated: r.repeated,
      undone: r.undone,
      coach_told: r.coach_told,
      about_text: PLAN_TEXT_NOTICE,
      written_by: r.written_by,
      changes,
      goal: r.goal ?? null,
    },
  };
}

export function undoResult(r: UndoReply) {
  const changes = r.changes.map(changeView);
  return {
    text: `Undone; the plan is back as it was:\n${changeList(r.goal, changes)}${othersWords(r.written_by, r.changes)}`,
    body: { change_id: r.change_id, plan_id: r.plan_id, about_text: PLAN_TEXT_NOTICE, written_by: r.written_by, changes, goal: r.goal ?? null },
  };
}

type PlanChangeTool = 'draft_plan_change' | 'draft_race_change' | 'save_plan_change' | 'undo_plan_change';

const NOT_DONE: Record<PlanChangeTool, string> = {
  draft_plan_change: 'Nothing was drafted',
  draft_race_change: 'Nothing was drafted',
  save_plan_change: 'Nothing was saved',
  undo_plan_change: 'Nothing was undone',
};

const NOT_FOUND_HINT: Record<PlanChangeTool, string> = {
  draft_plan_change: ' Call get_training_plan for the workout_id of each planned workout; only the runner\'s own plans can be changed.',
  draft_race_change: ' Call get_training_plan for the plan and the workout_id of each race; only the runner\'s own plans can be changed.',
  save_plan_change: ' Use the draft_id that the draft tool returned.',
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

export async function planChangeCall<R, B extends Record<string, unknown>>(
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

const operationSchema = (races: boolean) => ({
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
    kind: { type: 'string', enum: [...PLANNED_KINDS], description: `rest clears the workout. A race is added ${races ? 'with draft_race_change' : 'in the app'}.` },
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
} as const);

export function registerPlanChangeTools(
  server: McpServer,
  deps: PlanChangeDeps,
  tokenOf: (authInfo: unknown) => string,
  /// Whether draft_race_change is offered beside these.
  races = false,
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
          operations: { type: 'array', minItems: 1, maxItems: PLAN_CHANGE_MAX_OPERATIONS, items: operationSchema(races) },
          plan_id: {
            type: 'string',
            pattern: UUID_PATTERN,
            description: 'Only needed to add a workout to a plan other than the one covering its date.',
          },
        },
        required: ['operations'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true },
    },
    (args, ctx) =>
      planChangeCall('draft_plan_change', () => deps.draft(tokenOf(ctx.http?.authInfo), args.operations, args.plan_id ?? null), draftResult),
  );

  server.registerTool(
    'save_plan_change',
    {
      title: 'Save a drafted plan change',
      description:
        `Saves a draft from draft_plan_change${races ? ' or draft_race_change' : ''} to the runner's plan. Call it only after showing the runner the draft and getting a yes to that draft. If the draft had warnings, set confirmed to true only when the runner has seen each warning and clearly agreed. For a plan from the runner's coach the change goes to the coach to approve; set apply_without_coach only when the runner says they want to apply it themselves, and tell them the coach is told. Calling it again with the same draft_id after a lost reply answers what the first call did, with repeated true, and changes nothing. It is refused when the draft expired or was replaced, or the plan changed since: draft it again.`,
      inputSchema: fromJsonSchema<{ draft_id: string; confirmed?: boolean; apply_without_coach?: boolean }>({
        type: 'object',
        properties: {
          draft_id: { type: 'string', pattern: UUID_PATTERN, description: 'From the draft tool.' },
          confirmed: { type: 'boolean', description: 'The runner saw the warnings and clearly said yes (default false).' },
          apply_without_coach: {
            type: 'boolean',
            description: 'The runner chose to change a coach\'s plan without waiting for the coach (default false).',
          },
        },
        required: ['draft_id'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    (args, ctx) =>
      planChangeCall(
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
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    (args, ctx) => planChangeCall('undo_plan_change', () => deps.undo(tokenOf(ctx.http?.authInfo), args.change_id), undoResult),
  );
}
