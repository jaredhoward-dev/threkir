/// Pure input checks and output shapes for the connector's follow-along
/// session tools (issue #1657): completed sessions (a `gym_workouts` row whose
/// metadata carries `session_plan_id`) and the user's own session plans.
///
/// The metadata keys read here are the ones docs/backend/metadata.md § Session
/// plan linkage registers. A row is parsed defensively: a malformed step
/// result is dropped, never passed through, because the bag has no schema.

import { localDateTime } from './local_time.ts';
import { addDays, type DayContext, localDate, localDayStart } from './training.ts';

export const SESSIONS_DEFAULT_DAYS = 30;
export const SESSIONS_MAX_DAYS = 90;
export const SESSIONS_DEFAULT_LIMIT = 30;
export const SESSIONS_MAX_LIMIT = 100;
export const PLANS_DEFAULT_LIMIT = 50;
export const PLANS_MAX_LIMIT = 100;
/// The web editor has no item cap; this bounds one answer. index.ts reads one
/// more than this so the reply can say the plan was cut short.
export const PLAN_MAX_ITEMS = 300;

export const DATE_PATTERN = '^\\d{4}-\\d{2}-\\d{2}$';
export const UUID_PATTERN = '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$';

const DAY_MS = 86_400_000;

export function isUuid(id: string): boolean {
  return new RegExp(UUID_PATTERN).test(id);
}

export function parseDay(day: string): number | null {
  if (!new RegExp(DATE_PATTERN).test(day)) return null;
  const ms = Date.parse(`${day}T00:00:00Z`);
  if (Number.isNaN(ms) || new Date(ms).toISOString().slice(0, 10) !== day) return null;
  return ms;
}

export interface SessionWindow {
  from: string;
  to: string;
  fromIso: string;
  /// Exclusive: the start of the day after `to`.
  toExclusiveIso: string;
}

/// `from` and `to` are calendar days in the runner's time zone (`ctx`, from
/// their `time_zone` setting, UTC when unset), both included. Either may be
/// left out: `to` defaults to the runner's today, `from` to
/// SESSIONS_DEFAULT_DAYS days ending `to`.
export function sessionWindow(
  args: { from?: string; to?: string },
  ctx: DayContext,
): { ok: true; window: SessionWindow } | { ok: false; error: string } {
  const to = args.to ?? ctx.todayIso;
  const toMs = parseDay(to);
  if (toMs === null) return { ok: false, error: `"to" is not a real date in YYYY-MM-DD form: ${to}` };
  const fromMs = args.from === undefined ? toMs - (SESSIONS_DEFAULT_DAYS - 1) * DAY_MS : parseDay(args.from);
  if (fromMs === null) return { ok: false, error: `"from" is not a real date in YYYY-MM-DD form: ${args.from}` };
  if (fromMs > toMs) return { ok: false, error: '"from" is after "to".' };
  const days = (toMs - fromMs) / DAY_MS + 1;
  if (days > SESSIONS_MAX_DAYS) {
    return { ok: false, error: `The range is ${days} days; ask for at most ${SESSIONS_MAX_DAYS} days at a time.` };
  }
  const from = new Date(fromMs).toISOString().slice(0, 10);
  return {
    ok: true,
    window: {
      from,
      to,
      fromIso: new Date(localDayStart(from, ctx.timeZone)).toISOString(),
      toExclusiveIso: new Date(localDayStart(addDays(to, 1), ctx.timeZone)).toISOString(),
    },
  };
}

/// The `gym_workouts` columns and metadata keys the tools select. index.ts
/// selects the keys by path, never the whole bag, so an in-flight draft or a
/// key added later does not leave the database unasked.
export interface SessionWorkoutRow {
  id: string;
  started_at: string;
  title: string | null;
  /// True when the title names a heart rate, which mcp_session_workouts()
  /// then returns as null, as the gym read does.
  title_withheld: boolean;
  duration_s: number | null;
  plan_id: string | null;
  adherence: unknown;
  step_results: unknown;
  /// `metadata.session_checkin`, which mcp_session_workouts() returns only
  /// while the runner's health-data consent stands, else null.
  checkin: unknown;
}

export type StepStatus = 'completed' | 'skipped';

export interface StepResult {
  item_id: string | null;
  movement_name: string;
  kind: string;
  side: 'left' | 'right' | null;
  target_duration_s: number | null;
  actual_duration_s: number | null;
  status: StepStatus;
  /// The block round the step ran in; rows logged before rounds existed read as 1.
  round: number;
}

function intOrNull(v: unknown): number | null {
  return typeof v === 'number' && Number.isFinite(v) ? Math.round(v) : null;
}

function stringOrNull(v: unknown): string | null {
  return typeof v === 'string' && v !== '' ? v : null;
}

export function parseStepResults(raw: unknown): StepResult[] {
  if (!Array.isArray(raw)) return [];
  const out: StepResult[] = [];
  for (const entry of raw) {
    if (!entry || typeof entry !== 'object' || Array.isArray(entry)) continue;
    const e = entry as Record<string, unknown>;
    const status = e.status;
    const kind = stringOrNull(e.kind) ?? 'hold';
    // A rest the engine inserts between moves is logged with no name.
    const movement = stringOrNull(e.movement_name) ?? (kind === 'rest' ? 'Rest' : null);
    if ((status !== 'completed' && status !== 'skipped') || movement === null) continue;
    const round = intOrNull(e.round);
    out.push({
      item_id: stringOrNull(e.item_id),
      movement_name: movement,
      kind,
      side: e.side === 'left' || e.side === 'right' ? e.side : null,
      target_duration_s: intOrNull(e.target_duration_s),
      actual_duration_s: intOrNull(e.actual_duration_s),
      status,
      round: round !== null && round >= 1 ? round : 1,
    });
  }
  return out;
}

export type Adherence = 'completed' | 'partial' | 'abandoned';

function parseAdherence(raw: unknown): Adherence | null {
  return raw === 'completed' || raw === 'partial' || raw === 'abandoned' ? raw : null;
}

/// The runner's pre-session check-in: the plan's question and a 0-10 score.
export interface SessionCheckin {
  label: string;
  score: number;
}

export function parseCheckin(raw: unknown): SessionCheckin | null {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) return null;
  const e = raw as Record<string, unknown>;
  const label = typeof e.label === 'string' ? e.label.trim() : '';
  const score = e.score;
  if (label === '' || typeof score !== 'number' || !Number.isInteger(score) || score < 0 || score > 10) return null;
  return { label, score };
}

/// `you` only for a session followed from a plan of the runner's own that
/// still exists and that no club wrote; a session from a club's or another
/// person's plan, or from a plan since deleted, is `unknown` (decisions § 3110).
export type SessionAuthor = PlanAuthor | 'unknown';

/// The runner's own plans among those sessions name, by id.
export type OwnSessionPlans = ReadonlyMap<string, { title: string; written_by: PlanAuthor }>;

export interface WorkoutSessionSummary {
  workout_id: string;
  /// The UTC instant; `local_date` and `local_time` are the runner's own.
  started_at: string;
  local_date: string;
  local_time: string;
  plan_id: string | null;
  plan_title: string | null;
  /// Present, and true, only when the workout's own title stood in for the
  /// plan's and was withheld for naming a heart rate.
  plan_title_withheld?: true;
  /// Who wrote the plan's title, movement names and check-in question.
  written_by: SessionAuthor;
  duration_s: number | null;
  adherence: Adherence | null;
  checkin: SessionCheckin | null;
  steps_total: number;
  steps_completed: number;
  steps_skipped: number;
  skipped_steps: Array<{ movement_name: string; side: 'left' | 'right' | null; round: number }>;
}

/// `ownPlans` holds the user's OWN plans. A session followed from someone
/// else's plan (a club's, a public one) falls back to the workout's title,
/// which the runner set to the plan title when it was logged.
export function summarizeWorkoutSession(
  row: SessionWorkoutRow,
  ownPlans: OwnSessionPlans,
  timeZone: string,
): WorkoutSessionSummary {
  const own = row.plan_id ? ownPlans.get(row.plan_id) : undefined;
  const local = localDateTime(Date.parse(row.started_at), timeZone);
  // Rests are never counted, matching computeSessionAdherence (decisions § 3033).
  const steps = parseStepResults(row.step_results).filter((s) => s.kind !== 'rest');
  const skipped = steps.filter((s) => s.status === 'skipped');
  return {
    workout_id: row.id,
    started_at: row.started_at,
    local_date: local.date,
    local_time: local.time,
    plan_id: row.plan_id,
    plan_title: own?.title ?? row.title,
    ...(own === undefined && row.title_withheld ? { plan_title_withheld: true as const } : {}),
    written_by: own?.written_by ?? 'unknown',
    duration_s: row.duration_s,
    adherence: parseAdherence(row.adherence),
    checkin: parseCheckin(row.checkin),
    steps_total: steps.length,
    steps_completed: steps.length - skipped.length,
    steps_skipped: skipped.length,
    skipped_steps: skipped.map((s) => ({ movement_name: s.movement_name, side: s.side, round: s.round })),
  };
}

export interface WorkoutSessionDetail extends WorkoutSessionSummary {
  steps: StepResult[];
}

export function workoutSessionDetail(
  row: SessionWorkoutRow,
  ownPlans: OwnSessionPlans,
  timeZone: string,
): WorkoutSessionDetail {
  return { ...summarizeWorkoutSession(row, ownPlans, timeZone), steps: parseStepResults(row.step_results) };
}

export interface SessionPlanRow {
  id: string;
  title: string;
  discipline: string | null;
  equipment: string | null;
  est_duration_min: number | null;
  is_public: boolean;
  club_id: string | null;
  from_club_template: boolean;
  created_at: string;
  updated_at: string;
}

export interface SessionPlanListRow extends SessionPlanRow {
  last_followed_at: string | null;
  times_followed: number;
}

/// Other club admins can edit a club's plan, and a copy of a club template
/// keeps the words of whoever wrote it (decisions § 3110).
export type PlanAuthor = 'you' | 'club';

export interface SessionPlanSummary {
  plan_id: string;
  title: string;
  discipline: string | null;
  equipment: string | null;
  est_duration_min: number | null;
  is_public: boolean;
  club_owned: boolean;
  written_by: PlanAuthor;
  updated_at: string;
  /// Calendar days in the runner's time zone.
  created_on: string;
  last_followed_on: string | null;
  times_followed: number;
}

export function planAuthor(row: { club_id: string | null; from_club_template: boolean }): PlanAuthor {
  return row.club_id !== null || row.from_club_template ? 'club' : 'you';
}

/// The club id stays out: Claude needs to know a plan is shared with a club,
/// not which one.
export function summarizeSessionPlan(
  row: SessionPlanListRow,
  timeZone: string,
): SessionPlanSummary {
  return {
    plan_id: row.id,
    title: row.title,
    discipline: row.discipline,
    equipment: row.equipment,
    est_duration_min: row.est_duration_min,
    is_public: row.is_public,
    club_owned: row.club_id !== null,
    written_by: planAuthor(row),
    updated_at: row.updated_at,
    created_on: localDate(Date.parse(row.created_at), timeZone),
    last_followed_on: row.last_followed_at ? localDate(Date.parse(row.last_followed_at), timeZone) : null,
    times_followed: row.times_followed,
  };
}

export interface SessionPlanBlockRow {
  id: string;
  position: number;
  name: string | null;
  rounds: number;
  rest_between_s: number | null;
  rest_between_rounds_s: number | null;
}

export interface SessionPlanItemRow {
  id: string;
  block_id: string | null;
  position: number;
  movement_name: string;
  kind: string;
  duration_s: number | null;
  reps: number | null;
  per_side: boolean;
  tempo: string | null;
  cue: string | null;
  repeats: number;
  rest_s: number | null;
  side_order: string;
}

export interface SessionPlanDetailRow extends SessionPlanRow {
  wait_between_steps: boolean;
  blocks: SessionPlanBlockRow[];
  items: SessionPlanItemRow[];
}

export type SideOrder = 'alternate' | 'halfway';

/// MAX_SESSION_REPEATS in web social/session_steps.ts, and the column's CHECK.
export const MAX_ITEM_REPEATS = 20;
/// session_plan_items_rest_s_check.
export const MAX_ITEM_REST_S = 600;

/// As expandSessionSteps clamps it: missing or invalid is 1.
function itemRepeats(repeats: number | null | undefined): number {
  if (repeats === null || repeats === undefined || !Number.isFinite(repeats) || repeats < 1) return 1;
  return Math.min(Math.floor(repeats), MAX_ITEM_REPEATS);
}

export interface SessionPlanItem {
  item_id: string;
  movement_name: string;
  kind: string;
  duration_s: number | null;
  reps: number | null;
  per_side: boolean;
  /// How many times the movement is done; duration_s or reps is one repeat on
  /// one side (decisions § 3231).
  repeats: number;
  /// Seconds between two repeats; null for none.
  rest_s: number | null;
  /// With per_side: switch sides after each repeat, or once after all of them.
  side_order: SideOrder;
  tempo: string | null;
  cue: string | null;
}

/// Exactly update_session_plan's arguments, so the plan can be sent back as it
/// was read; what Claude can only read sits in SessionPlanAbout beside it.
export interface EditableSessionPlan {
  plan_id: string;
  updated_at: string;
  title: string;
  discipline: string | null;
  equipment: string | null;
  wait_between_steps: boolean;
  blocks: Array<{
    block_id: string | null;
    name: string | null;
    rounds: number;
    rest_between_s: number | null;
    rest_between_rounds_s: number | null;
    items: SessionPlanItem[];
  }>;
}

export interface SessionPlanAbout {
  est_duration_min: number | null;
  is_public: boolean;
  club_owned: boolean;
  written_by: PlanAuthor;
  items_truncated: boolean;
  /// False when the plan is too large to send back whole: then update takes
  /// only the plan's own fields, and `note` says so.
  blocks_editable: boolean;
  note: string | null;
}

export interface SessionPlanDetail {
  plan: EditableSessionPlan;
  about: SessionPlanAbout;
}

function item(row: SessionPlanItemRow): SessionPlanItem {
  return {
    item_id: row.id,
    movement_name: row.movement_name,
    kind: row.kind,
    duration_s: row.duration_s,
    reps: row.reps,
    per_side: row.per_side,
    repeats: itemRepeats(row.repeats),
    rest_s: row.rest_s ?? null,
    side_order: row.side_order === 'halfway' ? 'halfway' : 'alternate',
    tempo: row.tempo,
    cue: row.cue,
  };
}

/// MAX_SESSION_ROUNDS in web social/session_steps.ts.
const MAX_SESSION_ROUNDS = 10;

/// blockRounds in web social/session_steps.ts: missing or invalid is 1.
function blockRounds(rounds: number | null | undefined): number {
  if (rounds === null || rounds === undefined || !Number.isFinite(rounds) || rounds < 1) return 1;
  return Math.min(Math.floor(rounds), MAX_SESSION_ROUNDS);
}

/// The plan as expandSessionSteps (web social/session_steps.ts) plays it:
/// blocks in position order, each with its items in position order, then the
/// items with no block (`block_id` null) as one unnamed group of one round.
/// An item whose block is missing is never played, so it is left out here too.
export function sessionPlanDetail(row: SessionPlanDetailRow): SessionPlanDetail {
  const byPosition = <T extends { position: number }>(a: T, b: T) => a.position - b.position;
  const blocks = [...row.blocks].sort(byPosition);
  const items = [...row.items].sort(byPosition).slice(0, PLAN_MAX_ITEMS);
  const grouped: EditableSessionPlan['blocks'] = blocks.map((b) => ({
    block_id: b.id,
    name: b.name,
    rounds: blockRounds(b.rounds),
    rest_between_s: b.rest_between_s ?? null,
    rest_between_rounds_s: b.rest_between_rounds_s ?? null,
    items: items.filter((i) => i.block_id === b.id).map(item),
  }));
  const loose = items.filter((i) => i.block_id === null);
  if (loose.length > 0) grouped.push({
    block_id: null,
    name: null,
    rounds: 1,
    rest_between_s: null,
    rest_between_rounds_s: null,
    items: loose.map(item),
  });
  const blocksEditable = row.items.length <= PLAN_MAX_ITEMS && grouped.length <= PLAN_MAX_ITEMS;
  return {
    plan: {
      plan_id: row.id,
      updated_at: row.updated_at,
      title: row.title,
      discipline: row.discipline,
      equipment: row.equipment,
      wait_between_steps: row.wait_between_steps,
      blocks: grouped,
    },
    about: {
      est_duration_min: row.est_duration_min,
      is_public: row.is_public,
      club_owned: row.club_id !== null,
      written_by: planAuthor(row),
      items_truncated: row.items.length > PLAN_MAX_ITEMS,
      blocks_editable: blocksEditable,
      note: blocksEditable
        ? null
        : `This plan has more than ${PLAN_MAX_ITEMS} moves or blocks, so it cannot be sent back whole: send update_session_plan without "blocks" to change its title, discipline, equipment or wait_between_steps, and change its moves in Threkir.`,
    },
  };
}
