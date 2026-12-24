/// Asking to change a run's title, notes, activity type or did-not-finish
/// (issue #1684 P4.1, decisions § 3248). request_run_edit stores a request and
/// changes nothing; only the runner's own answer in Threkir applies it. It is
/// one SECURITY DEFINER function behind the `mcp_own_data_write` flag
/// (migration 20280510100000). The app may not read a run's title or notes,
/// so nothing here, a refusal included, says what the run holds.

import type { McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { GymWriteError } from './gym_tools.ts';
import { type AskedChange, askedText, OWN_CHANGES_WAITING, WHERE_TO_ANSWER } from './own_data_tools.ts';
import { isUuid, UUID_PATTERN } from './sessions.ts';
import { strictInput } from './strict_input.ts';
import { REQUEST_ID_PATTERN } from './training_writes.ts';

export const RUN_ACTIVITY_TYPES = ['run', 'walk', 'hike', 'cycle', 'stroller'] as const;
export type RunActivityType = (typeof RUN_ACTIVITY_TYPES)[number];

export type RunEditPayload = {
  request_id: string;
  run_id: string;
  title?: string | null;
  notes?: string | null;
  activity_type?: RunActivityType;
  is_dnf?: boolean;
};

export interface RunEditDeps {
  /// Throws a GymWriteError for a refusal the function raised.
  requestRunEdit: (token: string, payload: RunEditPayload) => Promise<AskedChange>;
}

export function runEditErrorText(err: unknown): string | null {
  if (!(err instanceof GymWriteError)) return null;
  return `Nothing was changed and nothing was asked: ${err.message}`;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

export function registerRunEditTools(
  server: McpServer,
  deps: RunEditDeps,
  tokenOf: (authInfo: unknown) => string,
): void {
  server.registerTool(
    'request_run_edit',
    {
      title: 'Ask to change a run',
      description:
        `Asks the runner to approve a change to one of their runs: its title, notes, activity type or did-not-finish. This only asks. Nothing changes when you call it: Threkir shows the runner the run as it is and as it would be, and only their own answer ${WHERE_TO_ANSWER}, applies it. A yes in this chat does not count, so never say it is done: say that it is waiting for them there, for 24 hours. Send only the fields to change; one left out stays as it is. title and notes may be null, which clears them. You cannot read a run's title or notes, and the reply does not hold them: it names the fields asked about and nothing else. If the run changes before the runner answers, on their phone for instance, the request is closed and nothing is overwritten. Distance, time, start and the track cannot be changed here. A new request about the same run replaces your earlier one still waiting. At most ${OWN_CHANGES_WAITING} requests can wait at a time. Takes a run_id from list_recent_runs.`,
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
        },
        required: ['request_id', 'run_id'],
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      if (!isUuid(args.run_id)) return refusal('"run_id" is not a run id.');
      if (!('title' in args) && !('notes' in args) && args.activity_type === undefined && args.is_dnf === undefined) {
        return refusal('Nothing was asked: give at least one of title, notes, activity_type and is_dnf.');
      }
      try {
        const body = await deps.requestRunEdit(tokenOf(ctx.http?.authInfo), args);
        return { content: [{ type: 'text' as const, text: askedText(body) }], structuredContent: body };
      } catch (err) {
        const refused = runEditErrorText(err);
        if (refused === null) throw err;
        return refusal(refused);
      }
    },
  );
}
