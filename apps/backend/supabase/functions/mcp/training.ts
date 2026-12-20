/// Pure shaping for the connector's training tools (issue #1650): weekly
/// totals, the current plan and its next workouts, the race calendar and
/// personal records. Every day boundary is the runner's own: their
/// `week_start_day` and `time_zone` settings (docs/backend/settings.md), with
/// the same fallbacks the clients use when a setting is unset (Monday, and
/// the server date, which is UTC here).
///
/// `plan_current.ts` and `plan_races.ts` are byte-for-byte copies of the web
/// helpers (training.test.ts fails when they drift), so the connector picks
/// the same plan and the same races Home does.

import { pickCurrentPlan } from './plan_current.ts';
import { planRaces } from './plan_races.ts';
import { isPlausibleRunDuration, kmOf, type RunRow } from './lib.ts';
import { localDateTime } from './local_time.ts';

export const WEEKLY_TOTALS_DEFAULT_WEEKS = 4;
export const WEEKLY_TOTALS_MAX_WEEKS = 26;
/// PostgREST's `max_rows` (config.toml). A window holding more runs than this
/// is reported incomplete rather than silently short.
export const WEEKLY_TOTALS_MAX_ROWS = 1000;

export const PLAN_DEFAULT_DAYS = 7;
export const PLAN_MAX_DAYS = 28;

export const RACES_DEFAULT_DAYS = 365;
export const RACES_MAX_DAYS = 730;

export type WeekStartDay = 'monday' | 'sunday';

export interface TrainingPrefs {
  week_start_day: unknown;
  time_zone: unknown;
}

export interface DayContext {
  todayIso: string;
  weekStartDay: WeekStartDay;
  timeZone: string;
}

export function resolveWeekStart(value: unknown): WeekStartDay {
  return value === 'sunday' ? 'sunday' : 'monday';
}

export function resolveTimeZone(value: unknown): string {
  if (typeof value !== 'string' || value === '') return 'UTC';
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: value });
    return value;
  } catch {
    return 'UTC';
  }
}

/// The calendar day (`yyyy-mm-dd`) an instant falls on in `timeZone`.
export function localDate(ms: number, timeZone: string): string {
  return localDateTime(ms, timeZone).date;
}

/// The instant `ms` reads in `timeZone` minus `ms`: the zone's UTC offset then.
function zoneOffsetMs(ms: number, timeZone: string): number {
  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone,
    hourCycle: 'h23',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
  }).formatToParts(new Date(ms));
  const get = (t: string) => Number(parts.find((p) => p.type === t)?.value ?? 0);
  const wall = Date.UTC(get('year'), get('month') - 1, get('day'), get('hour'), get('minute'), get('second'));
  return wall - Math.floor(ms / 1000) * 1000;
}

/// The first instant of calendar day `iso` in `timeZone`. Where a clock change
/// skips local midnight, the first instant the day has.
export function localDayStart(iso: string, timeZone: string): number {
  const [y, m, d] = iso.split('-').map(Number);
  const wallMidnight = Date.UTC(y, m - 1, d);
  let ms = wallMidnight - zoneOffsetMs(wallMidnight, timeZone);
  ms = wallMidnight - zoneOffsetMs(ms, timeZone);
  while (localDate(ms, timeZone) < iso) ms += 3_600_000;
  return ms;
}

export function addDays(iso: string, days: number): string {
  const [y, m, d] = iso.split('-').map(Number);
  return new Date(Date.UTC(y, m - 1, d + days)).toISOString().slice(0, 10);
}

/// The first day of the week holding `iso`: web `weekStartLocal`
/// (training/goals.ts) on calendar days rather than a browser clock. That
/// helper reads the process's local clock and lives beside browser storage,
/// so it cannot be byte-copied like plan_current.ts; training.test.ts pins
/// its week offset rule instead.
export function weekStartDate(iso: string, weekStartDay: WeekStartDay): string {
  const [y, m, d] = iso.split('-').map(Number);
  const dow = new Date(Date.UTC(y, m - 1, d)).getUTCDay();
  const offset = weekStartDay === 'sunday' ? dow : (dow + 6) % 7;
  return addDays(iso, -offset);
}

export function dayContext(prefs: TrainingPrefs | null, nowMs: number): DayContext {
  const timeZone = resolveTimeZone(prefs?.time_zone);
  return {
    todayIso: localDate(nowMs, timeZone),
    weekStartDay: resolveWeekStart(prefs?.week_start_day),
    timeZone,
  };
}

const km = kmOf;

// ---------------------------------------------------------------- weekly totals

export interface WeeklyWindow {
  firstWeekStart: string;
  /// A lower bound for the runs read: a day before the first week's start at
  /// UTC midnight is before that day's local midnight in every zone.
  sinceIso: string;
}

export function weeklyWindow(ctx: DayContext, weeks: number): WeeklyWindow {
  const firstWeekStart = addDays(weekStartDate(ctx.todayIso, ctx.weekStartDay), -7 * (weeks - 1));
  return { firstWeekStart, sinceIso: `${addDays(firstWeekStart, -1)}T00:00:00.000Z` };
}

export interface WeekTotal {
  week_start: string;
  week_end: string;
  in_progress: boolean;
  activity_count: number;
  distance_km: number;
  duration_s: number;
  /// The climb of the activities that carry one; null when none of them does,
  /// because an unknown climb is not a flat week. 0 for a week with nothing in it.
  elevation_gain_m: number | null;
  activities_without_elevation: number;
  by_activity_type: Record<string, { count: number; distance_km: number }>;
  /// Activities left out of every figure above because of their source.
  hidden_activity_count: number;
  /// Planned workouts ticked done with no run behind them: in no figure above.
  marked_done: { count: number; planned_distance_km: number };
}

/// A week (`week_start`) and how many of its activities were left out.
export interface HiddenRunCount {
  week_start: string;
  hidden_count: number;
}

/// A planned workout ticked done by hand, with no linked run.
export interface MarkedDoneRow {
  scheduled_date: string;
  kind: string;
  target_distance_m: number | null;
}

export function hiddenTotal(counts: readonly HiddenRunCount[]): number {
  return counts.reduce((sum, c) => sum + c.hidden_count, 0);
}

/// Newest week first, every week in the window present even when empty.
/// `marked` follows web `markedDoneTally` (training/goals.ts): a walk_run
/// counts as a session but adds no distance, its target being an estimate.
export function weeklyTotals(
  rows: RunRow[],
  ctx: DayContext,
  weeks: number,
  hidden: readonly HiddenRunCount[] = [],
  marked: readonly MarkedDoneRow[] = [],
): WeekTotal[] {
  const { firstWeekStart } = weeklyWindow(ctx, weeks);
  const acc = new Map<string, { count: number; m: number; s: number; gain: number; noGain: number; types: Map<string, { count: number; m: number }> }>();
  for (let i = 0; i < weeks; i++) {
    acc.set(addDays(firstWeekStart, 7 * i), { count: 0, m: 0, s: 0, gain: 0, noGain: 0, types: new Map() });
  }
  for (const r of rows) {
    const day = localDate(Date.parse(r.started_at), ctx.timeZone);
    if (day < firstWeekStart || day > ctx.todayIso) continue;
    const w = acc.get(weekStartDate(day, ctx.weekStartDay));
    if (!w) continue;
    w.count += 1;
    w.m += r.distance_m;
    if (isPlausibleRunDuration(r.duration_s)) w.s += r.duration_s;
    if (r.elevation_gain_m === null) w.noGain += 1;
    else w.gain += r.elevation_gain_m;
    const t = w.types.get(r.activity_type) ?? { count: 0, m: 0 };
    t.count += 1;
    t.m += r.distance_m;
    w.types.set(r.activity_type, t);
  }
  const hiddenByWeek = new Map(hidden.map((h) => [h.week_start, h.hidden_count]));
  const markedByWeek = new Map<string, { count: number; m: number }>();
  for (const m of marked) {
    if (m.scheduled_date > ctx.todayIso) continue;
    const start = weekStartDate(m.scheduled_date, ctx.weekStartDay);
    const t = markedByWeek.get(start) ?? { count: 0, m: 0 };
    t.count += 1;
    if (m.kind !== 'walk_run') t.m += m.target_distance_m ?? 0;
    markedByWeek.set(start, t);
  }
  const currentWeek = weekStartDate(ctx.todayIso, ctx.weekStartDay);
  return [...acc.entries()].reverse().map(([start, w]) => ({
    week_start: start,
    week_end: addDays(start, 6),
    in_progress: start === currentWeek,
    activity_count: w.count,
    distance_km: km(w.m),
    duration_s: w.s,
    elevation_gain_m: w.count > 0 && w.noGain === w.count ? null : Math.round(w.gain),
    activities_without_elevation: w.noGain,
    by_activity_type: Object.fromEntries(
      [...w.types.entries()].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => [k, { count: v.count, distance_km: km(v.m) }]),
    ),
    hidden_activity_count: hiddenByWeek.get(start) ?? 0,
    marked_done: {
      count: markedByWeek.get(start)?.count ?? 0,
      planned_distance_km: km(markedByWeek.get(start)?.m ?? 0),
    },
  }));
}

// ---------------------------------------------------------------- plans

export interface PlanRow {
  id: string;
  name: string;
  goal_event: string;
  goal_distance_m: number;
  goal_time_seconds: number | null;
  start_date: string;
  end_date: string;
  days_per_week: number;
  trimmed_at: string | null;
}

export interface PlanWorkoutRow {
  id: string;
  plan_id: string;
  week_index: number;
  phase: string;
  scheduled_date: string;
  kind: string;
  target_distance_m: number | null;
  target_duration_seconds: number | null;
  target_pace_sec_per_km: number | null;
  pace_zone: string | null;
  race_name: string | null;
  race_priority: string | null;
  completed_at: string | null;
  skipped_at: string | null;
}

export interface PlanSummary {
  plan_id: string;
  name: string;
  goal_event: string;
  goal_distance_km: number;
  goal_time_s: number | null;
  start_date: string;
  end_date: string;
  days_per_week: number;
  /// Its dates have run out but the runner has not marked it finished.
  dates_passed: boolean;
}

export interface WorkoutSummary {
  /// What move_planned_workout takes.
  workout_id: string;
  /// Several plans can be active at once; this names the one the workout is in.
  plan_id: string;
  plan_name: string | null;
  date: string;
  kind: string;
  week: number;
  phase: string;
  target_distance_km: number | null;
  target_duration_s: number | null;
  target_pace_s_per_km: number | null;
  pace_zone: string | null;
  race_name: string | null;
  status: 'done' | 'skipped' | 'upcoming' | 'rest';
}

export function summarizePlan(p: PlanRow, todayIso: string): PlanSummary {
  return {
    plan_id: p.id,
    name: p.name,
    goal_event: p.goal_event,
    goal_distance_km: km(p.goal_distance_m),
    goal_time_s: p.goal_time_seconds,
    start_date: p.start_date,
    end_date: p.end_date,
    days_per_week: p.days_per_week,
    dates_passed: p.end_date < todayIso,
  };
}

/// Summary only: no notes, HR targets or step structure. `plans` is the
/// runner's active plans, for the name of the one the workout is in.
export function summarizeWorkout(w: PlanWorkoutRow, plans: readonly PlanRow[]): WorkoutSummary {
  return {
    workout_id: w.id,
    plan_id: w.plan_id,
    plan_name: plans.find((p) => p.id === w.plan_id)?.name ?? null,
    date: w.scheduled_date,
    kind: w.kind,
    week: w.week_index + 1,
    phase: w.phase,
    target_distance_km: w.target_distance_m === null ? null : km(w.target_distance_m),
    target_duration_s: w.target_duration_seconds,
    target_pace_s_per_km: w.target_pace_sec_per_km,
    pace_zone: w.pace_zone,
    race_name: w.race_name,
    status: w.completed_at ? 'done' : w.skipped_at ? 'skipped' : w.kind === 'rest' ? 'rest' : 'upcoming',
  };
}

/// The plan Home shows (`pickCurrentPlan`: the one covering today, else the
/// one that ended last, else the next to start) and the one queued after it.
export function choosePlan(plans: PlanRow[], todayIso: string): { plan: PlanRow | null; next: PlanRow | null } {
  const { current, upcoming } = pickCurrentPlan(plans, todayIso);
  const plan = current ?? upcoming;
  const next = plan === upcoming
    ? null
    : plans.filter((p) => p.start_date > todayIso).sort((a, b) => (a.start_date < b.start_date ? -1 : 1))[0] ?? null;
  return { plan, next };
}

export function sortWorkouts(rows: PlanWorkoutRow[]): PlanWorkoutRow[] {
  return [...rows].sort((a, b) =>
    a.scheduled_date !== b.scheduled_date ? (a.scheduled_date < b.scheduled_date ? -1 : 1) : a.id < b.id ? -1 : 1
  );
}

// ---------------------------------------------------------------- races

export interface RaceSummary {
  date: string;
  days_until: number;
  name: string | null;
  plan_name: string;
  priority: 'A' | 'B' | 'C';
  distance_km: number | null;
  goal_time_s: number | null;
}

/// Every race in the runner's active plans from today to `today + days`, by
/// date: the plan's own races and, where none stands on its end date, its
/// goal race (`planRaces`).
export function upcomingRaces(plans: PlanRow[], raceRows: PlanWorkoutRow[], todayIso: string, days: number): RaceSummary[] {
  const last = addDays(todayIso, days);
  const out: RaceSummary[] = [];
  for (const p of plans) {
    const rows = raceRows.filter((w) => w.plan_id === p.id);
    for (const r of planRaces(p, rows)) {
      if (r.date < todayIso || r.date > last) continue;
      out.push({
        date: r.date,
        days_until: Math.round((Date.parse(r.date) - Date.parse(todayIso)) / 86_400_000),
        name: r.name,
        plan_name: p.name,
        priority: r.priority,
        distance_km: r.distanceM === null ? null : km(r.distanceM),
        goal_time_s: r.goalTimeSec,
      });
    }
  }
  return out.sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0));
}

// ---------------------------------------------------------------- personal records

export interface PersonalRecordRow {
  distance: string;
  /// Null, with `achieved_at`, when every run at the distance is left out.
  best_time_s: number | null;
  achieved_at: string | null;
  entered_by_hand: boolean;
  faster_hidden: boolean;
}

export interface PersonalRecordSummary {
  distance: string;
  distance_km: number | null;
  best_time_s: number | null;
  achieved_at: string | null;
  local_date: string | null;
  entered_by_hand: boolean;
  /// An activity the connector leaves out holds a faster time.
  faster_time_hidden: boolean;
}

/// The `personal_records.distance` brackets, shortest first, at their
/// nominal distance (web share/pr_card.ts `PR_BRACKET_METRES`, pinned by
/// training.test.ts). A bracket added later still lists, after these.
export const PR_BRACKET_METRES: Record<string, number> = {
  '1_mile': 1609.344,
  '5k': 5000,
  '8k': 8000,
  '10k': 10000,
  '12k': 12000,
  half_marathon: 21097.5,
  marathon: 42195,
};

export function summarizePersonalRecords(rows: PersonalRecordRow[], timeZone: string): PersonalRecordSummary[] {
  const order = Object.keys(PR_BRACKET_METRES);
  const rank = (d: string) => (order.includes(d) ? order.indexOf(d) : order.length);
  return [...rows]
    .sort((a, b) => rank(a.distance) - rank(b.distance) || (a.distance < b.distance ? -1 : 1))
    .map((r) => {
      const m = PR_BRACKET_METRES[r.distance] ?? null;
      return {
        distance: r.distance,
        distance_km: m === null ? null : Math.round(m) / 1000,
        best_time_s: r.best_time_s,
        achieved_at: r.achieved_at,
        local_date: r.achieved_at === null ? null : localDate(Date.parse(r.achieved_at), timeZone),
        entered_by_hand: r.entered_by_hand,
        faster_time_hidden: r.faster_hidden,
      };
    });
}
