import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  addDays,
  choosePlan,
  dayContext,
  localDate,
  localDayStart,
  listedWorkouts,
  PLAN_MAX_WORKOUTS,
  PLAN_NOTE_MAX_CHARS,
  type PersonalRecordRow,
  type PlanRow,
  planState,
  planWeeks,
  planWindow,
  type PlanWorkoutRow,
  PR_BRACKET_METRES,
  resolveTimeZone,
  resolveWeekStart,
  summarizePersonalRecords,
  summarizePlan,
  summarizeWorkout,
  upcomingRaces,
  weeklyTotals,
  weeklyWindow,
  weekStartDate,
  workoutSteps,
  TIME_ZONE_UNKNOWN_NOTE,
  zoneFields,
} from './training.ts';
import { EXCLUDED_RUN_SOURCES, type RunRow, summarizeRun } from './lib.ts';

for (const file of ['plan_current.ts', 'plan_races.ts']) {
  Deno.test(`mcp/${file} is byte-identical to the web original`, async () => {
    const here = await Deno.readTextFile(new URL(file, import.meta.url));
    const web = await Deno.readTextFile(new URL(`../../../../web/src/lib/training/${file}`, import.meta.url));
    assertEquals(here, web, `copy apps/web/src/lib/training/${file} over supabase/functions/mcp/${file}`);
  });
}

// weekStartLocal (web training/goals.ts) cannot be copied: it reads the
// process's local clock and its module pulls in browser storage. Its week
// offset rule is pinned here instead, so a change to it fails this test.
Deno.test('weekStartDate uses the same week offset rule as web weekStartLocal', async () => {
  const offsetRule = (src: string, fn: string, dayExpr: string) => {
    const start = src.indexOf(`export function ${fn}(`);
    assert(start >= 0, `${fn} not found`);
    const line = src.slice(start, src.indexOf('\n}', start)).split('\n').find((l) => l.includes('const offset ='));
    assert(line, `${fn} has no offset line`);
    return line.trim().replaceAll(dayExpr, 'DAY');
  };
  const web = await Deno.readTextFile(new URL('../../../../web/src/lib/training/goals.ts', import.meta.url));
  const here = await Deno.readTextFile(new URL('training.ts', import.meta.url));
  assertEquals(offsetRule(here, 'weekStartDate', 'dow'), offsetRule(web, 'weekStartLocal', 'd.getDay()'));
});

Deno.test('week start: Monday unless the setting is exactly sunday', () => {
  assertEquals(resolveWeekStart('sunday'), 'sunday');
  for (const v of ['monday', 'Sunday', null, undefined, 7]) assertEquals(resolveWeekStart(v), 'monday');
});

Deno.test('a reply says when the zone is the UTC fallback, not the runner\'s', () => {
  const now = Date.parse('2026-12-18T12:00:00Z');
  for (const tz of [null, '', 'Mars/Olympus', 3]) {
    const ctx = dayContext({ week_start_day: 'monday', time_zone: tz }, now);
    assertEquals(zoneFields(ctx), { time_zone: 'UTC', time_zone_known: false, time_zone_note: TIME_ZONE_UNKNOWN_NOTE }, String(tz));
  }
  assertEquals(zoneFields(dayContext(null, now)).time_zone_known, false);
  assertEquals(zoneFields(dayContext({ week_start_day: 'monday', time_zone: 'UTC' }, now)), { time_zone: 'UTC', time_zone_known: true });
  assertEquals(zoneFields(dayContext({ week_start_day: 'monday', time_zone: 'Europe/Berlin' }, now)).time_zone_known, true);
});

Deno.test('time zone: an unknown or missing zone reads as UTC', () => {
  assertEquals(resolveTimeZone('Europe/Berlin'), 'Europe/Berlin');
  for (const v of ['Mars/Olympus', '', null, 3]) assertEquals(resolveTimeZone(v), 'UTC');
});

Deno.test('weekStartDate matches weekStartLocal for both week starts, across a month end', () => {
  // 2026-12-18 is a Friday; 2027-01-03 a Sunday.
  assertEquals(weekStartDate('2026-12-18', 'monday'), '2026-12-14');
  assertEquals(weekStartDate('2026-12-18', 'sunday'), '2026-12-13');
  assertEquals(weekStartDate('2027-01-03', 'sunday'), '2027-01-03');
  assertEquals(weekStartDate('2027-01-03', 'monday'), '2026-12-28');
  assertEquals(weekStartDate('2026-12-14', 'monday'), '2026-12-14');
});

Deno.test('localDate is the runner\'s calendar day, not the server\'s', () => {
  const ms = Date.parse('2026-12-18T23:30:00Z');
  assertEquals(localDate(ms, 'UTC'), '2026-12-18');
  assertEquals(localDate(ms, 'Pacific/Auckland'), '2026-12-19');
  assertEquals(localDate(Date.parse('2026-12-18T03:00:00Z'), 'America/New_York'), '2026-12-17');
});

Deno.test('dayContext reads today in the runner\'s zone', () => {
  const ctx = dayContext({ week_start_day: 'sunday', time_zone: 'Pacific/Auckland' }, Date.parse('2026-12-18T23:30:00Z'));
  assertEquals(ctx, { todayIso: '2026-12-19', weekStartDay: 'sunday', timeZone: 'Pacific/Auckland', timeZoneKnown: true });
});

Deno.test('the weekly read starts early enough for the far side of the date line', () => {
  const ctx = dayContext({ week_start_day: 'monday', time_zone: 'Pacific/Kiritimati' }, Date.parse('2026-12-18T12:00:00Z'));
  const { firstWeekStart, sinceIso } = weeklyWindow(ctx, 1);
  assertEquals(firstWeekStart, '2026-12-14');
  // Local midnight on the 14th at UTC+14 is 10:00 UTC on the 13th.
  assertEquals(sinceIso < '2026-12-13T10:00:00Z', true);
});

const run = (started_at: string, over: Partial<RunRow> = {}): RunRow => ({
  id: started_at,
  started_at,
  activity_type: 'run',
  distance_m: 5000,
  duration_s: 1500,
  elevation_gain_m: 10.4,
  is_dnf: false,
  source: 'app',
  ...over,
});

Deno.test('weeklyTotals buckets by local day, keeps empty weeks and drops runs outside the window', () => {
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'monday' as const, timeZone: 'America/New_York', timeZoneKnown: true };
  const rows = [
    run('2026-12-15T12:00:00Z'),
    run('2026-12-15T13:00:00Z', { activity_type: 'cycle', distance_m: 20000, elevation_gain_m: null }),
    // Monday 03:00 UTC is still Sunday the 13th in New York: last week.
    run('2026-12-14T03:00:00Z'),
    run('2026-11-01T12:00:00Z'),
  ];
  const weeks = weeklyTotals(rows, ctx, 3);
  assertEquals(weeks.map((w) => [w.week_start, w.activity_count, w.distance_km]), [
    ['2026-12-14', 2, 25],
    ['2026-12-07', 1, 5],
    ['2026-11-30', 0, 0],
  ]);
  assertEquals(weeks[0].by_activity_type, { cycle: { count: 1, distance_km: 20 }, run: { count: 1, distance_km: 5 } });
  assertEquals(weeks[0].elevation_gain_m, 10);
  assertEquals(weeks[0].week_end, '2026-12-20');
  assertEquals(weeks.map((w) => w.in_progress), [true, false, false]);
});

const plan = (id: string, start_date: string, end_date: string, over: Partial<PlanRow> = {}): PlanRow => ({
  id,
  name: id,
  status: 'active',
  goal_event: 'distance_10k',
  goal_distance_m: 10000,
  goal_time_seconds: null,
  start_date,
  end_date,
  trimmed_at: null,
  paused_at: null,
  written_by: 'runner',
  ...over,
});

const workout = (scheduled_date: string, over: Partial<PlanWorkoutRow> = {}): PlanWorkoutRow => ({
  id: `w-${scheduled_date}`,
  plan_id: 'p',
  week_index: 0,
  phase: 'base',
  scheduled_date,
  kind: 'easy',
  target_distance_m: 5000,
  target_duration_seconds: null,
  target_pace_sec_per_km: null,
  target_pace_end_sec_per_km: null,
  target_rpe_min: null,
  target_rpe_max: null,
  pace_zone: null,
  race_name: null,
  race_name_withheld: false,
  race_priority: null,
  notes: null,
  notes_withheld: false,
  steps: null,
  completed: false,
  completed_run_id: null,
  completed_run_started_at: null,
  completed_run_distance_m: null,
  completed_by_hidden_run: false,
  skipped: false,
  edited_by_coach: false,
  ...over,
});

const FRI = { todayIso: '2026-12-18', weekStartDay: 'monday' as const, timeZone: 'America/New_York', timeZoneKnown: true };

Deno.test('choosePlan: the covering plan and the one queued after it; else the next to start', () => {
  const a = plan('a', '2026-11-01', '2026-12-31');
  const b = plan('b', '2027-01-04', '2027-03-01');
  assertEquals(choosePlan([b, a], '2026-12-18'), { plan: a, next: b });
  assertEquals(choosePlan([b], '2026-12-18'), { plan: b, next: null });
  assertEquals(choosePlan([], '2026-12-18'), { plan: null, next: null });
});

Deno.test('choosePlan: a paused plan is the plan only when none is active', () => {
  const paused = plan('paused', '2026-11-01', '2026-12-31', { status: 'paused' });
  const active = plan('active', '2027-01-04', '2027-03-01');
  assertEquals(choosePlan([paused], '2026-12-18'), { plan: paused, next: null });
  assertEquals(choosePlan([paused, active], '2026-12-18'), { plan: active, next: null });
});

Deno.test('planState labels an ended, a future and a paused plan, and counts both end days as current', () => {
  const p = plan('p', '2026-12-01', '2026-12-18');
  assertEquals(
    ['2026-11-30', '2026-12-01', '2026-12-18', '2026-12-19'].map((d) => planState(p, d)),
    ['not_started', 'current', 'current', 'ended'],
  );
  assertEquals(planState({ ...p, status: 'paused' }, '2026-12-19'), 'paused');
  const paused = plan('p', '2026-12-01', '2027-01-30', { status: 'paused', paused_at: '2026-12-16T03:00:00Z', written_by: 'coach' });
  const s = summarizePlan(paused, FRI);
  assertEquals([s.state, s.paused_on, s.written_by], ['paused', '2026-12-15', 'coach']);
});

Deno.test('a workout reads done, skipped, missed, upcoming or rest as the app reads it', () => {
  const plans = [plan('p', '2026-12-14', '2027-01-31')];
  const status = (w: PlanWorkoutRow) => summarizeWorkout(w, plans, FRI).status;
  assertEquals(status(workout('2026-12-17')), 'missed');
  assertEquals(status(workout('2026-12-18')), 'upcoming');
  assertEquals(status(workout('2026-12-17', { completed: true, skipped: true })), 'done');
  assertEquals(status(workout('2026-12-17', { skipped: true })), 'skipped');
  assertEquals(status(workout('2026-12-17', { kind: 'rest' })), 'rest');
});

Deno.test('a paused plan puts its workouts on hold from the day it was paused, not missed', () => {
  const plans = [plan('p', '2026-12-07', '2027-01-31', { status: 'paused', paused_at: '2026-12-15T15:00:00Z' })];
  const status = (w: PlanWorkoutRow, ps = plans) => summarizeWorkout(w, ps, FRI).status;
  assertEquals(
    ['2026-12-14', '2026-12-15', '2026-12-17', '2026-12-20'].map((d) => status(workout(d))),
    ['missed', 'on_hold', 'on_hold', 'on_hold'],
  );
  assertEquals(status(workout('2026-12-17', { completed: true })), 'done');
  assertEquals(status(workout('2026-12-14'), [{ ...plans[0], paused_at: null }]), 'on_hold');
});

Deno.test('completed_by names the run, a tick by hand, or only that the activity is hidden', () => {
  const by = (over: Partial<PlanWorkoutRow>) => summarizeWorkout(workout('2026-12-16', over), [], FRI).completed_by;
  assertEquals(by({}), null);
  assertEquals(
    by({ completed: true, completed_run_id: 'r1', completed_run_started_at: '2026-12-17T02:00:00Z', completed_run_distance_m: 5120 }),
    { type: 'run', run_id: 'r1', date: '2026-12-16', distance_km: 5.12 },
  );
  assertEquals(by({ completed: true }), { type: 'ticked_by_hand' });
  assertEquals(by({ completed: true, completed_by_hidden_run: true }), { type: 'activity_not_visible_here' });
});

Deno.test('workoutSteps spells out warm-up, repeats with recovery and cool-down', () => {
  assertEquals(
    workoutSteps({
      warmup: { distance_m: 1500, pace: 'easy' },
      repeats: { count: 5, rep: { distance_m: 1000, duration_s: 240, pace_sec_per_km: 240 }, recovery: { duration_s: 90, pace: 'jog' } },
      cooldown: { distance_m: 1500, pace: 'easy' },
    }),
    {
      steps: [
        { step: 'warm_up', distance_m: 1500, effort: 'easy' },
        { step: 'repeats', times: 5, work: { distance_m: 1000, pace_s_per_km: 240 }, recovery_between: { duration_s: 90, effort: 'jog' } },
        { step: 'cool_down', distance_m: 1500, effort: 'easy' },
      ],
      incomplete: false,
    },
  );
});

Deno.test('workoutSteps says when stored steps cannot be read, rather than leaving them out silently', () => {
  assertEquals(workoutSteps(null), { steps: null, incomplete: false });
  assertEquals(workoutSteps({}), { steps: null, incomplete: true });
  assertEquals(workoutSteps({ repeats: { count: 0, rep: { distance_m: 400 } } }), { steps: null, incomplete: true });
  assertEquals(workoutSteps({ steady: { duration_s: 1200 }, cooldown: { pace: 'easy' } }), {
    steps: [{ step: 'steady', duration_s: 1200 }],
    incomplete: true,
  });
});

Deno.test('a note says whether it is whole, shortened or withheld', () => {
  const note = (over: Partial<PlanWorkoutRow>) => {
    const s = summarizeWorkout(workout('2026-12-18', over), [], FRI);
    return [s.notes_status, s.notes?.length ?? null];
  };
  assertEquals(note({}), ['none', null]);
  assertEquals(note({ notes: 'Easy' }), ['full', 4]);
  assertEquals(note({ notes: 'x'.repeat(PLAN_NOTE_MAX_CHARS + 1) }), ['shortened', PLAN_NOTE_MAX_CHARS]);
  assertEquals(note({ notes_withheld: true }), ['withheld_heart_rate', null]);
});

Deno.test('planWeeks counts from the plan\'s own start day, which may be a Thursday', () => {
  const plans = [plan('p', '2026-12-10', '2026-12-25')];
  const rows = [
    workout('2026-12-10', { completed: true, completed_run_id: 'r', completed_run_distance_m: 6000 }),
    workout('2026-12-12', { completed: true, completed_by_hidden_run: true }),
    workout('2026-12-14', { skipped: true, target_distance_m: 8000 }),
    workout('2026-12-15'),
    workout('2026-12-16', { kind: 'rest', target_distance_m: null }),
    workout('2026-12-19', { week_index: 1, target_distance_m: null, target_duration_seconds: 1800 }),
    workout('2026-12-24', { week_index: 2 }),
  ];
  const weeks = planWeeks(rows, plans, FRI);
  assertEquals(weeks.map((w) => [w.week, w.start_date, w.end_date, w.in_progress]), [
    [1, '2026-12-10', '2026-12-16', false],
    [2, '2026-12-17', '2026-12-23', true],
    [3, '2026-12-24', '2026-12-25', false],
  ]);
  const [first, second] = weeks;
  assertEquals([first.sessions, first.done, first.skipped, first.missed, first.upcoming], [4, 2, 1, 1, 0]);
  assertEquals(
    [first.planned_distance_km, first.done_distance_km, first.missed_distance_km, first.skipped_distance_km],
    [15, 11, 5, 8],
  );
  assertEquals(first.done_at_planned_distance, 1);
  assertEquals([second.sessions, second.upcoming, second.sessions_without_distance], [1, 1, 1]);
});

Deno.test('a workout whose completion is not shared is never missed, done or upcoming once its day has come', () => {
  const plans = [plan('p', '2026-12-07', '2027-01-31')];
  const status = (row: PlanWorkoutRow) => summarizeWorkout(row, plans, FRI).status;
  assertEquals(status(workout('2026-12-15', { completed: null })), 'not_shared');
  assertEquals(status(workout(FRI.todayIso, { completed: null })), 'not_shared');
  assertEquals(status(workout('2026-12-24', { completed: null })), 'upcoming');
  assertEquals(status(workout('2026-12-15', { completed: null, skipped: true })), 'skipped');
  assertEquals(status(workout('2026-12-15', { completed: null, kind: 'rest' })), 'rest');
  const [week] = planWeeks([workout('2026-12-15', { completed: null })], plans, FRI);
  assertEquals([week.sessions, week.done, week.missed, week.not_shared, week.missed_distance_km], [1, 0, 0, 1, 0]);
});

Deno.test('the default window opens at the start of this week, the plan\'s or the runner\'s, whichever is earlier', () => {
  const window = (args: Parameters<typeof planWindow>[0], p = plan('p', '2026-12-07', '2027-01-31')) => {
    const r = planWindow(args, p, FRI);
    return r.ok ? [r.window.from, r.window.to] : r.error;
  };
  assertEquals(window({}), ['2026-12-14', '2026-12-24']);
  // A Saturday-start plan's week began on the 12th, before the Monday.
  assertEquals(window({}, plan('p', '2026-12-05', '2027-01-31')), ['2026-12-12', '2026-12-24']);
  assertEquals(window({}, plan('p', '2026-12-17', '2027-01-31')), ['2026-12-14', '2026-12-24']);
  assertEquals(window({ days: 1 }), ['2026-12-14', '2026-12-18']);
  assertEquals(window({ from: '2026-11-01', to: '2026-11-30' }), ['2026-11-01', '2026-11-30']);
  assertEquals(window({ from: '2027-01-04', days: 7 }), ['2027-01-04', '2027-01-10']);
  assertEquals(window({ to: '2026-11-30' }), ['2026-11-24', '2026-11-30']);
  assertEquals(window({ days: 92 }), ['2026-12-14', '2027-03-19']);
  assert(String(window({ from: '2026-11-01', to: '2027-02-28' })).startsWith('At most 92 days'));
  assert(String(window({ from: '2026-12-20', to: '2026-12-19' })).includes('before'));
  assert(String(window({ from: '2026-02-30' })).includes('not a real date'));
  assert(String(window({ to: '2026-12-20', days: 3 })).includes('not both'));
});

Deno.test('a long listing is cut after a whole day and says where to go on', () => {
  const rows = Array.from({ length: 50 }, (_, i) => addDays('2026-12-01', i)).flatMap((d) => [
    workout(d, { id: `a-${d}` }),
    workout(d, { id: `b-${d}`, plan_id: 'q' }),
  ]);
  const all = { from: '2026-12-01', to: '2027-01-31' };
  const { listed, continueFrom } = listedWorkouts(rows, all);
  assertEquals([listed.length, continueFrom], [PLAN_MAX_WORKOUTS, '2027-01-05']);
  assertEquals(listedWorkouts(rows.slice(1), all).listed.length, PLAN_MAX_WORKOUTS - 1);
  assertEquals(listedWorkouts(rows, { from: '2026-12-01', to: '2026-12-02' }), { listed: rows.slice(0, 4), continueFrom: null });
});

Deno.test('a paused plan keeps its races, labelled paused', () => {
  const paused = plan('p', '2026-11-01', '2027-01-31', { status: 'paused', written_by: 'club_template' });
  assertEquals(
    upcomingRaces([paused], [], '2026-12-18', 365).races.map((r) => [r.date, r.plan_state, r.written_by]),
    [['2027-01-31', 'paused', 'club_template']],
  );
});

Deno.test('a skipped race is listed as skipped, with no countdown, and a withheld name says so', () => {
  const p = plan('p', '2026-11-01', '2027-01-31');
  const rows = [
    workout('2027-01-10', { id: 'b', plan_id: 'p', kind: 'race', race_name: 'Winter 10K', race_priority: 'B', skipped: true }),
    workout('2027-01-31', { id: 'a', plan_id: 'p', kind: 'race', race_name: null, race_name_withheld: true }),
  ];
  const { races, skipped } = upcomingRaces([p], rows, '2026-12-18', 365);
  assertEquals(races.map((r) => [r.date, r.name, r.name_withheld]), [['2027-01-31', null, true]]);
  assertEquals(skipped, [{ date: '2027-01-10', name: 'Winter 10K', name_withheld: false, plan_name: 'p', priority: 'B' }]);
  assert(!('days_until' in skipped[0]));
});

Deno.test('mcp_plan_workouts hides a completing run through the one hidden-source rule', async () => {
  const sql = await Deno.readTextFile(new URL('../../migrations/20280301100000_mcp_plan_reads.sql', import.meta.url));
  const body = sql.slice(sql.indexOf('create or replace function public.mcp_plan_workouts('));
  assert(body.includes('not private.mcp_source_hidden(r.source)'), 'mcp_plan_workouts no longer asks private.mcp_source_hidden');
  assert(!/source\s+not\s+in\s*\(/.test(body), 'mcp_plan_workouts keeps its own list of hidden sources');
  const rule = await Deno.readTextFile(new URL('../../migrations/20280302100000_mcp_run_reads.sql', import.meta.url));
  const list = rule.match(/p_source in \(([^)]*)\)/)?.[1].split(',').map((s) => s.trim().replaceAll("'", ''));
  assertEquals(list?.sort(), [...EXCLUDED_RUN_SOURCES].sort());
});

const record = (over: Partial<PersonalRecordRow>): PersonalRecordRow => ({
  distance: '5k',
  best_time_s: 1500,
  achieved_at: '2026-10-03T03:00:00Z',
  entered_by_hand: false,
  faster_hidden: false,
  ...over,
});

Deno.test('a record whose every run is left out keeps its distance, with no time, and says so', () => {
  const [slower, gone] = summarizePersonalRecords([
    record({ faster_hidden: true, entered_by_hand: true }),
    record({ distance: '10k', best_time_s: null, achieved_at: null, faster_hidden: true }),
  ], 'America/New_York');
  assertEquals(slower, {
    distance: '5k', distance_km: 5, best_time_s: 1500, achieved_at: '2026-10-03T03:00:00Z', local_date: '2026-10-02',
    entered_by_hand: true, faster_time_hidden: true,
  });
  assertEquals(gone, {
    distance: '10k', distance_km: 10, best_time_s: null, achieved_at: null, local_date: null,
    entered_by_hand: false, faster_time_hidden: true,
  });
});

Deno.test('a week\'s climb is null when no activity has one, the known sum with a count when some lack it, 0 when empty', () => {
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'monday' as const, timeZone: 'UTC', timeZoneKnown: true };
  const rows = [
    run('2026-12-15T12:00:00Z', { elevation_gain_m: 120 }),
    run('2026-12-16T12:00:00Z', { elevation_gain_m: null }),
    run('2026-12-08T12:00:00Z', { elevation_gain_m: null }),
  ];
  assertEquals(weeklyTotals(rows, ctx, 3).map((w) => [w.elevation_gain_m, w.activities_without_elevation]), [[120, 1], [null, 1], [0, 0]]);
  // A measured flat run is a real 0.
  assertEquals(weeklyTotals([run('2026-12-15T12:00:00Z', { elevation_gain_m: 0 })], ctx, 1)[0].elevation_gain_m, 0);
});

Deno.test('hidden activities and workouts ticked by hand sit in their week, outside the totals', () => {
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'sunday' as const, timeZone: 'UTC', timeZoneKnown: true };
  const weeks = weeklyTotals(
    [run('2026-12-15T12:00:00Z')],
    ctx,
    2,
    [{ week_start: '2026-12-06', hidden_count: 2 }],
    [
      { scheduled_date: '2026-12-13', kind: 'easy', target_distance_m: 6000 },
      { scheduled_date: '2026-12-14', kind: 'walk_run', target_distance_m: 3000 },
      { scheduled_date: '2026-12-15', kind: 'easy', target_distance_m: null },
      // Ticked ahead of its day: not activity yet.
      { scheduled_date: '2026-12-19', kind: 'long', target_distance_m: 20000 },
    ],
  );
  assertEquals(weeks.map((w) => [w.week_start, w.activity_count, w.distance_km, w.hidden_activity_count]), [
    ['2026-12-13', 1, 5, 0],
    ['2026-12-06', 0, 0, 2],
  ]);
  assertEquals(weeks.map((w) => w.marked_done), [{ count: 3, planned_distance_km: 6 }, { count: 0, planned_distance_km: 0 }]);
});

// markedDoneTally cannot be imported: its module pulls in browser storage.
Deno.test('marked_done and web markedDoneTally apply the same rules', async () => {
  const web = await Deno.readTextFile(new URL('../../../../web/src/lib/training/goals.ts', import.meta.url));
  const body = web.slice(web.indexOf('export function markedDoneTally('));
  const fn = body.slice(0, body.indexOf('\n}'));
  for (const rule of [
    'if (!(w.manually_completed === true && w.completed_run_id == null)) continue;',
    'if (w.scheduled_date < first || w.scheduled_date > last) continue;',
    "if (w.kind !== 'walk_run') distanceM += w.target_distance_m ?? 0;",
  ]) assert(fn.includes(rule), rule);
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'monday' as const, timeZone: 'UTC', timeZoneKnown: true };
  const tally = (scheduled_date: string, kind: string) =>
    weeklyTotals([], ctx, 1, [], [{ scheduled_date, kind, target_distance_m: 5000 }])[0].marked_done;
  assertEquals(tally('2026-12-18', 'easy'), { count: 1, planned_distance_km: 5 });
  assertEquals(tally('2026-12-18', 'walk_run'), { count: 1, planned_distance_km: 0 });
  assertEquals(tally('2026-12-13', 'easy').count, 0);
  assertEquals(tally('2026-12-19', 'easy').count, 0);
});

Deno.test('personal records list shortest bracket first; an unknown bracket lists last without a distance', () => {
  const out = summarizePersonalRecords([
    record({ distance: 'marathon', best_time_s: 12600 }),
    record({ distance: '50k', best_time_s: 18000 }),
    record({ distance: '1_mile', best_time_s: 360 }),
  ], 'UTC');
  assertEquals(out.map((r) => [r.distance, r.distance_km, r.best_time_s]), [
    ['1_mile', 1.609, 360],
    ['marathon', 42.195, 12600],
    ['50k', null, 18000],
  ]);
  assert(out.every((r) => !('pace_s_per_km' in r)));
});

Deno.test('the record brackets match the web card\'s PR_BRACKET_METRES', async () => {
  const web = await Deno.readTextFile(new URL('../../../../web/src/lib/share/pr_card.ts', import.meta.url));
  const block = web.slice(web.indexOf('export const PR_BRACKET_METRES'));
  const body = block.slice(block.indexOf('{') + 1, block.indexOf('};'));
  const parsed = Object.fromEntries(
    [...body.matchAll(/'?([a-z0-9_]+)'?:\s*([0-9.]+)/g)].map((m) => [m[1], Number(m[2])]),
  );
  assertEquals(PR_BRACKET_METRES, parsed);
});

Deno.test('a repaired 864000 s run adds no time to its week; km rounds like the run summaries', () => {
  const ctx = dayContext({ week_start_day: 'monday', time_zone: 'UTC' }, Date.parse('2026-12-18T12:00:00Z'));
  const one = (over: Partial<RunRow>): RunRow => ({
    id: 'r', started_at: '2026-12-16T07:00:00Z', activity_type: 'run', distance_m: 1005, duration_s: 300,
    elevation_gain_m: null, is_dnf: false, source: 'app', ...over,
  });
  const [week] = weeklyTotals([one({}), one({ id: 'capped', distance_m: 5000, duration_s: 864_000 })], ctx, 1);
  assertEquals([week.activity_count, week.duration_s, week.distance_km], [2, 300, 6.01]);
  const [alone] = weeklyTotals([one({})], ctx, 1);
  assertEquals(alone.distance_km, summarizeRun(one({}), 'UTC', false).distance_km);
});

Deno.test('localDayStart is the first instant of the day in the zone, across a clock change', () => {
  assertEquals(new Date(localDayStart('2026-12-18', 'UTC')).toISOString(), '2026-12-18T00:00:00.000Z');
  assertEquals(new Date(localDayStart('2026-12-18', 'Pacific/Auckland')).toISOString(), '2026-12-17T11:00:00.000Z');
  assertEquals(new Date(localDayStart('2026-12-18', 'Asia/Kolkata')).toISOString(), '2026-12-17T18:30:00.000Z');
  assertEquals(new Date(localDayStart('2026-11-01', 'America/New_York')).toISOString(), '2026-11-01T04:00:00.000Z');
  assertEquals(new Date(localDayStart('2026-11-02', 'America/New_York')).toISOString(), '2026-11-02T05:00:00.000Z');
  // Santiago skips local midnight on 2026-09-06: the day starts at 01:00.
  assertEquals(new Date(localDayStart('2026-09-06', 'America/Santiago')).toISOString(), '2026-09-06T04:00:00.000Z');
});

Deno.test('addDays crosses a year end', () => {
  assertEquals(addDays('2026-12-30', 3), '2027-01-02');
});
