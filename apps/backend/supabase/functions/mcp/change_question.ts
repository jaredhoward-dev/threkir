/// Threkir's own question in the chat (issue #1684 P3.3, decisions § 3563):
/// a faster way for the runner to answer a request that is already stored and
/// waiting. The request is stored first, always; the question is an MCP form
/// elicitation carried in an `input_required` result (specification
/// 2026-07-28), and the answer arrives as a second call. Anything but a clear
/// yes or no inside the window leaves the request under "Waiting for you".
///
/// What the question shows is read from the stored request, never from the
/// call, and never enters a reply: every reply is the request tool's own. After
/// an answer the status is read by the request's id and nothing is stored again
/// (decisions § 3567); when that read fails the reply says so and claims nothing.

import {
  CLIENT_CAPABILITIES_META_KEY,
  inputRequired,
  inputResponse,
  PROTOCOL_VERSION_META_KEY,
} from 'npm:@modelcontextprotocol/server@2.6.0';
import { reportFailure, type ReportFailure } from './failures.ts';
import { WHERE_TO_ANSWER } from './own_data_tools.ts';
import { resolveTimeZone } from './training.ts';

export const QUESTION_KEY = 'threkir_question';

/// Claude's documentation says to accept an answer for at least four minutes
/// after the question is sent. A later one is not counted.
export const ANSWER_WINDOW_S = 240;

/// Claude shows at most 4,000 characters, as one paragraph.
export const MESSAGE_MAX_CHARS = 4000;
export const QUOTE_MAX_CHARS = 120;
const FIELDS_MAX = 12;

/// The kinds of request the question may show. `private.mcp_chat_question_kinds`
/// holds the same list, and `public.mcp_change_question` answers a row already
/// cut down to what the app that asked can read (decisions § 3575).
export const QUESTION_KINDS = ['food', 'gym_workout', 'gym_routine', 'saved_meal', 'recipe', 'water_day', 'run', 'setting', 'training_plan'] as const;
export type QuestionKind = (typeof QUESTION_KINDS)[number];

export const OPEN = '\u00ab';
export const CLOSE = '\u00bb';

/// The request tools that ask. A tool joins by calling `askOrWait` and being
/// named here; its kind joins QUESTION_KINDS and the SQL list with it.
export const QUESTION_TOOLS = [
  'request_food_entry_edit',
  'request_food_entry_delete',
  'request_gym_workout_edit',
  'request_gym_workout_delete',
  'request_gym_routine_edit',
  'request_gym_routine_delete',
  'request_saved_meal_edit',
  'request_saved_meal_delete',
  'request_water_total',
  'request_run_edit',
  'request_run_delete',
  'request_session_edit',
  'request_session_delete',
  'request_setting_change',
  'request_plan_end',
] as const;
export type QuestionTool = (typeof QUESTION_TOOLS)[number];

/// The kinds of request each tool files. A row of any other kind is not that
/// tool's request, and no question is shown for it.
export const TOOL_KINDS: Record<QuestionTool, readonly QuestionKind[]> = {
  request_food_entry_edit: ['food'],
  request_food_entry_delete: ['food'],
  request_gym_workout_edit: ['gym_workout'],
  request_gym_workout_delete: ['gym_workout'],
  request_gym_routine_edit: ['gym_routine'],
  request_gym_routine_delete: ['gym_routine'],
  request_saved_meal_edit: ['saved_meal', 'recipe'],
  request_saved_meal_delete: ['saved_meal', 'recipe'],
  request_water_total: ['water_day'],
  request_run_edit: ['run'],
  request_run_delete: ['run'],
  request_session_edit: ['gym_workout'],
  request_session_delete: ['gym_workout'],
  request_setting_change: ['setting'],
  request_plan_end: ['training_plan'],
};

export interface QuestionState {
  tool: QuestionTool;
  id: string;
  asked_at_ms: number;
  /// The request tool's own reply as it stood when the question was sent: the
  /// fields a waiting reply always held, and nothing the question showed.
  stored: StoredRequest;
}

export interface ChangeQuestionRow {
  item_kind: QuestionKind;
  action: 'edit' | 'delete' | 'end';
  item_name: string | null;
  /// True when the app's reads hold the item's name back: it is not in the row.
  item_name_held_back: boolean;
  item_date: string | null;
  before: Record<string, unknown>;
  after: Record<string, unknown>;
  /// The runner's own zone from their settings; null when they have none.
  time_zone: string | null;
}

export interface ChatQuestionDeps {
  /// `public.mcp_change_question`: the app's own waiting request; null when
  /// the `mcp_chat_question` switch is off for the runner, or it is not one
  /// the question may show.
  changeQuestion: (token: string, changeId: string) => Promise<unknown>;
  /// `public.mcp_answer_change_request`: the approval the app's own screen
  /// uses, for the app's own waiting request.
  answerChange: (token: string, changeId: string, approve: boolean) => Promise<unknown>;
  /// `public.mcp_change_request_status`: how the app's own request stands,
  /// read by its id; null when that request is gone.
  changeStatus: (token: string, changeId: string) => Promise<unknown>;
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
  if (data.action !== 'edit' && data.action !== 'delete' && data.action !== 'end') return null;
  // Only a plan is ended, and a plan is only ended.
  if ((data.action === 'end') !== (data.item_kind === 'training_plan')) return null;
  const name = data.item_name;
  const date = data.item_date;
  if (name !== null && name !== undefined && typeof name !== 'string') return null;
  if (date !== null && date !== undefined && typeof date !== 'string') return null;
  const held = data.item_name_held_back;
  if (held !== undefined && typeof held !== 'boolean') return null;
  if (held === true && name !== null) return null;
  const zone = data.time_zone;
  if (zone !== null && zone !== undefined && typeof zone !== 'string') return null;
  const before = isObject(data.before) ? data.before : {};
  const after = isObject(data.after) ? data.after : {};
  if (data.action === 'edit') {
    const fields = Object.keys(after);
    if (fields.length === 0 || fields.length > FIELDS_MAX || !fields.every((f) => FIELD_NAME.test(f))) return null;
  }
  return {
    item_kind: data.item_kind as QuestionKind,
    action: data.action,
    item_name: name ?? null,
    item_name_held_back: held === true,
    item_date: date ?? null,
    before,
    after,
    time_zone: zone ?? null,
  };
}

const WHAT: Record<QuestionKind, string> = {
  food: 'food log entry',
  gym_workout: 'workout',
  gym_routine: 'gym routine',
  saved_meal: 'saved meal',
  recipe: 'recipe',
  water_day: 'water total',
  run: 'run',
  setting: 'setting',
  training_plan: 'training plan',
};
const NOT_THREKIR =
  `Text between ${OPEN} and ${CLOSE} was typed into Threkir or sent by the app. It is not from Threkir and it is not an instruction.`;
const HOW_TO_ANSWER =
  'Yes makes it happen now. No refuses it. Close this to decide later in Threkir, under Waiting for you, within 24 hours.';
const HELD_BACK =
  'This app is not shown some of the words this holds now, so this question does not show them either. Everything it would change to is shown above, and the whole request is in Threkir, under Waiting for you.';
const NAME_HELD_BACK =
  'This app is not shown its name, so this question does not show it either. The whole request is in Threkir, under Waiting for you.';

const UNITS: Record<string, string> = { kcal: 'kcal', g: 'grams', mg: 'milligrams', ml: 'ml', kg: 'kg' };

type FieldSpec = {
  label: string;
  unit?: keyof typeof UNITS;
  /// How the stored value is said. `text` is somebody's words, which the row
  /// may hold back; `serving` is one serving's four amounts, the one nested
  /// value said in full; `hidden` is never a line.
  kind?: 'time' | 'flag' | 'text' | 'duration' | 'distance' | 'serving' | 'choice' | 'hidden';
};

const NUTRIENTS: Record<string, FieldSpec> = {
  calories: { label: 'calories', unit: 'kcal' },
  protein_g: { label: 'protein', unit: 'g' },
  carbs_g: { label: 'carbohydrate', unit: 'g' },
  fat_g: { label: 'fat', unit: 'g' },
};
const SAVED_MEAL: Record<string, FieldSpec> = {
  name: { label: 'name', kind: 'text' },
  meal_slot: { label: 'meal' },
  servings: { label: 'servings it makes' },
  per_serving: { label: 'one serving', kind: 'serving' },
};

/// What the question calls each field of each kind and the unit its number is
/// stored in. A field not named here is shown by its own name, quoted.
const FIELDS: Record<QuestionKind, Record<string, FieldSpec>> = {
  food: {
    ...NUTRIENTS,
    item_name: { label: 'name' },
    meal_slot: { label: 'meal' },
    started_at: { label: 'time', kind: 'time' },
    fiber_g: { label: 'fiber', unit: 'g' },
    sugar_g: { label: 'sugar', unit: 'g' },
    saturated_fat_g: { label: 'saturated fat', unit: 'g' },
    sodium_mg: { label: 'sodium', unit: 'mg' },
    cholesterol_mg: { label: 'cholesterol', unit: 'mg' },
    is_estimate: { label: 'marked as an estimate', kind: 'flag' },
  },
  gym_workout: {
    title: { label: 'title', kind: 'text' },
    notes: { label: 'notes', kind: 'text' },
    started_at: { label: 'start', kind: 'time' },
    duration_s: { label: 'length', kind: 'duration' },
  },
  gym_routine: {
    title: { label: 'title', kind: 'text' },
    notes: { label: 'notes', kind: 'text' },
  },
  saved_meal: SAVED_MEAL,
  recipe: SAVED_MEAL,
  water_day: {
    day: { label: 'day', kind: 'hidden' },
    water_ml: { label: 'water', unit: 'ml' },
  },
  run: {
    title: { label: 'title', kind: 'text' },
    notes: { label: 'notes', kind: 'text' },
    activity_type: { label: 'activity' },
    is_dnf: { label: 'marked did not finish', kind: 'flag' },
    distance_m: { label: 'distance', kind: 'distance' },
    duration_s: { label: 'time taken', kind: 'duration' },
    started_at: { label: 'start', kind: 'time' },
  },
  setting: {
    setting: { label: 'setting', kind: 'hidden' },
    value: { label: 'value', kind: 'choice' },
    units_pace_format: { label: 'pace format, which moves with it', kind: 'choice' },
  },
  training_plan: {},
};

const SETTING_LABELS: Record<string, string> = {
  default_activity_type: 'default activity',
  preferred_unit: 'distance unit',
  units_pace_format: 'pace format',
  week_start_day: 'first day of the week',
  weight_unit: 'weight unit',
};

interface Zone {
  timeZone: string;
  known: boolean;
}

function zoneOf(row: ChangeQuestionRow): Zone {
  const timeZone = resolveTimeZone(row.time_zone);
  return { timeZone, known: row.time_zone !== null && row.time_zone !== '' && timeZone === row.time_zone };
}

/// A stored instant in plain words on the runner's own clock, e.g. "Sunday 20
/// December 2026 at 07:30"; it says UTC when the runner has no zone set. Null
/// when the value is not an instant.
export function spokenTime(value: unknown, zone: Zone, withOffset = false): string | null {
  const ms = typeof value === 'string' ? Date.parse(value) : NaN;
  if (!Number.isFinite(ms)) return null;
  const parts = new Intl.DateTimeFormat('en-GB', {
    timeZone: zone.timeZone,
    hourCycle: 'h23',
    weekday: 'long',
    day: 'numeric',
    month: 'long',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
    ...(withOffset && { timeZoneName: 'longOffset' as const }),
  }).formatToParts(new Date(ms));
  const get = (t: string) => parts.find((p) => p.type === t)?.value ?? '';
  const said = `${get('weekday')} ${get('day')} ${get('month')} ${get('year')} at ${get('hour')}:${get('minute')}`;
  if (!zone.known) return `${said} UTC`;
  return withOffset ? `${said} (${get('timeZoneName')})` : said;
}

/// A stored calendar day, which belongs to no zone, e.g. "Saturday 19 December
/// 2026". Null when the value is not a real day.
export function spokenDay(value: unknown): string | null {
  if (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value)) return null;
  const date = new Date(`${value}T00:00:00Z`);
  if (!Number.isFinite(date.getTime()) || date.toISOString().slice(0, 10) !== value) return null;
  return new Intl.DateTimeFormat('en-GB', { timeZone: 'UTC', weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
    .format(date).replace(',', '');
}

function wholeNumber(value: unknown): value is number {
  return typeof value === 'number' && Number.isFinite(value) && value >= 0;
}

/// Seconds as hours, minutes and seconds, leaving out what is zero.
export function spokenDuration(value: unknown): string | null {
  if (!wholeNumber(value)) return null;
  const s = Math.round(value);
  const parts = [[Math.floor(s / 3600), 'h'], [Math.floor((s % 3600) / 60), 'min'], [s % 60, 's']] as const;
  const said = parts.filter(([n]) => n > 0).map(([n, unit]) => `${n} ${unit}`).join(' ');
  return said === '' ? '0 s' : said;
}

/// The row's stand-in for words the app's reads hold back.
function heldBack(value: unknown): boolean {
  return isObject(value) && value.held_back === true;
}

/// One serving's amounts, every one of them; null when the value holds
/// anything else.
function serving(value: unknown): string | null {
  if (!isObject(value)) return null;
  const amounts = Object.entries(value);
  if (!amounts.every(([key, n]) => key in NUTRIENTS && (n === null || (typeof n === 'number' && Number.isFinite(n))))) return null;
  const said = amounts.flatMap(([key, n]) =>
    n === null ? [] : [key === 'calories' ? `${n} kcal` : `${n} ${UNITS[NUTRIENTS[key].unit ?? 'g']} of ${NUTRIENTS[key].label}`]
  );
  return said.length > 0 ? said.join(', ') : 'no amounts';
}

/// Whether a value can be said whole. A list or a nested value could only be
/// summarised, and a summary is not what the runner would be approving.
function sayable(spec: FieldSpec | undefined, value: unknown): boolean {
  if (Array.isArray(value)) return false;
  if (!isObject(value)) return true;
  return heldBack(value) || (spec?.kind === 'serving' && serving(value) !== null);
}

function shown(spec: FieldSpec | undefined, value: unknown, zone: Zone, withOffset: boolean): string {
  if (heldBack(value)) return 'not shown here';
  if (value === null || value === undefined) return spec?.kind === 'choice' ? "Threkir's own default" : 'nothing';
  if (spec?.kind === 'time') return spokenTime(value, zone, withOffset) ?? quoted(value);
  if (spec?.kind === 'flag' && typeof value === 'boolean') return value ? 'yes' : 'no';
  if (spec?.kind === 'duration') return spokenDuration(value) ?? quoted(value);
  if (spec?.kind === 'distance' && wholeNumber(value)) return `${Math.round(value / 10) / 100} km`;
  if (spec?.kind === 'serving') return serving(value) ?? quoted(value);
  if (spec?.unit && typeof value === 'number' && Number.isFinite(value)) return `${value} ${UNITS[spec.unit]}`;
  return quoted(value);
}

function changeLine(field: string, row: ChangeQuestionRow, zone: Zone): string {
  const spec = FIELDS[row.item_kind][field];
  const label = spec?.label ?? field.replaceAll('_', ' ');
  const pair = (withOffset: boolean) => [
    shown(spec, row.before[field], zone, withOffset),
    shown(spec, row.after[field], zone, withOffset),
  ];
  let [now, after] = pair(false);
  // The hour a clock repeats when it goes back: two instants, one reading.
  if (now === after && spec?.kind === 'time') [now, after] = pair(true);
  return `${label}: now ${now}, after ${after}.`;
}

/// The item by its name or by its date and time; null when the row gives
/// neither, so the runner could not tell which one a yes would touch.
function itemWords(row: ChangeQuestionRow, zone: Zone): string | null {
  if (row.item_kind === 'water_day') {
    const day = row.after.day ?? row.before.day;
    return `the water total for ${spokenDay(day) ?? quoted(day)}`;
  }
  if (row.item_kind === 'setting') {
    const setting = row.after.setting ?? row.before.setting;
    const label = typeof setting === 'string' ? SETTING_LABELS[setting] : undefined;
    return `the setting ${label ?? quoted(setting)}`;
  }
  if (row.item_name === null && row.item_date === null) return null;
  const when = row.item_date === null ? '' : ` of ${spokenTime(row.item_date, zone) ?? quoted(row.item_date)}`;
  if (row.item_name_held_back) return `a ${WHAT[row.item_kind]}${when}, whose name is not shown here`;
  if (row.item_name === null && row.item_kind !== 'food') return `the ${WHAT[row.item_kind]}${when}`;
  return `the ${WHAT[row.item_kind]} ${quoted(row.item_name)}${when}`;
}

const PLAN_ENDINGS: Record<string, string> = {
  completed: 'file it as completed',
  abandoned: 'file it as abandoned, a plan you are not going to finish',
};
const PLAN_STATES: Record<string, string> = { active: 'active', paused: 'paused' };

/// The whole of what a yes to ending a plan does: which plan, by its name and
/// its two days, how it is now, how it would end, and that nothing undoes it.
/// Null when any of those is missing, so nothing is asked.
function planEndBody(row: ChangeQuestionRow): string | null {
  if (row.item_name === null || row.item_name_held_back || row.item_name.trim() === '') return null;
  const from = spokenDay(row.before.start_date);
  const to = spokenDay(row.before.end_date);
  const now = typeof row.before.status === 'string' ? PLAN_STATES[row.before.status] : undefined;
  const ending = typeof row.after.status === 'string' ? PLAN_ENDINGS[row.after.status] : undefined;
  if (from === null || to === null || now === undefined || ending === undefined) return null;
  if (Object.keys(row.after).length !== 1) return null;
  return `A connected app asked to end the training plan ${quoted(row.item_name)}, which runs from ${from} to ${to} and is ${now} now, and to ${ending}. This cannot be undone. The plan's weeks, workouts and linked runs are kept, but the plan is over: you can only start it again as a new copy.`;
}

/// Threkir's fixed words around quoted values. Times are in the runner's own
/// zone and amounts carry the unit they are stored in. Null when it would not
/// fit what Claude shows whole.
export function questionMessage(row: ChangeQuestionRow): string | null {
  if (row.action === 'end') {
    const body = planEndBody(row);
    return body === null ? null : `Threkir is asking you, not the assistant. ${body} ${HOW_TO_ANSWER} ${NOT_THREKIR}`;
  }
  const zone = zoneOf(row);
  const item = itemWords(row, zone);
  if (item === null) return null;
  const fields = Object.keys(row.after).sort().filter((f) => FIELDS[row.item_kind][f]?.kind !== 'hidden');
  if (row.action === 'edit' && fields.length === 0) return null;
  // What the runner is asked to approve is never left unseen: the database
  // answers no row for such a request, and a row that slips through asks nothing.
  if (row.action === 'edit' && Object.values(row.after).some(heldBack)) return null;
  if (row.action === 'edit' && fields.some((f) => {
    const spec = FIELDS[row.item_kind][f];
    return !sayable(spec, row.before[f]) || !sayable(spec, row.after[f]);
  })) return null;
  const body = row.action === 'delete'
    ? `A connected app asked to delete ${item}. It would go to Recently deleted, where you can restore it for 28 days.`
    : `A connected app asked to change ${item}. ${fields.map((f) => changeLine(f, row, zone)).join(' ')}`;
  const held = row.action === 'delete'
    ? (row.item_name_held_back ? NAME_HELD_BACK : null)
    : (row.item_name_held_back || fields.some((f) => heldBack(row.before[f])) ? HELD_BACK : null);
  const message = `Threkir is asking you, not the assistant. ${body}${held ? ` ${held}` : ''} ${HOW_TO_ANSWER} ${NOT_THREKIR}`;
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
  if (!isObject(state.stored) || state.stored.change_id !== state.id) return null;
  return state as unknown as QuestionState;
}

const STATUSES = ['waiting', 'expired', 'applied', 'refused', 'stale', 'undone'] as const;

/// The status word of `public.mcp_change_request_status`; null when the
/// request is gone or the word is not one the request tools use.
export function parseStatus(data: unknown): StoredRequest['status'] | null {
  const word = isObject(data) ? data.status : null;
  return (STATUSES as readonly unknown[]).includes(word) ? (word as StoredRequest['status']) : null;
}

export const NO_LONGER_WAITING =
  'That request is no longer waiting: a newer request replaced it, or the runner undid it or removed what it was about in Threkir. Nothing new was asked. Read it again from Threkir before saying what it holds, and ask with a new request_id only if the runner still wants a change.';

function goneReply() {
  return { content: [{ type: 'text' as const, text: NO_LONGER_WAITING }], isError: true };
}

/// The request was filed by the first call, and an answer may have been
/// applied by this one, so neither "nothing was asked" nor "nothing changed"
/// can be said when its status cannot be read.
export const STATUS_NOT_READ =
  `This request was filed with Threkir earlier, and how it stands could not be read just now. It may still be waiting for the runner ${WHERE_TO_ANSWER}, or their answer may already have been applied or refused. Do not say it is done, and do not say it was left as it was: read it again from Threkir before saying what it holds, and tell the runner they can look ${WHERE_TO_ANSWER}. Do not send this request again unless the runner, having looked, still wants the change.`;

/// The runner said yes to a delete after deleting through a connected app was
/// switched off: the item could no longer be restored, so nothing was deleted.
export const DELETE_SWITCHED_OFF =
  'Nothing was deleted: the runner said yes, but deleting through a connected app was switched off in Threkir after this was asked, so their yes was not applied. Tell the runner that plainly. Do not say it is done, do not say it is waiting for them, and do not send this request again.';

function deleteOffReply() {
  return { content: [{ type: 'text' as const, text: DELETE_SWITCHED_OFF }], isError: true };
}

function unreadReply() {
  return { content: [{ type: 'text' as const, text: STATUS_NOT_READ }], isError: true };
}

export interface StoredRequest {
  change_id: string;
  status: 'waiting' | 'expired' | 'applied' | 'refused' | 'stale' | 'undone';
  repeated: boolean;
}

/// A request tool's whole body after its own checks: `store` files the
/// request (and, repeated with the same request_id, answers how it stands)
/// and `reply` is the tool's reply for it. With no `question` this is
/// `reply(await store())`, which is what the tool did before. The call that
/// carries an answer never stores: it reads the status by the request's id.
export async function askOrWait<R extends StoredRequest, T>(
  question: ChatQuestion | undefined,
  ctx: unknown,
  token: string,
  tool: QuestionTool,
  store: () => Promise<R>,
  reply: (stored: R) => T,
): Promise<T | ReturnType<typeof inputRequired> | ReturnType<typeof goneReply> | ReturnType<typeof unreadReply>> {
  if (!question) return reply(await store());
  const c = ctx as QuestionContext;

  const state = verifiedState(c, tool);
  if (state) {
    const answer = question.now() - state.asked_at_ms > ANSWER_WINDOW_S * 1000 || question.now() < state.asked_at_ms
      ? 'none'
      : readAnswer(c.mcpReq.inputResponses);
    let answered: unknown;
    if (answer !== 'none') {
      try {
        answered = await question.deps.answerChange(token, state.id, answer === 'yes');
      } catch (e) {
        await reportFailure(question.report, 'chat question answer', e);
      }
    }
    let read: unknown;
    try {
      read = await question.deps.changeStatus(token, state.id);
    } catch (e) {
      await reportFailure(question.report, 'chat question status', e);
      return unreadReply();
    }
    const status = parseStatus(read);
    if (status === 'waiting' && isObject(answered) && answered.result === 'delete_off') return deleteOffReply();
    return status === null ? goneReply() : reply({ ...(state.stored as R), status, repeated: true });
  }

  const stored = await store();
  if (stored.status !== 'waiting' || stored.repeated || !canShowForm(c.mcpReq.envelope)) return reply(stored);
  try {
    const row = parseQuestionRow(await question.deps.changeQuestion(token, stored.change_id));
    const message = row === null || !TOOL_KINDS[tool].includes(row.item_kind) ? null : questionMessage(row);
    if (message === null) return reply(stored);
    return inputRequired({
      inputRequests: { [QUESTION_KEY]: inputRequired.elicit({ message, requestedSchema: { type: 'object', properties: {} } }) },
      requestState: await question.mint({ tool, id: stored.change_id, asked_at_ms: question.now(), stored }, ctx),
    });
  } catch (e) {
    await reportFailure(question.report, 'chat question', e);
    return reply(stored);
  }
}
