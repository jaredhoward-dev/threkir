/// What an alert's words do to a trail a course walks, on text NPS really
/// published:
///
///   * fixtures/nps_alerts_2026-11-10.json: the NPS Data API answer for shen,
///     blri, prwi and grfa, unedited;
///   * fixtures/nps_site_alerts_2026-12-23.json: every alert nps.gov was
///     showing on 2026-12-23 for the 42 park codes of the catalogue that had an
///     alert file, from the file each park's own pages load
///     (https://www.nps.gov/<code>/park-alerts-<code>.json, no key), cut to the
///     fields the Data API has and wrapped in its envelope;
///   * fixtures/nps_page_notices_2026-12-23.json: paragraphs of parks'
///     conditions pages, each with its URL and the day it was read;
///   * fixtures/nps_live_courses_2026-12-23.json: every live course of an NPS
///     park as the catalogue had it that day, with its `trail_names`.
///
/// The cases marked synthetic are written here for wording those lack.
/// No network. Run with `cd apps/backend && deno test --allow-read
/// supabase/functions/park-closures-sweep/trails.test.ts`.

import { assert, assertEquals } from 'https://deno.land/std@0.224.0/assert/mod.ts';
import { flagsForPark, matchAlert, type NpsAlert, parseAlertsPage, type SweepCourse } from './lib.ts';
import { EVIDENCE_MAX, matchTrails, sentences, trailPhrases } from './trails.ts';

const fixture = (name: string) => JSON.parse(Deno.readTextFileSync(new URL(`./fixtures/${name}.json`, import.meta.url)));
const alertsOf = (name: string): NpsAlert[] => parseAlertsPage(fixture(name))!.alerts;
/// Read inside each test, never at load: the vacuity check empties lib.ts, and a
/// throw here would leave every case in the file unmeasured.
const november = () => alertsOf('nps_alerts_2026-11-10');
const december = () => alertsOf('nps_site_alerts_2026-12-23');
const NOTICES: Array<{ url: string; text: string }> = fixture('nps_page_notices_2026-12-23');
const COURSES: Record<string, SweepCourse[]> = fixture('nps_live_courses_2026-12-23');

type Outcome = 'closed' | 'unclear' | 'none';
const outcome = (title: string, description: string, trail: string): Outcome => {
  const hit = matchTrails(title, description, [trail]);
  return hit === null ? 'none' : hit.unclear ? 'unclear' : 'closed';
};

/// Each trail the alert names, read by hand from its text.
function assertReadings(find: (key: string) => [string, string], table: Array<[string, Record<string, Outcome>]>) {
  const wrong: string[] = [];
  for (const [key, trails] of table) {
    const [title, description] = find(key);
    for (const [trail, want] of Object.entries(trails)) {
      const got = outcome(title, description, trail);
      if (got !== want) wrong.push(`${key} / ${trail}: ${got}, read by hand as ${want}`);
    }
  }
  assertEquals(wrong, []);
}

Deno.test('real alerts: each trail they name reads as a person reads it', () => {
  const find = (alerts: NpsAlert[]) => (key: string): [string, string] => {
    const [code, title] = key.split(' | ');
    const found = alerts.filter((a) => a.parkCode === code && a.title.startsWith(title));
    assertEquals(found.length, 1, key);
    return [found[0].title, found[0].description];
  };
  assertReadings(find(november()), [
    ['shen | Active Closure', { 'Appalachian Trail': 'none' }],
    ['prwi | Parking Lot E Closed', { 'Quantico Cascades Trail': 'none', 'Mary Byrd Branch Trail': 'none' }],
    ['shen | Prescribed Fire', { 'Rapidan Road': 'closed' }],
  ]);
  assertReadings(find(december()), [
    ['acad | Eastern Section of Beech', {
      'Beech Mountain Loop Trail': 'unclear',
      'Beech South Ridge Trail': 'none',
      'Beech West Ridge Trail': 'none',
    }],
    ['brca | Trail Closure Due', { 'Bryce Connector Trail': 'closed', 'Peekaboo Loop Trail': 'none' }],
    ['cong | Backcountry Trail Conditions', { 'Oakridge Trail': 'none', 'Kingsnake Trail': 'none' }],
    ['cuva | Current East Rim', { 'East Rim Trail': 'closed' }],
    ['cuva | Towpath Trail between', { 'Towpath Trail': 'unclear' }],
    ['grca | INNER CANYON TRAIL', { 'North Kaibab Trail': 'closed', 'Bright Angel Trail': 'none' }],
    ['grca | INNER CANYON WATER', { 'Bright Angel Trail': 'none' }],
    ['gwmp | Detour along', { 'Mount Vernon Trail': 'unclear' }],
    ['indu | Closure - Hobart', { 'Hobart Woodland Trail': 'closed', 'Oak Savannah Trail': 'none' }],
    ['indu | Closure - Heron', { 'Heron Rookery Trail': 'closed' }],
    ['indu | Partial Trail Closure - Dunewood', { 'Dunewood Trace': 'unclear' }],
    ['indu | Partial Closure - Upland', { 'Upland Trail': 'unclear' }],
    ['indu | Partial Trail Closure at Portage', { 'Portage Lakefront and Riverwalk Trail': 'unclear' }],
    ['jotr | Oasis of Mara', { 'Oasis of Mara Trail': 'unclear' }],
    ['jotr | Skull Rock', { 'Skull Rock Nature Trail': 'unclear', 'Skull Rock Trail': 'unclear' }],
    ['jotr | Barker Dam', { 'Barker Dam Trail': 'unclear', 'Barker Dam Connector Trail': 'none' }],
    ['mora | WILDFIRE CLOSURES', { 'Wonderland Trail': 'unclear' }],
    ['mora | Skyline Trail in Winter', { 'Skyline Trail': 'none' }],
    ['neri | Church Loop', { 'Church Loop Trail': 'closed' }],
    ['neri | Rend Trail', { 'Rend Trail': 'closed' }],
    ['rich | TRAIL CLSOURE', { 'Gaines Mill Extension Trail': 'closed', 'Gaines Mill Trail': 'none' }],
    ['rocr | Part of Fort Totten', { 'Metropolitan Branch Trail': 'none' }],
    ['sagu | Vehicle Break-Ins', { 'King Canyon Trail': 'none' }],
    ['seki | Some Trails Closed', { 'General Grant Trail': 'none' }],
    ['shen | Appalachian Trail Closure', { 'Appalachian Trail': 'unclear' }],
    ['thro | Prescribed Burns', { 'Maah Day Hey Trail': 'unclear' }],
    ['voya | Partial Trail Closure', { 'Echo Bay Trail': 'unclear' }],
    ['wica | Centennial Trailhead', { 'Centennial Trail': 'none' }],
  ]);
});

Deno.test('real page notices: each trail they name reads as a person reads it', () => {
  const find = (start: string): [string, string] => {
    const found = NOTICES.filter((n) => n.text.startsWith(start));
    assertEquals(found.length, 1, start);
    return ['Trail conditions', found[0].text];
  };
  assertReadings(find, [
    ['Laurel Falls Trail', {
      'Laurel Falls Trail': 'unclear',
      'Sugarlands Mountain Trail': 'unclear',
      'Huskey Gap Trail': 'none',
      'Little Greenbrier Trail': 'none',
      'Cove Mountain Trail': 'none',
    }],
    ['Bullhead Trail', { 'Bullhead Trail': 'closed' }],
    ['Hikers should use extra caution. No', { 'Gunter Fork Trail': 'closed', 'Appalachian Trail': 'none' }],
    ['The 0.8-mile section', { 'Caldwell Fork Trail': 'none', 'Boogerman Trail': 'none' }],
    ['Hikers should use extra caution. From Double', { 'Caldwell Fork Trail': 'none' }],
    ['Stairs under construction', { 'James Irvine Trail': 'none', 'Fern Canyon Loop Trail': 'none' }],
    ['Miners Ridge Trail', { 'Miners Ridge Trail': 'unclear', 'Clintonia Trail': 'none' }],
    ['Mill Creek Horse Trail', { 'Mill Creek Horse Trail': 'none' }],
    ['Partial Closure: As of', { '44 Creek Loop Trail': 'unclear', 'Creek Loop Trail': 'none' }],
    ['Spruce Railroad Trail', { 'Spruce Railroad Trail': 'none' }],
    ['The Staircase road', { 'Staircase Rapids Loop': 'none' }],
    ['Eagle Lakes Trail', { 'Eagle Lakes Trail': 'none' }],
    ['Trails in the Staircase', { 'Wagonwheel Lake Trail': 'closed', 'Flapjack Lakes Trail': 'closed' }],
    ['The Mist Trail', { 'Mist Trail': 'unclear', 'John Muir Trail': 'unclear', 'Panorama Trail': 'none' }],
    ['The Four Mile Trail', { 'Four Mile Trail': 'unclear' }],
    ['The trail over El Capitan', { 'Valley Loop Trail': 'unclear' }],
    ['The East Rim Trail', { 'East Rim Trail': 'unclear' }],
    ['Parking lot at Grove', { 'Eastside Trail': 'none' }],
    ['The Wonderland Trail', { 'Wonderland Trail': 'unclear' }],
  ]);
});

/// Before the trail match the sweep flagged none of these courses for these
/// alerts; every flag below was read by hand against its alert.
Deno.test('real alerts against the live courses: every flag names a walked trail in a closure, and none claims the course is shut', () => {
  const flags = (alerts: NpsAlert[]) =>
    alerts.flatMap((a) =>
      flagsForPark([a], COURSES[a.parkCode] ?? [])
        .filter((f) => f.match !== 'park_wide')
        .map((f) => `${f.match} | ${f.matched_trail} | ${f.course_id}`)
    );
  assertEquals(flags(november()), [], 'a camping closure and a trail still open flag nothing');
  assertEquals(flags(december()), [
    'trail_unclear | Snake Creek Road | great-basin-snake-creek-5k',
    'trail_unclear | Snake Creek Road | great-basin-snake-creek-10k',
    'trail_unclear | Mount Vernon Trail | mvt-roosevelt-island-10k',
    'trail_unclear | Mount Vernon Trail | mvt-belle-haven-5k',
    'trail_unclear | Wonderland Trail | mount-rainier-sunrise-5k',
    'trail_unclear | Wonderland Trail | mount-rainier-sunrise-10k',
    'trail_unclear | Appalachian Trail | shenandoah-big-meadows-marathon',
    'trail_unclear | Appalachian Trail | shenandoah-elkwallow-half',
    'trail_unclear | Appalachian Trail | shenandoah-loft-mountain-5k',
    'trail_unclear | Appalachian Trail | shenandoah-loft-mountain-10k',
    'trail_unclear | Appalachian Trail | shenandoah-loft-mountain-half',
    'trail_unclear | Appalachian Trail | shenandoah-loft-mountain-marathon',
  ]);
});

Deno.test('a flag carries the trail and the words that matched, and the other kinds carry neither', () => {
  const at = december().find((a) => a.title === 'Appalachian Trail Closure')!;
  const course = { id: 'c', name: 'Elkwallow Half', trail_names: ['Loop Trail', 'Appalachian Trail'] };
  const [flag] = flagsForPark([at], [course]);
  assertEquals([flag.match, flag.matched_trail], ['trail_unclear', 'Appalachian Trail']);
  assertEquals(
    flag.matched_text,
    'Due to an active wildfire, The Appalachian Trail is closed between Beagle Gap (MP 99.5) and Sawmill Run Overlook (MP 95.3).',
  );
  const [named] = flagsForPark([at], [{ ...course, name: 'Appalachian Trail' }]);
  assertEquals([named.match, named.matched_trail, named.matched_text], ['named', null, null]);
});

Deno.test('a generic name never matches alone', () => {
  for (const name of ['Loop Trail', 'Main Trail', 'Nature Trail', 'Orange Trail', 'Red Unpaved Trail', 'Bike Path', 'Forest Service Road 808', 'Yellow', '5k Trail']) {
    assertEquals(trailPhrases(name), null, name);
  }
  assertEquals(outcome('Loop Trail Closed', 'The Loop Trail and the Main Trail are closed.', 'Loop Trail'), 'none');
  assertEquals(matchTrails('Laurel Falls Trail Closed', '', []), null);
});

Deno.test('synthetic: a name inside a longer one is not that trail', () => {
  assertEquals(outcome('Closure', 'The Blue Ridge Trail is closed.', 'Ridge Trail'), 'none');
  assertEquals(outcome('Closure', 'The Ridge Trail is closed.', 'Ridge Trail'), 'closed');
  assertEquals(outcome('Temporary River Trail Closure', '', 'River Trail'), 'closed');
  assertEquals(outcome('Closure', 'The river trail along the water is closed.', 'River Trail'), 'none');
  assertEquals(outcome('Closure', 'The Upper Dogwood Trail is closed.', 'Dogwood Trail'), 'unclear');
  assertEquals(outcome('Closure', 'The Fox Hollow Trail Extension is closed.', 'Fox Hollow Trail'), 'unclear');
  assertEquals(outcome('Closure', 'The Fox Hollow Trail parking lot is closed.', 'Fox Hollow Trail'), 'none');
});

Deno.test('synthetic: the way round, a trail still open and a landmark are not closed', () => {
  const s = (text: string, trail: string) => outcome('Trail Closure', text, trail);
  assertEquals(s('Whiteoak Canyon Trail is closed; use the Cedar Run Trail instead.', 'Cedar Run Trail'), 'none');
  assertEquals(s('Whiteoak Canyon Trail is closed; use the Cedar Run Trail instead.', 'Whiteoak Canyon Trail'), 'closed');
  assertEquals(s('Hikers can use the Cedar Run Trail or the Limberlost Trail to go around.', 'Limberlost Trail'), 'none');
  assertEquals(s('Whiteoak Canyon Trail is closed, with a detour onto the Cedar Run Trail.', 'Cedar Run Trail'), 'none');
  assertEquals(s('Fox Hollow Trail is closed but Snead Farm Trail remains open.', 'Snead Farm Trail'), 'none');
  assertEquals(s('Fox Hollow Trail is closed but Snead Farm Trail remains open.', 'Fox Hollow Trail'), 'closed');
  assertEquals(s('Dickey Ridge Trail is closed and the Fox Hollow Trail is open.', 'Fox Hollow Trail'), 'none');
  assertEquals(s('Dickey Ridge Trail is closed and the Fox Hollow Trail is open.', 'Dickey Ridge Trail'), 'closed');
  assertEquals(s('Fox Hollow Trail and Snead Farm Trail are closed.', 'Fox Hollow Trail'), 'closed');
  assertEquals(s('The bridge near the Fox Hollow Trail is closed.', 'Fox Hollow Trail'), 'none');
  assertEquals(s('Skyline Drive is closed at the Fox Hollow Trail.', 'Fox Hollow Trail'), 'none');
  assertEquals(s('The bridge on the Fox Hollow Trail is closed.', 'Fox Hollow Trail'), 'unclear');
  assertEquals(s('Fox Hollow Trail has reopened.', 'Fox Hollow Trail'), 'none');
  assertEquals(s('Do not use the Fox Hollow Trail.', 'Fox Hollow Trail'), 'closed');
  assertEquals(s('Fox Hollow Trail is closed and will reopen in May.', 'Fox Hollow Trail'), 'closed');
  assertEquals(s('Fox Hollow Trail is closed to bicycles.', 'Fox Hollow Trail'), 'none');
  assertEquals(s('Fox Hollow Trail is closed to all vehicle and pedestrian traffic.', 'Fox Hollow Trail'), 'closed');
});

Deno.test('synthetic: a section, a chance of a closure, a hazard and a road are unclear; a date range is not a section', () => {
  const s = (text: string, trail = 'Fox Hollow Trail') => outcome('Notice', text, trail);
  assertEquals(s('Fox Hollow Trail is closed between the ranger station and Snead Farm.'), 'unclear');
  assertEquals(s('Fox Hollow Trail is closed from May 4 to June 1.'), 'closed');
  assertEquals(s('Fox Hollow Trail is closed between March 1 and July 31.'), 'closed');
  assertEquals(s('Fox Hollow Trail is closed from 6 a.m. Tuesday until 6 p.m. Thursday.'), 'closed');
  assertEquals(s('Fox Hollow Trail may close without notice.'), 'unclear');
  assertEquals(s('Fox Hollow Trail is washed out in two places.'), 'unclear');
  assertEquals(s('Boston Mill Road is closed for paving.', 'Boston Mill Road'), 'unclear');
  assertEquals(s('Boston Mill Road is closed to vehicles and pedestrians.', 'Boston Mill Road'), 'closed');
});

Deno.test('synthetic: a list that shares one plural names each trail in it', () => {
  const s = (trail: string) => outcome('Trail Closures', 'The Dickey Ridge, Fox Hollow, and Snead Farm Trails are closed.', trail);
  assertEquals(['Dickey Ridge Trail', 'Fox Hollow Trail', 'Snead Farm Trail'].map(s), ['closed', 'closed', 'closed']);
  assertEquals(s('Compton Peak Trail'), 'none');
});

Deno.test('synthetic: a list under a lead-in, and a headline that is only a name, carry the closure', () => {
  const list = '<p>The following trails are closed:</p><ul><li>Fox Hollow Trail</li><li>Snead Farm Trail</li></ul><p>Cedar Run Trail has fine views.</p>';
  assertEquals(outcome('Current conditions', list, 'Fox Hollow Trail'), 'closed');
  assertEquals(outcome('Current conditions', list, 'Snead Farm Trail'), 'closed');
  assertEquals(outcome('Current conditions', list, 'Cedar Run Trail'), 'none');
  assertEquals(outcome('Trail closures', 'The following trails are open:\nFox Hollow Trail', 'Fox Hollow Trail'), 'none');
  for (const text of ['Trail is closed until further notice.', 'Trail closed due to storm damage.', 'Storm damage. The trail is closed.']) {
    assertEquals(outcome('Fox Hollow Trail', text, 'Fox Hollow Trail'), 'closed', text);
  }
  assertEquals(
    outcome('Fox Hollow Trail', 'Trees are down on the Snead Farm Trail. The trail is closed.', 'Fox Hollow Trail'),
    'none',
  );
});

Deno.test('synthetic: Mt and Mount, St and Saint are one word; a street is not a saint', () => {
  assertEquals(outcome('Mt. Sterling Trail closed', '', 'Mount Sterling Trail'), 'closed');
  assertEquals(outcome('Mount Sterling Trail closed', '', 'Mt Sterling Trail'), 'closed');
  assertEquals(outcome('Saint Mary Falls Trail closed', '', 'St. Mary Falls Trail'), 'closed');
  assertEquals(trailPhrases('Main St'), null);
});

Deno.test('synthetic: a closure that is over, or of the parking, is not a closure of the trail', () => {
  const name = 'Fox Hollow Trail';
  for (const text of [
    'The Fox Hollow Trail is no longer closed.',
    'The Fox Hollow Trail is not closed.',
    'The Fox Hollow Trail closure has been lifted.',
    'The Fox Hollow Trail was closed last week but has reopened.',
    'Parking for the Fox Hollow Trail is closed.',
  ]) assertEquals(outcome('Trail update', text, name), 'none', text);
  for (const text of [
    'The Fox Hollow Trail is closed until the closure is lifted.',
    'The Fox Hollow Trail is closed but the parking lot is open.',
    'The Fox Hollow Trail is not open.',
  ]) assert(outcome('Trail update', text, name) !== 'none', text);
});

Deno.test('synthetic: an Information alert flags a walked trail only when it closes it', () => {
  const alert = (description: string): NpsAlert => ({
    id: 'S', parkCode: 'shen', title: 'Trail news', description, category: 'Information', url: null,
  });
  const courses = [{ id: 'c', name: 'Dickey Ridge Loop', trail_names: ['Fox Hollow Trail'] }];
  assertEquals(matchAlert(alert('The Fox Hollow Trail has new signs. The visitor center is closed.'), courses), []);
  assertEquals(matchAlert(alert('The Fox Hollow Trail is closed.'), courses).map((m) => m.match), ['trail']);
});

Deno.test('synthetic: a park-wide closure outranks an unclear trail, and a trail closed outright outranks it', () => {
  const alert = (description: string): NpsAlert => ({
    id: 'S', parkCode: 'shen', title: 'Storm', description, category: 'Park Closure', url: null,
  });
  const courses = [{ id: 'c', name: 'Dickey Ridge Loop', trail_names: ['Fox Hollow Trail'] }];
  const kinds = (text: string) => matchAlert(alert(text), courses).map((m) => m.match);
  assertEquals(kinds('All trails are closed. A section of the Fox Hollow Trail is closed until spring.'), ['park_wide']);
  assertEquals(kinds('All trails are closed. The Fox Hollow Trail is closed until spring.'), ['trail']);
});

Deno.test('the evidence is one sentence, cut to the column with the name still in it', () => {
  const long = `${'Because of the storm, '.repeat(20)}the Fox Hollow Trail is closed ${'and crews are at work '.repeat(20)}`;
  const hit = matchTrails('Notice', long, ['Fox Hollow Trail'])!;
  assert(hit.text.length <= EVIDENCE_MAX && hit.text.includes('Fox Hollow Trail is closed'));
  assertEquals(sentences('T', 'On Nov. 6 the Mt. Vernon Trail closed at 5 p.m. Friday.<br>Second&nbsp;line; third.'), [
    'T', 'On Nov. 6 the Mt. Vernon Trail closed at 5 p.m. Friday.', 'Second line', 'third.',
  ]);
});

/// The share of live courses the trail match can reach at all.
Deno.test('almost every live course walks a trail with a name specific enough to match', () => {
  const live = Object.values(COURSES).flat();
  const usable = live.filter((c) => c.trail_names.some((n) => (trailPhrases(n)?.phrases.length ?? 0) > 0));
  assertEquals([usable.length, live.length], [133, 136]);
});
