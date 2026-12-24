/// Which flags close a course with nobody reading the alert (./close.ts,
/// decisions § 3268), against every recorded NPS alert (./fixtures) and a few
/// written ones for the case the recorded answers never hold: one that passes.
/// No network.
///
/// Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/park-closures-sweep/close.test.ts`.

import { assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { closesFor, closeVerdict, type CloseVerdict, givesDate, lastDatedDay } from './close.ts';
import { type CourseFlag, flagsForPark, type NpsAlert, parseAlertsPage, type SweepCourse } from './lib.ts';

const fixture = (name: string) => JSON.parse(Deno.readTextFileSync(new URL(`./fixtures/${name}.json`, import.meta.url)));
const alertsOf = (name: string): NpsAlert[] => parseAlertsPage(fixture(name))!.alerts;
const november = () => alertsOf('nps_alerts_2026-11-10');
const december = () => alertsOf('nps_site_alerts_2026-12-23');
const COURSES: Record<string, SweepCourse[]> = fixture('nps_live_courses_2026-12-23');

/// The flag a real alert raises on a course that walks the given trail.
function real(alerts: NpsAlert[], code: string, title: string, trail: string): CourseFlag {
  const found = alerts.filter((a) => a.parkCode === code && a.title.startsWith(title));
  assertEquals(found.length, 1, `${code} | ${title}`);
  const flags = flagsForPark(found, [{ id: 'course', name: 'A park, 5 km', trail_names: [trail] }]);
  assertEquals(flags.length, 1, `${code} | ${title}`);
  return flags[0];
}

const written = (title: string, description = '', category = 'Park Closure', trail = 'Limberlost Trail'): CourseFlag[] =>
  flagsForPark(
    [{ id: 'W', parkCode: 'shen', title, description, category, url: null }],
    [{ id: 'course', name: 'Shenandoah National Park, Limberlost 5 km', trail_names: [trail] }],
  );
/// The day the December answers were recorded and the written alerts are read on.
const TODAY = '2026-12-24';
const verdicts = (flags: CourseFlag[], today = TODAY): CloseVerdict[] => flags.map((f) => closeVerdict(f, today));

Deno.test('real alerts against the live courses: every flag stays in the review queue', () => {
  let flags = 0;
  for (const alerts of [november(), december()]) {
    for (const [code, courses] of Object.entries(COURSES)) {
      const own = flagsForPark(alerts.filter((a) => a.parkCode === code), courses);
      flags += own.length;
      assertEquals(closesFor(own, TODAY), [], code);
    }
  }
  assertEquals(flags, 36);
});

Deno.test('real alerts that close a walked trail outright: each still fails one test, read by hand', () => {
  const dec = december();
  const got = [
    ['shen | Prescribed Fire', closeVerdict(real(november(), 'shen', 'Prescribed Fire', 'Rapidan Road'), TODAY)],
    ['brca | Trail Closure Due', closeVerdict(real(dec, 'brca', 'Trail Closure Due', 'Bryce Connector Trail'), TODAY)],
    ['cuva | Current East Rim', closeVerdict(real(dec, 'cuva', 'Current East Rim', 'East Rim Trail'), TODAY)],
    ['grca | INNER CANYON TRAIL', closeVerdict(real(dec, 'grca', 'INNER CANYON TRAIL', 'North Kaibab Trail'), TODAY)],
    ['indu | Closure - Hobart', closeVerdict(real(dec, 'indu', 'Closure - Hobart', 'Hobart Woodland Trail'), TODAY)],
    ['indu | Closure - Heron', closeVerdict(real(dec, 'indu', 'Closure - Heron', 'Heron Rookery Trail'), TODAY)],
    ['neri | Church Loop', closeVerdict(real(dec, 'neri', 'Church Loop', 'Church Loop Trail'), TODAY)],
    ['neri | Rend Trail', closeVerdict(real(dec, 'neri', 'Rend Trail', 'Rend Trail'), TODAY)],
    ['rich | TRAIL CLSOURE', closeVerdict(real(dec, 'rich', 'TRAIL CLSOURE', 'Gaines Mill Extension Trail'), TODAY)],
  ];
  assertEquals(got, [
    // A Caution, and a closure that had not begun.
    ['shen | Prescribed Fire', 'category'],
    // "closed until further notice": no date.
    ['brca | Trail Closure Due', 'no_date'],
    ['cuva | Current East Rim', 'category'],
    // Its one date is about delays on another trail, in another sentence.
    ['grca | INNER CANYON TRAIL', 'no_date'],
    ['indu | Closure - Hobart', 'no_date'],
    ['indu | Closure - Heron', 'no_date'],
    ['neri | Church Loop', 'category'],
    // Dated, and filed as Information.
    ['neri | Rend Trail', 'category'],
    ['rich | TRAIL CLSOURE', 'category'],
  ]);
});

Deno.test('real alerts that close part of a trail never pass the first test', () => {
  const dec = december();
  for (const [code, title, trail] of [
    ['acad', 'Eastern Section of Beech', 'Beech Mountain Loop Trail'],
    ['cuva', 'Towpath Trail between', 'Towpath Trail'],
    ['shen', 'Appalachian Trail Closure', 'Appalachian Trail'],
    ['voya', 'Partial Trail Closure', 'Echo Bay Trail'],
  ]) {
    const flag = real(dec, code, title, trail);
    assertEquals([flag.match, closeVerdict(flag, TODAY)], ['trail_unclear', 'match'], `${code} | ${title}`);
  }
});

Deno.test('the real Rend Trail alert would close its course had the park filed it as a closure', () => {
  const flag = real(december(), 'neri', 'Rend Trail', 'Rend Trail');
  assertEquals(closeVerdict({ ...flag, category: 'Park Closure' }, TODAY), 'close');
  assertEquals(closeVerdict({ ...flag, category: ' park closure ' }, TODAY), 'close');
});

Deno.test('written: a whole trail, a closure, a date and the present tense close the course', () => {
  assertEquals(verdicts(written('Limberlost Trail closed through March 14, 2027')), ['close']);
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail is closed until 1/15/2027 for bridge repairs.')), ['close']);
  assertEquals(verdicts(written('Trail closure', 'As of 3 November the Limberlost Trail is closed.')), ['close']);
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail will remain closed until December 15.')), ['close']);
});

Deno.test('written: each thing that leaves the alert to a person', () => {
  const dated = 'The Limberlost Trail is closed until March 14, 2027.';
  assertEquals(verdicts(written('Trail closure', dated, 'Caution')), ['category']);
  assertEquals(verdicts(written('Trail closure', dated, 'Danger')), ['category']);
  assertEquals(verdicts(written('Trail closure', dated, 'Information')), ['category']);
  assertEquals(verdicts(written('Trail closure', dated, '')), ['category']);
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail is closed until further notice.')), ['no_date']);
  assertEquals(
    verdicts(written('Trail closure', 'The Limberlost Trail is closed. Fees rise on March 14, 2027.')),
    ['no_date'],
    'a date in another sentence is not the closure\'s',
  );
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail is closed from 8 am to 5 pm.')), ['no_date']);
  assertEquals(
    verdicts(written('Limberlost Trail closed', 'The Limberlost Trail will remain closed until December 15.')),
    ['no_date'],
    'the date has to be where the alert first closes the trail, here the title',
  );
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail will be closed March 14 for paving.')), ['not_started']);
  assertEquals(verdicts(written('Trail closure', 'Starting March 14, the Limberlost Trail is closed.')), ['not_started']);
  assertEquals(verdicts(written('Scheduled closure', 'The Limberlost Trail is closed until March 14, 2027.')), ['not_started']);
  assertEquals(
    verdicts(written('Trail closure', 'A section of the Limberlost Trail is closed until March 14, 2027.')),
    ['match'],
  );
  assertEquals(
    verdicts(written('Closure March 14, 2027', 'The park is closed.')),
    ['match'],
    'the whole park is a person\'s call',
  );
  assertEquals(
    verdicts(written('Limberlost 5 km closed until March 14, 2027', '', 'Park Closure', 'Stony Man Trail')),
    [],
  );
});

Deno.test('a course named by the alert, with no trail closed, is not closed for it', () => {
  const flags = flagsForPark(
    [{ id: 'W', parkCode: 'shen', title: 'Big Meadows closed until March 14, 2027', description: '', category: 'Park Closure', url: null }],
    [{ id: 'course', name: 'Big Meadows Loop', trail_names: [] }],
  );
  assertEquals(flags.map((f) => [f.match, closeVerdict(f, TODAY)]), [['named', 'match']]);
});

Deno.test('what counts as a date', () => {
  for (const yes of ['until March 14', 'through Dec. 15', 'JULY 6,2026', 'through December 2027', 'on 3 November', 'the 3rd of May', 'by 12/15/2026', 'until 3/4/27']) {
    assertEquals(givesDate(yes), true, yes);
  }
  for (const no of ['until further notice', 'it may be closed', 'open 6 am-11 pm', 'in the fall', 'mile 14', 'March on', 'May 5 pm', 'closed 24/7', 'until 3/4']) {
    assertEquals(givesDate(no), false, no);
  }
});

Deno.test('one course is closed once, for the first alert that closes it', () => {
  const course = { id: 'course', name: 'Shenandoah National Park, Limberlost 5 km', trail_names: ['Limberlost Trail'] };
  const flags = flagsForPark(
    [
      { id: 'A', parkCode: 'shen', title: 'Trail closure', description: 'The Limberlost Trail is closed until further notice.', category: 'Park Closure', url: null },
      { id: 'B', parkCode: 'shen', title: 'Limberlost Trail closed through March 14, 2027', description: '', category: 'Park Closure', url: null },
      { id: 'C', parkCode: 'shen', title: 'Limberlost Trail closed through April 1, 2027', description: '', category: 'Park Closure', url: null },
    ],
    [course],
  );
  assertEquals(closesFor(flags, TODAY), [{ course_id: 'course', alert_id: 'B' }]);
});

Deno.test('written: a closure still to come is queued wherever the alert says so', () => {
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail closes March 14 for the season.')), ['not_started']);
  assertEquals(verdicts(written('Trail closure', 'The Limberlost Trail will close March 14, 2027.')), ['not_started']);
  assertEquals(verdicts(written('Limberlost Trail closing March 14, 2027')), ['not_started']);
  assertEquals(
    verdicts(written('Limberlost Trail closure March 14', 'The Limberlost Trail is closed for paving. Work is scheduled to begin March 14.')),
    ['not_started'],
    'the word is in a sentence that names no trail',
  );
  assertEquals(
    verdicts(written('Trail closure', 'The Limberlost Trail is closed until March 14, 2027. Paving starts next week.')),
    ['not_started'],
  );
});

Deno.test('written: a closure for part of the day or the week is queued', () => {
  for (const body of [
    'The Limberlost Trail is closed Monday through Friday until March 14, 2027.',
    'The Limberlost Trail is closed nightly from 6 pm until March 14.',
    'The Limberlost Trail is closed until March 14, 2027. It is open on weekends.',
    'The Limberlost Trail is closed daily until March 14, 2027.',
    'The Limberlost Trail is closed overnight until March 14, 2027.',
    'The Limberlost Trail is closed from sunset to sunrise until March 14, 2027.',
    'The Limberlost Trail is closed from dusk until dawn through March 14, 2027.',
    'The Limberlost Trail is closed from 8 a.m. to 4:30 p.m. until March 14, 2027.',
  ]) {
    assertEquals(verdicts(written('Trail closure', body)), ['part_time'], body);
  }
});

Deno.test('written: a closure whose last dated day is behind the sweep is queued', () => {
  const through = (date: string) => written(`Limberlost Trail closed through ${date}`);
  assertEquals(verdicts(through('March 14, 2026')), ['past']);
  assertEquals(verdicts(through('March 14, 2026'), '2026-03-14'), ['close'], 'its last day is still a closed day');
  assertEquals(verdicts(through('March 14, 2026'), '2026-03-15'), ['past']);
  assertEquals(verdicts(through('November 2026')), ['past']);
  assertEquals(verdicts(through('December 2026')), ['close'], 'a month with no day runs to its end');
  assertEquals(verdicts(through('3/14/26')), ['past']);
  assertEquals(verdicts(through('14 March 2026')), ['past']);
  assertEquals(
    verdicts(written('Trail closure', 'The Limberlost Trail is closed from January 6, 2025 until March 14, 2027.')),
    ['close'],
    'a start date behind us is what a standing closure looks like',
  );
  assertEquals(verdicts(through('March 14')), ['close'], 'a date with no year is not guessed at');
});

Deno.test('written: the date has to be in the sentence that closes the trail', () => {
  assertEquals(
    verdicts(written('Conditions update December 20, 2026', 'The Limberlost Trail is closed.')),
    ['no_date'],
    'the title\'s date is the day the alert was written',
  );
  assertEquals(verdicts(written('Limberlost Trail closed through March 14, 2027', 'Use the Stony Man Trail.')), ['close']);
});

Deno.test('the last dated day of a sentence', () => {
  assertEquals(lastDatedDay('from January 6, 2025 until March 14, 2027'), '2027-03-14');
  assertEquals(lastDatedDay('JULY 6,2026'), '2026-07-06');
  assertEquals(lastDatedDay('through December 2027'), '2027-12-31');
  assertEquals(lastDatedDay('the 3rd of May 2026'), '2026-05-03');
  assertEquals(lastDatedDay('by 12/15/2026 or 1/2/27'), '2027-01-02');
  assertEquals(lastDatedDay('until March 14'), null);
});
