/// Asking to delete a run (issue #1684 P4.3, decisions § 3281).
/// request_run_delete stores a request, and only the runner's own answer moves
/// the run to Recently deleted, where they can restore it: in Threkir, or on
/// Threkir's own question in the chat (change_question.ts), where a yes
/// deletes it within the same call. So it carries `destructiveHint: true` and
/// a description true with the question on or off (decisions § 3568). It is
/// one SECURITY DEFINER function behind the
/// `mcp_own_data_write` flag (migration 20280602100000). Nothing here says
/// what the run holds: an app reads a title or notes only through
/// list_run_notes, when the runner allowed it.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { askOrWait, type ChatQuestion } from './change_question.ts';
import { GymWriteError } from './gym_tools.ts';
import { type AskedChange, askedText, OWN_CHANGES_WAITING } from './own_data_tools.ts';
import { runnerAnswers } from './run_edit_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_PATTERN } from './training_writes.ts';

export const RUN_DELETES_A_DAY = 10;

export interface RunDeleteDeps {
  /// Throws a GymWriteError for a refusal the function raised.
  requestRunDelete: (token: string, runId: string, requestId: string) => Promise<AskedChange>;
}

export function runDeleteErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return `Nothing was deleted and nothing was asked: ${err.message}`;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

export function registerRunDeleteTools(
  server: McpServer,
  deps: RunDeleteDeps,
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'request_run_delete',
    {
      title: 'Ask the runner to approve deleting a run',
      description:
        `Asks the runner to approve deleting one of their runs, with its track, photos, kudos and comments. Use it only when the runner says they want that run gone, and tell them which one you are asking about (its date and distance). To correct a run's title, notes, activity type or did-not-finish, use request_run_edit instead, if that tool is offered. ${runnerAnswers('the run', 'deletes the run')} Once approved, the run leaves their totals, records and public pages at once and goes to Recently deleted, where the runner can restore it for 28 days; you cannot restore it or see what is there. If Recently deleted is not on for their runs, the request is refused and they can delete the run in Threkir. If the run changes before the runner answers, the request is closed and nothing is deleted. One run per call. An activity from Strava, Garmin, Apple Health or Health Connect cannot be deleted here. A new request about the same run replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time, and connected apps can ask to delete at most ${RUN_DELETES_A_DAY} runs a day. Takes a run_id from list_recent_runs.`,
      inputSchema: strictInput<{ request_id: string; run_id: string }>({
        type: 'object',
        properties: {
          request_id: {
            type: 'string',
            pattern: REQUEST_ID_PATTERN,
            description:
              'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
          },
          run_id: { type: 'string', pattern: UUID_PATTERN, description: "The run's run_id." },
        },
        required: ['request_id', 'run_id'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      if (!isUuid(args.run_id)) return refusal('"run_id" is not a run id.');
      try {
        const token = tokenOf(ctx.http?.authInfo);
        return await askOrWait(question, ctx, token, 'request_run_delete', () => deps.requestRunDelete(token, args.run_id, args.request_id), (body) => ({
          content: [{ type: 'text' as const, text: askedText(body) }],
          structuredContent: body,
        }));
      } catch (err) {
        const refused = runDeleteErrorText(err);
        if (refused === null) throw err;
        return refusal(refused);
      }
    },
  );
}
