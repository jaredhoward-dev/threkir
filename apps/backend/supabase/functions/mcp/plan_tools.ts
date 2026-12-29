/// A whole training plan, from the app's own generator or written by Claude,
/// drafted for the runner to start in the Threkir app (issue #1672 C3, J3;
/// decisions § 3115). The database grades and stores it (migration
/// 20280312100000); only the runner's tap on "Start plan" in the app starts
/// it, so the connector can draft and discard, never activate.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { quoted } from './lib.ts';
import { UUID_PATTERN } from './sessions.ts';
import { PLAN_TEXT_NOTICE } from './training.ts';
import { REQUEST_ID_SCHEMA, TrainingWriteError } from './training_writes.ts';
import { type PlanChangeReason, reasonText } from './plan_change_tools.ts';
import {
  defaultPlanWeeks,
  type GeneratedWeek,
  generatePlan,
  type GoalEvent,
  GOAL_DISTANCES_M,
  walkRunDefaultWeeks,
} from './plan_generator.ts';

export const GOAL_EVENTS = ['distance_5k', 'distance_10k', 'distance_half', 'distance_full', 'custom'] as const;
export const PLAN_OVERLAPS = ['refuse', 'replace', 'trim'] as const;
export const PLAN_MIN_WEEKS = 4;
export const PLAN_MAX_WEEKS = 60;

/// `refused` is answered and never stored; the other three are
/// training_plan_drafts.verdict.
export type WholePlanVerdict = 'ok' | 'confirm' | 'unknown' | 'refused';
export type PlanOverlap = (typeof PLAN_OVERLAPS)[number];

export type PlanPayload = {
  name: string;
  goal_event: GoalEvent;
  goal_distance_m: number;
  goal_time_seconds?: number | null;
  start_date: string;
  end_date: string;
  days_per_week: number;
  vdot?: number | null;
  current_5k_seconds?: number | null;
  notes?: string | null;
};

export type GenerateInput = {
  goal_event: GoalEvent;
  goal_distance_m?: number;
  race_date: string;
  race_name?: string;
  days_per_week: number;
  recent_5k_s?: number;
  goal_time_s?: number;
  weeks?: number;
  beginner_walk_run?: boolean;
};

export type ReplacedPlan = {
  /// Null, with name_withheld, when the name mentions heart rate.
  name: string | null;
  name_withheld?: boolean;
  start_date: string;
  end_date: string;
  action: 'replace' | 'trim';
  ends_on: string | null;
  coach: boolean;
};

export type WholePlanDraftReply = {
  draft_id: string | null;
  expires_at: string | null;
  verdict: WholePlanVerdict;
  reasons: (PlanChangeReason & { name?: string | null; name_withheld?: boolean; ends_on?: string | null; coach?: boolean })[];
  replaces: ReplacedPlan[];
  hidden_activities: number;
  weeks: { week: number; starts: string; phase: string; planned_m: number }[];
  repeated: boolean;
};

export interface PlanDraftDeps {
  /// Each calls its SECURITY DEFINER function as the user and throws a
  /// TrainingWriteError for a refusal it raised.
  draft: (
    token: string,
    plan: PlanPayload,
    weeks: GeneratedWeek[],
    overlap: PlanOverlap,
    requestId: string,
  ) => Promise<WholePlanDraftReply>;
  discard: (token: string, draftId: string) => Promise<{ draft_id: string; status: string }>;
}

const DAY_MS = 86_400_000;
const isoDay = (ms: number) => new Date(ms).toISOString().slice(0, 10);
const dayMs = (iso: string) => Date.parse(`${iso}T00:00:00Z`);

/// The app's generator, fitted so the plan's last day is the race. A plan
/// starts tomorrow at the earliest, so a close race gets fewer weeks.
export function generateForRace(input: GenerateInput, nowMs: number): { plan: PlanPayload; weeks: GeneratedWeek[] } {
  const distance = input.goal_event === 'custom' ? input.goal_distance_m : GOAL_DISTANCES_M[input.goal_event];
  if (!(typeof distance === 'number' && distance > 0)) {
    throw new TrainingWriteError('MCPV1', 'A custom goal needs goal_distance_m, in metres.');
  }
  const race = dayMs(input.race_date);
  if (Number.isNaN(race)) throw new TrainingWriteError('MCPV1', `${input.race_date} is not a date.`);
  const earliest = dayMs(isoDay(nowMs)) + DAY_MS;
  const generate = (startDate: string, weeks: number) =>
    generatePlan({
      goalEvent: input.goal_event,
      goalDistanceM: distance,
      goalTimeSec: input.goal_time_s ?? null,
      recent5kSec: input.recent_5k_s ?? null,
      startDate,
      daysPerWeek: input.days_per_week,
      weeks,
      beginnerWalkRun: input.beginner_walk_run === true,
    });
  const raceDay = (p: ReturnType<typeof generatePlan>) => {
    const all = p.weeks.flatMap((w) => w.workouts);
    const races = all.filter((w) => w.kind === 'race');
    return (races.length > 0 ? races : all.filter((w) => w.kind !== 'rest'))
      .reduce((m, w) => (w.scheduled_date > m ? w.scheduled_date : m), '');
  };
  // The generator picks the race's weekday itself (a walk-run plan: its last
  // session), so the start moves until that day is the race day, a week
  // shorter at a time until the plan starts no earlier than tomorrow.
  let weeks = Math.min(
    input.weeks ?? (input.beginner_walk_run ? walkRunDefaultWeeks() : defaultPlanWeeks(input.goal_event, distance)),
    PLAN_MAX_WEEKS,
  );
  let startDate = '';
  let generated: ReturnType<typeof generatePlan> | null = null;
  while (generated === null && weeks >= PLAN_MIN_WEEKS) {
    let start = race - (weeks * 7 - 1) * DAY_MS;
    for (let tries = 0; tries < 8; tries++) {
      const plan = generate(isoDay(start), weeks);
      const off = Math.round((dayMs(raceDay(plan)) - race) / DAY_MS);
      if (off === 0) {
        if (start >= earliest) {
          startDate = isoDay(start);
          generated = plan;
        }
        break;
      }
      start -= off * DAY_MS;
    }
    if (generated === null) weeks--;
  }
  if (generated === null) {
    throw new TrainingWriteError(
      'MCPV1',
      `The race on ${input.race_date} is too close for a plan of at least ${PLAN_MIN_WEEKS} weeks.`,
    );
  }
  const raceName = input.race_name?.trim() || null;
  const fitted = generated.weeks.map((w) => ({
    ...w,
    workouts: w.workouts
      .filter((wo) => wo.scheduled_date <= input.race_date)
      .map((wo) => (wo.kind === 'race' ? { ...wo, race_name: raceName, race_priority: 'A' as const } : wo)),
  }));
  return {
    plan: {
      name: raceName ?? `${Math.round(distance / 100) / 10} km plan`,
      goal_event: input.goal_event,
      goal_distance_m: distance,
      goal_time_seconds: input.goal_time_s ?? null,
      start_date: startDate,
      end_date: input.race_date,
      days_per_week: input.days_per_week,
      vdot: generated.vdot === null ? null : Math.round(generated.vdot * 100) / 100,
      current_5k_seconds: input.recent_5k_s ?? null,
      notes: null,
    },
    weeks: fitted,
  };
}

export function wholePlanReasonText(r: WholePlanDraftReply['reasons'][number]): string {
  const name = quoted(r.name_withheld ? '(name withheld: it mentions heart rate)' : r.name ?? '');
  switch (r.code) {
    case 'week_over_cap':
      return `Week ${r.week} (from ${r.week_start}) would be more than 250 km without its race, which no plan here may ask for.`;
    case 'untargeted_workout':
      return `${r.date}: this session has no distance, duration or steps, so its load cannot be checked. Give it one.`;
    case 'replaces_plan':
      return `Starting it ends the runner's plan ${name} (${r.from} to ${r.to}).${r.coach ? ' Their coach set that plan, so it goes to the coach first.' : ''}`;
    case 'trims_plan':
      return `Starting it ends the runner's plan ${name} early, on ${r.ends_on}.${r.coach ? ' Their coach set that plan, so it goes to the coach first.' : ''}`;
    case 'overlaps_plan':
      return `It overlaps the runner's plan ${name} (${r.from} to ${r.to}). Ask whether to replace that plan or end it early, and draft again with overlap.`;
    case 'trim_impossible':
      return `The plan ${name} starts on or after this one, so it cannot be ended early; replace it or pick other dates.`;
    default:
      return reasonText(r);
  }
}

export function planDraftResult(r: WholePlanDraftReply, generated: { plan: PlanPayload; weeks: GeneratedWeek[] } | null) {
  const warnings = r.reasons.map(wholePlanReasonText);
  const weeks = r.weeks.map((w) => `- Week ${w.week} from ${w.starts} (${w.phase}): ${Math.round(w.planned_m / 100) / 10} km`);
  const warned = warnings.length > 0 ? `\nWarnings:\n${warnings.map((w) => `- ${w}`).join('\n')}` : '';
  const hidden = r.hidden_activities > 0
    ? ` The check counted ${r.hidden_activities} recent ${r.hidden_activities === 1 ? 'activity' : 'activities'} that connected apps cannot see.`
    : '';
  const names = r.replaces.length > 0 || r.reasons.some((x) => typeof x.name === 'string');
  let next: string;
  if (r.verdict === 'refused' || r.draft_id === null) {
    next = 'Refused: nothing was drafted. Tell the runner why; to try again, make the weeks named smaller (or pick a later race or fewer days) and draft again.';
  } else {
    next = `${r.repeated ? 'This request_id was already drafted; this is that draft. ' : ''}Nothing has started. Show the runner this plan${warnings.length > 0 ? ' and every warning' : ''}, then tell them to open the Threkir app and tap "Start plan" on it: only they can start it, and the app asks them about each warning. It waits there until ${r.expires_at}. Drafting another plan replaces it.`;
  }
  return {
    text: `${weeks.join('\n')}${warned}\n${next}${hidden}${names ? `\n${PLAN_TEXT_NOTICE}` : ''}`,
    body: {
      ...(names ? { about_text: PLAN_TEXT_NOTICE } : {}),
      draft_id: r.draft_id,
      expires_at: r.expires_at,
      verdict: r.verdict,
      warnings,
      replaces: r.replaces,
      weeks: r.weeks,
      hidden_activities: r.hidden_activities,
      repeated: r.repeated,
      ...(generated === null ? {} : { generated }),
    },
  };
}

type PlanTool = 'draft_training_plan' | 'discard_training_plan_draft';

export function planToolErrorText(err: unknown, tool: PlanTool): string | null {
  if (!(err instanceof TrainingWriteError)) return null;
  const notDone = tool === 'draft_training_plan' ? 'Nothing was drafted' : 'Nothing was discarded';
  switch (err.code) {
    case 'MCPV1':
      return `${notDone}: ${err.message}`;
    case 'MCPN1':
      return `${notDone}: ${err.message} Use the draft_id that draft_training_plan returned.`;
    case 'MCPF1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

const DATE = { type: 'string', pattern: '^\\d{4}-\\d{2}-\\d{2}$' } as const;
const WRITE = { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false } as const;

const NUM = (description: string) => ({ type: ['number', 'null'], description });

const WORKOUT_SCHEMA = {
  type: 'object',
  properties: {
    scheduled_date: DATE,
    kind: { type: 'string', enum: ['easy', 'long', 'recovery', 'tempo', 'interval', 'marathon_pace', 'walk_run', 'race', 'rest'] },
    target_distance_m: NUM('Metres.'),
    target_duration_seconds: NUM('Seconds.'),
    target_pace_sec_per_km: NUM('Seconds per km.'),
    target_pace_tolerance_sec: NUM('Seconds per km either side.'),
    structure: {
      type: ['object', 'null'],
      description: 'Steps, as draft_plan_change takes them.',
    },
    notes: { type: ['string', 'null'], maxLength: 2000 },
    race_name: { type: ['string', 'null'], maxLength: 120 },
    race_priority: { type: ['string', 'null'], enum: ['A', 'B', 'C', null] },
    advice: {
      type: ['string', 'null'],
      enum: ['back_to_back', null],
      description: 'back_to_back on a long run whose next day is a long run too; dropped when it is not.',
    },
  },
  required: ['scheduled_date', 'kind'],
  additionalProperties: false,
} as const;

const WEEK_SCHEMA = {
  type: 'object',
  properties: {
    week_index: { type: 'integer', minimum: 0, maximum: PLAN_MAX_WEEKS - 1 },
    phase: { type: 'string', enum: ['base', 'build', 'peak', 'taper', 'race', 'graduation'] },
    target_volume_m: NUM('The week\'s planned metres.'),
    notes: { type: ['string', 'null'], maxLength: 2000 },
    advice: { type: ['string', 'null'], enum: ['step_back', null] },
    workouts: { type: 'array', items: WORKOUT_SCHEMA, maxItems: 14 },
  },
  required: ['week_index', 'workouts'],
  additionalProperties: false,
} as const;

const PLAN_SCHEMA = {
  type: 'object',
  properties: {
    name: { type: 'string', minLength: 1, maxLength: 120 },
    goal_event: { type: 'string', enum: [...GOAL_EVENTS] },
    goal_distance_m: { type: 'number', exclusiveMinimum: 0 },
    goal_time_seconds: NUM('The goal time, in seconds.'),
    start_date: DATE,
    end_date: DATE,
    days_per_week: { type: 'integer', minimum: 2, maximum: 7 },
    vdot: NUM('From the generated plan; leave it out for your own.'),
    current_5k_seconds: NUM('The runner\'s recent 5K time, in seconds.'),
    notes: { type: ['string', 'null'], maxLength: 2000 },
  },
  required: ['name', 'goal_event', 'goal_distance_m', 'start_date', 'end_date', 'days_per_week'],
  additionalProperties: false,
} as const;

const GENERATE_SCHEMA = {
  type: 'object',
  properties: {
    goal_event: { type: 'string', enum: [...GOAL_EVENTS] },
    goal_distance_m: { type: 'number', exclusiveMinimum: 0, description: 'Only for custom, in metres.' },
    race_date: { ...DATE, description: 'The race day; the plan ends on it.' },
    race_name: { type: 'string', maxLength: 120 },
    days_per_week: { type: 'integer', minimum: 2, maximum: 7, description: '2 only for a beginner walk-run plan.' },
    recent_5k_s: { type: 'integer', minimum: 600, maximum: 7200, description: 'A recent 5K time, in seconds: the runner\'s current fitness.' },
    goal_time_s: { type: 'integer', minimum: 600, description: 'The goal finish time, in seconds.' },
    weeks: { type: 'integer', minimum: PLAN_MIN_WEEKS, maximum: PLAN_MAX_WEEKS },
    beginner_walk_run: { type: 'boolean', description: 'A couch-to-5K walk-run plan, for someone who does not run yet.' },
  },
  required: ['goal_event', 'race_date', 'days_per_week'],
  additionalProperties: false,
} as const;

type DraftArgs = {
  request_id: string;
  generate?: GenerateInput;
  plan?: PlanPayload;
  weeks?: GeneratedWeek[];
  overlap?: PlanOverlap;
};

export function registerPlanTools(
  server: McpServer,
  deps: PlanDraftDeps,
  tokenOf: (authInfo: unknown) => string,
  now: () => number,
): void {
  server.registerTool(
    'draft_training_plan',
    {
      title: 'Draft a whole training plan',
      description:
        'Builds a whole training plan for a race and checks it, without starting it. Send `generate` to use Threkir\'s own plan generator: the goal, the race date, days a week, and the runner\'s current fitness as a recent 5K time (leave it out for someone who has not run one; for someone who has never run, use beginner_walk_run). The reply includes the generated plan; to adjust it, or to write your own, send `plan` and `weeks` in that shape instead. Every plan is checked the same way: a week much bigger than the weeks before it, or an impossible workout, is refused. Show the runner the weeks and every warning, then tell them to open the Threkir app and tap "Start plan": you cannot start it, and the app asks them about each warning. A new draft replaces the one waiting there. If the dates overlap a plan they have, the draft is refused unless overlap is "replace" or "trim" (end the old plan early), and only after the runner said which. A plan from their coach that this would replace goes to the coach when they start it.',
      inputSchema: fromJsonSchema<DraftArgs>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID_SCHEMA,
          generate: GENERATE_SCHEMA,
          plan: PLAN_SCHEMA,
          weeks: { type: 'array', minItems: 1, maxItems: PLAN_MAX_WEEKS, items: WEEK_SCHEMA },
          overlap: {
            type: 'string',
            enum: [...PLAN_OVERLAPS],
            description: 'What to do with a plan these dates overlap (default refuse).',
          },
        },
        required: ['request_id'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    async (args, ctx) => {
      try {
        let built: { plan: PlanPayload; weeks: GeneratedWeek[] };
        let generated: typeof built | null = null;
        if (args.generate !== undefined) {
          if (args.plan !== undefined || args.weeks !== undefined) {
            throw new TrainingWriteError('MCPV1', 'Send either generate, or plan and weeks, not both.');
          }
          built = generated = generateForRace(args.generate, now());
        } else if (args.plan !== undefined && args.weeks !== undefined) {
          built = { plan: args.plan, weeks: args.weeks };
        } else {
          throw new TrainingWriteError('MCPV1', 'Send generate, or plan and weeks.');
        }
        const reply = await deps.draft(
          tokenOf(ctx.http?.authInfo),
          built.plan,
          built.weeks,
          args.overlap ?? 'refuse',
          args.request_id,
        );
        const { text, body } = planDraftResult(reply, generated);
        return { content: [{ type: 'text' as const, text }], structuredContent: body };
      } catch (err) {
        const text = planToolErrorText(err, 'draft_training_plan');
        if (text === null) throw err;
        return { content: [{ type: 'text' as const, text }], isError: true };
      }
    },
  );

  server.registerTool(
    'discard_training_plan_draft',
    {
      title: 'Discard a drafted plan',
      description:
        'Drops a plan from draft_training_plan that the runner does not want, so it no longer waits in the app. A started plan is not affected; the runner changes that in the app.',
      inputSchema: fromJsonSchema<{ draft_id: string }>({
        type: 'object',
        properties: { draft_id: { type: 'string', pattern: UUID_PATTERN, description: 'From draft_training_plan.' } },
        required: ['draft_id'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    async (args, ctx) => {
      try {
        const r = await deps.discard(tokenOf(ctx.http?.authInfo), args.draft_id);
        const text = r.status === 'discarded'
          ? 'Discarded; it no longer waits in the app.'
          : `It was already ${r.status === 'started' ? 'started by the runner, so it stays' : r.status}.`;
        return { content: [{ type: 'text' as const, text }], structuredContent: r };
      } catch (err) {
        const text = planToolErrorText(err, 'discard_training_plan_draft');
        if (text === null) throw err;
        return { content: [{ type: 'text' as const, text }], isError: true };
      }
    },
  );
}
