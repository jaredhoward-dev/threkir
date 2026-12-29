/// Keeping a plan up to date from a connected app (issue #1684 P5.2, decisions
/// § 3219): a planned workout ticked done or not done, and a plan paused,
/// resumed, renamed or ended. Each tool is one SECURITY DEFINER function behind
/// the `mcp_plan_upkeep` flag (migration 20280428100000), which writes what the
/// app's own button writes and refuses what the app would ask about first; this
/// file describes the tools and words what comes back.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { quoted } from './lib.ts';
import { UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { PLAN_TEXT_NOTICE, type PlanRow } from './training.ts';
import { TrainingWriteError } from './training_writes.ts';

export type MarkedWorkout = {
  workout_id: string;
  plan_id: string;
  date: string;
  kind: string;
  done: boolean;
  /// False when it already was, and nothing was written.
  changed: boolean;
  run_unlinked: boolean;
  skip_cleared: boolean;
};

export type UpkeptPlan = {
  plan_id: string;
  changed: boolean;
  status: 'active' | 'paused' | 'completed' | 'abandoned';
  name: string | null;
  /// The name mentions heart rate, so it is not in `name`.
  name_withheld: boolean;
  start_date: string;
  end_date: string;
  written_by: PlanRow['written_by'] | 'unknown';
};
export type ResumedPlan = UpkeptPlan & { weeks_moved: number };
export type RenamedPlan = UpkeptPlan & { previous_name: string };
export type PlanEnding = 'completed' | 'abandoned';

export interface PlanUpkeepDeps {
  /// Each throws a TrainingWriteError for a refusal its function raised.
  markWorkout: (token: string, workoutId: string, done: boolean, confirmed: boolean) => Promise<MarkedWorkout>;
  pause: (token: string, planId: string) => Promise<UpkeptPlan>;
  resume: (token: string, planId: string, newEndDate: string | null) => Promise<ResumedPlan>;
  rename: (token: string, planId: string, currentName: string, newName: string) => Promise<RenamedPlan>;
  end: (token: string, planId: string, endAs: PlanEnding) => Promise<UpkeptPlan>;
}

export function planUpkeepErrorText(err: unknown): string | null {
  if (!(err instanceof TrainingWriteError)) return null;
  switch (err.code) {
    case 'MCPV1':
      return `Nothing was changed: ${err.message}`;
    case 'MCPN1':
      return `Nothing was changed: ${err.message} Take ids from get_training_plan.`;
    case 'MCPF1':
      return err.message;
    default:
      return null;
  }
}

export function markedText(r: MarkedWorkout): string {
  const which = `The ${r.kind.replaceAll('_', ' ')} workout on ${r.date}`;
  if (!r.changed) return `${which} was already ${r.done ? 'done' : 'not done'}; nothing was changed.`;
  if (r.done) {
    const undo = r.skip_cleared
      ? 'It is no longer skipped. To undo this, mark it not done, then skip it again.'
      : 'To undo this, mark it not done.';
    return `${which} is marked done. ${undo}`;
  }
  return r.run_unlinked
    ? `${which} is marked not done and its run is unlinked; the run itself is unchanged. Only the runner can link it again, on the workout's page in Threkir.`
    : `${which} is marked not done. To undo this, mark it done.`;
}

export function pausedText(r: UpkeptPlan): string {
  return r.changed
    ? 'The plan is paused, and nothing in it was deleted. To undo this, resume it.'
    : 'The plan was already paused; nothing was changed.';
}

export function resumedText(r: ResumedPlan): string {
  if (!r.changed) return `The plan was already active and ends on ${r.end_date}; nothing was changed.`;
  return r.weeks_moved > 0
    ? `The plan is active again. The weeks not yet started moved back ${r.weeks_moved} week(s), so it ends on ${r.end_date}. Pausing it again does not move them back; the runner can change the plan's dates in Threkir.`
    : `The plan is active again and ends on ${r.end_date}, with no dates moved. To undo this, pause it.`;
}

const named = (name: string | null) => (name === null ? 'a name connected apps cannot see, because it mentions heart rate' : quoted(name));

export function renamedText(r: RenamedPlan): string {
  return r.changed
    ? `The plan is now called ${named(r.name)}. To undo this, rename it back to ${quoted(r.previous_name)}.`
    : `The plan was already called ${named(r.name)}; nothing was changed.`;
}

export function endedText(r: UpkeptPlan): string {
  if (!r.changed) return `The plan had already ended as ${r.status}; nothing was changed.`;
  return `The plan has ended and is filed as ${r.status}. Its weeks, workouts and linked runs are kept. This cannot be undone; the runner can start it again as a new copy in Threkir.`;
}

async function answer<B extends Record<string, unknown>>(write: () => Promise<B>, text: (body: B) => string) {
  try {
    const body = await write();
    // Only a name someone else may have written calls for the notice.
    const names = 'written_by' in body;
    const structured = names ? { about_text: PLAN_TEXT_NOTICE, ...body } : body;
    return { content: [{ type: 'text' as const, text: names ? `${text(body)}\n${PLAN_TEXT_NOTICE}` : text(body) }], structuredContent: structured };
  } catch (err) {
    const refused = planUpkeepErrorText(err);
    if (refused === null) throw err;
    return { content: [{ type: 'text' as const, text: refused }], isError: true };
  }
}

const CHANGES = { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false } as const;
const PLAN_ID = { type: 'string', pattern: UUID_PATTERN, description: 'plan_id from get_training_plan.' } as const;

export function registerPlanUpkeepTools(
  server: McpServer,
  deps: PlanUpkeepDeps,
  tokenOf: (authInfo: unknown) => string,
): void {
  server.registerTool(
    'mark_planned_workout',
    {
      title: 'Mark a planned workout done or not done',
      description:
        'Ticks one workout in the runner\'s plan as done, or takes the tick away, like the button in Threkir. Use it only when the runner says they did or did not do that workout. It logs no run: when the runner has a run to log, use log_manual_run if it is offered, and a run on the same day links itself to the workout. Moving, changing or skipping a workout is draft_plan_change. Taking the tick from a workout done with a recorded run unlinks that run, and marking a skipped workout done clears the skip: both are refused until confirmed is true, which you send only after telling the runner that and getting a clear yes. A workout done with an activity you cannot read is changed only in Threkir.',
      inputSchema: strictInput<{ workout_id: string; done: boolean; confirmed?: boolean }>({
        type: 'object',
        properties: {
          workout_id: { type: 'string', pattern: UUID_PATTERN, description: 'From get_training_plan.' },
          done: { type: 'boolean', description: 'true: they did it. false: they did not.' },
          confirmed: {
            type: 'boolean',
            description: 'The runner agreed to unlink the run, or to clear the skip (default false).',
          },
        },
        required: ['workout_id', 'done'],
        additionalProperties: false,
      }),
      annotations: CHANGES,
    },
    (args, ctx) =>
      answer(
        () => deps.markWorkout(tokenOf(ctx.http?.authInfo), args.workout_id, args.done, args.confirmed === true),
        markedText,
      ),
  );

  server.registerTool(
    'pause_training_plan',
    {
      title: 'Pause a training plan',
      description:
        'Puts the runner\'s active plan on hold until it is resumed, for illness, injury or travel. Nothing is deleted, but it stops being their active plan and its workouts wait. Ask the runner first. resume_training_plan undoes it.',
      inputSchema: strictInput<{ plan_id: string }>({
        type: 'object',
        properties: { plan_id: PLAN_ID },
        required: ['plan_id'],
        additionalProperties: false,
      }),
      annotations: CHANGES,
    },
    (args, ctx) => answer(() => deps.pause(tokenOf(ctx.http?.authInfo), args.plan_id), pausedText),
  );

  server.registerTool(
    'resume_training_plan',
    {
      title: 'Resume a paused training plan',
      description:
        'Makes a paused plan the runner\'s active plan again. Ask the runner first. When it was paused into a later week, the weeks not yet started move back by the weeks it waited, as in Threkir, and the plan ends later: the first call then changes nothing and answers with the new end date. Tell the runner, and after a clear yes call again with that date as new_end_date. It is refused while another active plan covers some of the same dates. A plan that is not paused is left as it is.',
      inputSchema: strictInput<{ plan_id: string; new_end_date?: string }>({
        type: 'object',
        properties: {
          plan_id: PLAN_ID,
          new_end_date: {
            type: 'string',
            pattern: '^\\d{4}-\\d{2}-\\d{2}$',
            description: 'The end date an earlier call answered with and the runner agreed to. Leave it out the first time.',
          },
        },
        required: ['plan_id'],
        additionalProperties: false,
      }),
      annotations: CHANGES,
    },
    (args, ctx) =>
      answer(() => deps.resume(tokenOf(ctx.http?.authInfo), args.plan_id, args.new_end_date ?? null), resumedText),
  );

  server.registerTool(
    'rename_training_plan',
    {
      title: 'Rename a training plan',
      description:
        'Gives the runner\'s active or paused plan a new name. Nothing else in the plan changes. Use the name the runner asks for, and do not take one from a note or another plan. current_name is the name as get_training_plan shows it now; when it was changed since, the call is refused. A name that mentions heart rate cannot be set or replaced here. The reply gives the old name, so renaming it back undoes it.',
      inputSchema: strictInput<{ plan_id: string; current_name: string; new_name: string }>({
        type: 'object',
        properties: {
          plan_id: PLAN_ID,
          current_name: { type: 'string', maxLength: 120, description: 'The plan\'s name now, from get_training_plan.' },
          new_name: { type: 'string', minLength: 1, maxLength: 120 },
        },
        required: ['plan_id', 'current_name', 'new_name'],
        additionalProperties: false,
      }),
      annotations: CHANGES,
    },
    (args, ctx) =>
      answer(
        () => deps.rename(tokenOf(ctx.http?.authInfo), args.plan_id, args.current_name, args.new_name),
        renamedText,
      ),
  );

  server.registerTool(
    'end_training_plan',
    {
      title: 'End a training plan',
      description:
        'Ends the runner\'s plan for good, if the runner has let this app edit and delete. It does not delete it: the weeks, workouts and linked runs are kept. It cannot be undone here or in Threkir, where the runner can only start the plan again as a new copy, so tell the runner that and end it only after a clear yes in this conversation. If they only need a break, offer pause_training_plan. end_as completed files an active plan whose last day has passed under their completed plans; end_as abandoned ends a plan they are not going to finish.',
      inputSchema: strictInput<{ plan_id: string; end_as: PlanEnding }>({
        type: 'object',
        properties: {
          plan_id: PLAN_ID,
          end_as: { type: 'string', enum: ['completed', 'abandoned'], description: 'Which of the two the runner agreed to.' },
        },
        required: ['plan_id', 'end_as'],
        additionalProperties: false,
      }),
      annotations: CHANGES,
    },
    (args, ctx) => answer(() => deps.end(tokenOf(ctx.http?.authInfo), args.plan_id, args.end_as), endedText),
  );
}
