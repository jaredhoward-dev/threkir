/// Asking to end a training plan (issue #1684, decisions § 3579).
/// request_plan_end stores a request, and only the runner's own answer ends
/// the plan: in Threkir, or on Threkir's own question in the chat
/// (change_question.ts), where a yes ends it within the same call. Nothing
/// brings an ended plan back, so no call of a connected app ends one by
/// itself. It is one SECURITY DEFINER function behind the `mcp_plan_upkeep`
/// and `mcp_own_data_write` flags (migration 20280730200000).

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { askOrWait, type ChatQuestion } from './change_question.ts';
import { GymWriteError } from './gym_tools.ts';
import { type AskedChange, askedText, OWN_CHANGES_WAITING } from './own_data_tools.ts';
import { runnerAnswers } from './run_edit_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_PATTERN } from './training_writes.ts';

export const PLAN_ENDS_A_DAY = 5;

export type PlanEnding = 'completed' | 'abandoned';

export interface PlanEndDeps {
  /// Throws a GymWriteError for a refusal the function raised.
  requestPlanEnd: (token: string, planId: string, endAs: PlanEnding, requestId: string) => Promise<AskedChange>;
}

export function planEndErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return `Nothing was ended and nothing was asked: ${err.message}`;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

export function registerPlanEndTools(
  server: McpServer,
  deps: PlanEndDeps,
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'request_plan_end',
    {
      title: 'Ask the runner to approve ending a training plan',
      description:
        `Asks the runner to approve ending their training plan for good. Use it only when the runner says they want the plan ended, and tell them which plan you are asking about (its name). If they only need a break, offer pause_training_plan instead. ${runnerAnswers('the plan and how it would end', 'ends the plan')} Once approved, the plan has ended and this cannot be undone, by you or by the runner: its weeks, workouts and linked runs are kept, and the runner can only start it again as a new copy in Threkir. end_as completed files an active plan whose last day has passed under their completed plans; end_as abandoned ends a plan they are not going to finish. If the plan is paused, resumed, renamed or moved before the runner answers, the request is closed and nothing is ended. A new request about the same plan replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time, and connected apps can ask to end at most ${PLAN_ENDS_A_DAY} plans a day. Takes a plan_id from get_training_plan.`,
      inputSchema: strictInput<{ request_id: string; plan_id: string; end_as: PlanEnding }>({
        type: 'object',
        properties: {
          request_id: {
            type: 'string',
            pattern: REQUEST_ID_PATTERN,
            description:
              'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
          },
          plan_id: { type: 'string', pattern: UUID_PATTERN, description: 'plan_id from get_training_plan.' },
          end_as: { type: 'string', enum: ['completed', 'abandoned'], description: 'Which of the two the runner asked for.' },
        },
        required: ['request_id', 'plan_id', 'end_as'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      if (!isUuid(args.plan_id)) return refusal('"plan_id" is not a plan id.');
      try {
        const token = tokenOf(ctx.http?.authInfo);
        return await askOrWait(
          question,
          ctx,
          token,
          'request_plan_end',
          () => deps.requestPlanEnd(token, args.plan_id, args.end_as, args.request_id),
          (body) => ({ content: [{ type: 'text' as const, text: askedText(body) }], structuredContent: body }),
        );
      } catch (err) {
        const refused = planEndErrorText(err);
        if (refused === null) throw err;
        return refusal(refused);
      }
    },
  );
}
