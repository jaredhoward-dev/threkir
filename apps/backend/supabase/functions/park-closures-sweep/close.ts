/// Which flags the sweep may close a course for with nobody reading the alert
/// (issue #1647, decisions § 3254). Everything else stays in the review queue
/// at /admin/park-alerts, exactly as before.
///
/// An NPS alert is free text with no date fields (the API gives an id, a
/// title, a description, a category and a link), so the rule reads the words
/// and is strict where they leave room. A flag closes its course only when
/// all of these hold:
///
///   * `trail`: ./trails.ts found a trail the course walks as the thing a
///     sentence closes, whole. A section, a detour, a road or a hazard
///     (`trail_unclear`), the whole park (`park_wide`) and the course's name
///     alone (`named`, which is not tied to the sentence that closes) do not.
///   * the alert's category is `Park Closure`. `Caution`, `Danger` and
///     `Information` are warnings a person has to weigh.
///   * the sentence in which ./trails.ts found the trail closed (the flag's
///     `matched_text`, which is the title when the title is what closes it)
///     gives a calendar date: a month with a day or a year, or a numeric date
///     with its year ("24/7" is not one). A date in the title of an alert
///     whose body closes the trail, or elsewhere in the description, does not
///     count: it is as often about something else.
///   * nothing in the title or the description speaks of a closure still to
///     come ("will be closed", "closes", "closing", "starting", "scheduled").
///   * nothing in them makes it part-time: a weekday, "nightly", "daily",
///     "weekends", an hour ("from 6 pm"), sunrise or dusk.
///   * the last date in that sentence that carries a year is not already
///     past on the day of the sweep.
///
/// A date with no year is not turned into a day: a guessed year would close
/// a course a season early. So the rule never reads a reopening day either;
/// the course reopens when the alert leaves the feed (decisions § 3207).
///
/// Few NPS alerts pass. Of the 217 recorded ones (./fixtures) none does: the
/// whole-trail closures filed as `Park Closure` give no date, and the dated
/// ones are filed as `Information` (./close.test.ts).
///
/// The verdict says which test failed first. The database checks the first
/// two again and whether the course can be closed
/// (`close_park_courses_for_alerts`).

import type { CourseFlag } from './lib.ts';

export type CloseVerdict = 'close' | 'match' | 'category' | 'no_date' | 'not_started' | 'part_time' | 'past';

const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
const MONTH =
  '(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';

const DATE = new RegExp(
  `\\b${MONTH}\\.?\\s+\\d{1,2}(?:st|nd|rd|th)?\\b(?!\\s*(?:am|pm|a\\.m|p\\.m|:))` +
    `|\\b${MONTH}\\.?,?\\s+\\d{4}\\b` +
    `|\\b\\d{1,2}(?:st|nd|rd|th)?\\s+(?:of\\s+)?${MONTH}\\b` +
    `|\\b\\d{1,2}/\\d{1,2}/\\d{2,4}\\b`,
  'i',
);

/// Each way a date is written with its year: month day year, day month year,
/// month year, and numeric (read as month/day, the only order NPS uses).
const DATED = new RegExp(
  `\\b(${MONTH})\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?,?\\s*(\\d{4})\\b` +
    `|\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+(?:of\\s+)?(${MONTH})\\.?,?\\s+(\\d{4})\\b` +
    `|\\b(${MONTH})\\.?,?\\s+(\\d{4})\\b` +
    `|\\b(\\d{1,2})/(\\d{1,2})/(\\d{2,4})\\b`,
  'gi',
);

const TO_COME =
  /\b(?:will\s+(?:be\s+)?(?:temporarily\s+)?clos|closes|closing|will\s+(?:begin|start)|to\s+be\s+closed|to\s+begin|starting|starts|beginning|begins|effective|scheduled|planned|plans?\s+to|tentative|anticipated|expected\s+to|weather\s+permitting|upcoming)/i;

const PART_TIME =
  /\b(?:mondays?|tuesdays?|wednesdays?|thursdays?|fridays?|saturdays?|sundays?|weekdays?|weekends?|nightly|nighttime|daily|overnight|intermittent(?:ly)?|sunrise|sunset|dusk|dawn|noon|midnight|\d{1,2}(?::\d{2})?\s*(?:am|pm|a\.m|p\.m)\b)/i;

export function givesDate(text: string): boolean {
  return DATE.test(text);
}

const iso = (y: number, m: number, d: number) =>
  `${String(y).padStart(4, '0')}-${String(m).padStart(2, '0')}-${String(d).padStart(2, '0')}`;
const monthOf = (word: string) => MONTHS.indexOf(word.slice(0, 3).toLowerCase()) + 1;

/// The last day any date written with its year can mean, as YYYY-MM-DD, or
/// null when the text gives no year. A month with no day means its last day.
export function lastDatedDay(text: string): string | null {
  let last: string | null = null;
  for (const m of text.matchAll(DATED)) {
    const day = m[1]
      ? iso(Number(m[3]), monthOf(m[1]), Number(m[2]))
      : m[5]
      ? iso(Number(m[6]), monthOf(m[5]), Number(m[4]))
      : m[7]
      ? iso(Number(m[8]), monthOf(m[7]), 31)
      : iso(Number(m[11]) < 100 ? 2000 + Number(m[11]) : Number(m[11]), Number(m[9]), Number(m[10]));
    if (last === null || day > last) last = day;
  }
  return last;
}

/// `today` is the day of the sweep as YYYY-MM-DD.
export function closeVerdict(
  flag: Pick<CourseFlag, 'match' | 'category' | 'title' | 'description' | 'matched_text'>,
  today: string,
): CloseVerdict {
  if (flag.match !== 'trail') return 'match';
  if (flag.category.trim().toLowerCase() !== 'park closure') return 'category';
  const closing = flag.matched_text ?? '';
  if (!givesDate(closing)) return 'no_date';
  const whole = `${flag.title}. ${flag.description}`;
  if (TO_COME.test(whole)) return 'not_started';
  if (PART_TIME.test(whole)) return 'part_time';
  const last = lastDatedDay(closing);
  if (last !== null && last < today) return 'past';
  return 'close';
}

/// The closures to ask the database for: one per course, the first alert that
/// closes it.
export function closesFor(
  flags: readonly CourseFlag[],
  today: string,
): Array<{ course_id: string; alert_id: string }> {
  const out = new Map<string, { course_id: string; alert_id: string }>();
  for (const f of flags) {
    if (!out.has(f.course_id) && closeVerdict(f, today) === 'close') {
      out.set(f.course_id, { course_id: f.course_id, alert_id: f.alert_id });
    }
  }
  return [...out.values()];
}
