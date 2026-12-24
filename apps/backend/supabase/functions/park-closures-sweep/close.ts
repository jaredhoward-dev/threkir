/// Which flags the sweep may close a course for with nobody reading the alert
/// (issue #1647, decisions § 3254). Everything else stays in the review queue
/// at /admin/park-alerts, exactly as before.
///
/// An NPS alert is free text with no date fields (the API gives an id, a
/// title, a description, a category and a link), so the rule reads the words
/// and is strict where they leave room. A flag closes its course only when
/// all four hold:
///
///   * `trail`: ./trails.ts found a trail the course walks as the thing a
///     sentence closes, whole. A section, a detour, a road or a hazard
///     (`trail_unclear`), the whole park (`park_wide`) and the course's name
///     alone (`named`, which is not tied to the sentence that closes) do not.
///   * the alert's category is `Park Closure`. `Caution`, `Danger` and
///     `Information` are warnings a person has to weigh.
///   * the title, or the sentence in which ./trails.ts found the trail
///     closed (the flag's `matched_text`, the title itself when the title
///     closes it), gives a calendar date: a month with a day or a year, or a
///     numeric date with its year ("24/7" is not one). A date elsewhere in
///     the description does not count: in the recorded answers it is as often
///     about another trail.
///   * neither of those two speaks of a closure still to come ("will be
///     closed", "starting", "scheduled"). The date is not parsed into a day:
///     most alerts leave the year out, and a guessed year would close a
///     course a season early. So the rule never reads a reopening day either;
///     the course reopens when the alert leaves the feed (decisions § 3207).
///
/// Few NPS alerts pass. Of the 217 recorded ones (./fixtures) none does: the
/// whole-trail closures filed as `Park Closure` give no date, and the dated
/// ones are filed as `Information` (./close.test.ts).
///
/// The verdict says which test failed first, for the sweep's log counts. The
/// database checks the first two again and whether the course can be closed
/// (`close_park_courses_for_alerts`).

import type { CourseFlag } from './lib.ts';

export type CloseVerdict = 'close' | 'match' | 'category' | 'no_date' | 'not_started';

const MONTH =
  '(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)';

const DATE = new RegExp(
  `\\b${MONTH}\\.?\\s+\\d{1,2}(?:st|nd|rd|th)?\\b(?!\\s*(?:am|pm|a\\.m|p\\.m|:))` +
    `|\\b${MONTH}\\.?,?\\s+\\d{4}\\b` +
    `|\\b\\d{1,2}(?:st|nd|rd|th)?\\s+(?:of\\s+)?${MONTH}\\b` +
    `|\\b\\d{1,2}/\\d{1,2}/\\d{2,4}\\b`,
  'i',
);

const TO_COME =
  /\b(?:will\s+(?:be\s+)?(?:temporarily\s+)?clos|will\s+(?:begin|start)|to\s+be\s+closed|starting|starts|beginning|begins|effective|scheduled|planned|plans?\s+to|tentative|anticipated|expected\s+to|weather\s+permitting|upcoming)/i;

export function givesDate(text: string): boolean {
  return DATE.test(text);
}

export function closeVerdict(
  flag: Pick<CourseFlag, 'match' | 'category' | 'title' | 'matched_text'>,
): CloseVerdict {
  if (flag.match !== 'trail') return 'match';
  if (flag.category.trim().toLowerCase() !== 'park closure') return 'category';
  if (!givesDate(`${flag.title}. ${flag.matched_text ?? ''}`)) return 'no_date';
  if (TO_COME.test(`${flag.title}. ${flag.matched_text ?? ''}`)) return 'not_started';
  return 'close';
}

/// The closures to ask the database for: one per course, the first alert that
/// closes it.
export function closesFor(flags: readonly CourseFlag[]): Array<{ course_id: string; alert_id: string }> {
  const out = new Map<string, { course_id: string; alert_id: string }>();
  for (const f of flags) {
    if (!out.has(f.course_id) && closeVerdict(f) === 'close') {
      out.set(f.course_id, { course_id: f.course_id, alert_id: f.alert_id });
    }
  }
  return [...out.values()];
}
