/// Asking to change a run's title, notes, activity type or did-not-finish
/// (issue #1684 P4.1, decisions § 3248), and to correct the distance, time or
/// start of a run the runner typed in (P4.2, decisions § 3280).
/// request_run_edit stores a request, and only the runner's own answer applies
/// it: in Threkir, or on Threkir's own question in the chat
/// (change_question.ts), where a yes applies it within the same call. So it
/// carries `destructiveHint: true` and a description true with the question on
/// or off (decisions § 3568). It is one SECURITY DEFINER function behind the
/// `mcp_own_data_write` flag (migrations 20280510100000, 20280601100000).
/// Nothing here, a refusal included, says what the run holds: an app reads a
/// title or notes only through list_run_notes, when the runner allowed it.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.6.0';
import { askOrWait, type ChatQuestion } from './change_question.ts';
import { ANSWERED_BY_THE_RUNNER } from './food_entry_requests.ts';
import { GymWriteError } from './gym_tools.ts';
import { type AskedChange, askedText, OWN_CHANGES_WAITING, WHERE_TO_ANSWER } from './own_data_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_PATTERN } from './training_writes.ts';

const STARTED_AT_PATTERN = '^\\d{4}-\\d{2}-\\d{2}T\\d{2}:\\d{2}(:\\d{2}(\\.\\d+)?)?(Z|[+-]\\d{2}:\\d{2})$';

export const RUN_ACTIVITY_TYPES = ['run', 'walk', 'hike', 'cycle', 'stroller'] as const;
export type RunActivityType = (typeof RUN_ACTIVITY_TYPES)[number];

export type RunEditPayload = {
  request_id: string;
  run_id: string;
  title?: string | null;
  notes?: string | null;
  activity_type?: RunActivityType;
  is_dnf?: boolean;
  distance_m?: number;
  duration_s?: number;
  started_at?: string;
};

/// An overlap with another activity: answered, not raised, so that it costs one
/// of the day's requests (migration 20280601100000).
export type RunEditRefusal = { refusal: string };

export interface RunEditDeps {
  /// Throws a GymWriteError for a refusal the function raised.
  requestRunEdit: (token: string, payload: RunEditPayload) => Promise<AskedChange | RunEditRefusal>;
}

class Answered extends Error {}

export function runEditErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError) && !(err instanceof Answered)) return null;
  return `Nothing was changed and nothing was asked: ${err.message}`;
}

/// What a request tool for a run says about who answers it. `done` is the
/// word for what the answer does: "applies" or "deletes".
export function runnerAnswers(shown: string, done: string): string {
  return `${ANSWERED_BY_THE_RUNNER} Threkir stores the request and shows the runner ${shown}, and they answer it ${WHERE_TO_ANSWER}. Where the app they are using can show it, Threkir may also put its own question to the runner in this chat while you call this, and their yes on it ${done} at once, within this call. A yes the runner types to you does not count, and you cannot answer Threkir's question for them. So read the reply: say it is done only when the reply says it is; otherwise say that it is waiting for them there, for 24 hours.`;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

const FIELDS = ['title', 'notes', 'activity_type', 'is_dnf', 'distance_m', 'duration_s', 'started_at'] as const;

export function registerRunEditTools(
  server: McpServer,
  deps: RunEditDeps,
  tokenOf: (authInfo: unknown) => string,
  question?: ChatQuestion,
): void {
  server.registerTool(
    'request_run_edit',
    {
      title: 'Ask to change a run',
      description:
        `Asks the runner to approve a change to one of their runs: its title, notes, activity type or did-not-finish, and for a run they typed in by hand also its distance, time or start. ${runnerAnswers('the run as it is and as it would be', 'applies the request')} Send only the fields to change; one left out stays as it is. title and notes may be null, which clears them. The reply does not hold the title or notes: it names the fields asked about and nothing else. To read them, use list_run_notes if it is offered. If the run changes before the runner answers, on their phone for instance, the request is closed and nothing is overwritten. distance_m, duration_s and started_at correct only a run that was typed in ("entry" is "by_hand" in list_recent_runs): a recorded run's figures come from its track and an imported run's from where it came, so both are refused, and so are a pace no one could run and a time that overlaps another activity. Records and plan ticks follow a correction the runner approves. A track cannot be changed here. A new request about the same run replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time. Takes a run_id from list_recent_runs.`,
      inputSchema: strictInput<RunEditPayload>({
        type: 'object',
        properties: {
          request_id: {
            type: 'string',
            pattern: REQUEST_ID_PATTERN,
            description:
              'A new UUID you make up for this one request. Send the same request_id again only to retry the same call (after a timeout or a lost reply): a repeat answers how the first one stands and asks nothing new.',
          },
          run_id: { type: 'string', pattern: UUID_PATTERN, description: "The run's run_id." },
          title: { type: ['string', 'null'], maxLength: 120, description: 'The new title; null clears it.' },
          notes: { type: ['string', 'null'], maxLength: 2000, description: 'The new notes; null clears them.' },
          activity_type: { type: 'string', enum: [...RUN_ACTIVITY_TYPES], description: 'What kind of activity it was.' },
          is_dnf: { type: 'boolean', description: 'True when the runner did not finish what they set out to do.' },
          distance_m: { type: 'number', exclusiveMinimum: 0, maximum: 2000000, description: 'The corrected distance in metres. Only for a run typed in by hand.' },
          duration_s: { type: 'integer', minimum: 1, maximum: 863999, description: 'The corrected time in whole seconds. Only for a run typed in by hand.' },
          started_at: {
            type: 'string',
            pattern: STARTED_AT_PATTERN,
            description: 'The corrected start as a date and time with its offset, e.g. 2026-12-18T07:30:00-05:00. Only for a run typed in by hand.',
          },
        },
        required: ['request_id', 'run_id'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      if (!isUuid(args.run_id)) return refusal('"run_id" is not a run id.');
      if (!FIELDS.some((f) => f in args)) {
        return refusal(`Nothing was asked: give at least one of ${FIELDS.join(', ')}.`);
      }
      try {
        const token = tokenOf(ctx.http?.authInfo);
        return await askOrWait(question, ctx, token, 'request_run_edit', async () => {
          const body = await deps.requestRunEdit(token, args);
          if ('refusal' in body) throw new Answered(body.refusal);
          return body;
        }, (body) => ({ content: [{ type: 'text' as const, text: askedText(body) }], structuredContent: body }));
      } catch (err) {
        const refused = runEditErrorText(err);
        if (refused === null) throw err;
        return refusal(refused);
      }
    },
  );
}
