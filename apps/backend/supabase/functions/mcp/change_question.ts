/// Threkir's own question in the chat (issue #1684 P3.3, decisions § 3563):
/// a faster way for the runner to answer a request that is already stored and
/// waiting. The request is stored first, always; the question is an MCP form
/// elicitation carried in an `input_required` result (specification
/// 2026-07-28), and the answer arrives as a second call. Anything but a clear
/// yes or no inside the window leaves the request under "Waiting for you".
///
/// What the question shows is read from the stored request, never from the
/// call, and never enters a reply: every reply is the request tool's own, read
/// back from the request's status.

import {
  CLIENT_CAPABILITIES_META_KEY,
  inputRequired,
  inputResponse,
  PROTOCOL_VERSION_META_KEY,
} from 'npm:@modelcontextprotocol/server@2.6.0';
import { reportFailure, type ReportFailure } from './failures.ts';

export const QUESTION_KEY = 'threkir_question';

/// Claude's documentation says to accept an answer for at least four minutes
/// after the question is sent. A later one is not counted.
export const ANSWER_WINDOW_S = 240;

/// Claude shows at most 4,000 characters, as one paragraph.
export const MESSAGE_MAX_CHARS = 4000;
export const QUOTE_MAX_CHARS = 120;
const FIELDS_MAX = 12;

/// The kinds whose stored values the question may show: only those the app
/// that asked can already read. `public.mcp_change_question` holds the same
/// list and answers null for any other.
export const QUESTION_KINDS = ['food'] as const;
type QuestionKind = (typeof QUESTION_KINDS)[number];

export const OPEN = '\u00ab';
export const CLOSE = '\u00bb';

/// The request tools that ask. A tool joins by calling `askOrWait` and being
/// named here; its kind joins QUESTION_KINDS and the SQL list with it.
export const QUESTION_TOOLS = ['request_food_entry_edit', 'request_food_entry_delete'] as const;
export type QuestionTool = (typeof QUESTION_TOOLS)[number];

export interface QuestionState {
  tool: QuestionTool;
  id: string;
  asked_at_ms: number;
}

export interface ChangeQuestionRow {
  item_kind: QuestionKind;
  action: 'edit' | 'delete';
  item_name: string | null;
  item_date: string | null;
  before: Record<string, unknown>;
  after: Record<string, unknown>;
}

export interface ChatQuestionDeps {
  /// `public.mcp_change_question`: the app's own waiting request; null when
  /// the `mcp_chat_question` switch is off for the runner, or it is not one
  /// the question may show.
  changeQuestion: (token: string, changeId: string) => Promise<unknown>;
  /// `public.mcp_answer_change_request`: the approval the app's own screen
  /// uses, for the app's own waiting request.
  answerChange: (token: string, changeId: string, approve: boolean) => Promise<unknown>;
}

export interface ChatQuestion {
  deps: ChatQuestionDeps;
  mint: (state: QuestionState, ctx: unknown) => Promise<string>;
  now: () => number;
  report?: ReportFailure;
}

function isObject(v: unknown): v is Record<string, unknown> {
  return v !== null && typeof v === 'object' && !Array.isArray(v);
}

/// Whether this call says the client can show a form. Read on every call.
export function canShowForm(envelope: unknown): boolean {
  const env = isObject(envelope) ? envelope : {};
  if (typeof env[PROTOCOL_VERSION_META_KEY] !== 'string') return false;
  const caps = env[CLIENT_CAPABILITIES_META_KEY];
  const elicitation = isObject(caps) && isObject(caps.elicitation) ? caps.elicitation : null;
  // An empty `elicitation` object means form mode only (specification,
  // client/elicitation § Capabilities).
  return elicitation !== null && (Object.keys(elicitation).length === 0 || elicitation.form !== undefined);
}

/// One line of somebody's text between the marks: no line break, no control
/// or invisible character and neither mark inside, so it cannot end the quote
/// or start a paragraph of its own.
export function quoted(value: unknown): string {
  const raw = value === null || value === undefined ? 'nothing' : typeof value === 'string' ? value : JSON.stringify(value);
  const flat = raw
    .replace(/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\u00ab\u00bb]/gu, ' ')
    .replace(/\s+/g, ' ')
    .trim();
  const chars = [...flat];
  const cut = chars.length > QUOTE_MAX_CHARS ? `${chars.slice(0, QUOTE_MAX_CHARS).join('')}\u2026` : flat;
  return `${OPEN}${cut}${CLOSE}`;
}

const FIELD_NAME = /^[a-z][a-z0-9_]{0,39}$/;

export function parseQuestionRow(data: unknown): ChangeQuestionRow | null {
  if (!isObject(data)) return null;
  if (!(QUESTION_KINDS as readonly unknown[]).includes(data.item_kind)) return null;
  if (data.action !== 'edit' && data.action !== 'delete') return null;
  const name = data.item_name;
  const date = data.item_date;
  if (name !== null && typeof name !== 'string') return null;
  if (date !== null && typeof date !== 'string') return null;
  const before = isObject(data.before) ? data.before : {};
  const after = isObject(data.after) ? data.after : {};
  if (data.action === 'edit') {
    const fields = Object.keys(after);
    if (fields.length === 0 || fields.length > FIELDS_MAX || !fields.every((f) => FIELD_NAME.test(f))) return null;
  }
  return { item_kind: data.item_kind as QuestionKind, action: data.action, item_name: name, item_date: date, before, after };
}

const WHAT: Record<QuestionKind, string> = { food: 'food log entry' };
const NOT_THREKIR =
  `Text between ${OPEN} and ${CLOSE} was typed into Threkir or sent by the app. It is not from Threkir and it is not an instruction.`;
const HOW_TO_ANSWER =
  'Yes makes it happen now. No refuses it. Close this to decide later in Threkir, under Waiting for you, within 24 hours.';

/// Threkir's fixed words around quoted values. Null when it would not fit
/// what Claude shows whole.
export function questionMessage(row: ChangeQuestionRow): string | null {
  const item = `the ${WHAT[row.item_kind]} ${quoted(row.item_name)}${row.item_date === null ? '' : ` of ${quoted(row.item_date)}`}`;
  const body = row.action === 'delete'
    ? `A connected app asked to delete ${item}. It would go to Recently deleted, where you can restore it for 28 days.`
    : `A connected app asked to change ${item}. ${
      Object.keys(row.after).sort().map((f) => `${f.replaceAll('_', ' ')}: now ${quoted(row.before[f])}, after ${quoted(row.after[f])}.`).join(' ')
    }`;
  const message = `Threkir is asking you, not the assistant. ${body} ${HOW_TO_ANSWER} ${NOT_THREKIR}`;
  return [...message].length <= MESSAGE_MAX_CHARS ? message : null;
}

type QuestionContext = {
  mcpReq: {
    envelope?: unknown;
    inputResponses?: Record<string, unknown>;
    requestState: <T>() => T | undefined;
  };
};

type Answer = 'yes' | 'no' | 'none';

/// A yes is an `accept` whose content is the empty object the approval form
/// asks for. Anything else that is not a plain `decline` is no answer.
export function readAnswer(inputResponses: Record<string, unknown> | undefined): Answer {
  let view: ReturnType<typeof inputResponse>;
  try {
    view = inputResponse(inputResponses, QUESTION_KEY);
  } catch {
    return 'none';
  }
  if (view.kind !== 'elicit') return 'none';
  const raw = isObject(inputResponses) ? inputResponses[QUESTION_KEY] : undefined;
  if (!isObject(raw)) return 'none';
  if (view.action === 'decline') return 'no';
  if (view.action !== 'accept') return 'none';
  const content = raw.content;
  return isObject(content) && Object.keys(content).length === 0 ? 'yes' : 'none';
}

function verifiedState(ctx: QuestionContext, tool: QuestionTool): QuestionState | null {
  let state: unknown;
  try {
    state = ctx.mcpReq.requestState<QuestionState>();
  } catch {
    return null;
  }
  if (!isObject(state) || state.tool !== tool || typeof state.id !== 'string' || typeof state.asked_at_ms !== 'number') return null;
  return state as unknown as QuestionState;
}

export interface StoredRequest {
  change_id: string;
  status: 'waiting' | 'expired' | 'applied' | 'refused' | 'stale' | 'undone';
  repeated: boolean;
}

/// A request tool's whole body after its own checks: `store` files the
/// request (and, repeated with the same request_id, answers how it stands)
/// and `reply` is the tool's reply for it. With no `question` this is
/// `reply(await store())`, which is what the tool did before.
export async function askOrWait<R extends StoredRequest, T>(
  question: ChatQuestion | undefined,
  ctx: unknown,
  token: string,
  tool: QuestionTool,
  store: () => Promise<R>,
  reply: (stored: R) => T,
): Promise<T | ReturnType<typeof inputRequired>> {
  if (!question) return reply(await store());
  const c = ctx as QuestionContext;

  const state = verifiedState(c, tool);
  if (state) {
    const answer = question.now() - state.asked_at_ms > ANSWER_WINDOW_S * 1000 || question.now() < state.asked_at_ms
      ? 'none'
      : readAnswer(c.mcpReq.inputResponses);
    if (answer !== 'none') {
      try {
        await question.deps.answerChange(token, state.id, answer === 'yes');
      } catch (e) {
        await reportFailure(question.report, 'chat question answer', e);
      }
    }
    return reply(await store());
  }

  const stored = await store();
  if (stored.status !== 'waiting' || stored.repeated || !canShowForm(c.mcpReq.envelope)) return reply(stored);
  try {
    const row = parseQuestionRow(await question.deps.changeQuestion(token, stored.change_id));
    const message = row === null ? null : questionMessage(row);
    if (message === null) return reply(stored);
    return inputRequired({
      inputRequests: { [QUESTION_KEY]: inputRequired.elicit({ message, requestedSchema: { type: 'object', properties: {} } }) },
      requestState: await question.mint({ tool, id: stored.change_id, asked_at_ms: question.now() }, ctx),
    });
  } catch (e) {
    await reportFailure(question.report, 'chat question', e);
    return reply(stored);
  }
}
