/// The four questions the spike asks and what it makes of each answer
/// (issue #1684 P0.5, docs/testing/connector_question_spike.md).
///
/// A question is an MCP form elicitation carried in an `input_required`
/// result (specification 2026-07-28): the tool call ends when the question is
/// sent, and the answer arrives as a second call. This server therefore never
/// sees a person who does not answer; it sees a late answer, a `cancel`, or
/// nothing at all.

import { CLIENT_CAPABILITIES_META_KEY, type inputRequired, inputResponse, PROTOCOL_VERSION_META_KEY } from 'npm:@modelcontextprotocol/server@2.6.0';

export const QUESTION_KEY = 'answer';

/// Claude's documentation says to accept an answer for at least four minutes
/// after the question is sent. Past that the spike calls the answer late.
export const ANSWER_WINDOW_S = 240;

export const QUESTION_KINDS = ['confirm_change', 'choose_option', 'long_text', 'wait_for_answer'] as const;
export type QuestionKind = (typeof QUESTION_KINDS)[number];

export type Outcome = 'asked' | 'accepted' | 'declined' | 'cancelled' | 'no_answer' | 'timeout' | 'unsupported';
export type UnsupportedReason = 'older_protocol' | 'no_elicitation' | 'no_form_mode';

export interface QuestionState {
  kind: QuestionKind;
  id: string;
  asked_at_ms: number;
}

/// The SDK's own form type, so a field the specification does not allow fails
/// to compile.
export type Question = Parameters<typeof inputRequired.elicit>[0];

export const CHOICES = ['keep', 'move_to_saturday', 'skip_this_week'] as const;

/// Sample text only: nothing here is read from an account, so a screenshot of
/// the form holds nobody's data.
const QUOTED_NOTE = [
  'Felt strong for the first 5 km, then the left calf tightened on the long hill by the reservoir.',
  'Walked the steepest 200 m and ran the rest at an easy effort.',
  'Line two starts here: shoes are the blue pair, about 610 km on them.',
  'Line three: "quoted words inside the note" and an apostrophe in runner\'s.',
  'Symbols: < > & % # * _ ~ and the accents é ü ñ ç, then three dots...',
].join('\n') + '\n' + 'Filler sentence to make the note long enough to show where a form cuts text. '.repeat(14) + 'LAST-WORDS-OF-THE-NOTE';

export function buildQuestion(kind: QuestionKind): Question {
  switch (kind) {
    case 'confirm_change':
      return {
        message: 'Threkir test question 1 of 4. Change the title of the run on 12 May? Now: "Morning run". After: "Hill repeats by the reservoir". Nothing is changed whatever you answer.',
        requestedSchema: { type: 'object', properties: {} },
      };
    case 'choose_option':
      return {
        message: 'Threkir test question 2 of 4. What should happen to Thursday\'s tempo run? Nothing is changed whatever you answer.',
        requestedSchema: {
          type: 'object',
          properties: {
            choice: {
              type: 'string',
              title: 'Thursday\'s tempo run',
              oneOf: [
                { const: 'keep', title: 'Keep it on Thursday' },
                { const: 'move_to_saturday', title: 'Move it to Saturday' },
                { const: 'skip_this_week', title: 'Skip it this week' },
              ],
            },
            tell_coach: { type: 'boolean', title: 'Tell my coach', default: false },
          },
          required: ['choice'],
        },
      };
    case 'long_text':
      return {
        message: `Threkir test question 3 of 4. Replace the notes on the run on 12 May with the text between the marks? START>>>\n${QUOTED_NOTE}\n<<<END Nothing is changed whatever you answer.`,
        requestedSchema: { type: 'object', properties: {} },
      };
    case 'wait_for_answer':
      return {
        message: 'Threkir test question 4 of 4. Follow the runbook step you are on: leave this unanswered, decline it, or close it. Nothing is changed whatever you do.',
        requestedSchema: { type: 'object', properties: {} },
      };
  }
}

function isObject(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

export interface Declared {
  protocol_version: string | null;
  elicitation: boolean;
  form: boolean;
  url: boolean;
}

/// What the call itself says the client can show. Read on every call: Claude
/// may declare it on one call and not on the next.
export function declaredBy(envelope: unknown): Declared {
  const env = isObject(envelope) ? envelope : {};
  const version = env[PROTOCOL_VERSION_META_KEY];
  const caps = env[CLIENT_CAPABILITIES_META_KEY];
  const elicitation = isObject(caps) && isObject(caps.elicitation) ? caps.elicitation : null;
  return {
    protocol_version: typeof version === 'string' ? version.slice(0, 20) : null,
    elicitation: elicitation !== null,
    // An empty `elicitation` object means form mode only (specification,
    // client/elicitation § Capabilities).
    form: elicitation !== null && (Object.keys(elicitation).length === 0 || elicitation.form !== undefined),
    url: elicitation !== null && elicitation.url !== undefined,
  };
}

export function unsupportedReason(declared: Declared): UnsupportedReason | null {
  if (declared.protocol_version === null) return 'older_protocol';
  if (!declared.elicitation) return 'no_elicitation';
  if (!declared.form) return 'no_form_mode';
  return null;
}

export interface Report {
  question_id: string | null;
  question: QuestionKind;
  outcome: Outcome;
  reason: UnsupportedReason | null;
  waited_s: number | null;
  message_chars: number;
  declared: Declared;
  /// The answer as the client sent it, for a late answer too.
  action: 'accept' | 'decline' | 'cancel' | null;
  /// Only values from this file's own lists: an answer is never echoed.
  answer: { choice: (typeof CHOICES)[number] | 'not_one_of_ours' | null; tell_coach: boolean | 'missing' } | null;
  dropped_response: boolean;
}

export interface Round {
  envelope: unknown;
  inputResponses: Record<string, unknown> | undefined;
  droppedKeys: readonly string[] | undefined;
  /// Only state the codec has verified; never the raw wire string.
  state: QuestionState | undefined;
  nowMs: number;
  newId: () => string;
}

export type Step =
  | { step: 'ask'; question: Question; state: QuestionState; report: Report }
  | { step: 'done'; report: Report };

function readAnswer(kind: QuestionKind, content: Record<string, unknown> | undefined): Report['answer'] {
  if (kind !== 'choose_option') return null;
  const choice = content?.choice;
  const tell = content?.tell_coach;
  return {
    choice: (CHOICES as readonly unknown[]).includes(choice)
      ? choice as (typeof CHOICES)[number]
      : choice === undefined
      ? null
      : 'not_one_of_ours',
    tell_coach: typeof tell === 'boolean' ? tell : 'missing',
  };
}

export function nextStep(kind: QuestionKind, round: Round): Step {
  const declared = declaredBy(round.envelope);
  const question = buildQuestion(kind);
  const base = {
    question: kind,
    message_chars: question.message.length,
    declared,
    reason: null,
    waited_s: null,
    action: null,
    answer: null,
    dropped_response: false,
  } satisfies Partial<Report>;

  const reason = unsupportedReason(declared);
  if (reason) return { step: 'done', report: { ...base, question_id: round.state?.id ?? null, outcome: 'unsupported', reason } };

  const state = round.state;
  if (!state || state.kind !== kind) {
    const fresh: QuestionState = { kind, id: round.newId(), asked_at_ms: round.nowMs };
    return { step: 'ask', question, state: fresh, report: { ...base, question_id: fresh.id, outcome: 'asked' } };
  }

  const waited_s = Math.max(0, Math.round((round.nowMs - state.asked_at_ms) / 1000));
  const view = inputResponse(round.inputResponses, QUESTION_KEY);
  const answered = view.kind === 'elicit' ? view : null;
  const report: Report = {
    ...base,
    question_id: state.id,
    waited_s,
    action: answered?.action ?? null,
    dropped_response: round.droppedKeys?.includes(QUESTION_KEY) ?? false,
    outcome: 'no_answer',
  };
  if (waited_s > ANSWER_WINDOW_S) return { step: 'done', report: { ...report, outcome: 'timeout' } };
  if (!answered) return { step: 'done', report };
  if (answered.action === 'decline') return { step: 'done', report: { ...report, outcome: 'declined' } };
  if (answered.action === 'cancel') return { step: 'done', report: { ...report, outcome: 'cancelled' } };
  return { step: 'done', report: { ...report, outcome: 'accepted', answer: readAnswer(kind, answered.content) } };
}

const SENTENCE: Record<Outcome, string> = {
  asked: 'The question was sent.',
  accepted: 'The person answered yes.',
  declined: 'The person said no.',
  cancelled: 'The question was closed, withdrawn or never shown: the client sent "cancel".',
  no_answer: 'The client called again without an answer to the question.',
  timeout: `An answer came back more than ${ANSWER_WINDOW_S} seconds after the question was sent, which is too late.`,
  unsupported: 'This client did not say it can show a form on this call, so no question was sent.',
};

/// The tool result the tester reads in the chat. It asks Claude to repeat the
/// block as it is, so the runbook's table can be filled from the conversation.
export function resultText(report: Report): string {
  return [
    `Threkir question test, ${report.question}: ${report.outcome}. ${SENTENCE[report.outcome]}`,
    'Show the person this block exactly as it is:',
    JSON.stringify(report, null, 1),
  ].join('\n');
}

/// The log line. No account, no client id and no answer: only what happened.
export function logLine(report: Report): string {
  return JSON.stringify({
    question_id: report.question_id,
    question: report.question,
    outcome: report.outcome,
    reason: report.reason,
    waited_s: report.waited_s,
    action: report.action,
    protocol_version: report.declared.protocol_version,
    form: report.declared.form,
    url: report.declared.url,
    dropped_response: report.dropped_response,
  });
}
