/// The runner's goals (issue #1672 B5 and C5, decisions § 3119): the weekly
/// distance goal and the other run goals, which live on the account
/// (decisions § 3112), and the goal of each active training plan. The
/// database does the work (migration 20280316100000): mcp_get_goals reads two
/// keys of the settings bag, which the connector role holds no grant on, and
/// mcp_set_goals writes through merge_my_settings behind the `mcp_goal_write`
/// flag. A plan's goal race and target time are read here and changed only
/// through the plan tools, because every pace in the plan was derived from them.

import { fromJsonSchema, type McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { REQUEST_ID_SCHEMA, TrainingWriteError } from './training_writes.ts';
import { strictInput } from './strict_input.ts';
import { dayContext, PLAN_TEXT_NOTICE, type PlanRow, zoneFields } from './training.ts';

export const GOAL_PERIODS = ['week', 'month'] as const;
/// One call's bound and the most a runner holds, as the function enforces.
export const GOALS_A_CALL = 10;
export const GOAL_SAVES_A_DAY = 30;
/// 500 miles, the weekly_goal parity pair's upper bound, in metres.
export const MAX_WEEKLY_GOAL_M = 804_672;

export type RunGoalEntry = {
  period: (typeof GOAL_PERIODS)[number];
  /// Null, with title_withheld, when the title mentions heart rate.
  title?: string | null;
  title_withheld?: boolean;
  distance_m?: number;
  time_s?: number;
  pace_s_per_km?: number;
  run_count?: number;
};

export type GoalPlan = {
  plan_id: string;
  /// Null when the name mentions heart rate.
  name: string | null;
  goal_event: string;
  goal_distance_m: number;
  goal_time_seconds: number | null;
  start_date: string;
  end_date: string;
  paused: boolean;
  written_by: PlanRow['written_by'];
};

export type GoalsRow = {
  weekly_goal_m: number | null;
  run_goals: Record<string, RunGoalEntry>;
  week_start_day: string | null;
  time_zone: string | null;
  plans: GoalPlan[];
};

export type GoalChange = {
  request_id: string;
  runner_agreed: true;
  weekly_goal_m?: number | null;
  expected_weekly_goal_m?: number | null;
  run_goals?: Record<string, RunGoalEntry | null>;
};

export type GoalChangeReply = {
  changed: boolean;
  weekly_goal_m_before: number | null;
  weekly_goal_m: number | null;
  goals: Array<{ id: string; before: RunGoalEntry | null; after: RunGoalEntry | null }>;
  /// What to send to set_goals, with a new request_id, to put every changed
  /// value back. Null when nothing changed.
  undo: Omit<GoalChange, 'request_id' | 'runner_agreed'> | null;
  repeated: boolean;
};

export interface GoalDeps {
  /// Each calls its SECURITY DEFINER function as the user; `set` throws a
  /// TrainingWriteError for a refusal it raised.
  read: (token: string) => Promise<GoalsRow>;
  set: (token: string, change: GoalChange) => Promise<GoalChangeReply>;
}

const km = (m: number) => Math.round(m / 10) / 100;

export type GoalPlanView = GoalPlan & { goal_distance_km: number };

export function goalsView(row: GoalsRow, nowMs: number) {
  const day = dayContext({ week_start_day: row.week_start_day, time_zone: row.time_zone }, nowMs);
  return {
    ...zoneFields(day),
    week_start_day: day.weekStartDay,
    weekly_goal_m: row.weekly_goal_m,
    weekly_goal_km: row.weekly_goal_m === null ? null : km(row.weekly_goal_m),
    run_goals: Object.entries(row.run_goals ?? {}).map(([id, g]) => ({ id, ...g })),
    plans: (row.plans ?? []).map((p): GoalPlanView => ({ ...p, goal_distance_km: km(p.goal_distance_m) })),
    ...(row.plans?.length || Object.values(row.run_goals ?? {}).some((g) => g.title) ? { notice: PLAN_TEXT_NOTICE } : {}),
  };
}

export const goalChangeNotice = (r: GoalChangeReply): { notice?: typeof PLAN_TEXT_NOTICE } =>
  r.goals.some((g) => g.before?.title || g.after?.title) ? { notice: PLAN_TEXT_NOTICE } : {};

export function goalChangeText(r: GoalChangeReply): string {
  const head = r.repeated
    ? 'This change was already saved by an earlier call with the same request_id; nothing new was written.'
    : !r.changed
    ? 'Nothing changed: the goals already held these values.'
    : 'Saved. To undo, send set_goals the "undo" object with a new request_id after the runner agrees.';
  const notice = goalChangeNotice(r).notice;
  return `${head}${notice ? ` ${notice}` : ''} ${JSON.stringify(r)}`;
}

export function goalErrorText(err: unknown): string | null {
  if (!(err instanceof TrainingWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `The goals were not changed: ${err.message}`;
    case 'MCPF1':
    case 'MCPL1':
      return err.message;
    default:
      return null;
  }
}

const GOAL_SCHEMA = {
  type: ['object', 'null'],
  properties: {
    period: { type: 'string', enum: GOAL_PERIODS },
    title: { type: 'string', minLength: 1, maxLength: 80 },
    distance_m: { type: 'number', minimum: 100, description: 'Metres in the period.' },
    time_s: { type: 'number', minimum: 60, description: 'Seconds of running in the period.' },
    pace_s_per_km: {
      type: 'number',
      minimum: 120,
      maximum: 1800,
      description: 'Seconds per kilometre, whatever unit the runner uses.',
    },
    run_count: { type: 'integer', minimum: 1, maximum: 100 },
  },
  required: ['period'],
  additionalProperties: false,
} as const;

const READ_ONLY = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false } as const;
const WRITE = { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false } as const;

export function registerGoalTools(
  server: McpServer,
  deps: GoalDeps,
  writes: boolean,
  tokenOf: (authInfo: unknown) => string,
  now: () => number,
): void {
  server.registerTool(
    'get_goals',
    {
      title: 'Goals',
      description:
        'The runner\'s goals: "weekly_goal_m" is the weekly distance goal in metres (null when none is set), the one the dashboard\'s progress bar shows; "run_goals" are the other goals, each with an id, a period (week or month), an optional title the runner wrote (null with title_withheld true when it mentions heart rate), and one or more targets: distance_m, time_s, pace_s_per_km (always per kilometre) and run_count. The goal with id "weekly" holds what the weekly distance goal carries besides its distance. "plans" lists each active training plan with its goal race (goal_event, goal_distance_m) and target time (goal_time_seconds, null for no target), its end date, whether it is paused, and who wrote it; a plan name that mentions heart rate is null. get_training_plan shows the plan\'s races. Weeks start on "week_start_day" in "time_zone".',
      inputSchema: fromJsonSchema<Record<string, never>>({ type: 'object', properties: {}, additionalProperties: false }),
      annotations: READ_ONLY,
    },
    async (_args, ctx) => {
      const view = goalsView(await deps.read(tokenOf(ctx.http?.authInfo)), now());
      const empty = view.weekly_goal_m === null && view.run_goals.length === 0 && view.plans.length === 0
        ? 'No goals are set: no weekly distance goal, no other run goal and no active training plan.'
        : null;
      return { content: [{ type: 'text' as const, text: empty ?? JSON.stringify(view) }], structuredContent: view };
    },
  );

  if (!writes) return;

  server.registerTool(
    'set_goals',
    {
      title: 'Set goals',
      description:
        'Sets, changes or removes the runner\'s weekly distance goal and their other run goals. Call get_goals first. Show the runner exactly what will change and ask; send runner_agreed true only after they say yes. To set or change the weekly distance goal send weekly_goal_m in metres (null removes it) and expected_weekly_goal_m, the weekly_goal_m get_goals last returned (null when none): if the runner changed it since, the call is refused, so read again and ask. run_goals changes only the goals it names: a goal object sets that goal whole, null removes it, the rest stay. Use a new id such as a UUID for a new goal. A title may not mention heart rate, and a goal whose title is withheld can only be changed in the Threkir app. A goal race or target time belongs to a training plan and is not changed here. The reply\'s "undo" is what to send, with a new request_id, to put the old values back. At most 30 saves a day.',
      inputSchema: strictInput<GoalChange>({
        type: 'object',
        properties: {
          request_id: REQUEST_ID_SCHEMA,
          runner_agreed: { type: 'boolean', const: true, description: 'The runner saw this change and said yes.' },
          weekly_goal_m: {
            type: ['number', 'null'],
            minimum: 100,
            maximum: MAX_WEEKLY_GOAL_M,
            description: 'Metres a week; null removes the weekly distance goal.',
          },
          expected_weekly_goal_m: {
            type: ['number', 'null'],
            description: 'Required with weekly_goal_m: the weekly_goal_m get_goals returned.',
          },
          run_goals: {
            type: 'object',
            minProperties: 1,
            maxProperties: GOALS_A_CALL,
            propertyNames: { pattern: '^[A-Za-z0-9_-]{1,64}$' },
            additionalProperties: GOAL_SCHEMA,
          },
        },
        required: ['request_id', 'runner_agreed'],
        additionalProperties: false,
      }),
      annotations: { ...WRITE, destructiveHint: true, idempotentHint: true },
    },
    async (args, ctx) => {
      try {
        const reply = await deps.set(tokenOf(ctx.http?.authInfo), args);
        return { content: [{ type: 'text' as const, text: goalChangeText(reply) }], structuredContent: { ...reply, ...goalChangeNotice(reply) } };
      } catch (err) {
        const text = goalErrorText(err);
        if (text === null) throw err;
        return { content: [{ type: 'text' as const, text }], isError: true };
      }
    },
  );
}
