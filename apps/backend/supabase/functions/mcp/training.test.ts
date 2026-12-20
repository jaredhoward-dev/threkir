import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import {
  addDays,
  choosePlan,
  dayContext,
  localDate,
  localDayStart,
  type PersonalRecordRow,
  type PlanRow,
  PR_BRACKET_METRES,
  resolveTimeZone,
  resolveWeekStart,
  summarizePersonalRecords,
  summarizeWorkout,
  weeklyTotals,
  weeklyWindow,
  weekStartDate,
} from './training.ts';
import { type RunRow, summarizeRun } from './lib.ts';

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
  assertEquals(ctx, { todayIso: '2026-12-19', weekStartDay: 'sunday', timeZone: 'Pacific/Auckland' });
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
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'monday' as const, timeZone: 'America/New_York' };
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

const plan = (id: string, start_date: string, end_date: string): PlanRow => ({
  id,
  name: id,
  goal_event: 'distance_10k',
  goal_distance_m: 10000,
  goal_time_seconds: null,
  start_date,
  end_date,
  days_per_week: 4,
  trimmed_at: null,
});

Deno.test('choosePlan: the covering plan and the one queued after it; else the next to start', () => {
  const a = plan('a', '2026-11-01', '2026-12-31');
  const b = plan('b', '2027-01-04', '2027-03-01');
  assertEquals(choosePlan([b, a], '2026-12-18'), { plan: a, next: b });
  assertEquals(choosePlan([b], '2026-12-18'), { plan: b, next: null });
  assertEquals(choosePlan([], '2026-12-18'), { plan: null, next: null });
});

Deno.test('summarizeWorkout reports done, skipped and rest days', () => {
  const base = {
    id: 'w',
    plan_id: 'p',
    week_index: 0,
    phase: 'base',
    scheduled_date: '2026-12-18',
    kind: 'easy',
    target_distance_m: null,
    target_duration_seconds: 1800,
    target_pace_sec_per_km: null,
    pace_zone: null,
    race_name: null,
    race_priority: null,
    completed_at: null,
    skipped_at: null,
  };
  assertEquals(summarizeWorkout({ ...base, completed_at: '2026-12-18T07:00:00Z', skipped_at: 'x' }, []).status, 'done');
  assertEquals(summarizeWorkout({ ...base, skipped_at: '2026-12-18T07:00:00Z' }, []).status, 'skipped');
  assertEquals(summarizeWorkout({ ...base, kind: 'rest' }, []).status, 'rest');
  assertEquals(summarizeWorkout(base, []).week, 1);
  assertEquals([summarizeWorkout(base, []).plan_id, summarizeWorkout(base, []).plan_name], ['p', null]);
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
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'monday' as const, timeZone: 'UTC' };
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
  const ctx = { todayIso: '2026-12-18', weekStartDay: 'sunday' as const, timeZone: 'UTC' };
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
Deno.test('web markedDoneTally still applies the rules marked_done copies', async () => {
  const web = await Deno.readTextFile(new URL('../../../../web/src/lib/training/goals.ts', import.meta.url));
  const body = web.slice(web.indexOf('export function markedDoneTally('));
  const fn = body.slice(0, body.indexOf('\n}'));
  for (const rule of [
    'if (!(w.manually_completed === true && w.completed_run_id == null)) continue;',
    'if (w.scheduled_date < first || w.scheduled_date > last) continue;',
    "if (w.kind !== 'walk_run') distanceM += w.target_distance_m ?? 0;",
  ]) assert(fn.includes(rule), rule);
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
