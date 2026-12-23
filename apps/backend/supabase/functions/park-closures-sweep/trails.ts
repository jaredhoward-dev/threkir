/// Whether an alert closes a trail a course walks (issue #1647, decisions
/// § 3191): the course's `trail_names` (the OSM names of the ways its
/// line uses) looked up in the alert's own words. A hit only puts the course
/// in front of an operator, with the trail and the words that matched.
///
/// Each place the alert writes a name is read on its own, because one alert
/// often closes one trail, detours onto a second and measures from a third:
///
///   * the name must stand whole: "Ridge Trail" is not in "Blue Ridge Trail".
///     A name with nothing but generic words ("Loop Trail", "Main Trail",
///     "Orange Trail") never matches;
///   * it must be what the sentence closes: a trail offered as the way round,
///     said to be open, or only locating something ("the junction with the
///     Huskey Gap Trail") is not a hit, nor is a closure to cars, bikes, stock
///     or camping;
///   * a section ("between X and Y", "from A to B", "a portion of") or a detour
///     is `unclear`: the alert's words do not say whether the course walks it.
///     So is a road, whose closure is most often to cars, a hazard short of a closure, a closure that only may happen, and
///     a name that may be part of a longer one.

export interface TrailHit {
  trail: string;
  /// The words of the alert that matched, at most `EVIDENCE_MAX` characters.
  text: string;
  unclear: boolean;
}

export const EVIDENCE_MAX = 300;

const words = (list: string) => new Set(list.trim().split(/\s+/));

const KIND = words(`trail trails path paths pathway loop loops road roads route drive lane way boardwalk greenway
  connector spur cutoff track walkway street avenue parkway bridleway trace`);
const ROAD_KIND = words('road roads drive lane street avenue parkway');
const PLURAL_KIND = words('trails paths loops roads');

/// Words that say what sort of path it is, which side of the park it is on or
/// how it is blazed, never which one it is.
const GENERIC = words(`main nature hiking hike bike bicycle biking cycling horse bridle equestrian carriage multi multiuse
  use shared paved unpaved single access service fire firelane forest campground parking lot pedestrian cyclist temporary
  extended short long exercise fitness history interpretive accessible walking entrance visitor center the a of and to at
  saint upper lower north south east west northern southern eastern western inner outer old new red orange yellow green blue
  purple white black brown pink gold gray grey silver st nd rd th k ext extension alternate alternative`);

/// Landforms: enough to name a trail when it is the whole name, not enough
/// when a proper word stands in front of it.
const LANDFORM = words(`river lake ridge rim creek meadow meadows valley canyon bluff bluffs beach hill hills mountain view
  pond falls summit peak woods pine oak reservoir railroad boundary shore island bay marsh swamp gap hollow run branch
  spring springs overlook connector cabin beaver`);

/// Capitalised words that open a headline or a sentence without being part of
/// the name that follows them.
const PLAIN = words(`the a an of on in at to and or for from with by along near via this these all both partial temporary
  temporarily closed closure closures close closing open reopened reopening detour current emergency seasonal winter spring
  summer fall monday tuesday wednesday thursday friday saturday sunday january february march april may june july august
  september october november december popular while entire section portion sections portions hazard hazardous caution
  warning danger notice alert update trail trails status some parts part due hikers visitors however following beginning
  starting use take follow avoid please`);

/// What follows a trail's name when the sentence is about something beside it.
const FACILITY = words(`parking lot lots campground campgrounds campsite campsites camp shelter shelters hut restroom
  restrooms picnic overlook visitor station area trailhead trailheads junction junctions jct intersection crossing
  crossings entrance access`);
/// What follows it when the sentence may be about part of it, or about a
/// longer name.
const PART_OR_LONGER = words('bridge footbridge boardwalk stairs steps tunnel extension ext spur connector cutoff loop');

interface Word {
  w: string;
  start: number;
  end: number;
  capital: boolean;
}

const fold = (raw: string) => raw.normalize('NFKD').replace(/[\u0300-\u036f'\u2019]/g, '').toLowerCase();

function wordsOf(text: string): Word[] {
  const out = [...text.matchAll(/[\p{L}\p{N}\p{M}]+(?:['\u2019]\p{L}+)*/gu)].map((m) => ({
    w: fold(m[0]),
    start: m.index,
    end: m.index + m[0].length,
    capital: /^[\p{Lu}\p{N}]/u.test(m[0]),
  }));
  // "Mt. Sterling" and "St. Mary" are written out as often as not. "Main St"
  // is a street: only an St in front of a name is a saint.
  for (const [i, word] of out.entries()) {
    if (!word.capital || !out[i + 1]?.capital) continue;
    if (word.w === 'mt') word.w = 'mount';
    else if (word.w === 'st') word.w = 'saint';
  }
  return out;
}

interface Phrase {
  tokens: string[];
  /// `plural`: the name without its last kind word, written in a list that
  /// carries one plural for all of them ("the Fox Hollow and Snead Farm Trails").
  plural: boolean;
}

export interface TrailName {
  name: string;
  phrases: Phrase[];
  landform: boolean;
  road: boolean;
}

/// The phrases that write one trail name, or null for a name too generic to
/// match anything on its own.
export function trailPhrases(name: string): TrailName | null {
  const tokens = wordsOf(name.replace(/\([^)]*\)/g, ' ')).map((t) => t.w);
  const own = tokens.filter((t) => !KIND.has(t) && !GENERIC.has(t) && !/^\d/.test(t));
  if (own.length === 0) return null;
  const landform = own.length === 1 && LANDFORM.has(own[0]);
  const phrases: Phrase[] = [];
  const last = tokens[tokens.length - 1];
  if (tokens.some((t) => KIND.has(t))) phrases.push({ tokens, plural: false });
  else for (const kind of ['trail', 'path', 'loop']) phrases.push({ tokens: [...tokens, kind], plural: false });
  const stem = KIND.has(last) ? tokens.slice(0, -1) : tokens;
  phrases.push({ tokens: stem, plural: true });
  if (own.length >= 2 && KIND.has(last)) {
    const short = tokens.filter((t, i) => i === tokens.length - 1 || !/^(nature|hiking|horse|walking|interpretive|loop)$/.test(t));
    if (short.length < tokens.length) phrases.push({ tokens: short, plural: false });
  }
  return { name, phrases, landform, road: ROAD_KIND.has(last) };
}

const ABBREVIATION = /(?:\b(?:mt|st|dr|rd|jr|sr|no|ft|mi|approx|jan|feb|mar|apr|jun|jul|aug|sept?|oct|nov|dec)|\b[a-z])\.$/i;

/// The alert's sentences: its title, then its description cut at full stops,
/// line breaks, bullets and semicolons.
export function sentences(title: string, description: string): string[] {
  const plain = (html: string) => {
    let text = html.replace(/<\/?(?:p|div|li|ul|ol|br|h\d|tr|td)\b[^>]*>/gi, '\n');
    // Repeated until nothing changes, as every tag strip in the repo is.
    let before: string;
    do {
      before = text;
      text = text.replace(/<[^>]*>/g, '');
    } while (text !== before);
    return text
      .replace(/&nbsp;|\u00a0/gi, ' ')
      .replace(/&amp;/gi, '&')
      .replace(/&(?:rsquo|#39|#8217);/gi, "'");
  };
  const out: string[] = [];
  for (const block of [title, ...plain(description).split(/[\n\r;\u2022]+/)]) {
    let from = 0;
    for (const m of block.matchAll(/[.!?]["')\u201d]?\s+(?=["'(\u201c]?[\p{Lu}\p{N}])/gu)) {
      if (m[0][0] === '.' && ABBREVIATION.test(block.slice(from, m.index + 1))) continue;
      out.push(block.slice(from, m.index + m[0].trimEnd().length));
      from = m.index + m[0].length;
    }
    out.push(block.slice(from));
  }
  return out.map((s) => s.replace(/\s+/g, ' ').trim()).filter((s) => s !== '');
}

type CueKind = 'closed' | 'hazard' | 'open';
interface Cue {
  kind: CueKind;
  text: string;
  start: number;
  end: number;
}

const NOT_ON_FOOT = [
  /\b(?:camping|parking(?: lot)?|food storage|climbing|fishing|swimming|campfire|vehicle|lane) (?:closures?|restrictions?)\b/gi,
  /\bno (?:\w+ )?closures?\b/gi,
  /\bclosed (?:only )?to (?:all )?(?:through )?(?:camping|vehic\w+|motor\w*|cars?|traffic|bicycl\w+|bik\w+|cyclists?|horses?|equestrians?|stock|dogs?|pets?|overnight|parking)\b(?!.*\b(?:pedestrian|hiker|foot|visitor))/gi,
];
const CUES: Array<[CueKind, RegExp]> = [
  // A closure said to be over, unless the sentence waits for it to be.
  ['open', /\b(?:no longer|not|never) (?:currently |now )?(?:closed|blocked|inaccessible|off[- ]limits)\b/gi],
  ['open', /(?<!\b(?:until|once|when|after|if|unless)\b[^,.]*)\bclosures? (?:has|have|was|were|is|are) (?:now |since |been )*(?:lifted|ended|over|removed|rescinded|cancell?ed)\b/gi],
  ['closed', /\bnot (?:be |yet )?(?:re-?)?(?:open|accessible|passable)\b/gi],
  ['closed', /\b(?:closed|closes|closing|closures?|close(?! to)|inaccessible|off[- ]limits|no (?:\w+ )?access|blocked|(?:cannot|can't) be (?:hiked|accessed|used|completed)|avoid|do not (?:use|hike|enter|attempt))\b/gi],
  ['closed', /\b(?:reroute[ds]?|rerouting|detour(?:s|ed)?(?! (?:onto|via|to|using|along)\b))\b/gi],
  ['closed', /\b(?:re-?opens?|re-?opening)\b/gi],
  ['hazard', /\b(?:washed (?:out|away)|washouts?|impassable|flood(?:ed|ing)|unsafe|damaged?|obstruct\w*|bridge is out|landslides?|rockslides?)\b/gi],
  ['open', /\b(?:re-?opened|open|accessible|passable|available|unaffected|not (?:be )?(?:impacted|affected))\b/gi],
  ['open', /\b(?:alternat(?:e|ive)s?|instead|detour(?:s|ed)? (?:onto|via|to|using|along))\b/gi],
];

/// What a clause says about being open, closed or damaged, in order. A cue
/// inside an earlier one ("open" in "not open") is dropped.
function cuesOf(clause: string): Cue[] {
  let text = clause;
  for (const re of NOT_ON_FOOT) text = text.replace(re, (m) => ' '.repeat(m.length));
  const cues: Cue[] = [];
  for (const [kind, re] of CUES) {
    for (const m of text.matchAll(re)) {
      const [start, end] = [m.index, m.index + m[0].length];
      if (!cues.some((c) => start < c.end && end > c.start)) cues.push({ kind, text: m[0], start, end });
    }
  }
  return cues.sort((a, b) => a.start - b.start);
}

/// Between a verb and the trail it governs: nothing, or the trails listed
/// before it ("use the Cedar Run Trail or the ...").
const LISTED = String.raw`(?-i:(?:(?:\p{Lu}[\p{L}'\u2019-]*|the|and|or|&)(?:,?\s+))*)$`;
const WAY_ROUND = new RegExp(
  String.raw`\b(?:use|take|follow|try|consider|via|detour(?:s|ed)? (?:onto|via|to|using|along)|(?:still|can) access)\s+${LISTED}`,
  'iu',
);
/// "Parking for the Fox Hollow Trail": the closure is of the parking.
const FACILITY_FOR = /\b(?:parking(?: (?:lot|area)s?)?|lots?|trailheads?|restrooms?|campgrounds?|campsites?|shelters?|shuttles?) for (?:the )?$/i;
/// "was closed last week but has reopened": the next clause ends the closure.
const REOPENED_SINCE = /^,?\s+(?:but|however,?|though|although)\s+(?:(?:it|they)\s+)?(?:(?:has|have|is|are|was|were)\s+)?(?:now\s+|since\s+|been\s+)*re-?opened\b(?! (?:to|for|partial))/i;
const NOT_THIS_WAY = /\b(?:not|avoid|never|n't)\s+(?:\w+\s+)?(?:the\s+)?$/i;
const PLACED_BY =
  /(?:\b(?:north|south|east|west) of [^,.]*|\b(?:near|between|from|until|toward|towards|off|above|below|past|beyond|(?<!\bclosures? )at|(?<!(?:access|damage|repairs|improvements|closures?) )to)\s+(?:just\s+)?(?:the\s+)?|\bbetween (?:(?! and ).)+ and (?:the )?|\b(?:junctions?|intersection) (?:with|of) (?:(?!\b(?:is|are|will)\b)[^,.])*)$/i;

const TIME = String.raw`(?:the (?:week|month|end|start)|(?:early|late|mid)\b|\d{1,2}(?::\d\d)?\s?(?:a\.?m|p\.?m)|\d{4}|now|today|noon|midnight|sun(?:rise|set)|dusk|dawn|(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\b)`;
const SECTION_AFTER = new RegExp(
  String.raw`\b(?:between (?!${TIME}).+? and |from (?!${TIME}).+? (?:to|until|through) |(?:past|beyond|above|below|north of|south of|east of|west of) |(?:at|near) (?:the )?(?!${TIME})(?-i:\p{Lu}))`,
  'iu',
);
/// How far past the closing word a section may start and still belong to it,
/// in characters: "closed for repairs from A to B", not a place named later in
/// the reasons.
const SECTION_REACH = 60;
const SECTION_WORDS =
  /\b(?:partial(?:ly)?|portions?|sections?|segments?|stretch|parts? of|(?:upper|lower|northern|southern|eastern|western|middle) (?:half|end|part|section|portion)|(?:first|last) [\d.]+ miles?|miles? (?:marker|post)|[\d.]+[- ]?miles?|loop cannot|mp \d)/i;
const MAYBE = /\b(?:may|might|could|possible|possibly|intermittent(?:ly)?|if|proposed)\b/i;

/// A road closure that says it covers people on foot.
const ON_FOOT = /\b(?:pedestrians?|hikers?|foot|walkers|runners|all (?:use|users|visitors|travel|entry)|the public|public (?:access|entry|use))\b/i;

const CLAUSE = /,?\s+(?=(?:but|however|while|although|though|whereas|yet)\b)|:\s+(?=(?:please|visitors|hikers)\b)/gi;
/// "X is closed and the Y Trail is open": two statements, each with its verb.
const SECOND_STATEMENT = /,?\s+and\s+(?=(?:[Tt]he\s+)?\p{Lu}[^.,]*?\b(?:is|are|will|remains?|has|have)\b)/gu;
const VERB = /\b(?:is|are|will|remains?|has|have)\b/i;

function clauseBreaks(sentence: string): RegExpMatchArray[] {
  const statements = [...sentence.matchAll(SECOND_STATEMENT)].filter((m) => VERB.test(sentence.slice(0, m.index)));
  return [...sentence.matchAll(CLAUSE), ...statements];
}

/// Where a phrase stands whole in a sentence's words: `null` for not there,
/// else whether it may be part of a longer name.
function standsAt(sentence: string, ws: Word[], i: number, phrase: Phrase, landform: boolean): { end: number; loose: boolean } | null {
  const n = phrase.tokens.length;
  if (n === 0 || i + n > ws.length) return null;
  for (let k = 0; k < n; k++) if (ws[i + k].w !== phrase.tokens[k]) return null;
  const adjoins = (a: Word, b: Word) => /^[\s-]*$/.test(sentence.slice(a.end, b.start));
  if (landform && !ws[i].capital) return null;
  let end = i + n - 1;
  if (phrase.plural) {
    if (!ws[i].capital) return null;
    let j = i + n;
    let listed = false;
    while (j < ws.length && j - i - n < 14 && !PLURAL_KIND.has(ws[j].w)) {
      const gap = sentence.slice(ws[j - 1].end, ws[j].start);
      if (!/^[\s,&/-]*$/.test(gap)) return null;
      const joins = ws[j].w === 'and' || ws[j].w === 'or' || /[,&/]/.test(gap);
      if (joins) listed = true;
      else if (!listed) return null;
      if (!ws[j].capital && ws[j].w !== 'and' && ws[j].w !== 'or' && ws[j].w !== 'the') return null;
      j++;
    }
    if (j >= ws.length || !PLURAL_KIND.has(ws[j].w)) return null;
    end = listed ? i + n - 1 : j;
  }
  let loose = false;
  const before = ws[i - 1];
  if (before && adjoins(before, ws[i]) && before.capital && !PLAIN.has(before.w) && (landform || !/^\d/.test(before.w))) {
    if (landform) return null;
    loose = true;
  }
  const after = ws[end + 1];
  if (after && adjoins(ws[end], after)) {
    if (FACILITY.has(after.w)) return null;
    if (PART_OR_LONGER.has(after.w)) {
      if (landform) return null;
      loose = true;
    }
  }
  return { end, loose };
}

type Reading = 'closed' | 'unclear' | 'not';

/// What the sentence does to the trail written at `start`..`end`.
function read(sentence: string, start: number, end: number, headline: boolean): Reading {
  let from = 0;
  let to = sentence.length;
  for (const m of clauseBreaks(sentence)) {
    const at = m.index!;
    if (at + m[0].length <= start) from = Math.max(from, at + m[0].length);
    else if (at >= end) to = Math.min(to, at);
  }
  const lead = sentence.slice(from, start);
  const rest = sentence.slice(end, to);
  if (WAY_ROUND.test(lead) && !/\b(?:not|avoid|never|n't)\b[^,]*$/i.test(lead)) return 'not';
  if (PLACED_BY.test(lead) || FACILITY_FOR.test(lead)) return 'not';
  if (REOPENED_SINCE.test(sentence.slice(to))) return 'not';

  const masked = lead + ' '.repeat(end - start) + rest;
  const cues = cuesOf(masked).map((c) => ({ ...c, start: c.start + from, end: c.end + from }));
  const after = cues.filter((c) => c.start >= end);
  const cue = NOT_THIS_WAY.test(lead) ? { kind: 'closed' as CueKind, text: '', start, end } : after[0] ?? cues[cues.length - 1];
  if (!cue) {
    if (NOT_ON_FOOT.some((re) => masked.search(re) >= 0)) return 'not';
    const listed = wordsOf(sentence).length <= 12;
    return headline && listed ? 'unclear' : 'not';
  }
  if (cue.kind === 'open') return after.some((c) => c.kind === 'closed') || /\bpartial/i.test(lead + rest) ? 'unclear' : 'not';
  if (cue.kind === 'hazard') return after.some((c) => c.kind === 'closed') ? 'closed' : 'unclear';

  if (/^(?:detour|rerout)/i.test(cue.text)) return 'unclear';
  const section = SECTION_AFTER.exec(rest);
  if (section && section.index - Math.max(0, cue.end - end) <= SECTION_REACH) {
    const gap = rest.slice(0, section.index);
    const another = /(?:,|&|\band\b).*\b(?:trails?|road|path|loop)\b/i.test(gap) && cue.start < end;
    if (!another) return 'unclear';
  }
  // "The bridge on the Fox Hollow Trail is closed": something on it is.
  if (cue.start >= end && /\b(?:on|along)\s+(?:the\s+)?$/i.test(lead)) return 'unclear';
  const near = lead.split(/[,:]/).pop() ?? '';
  if (SECTION_WORDS.test(near) || SECTION_WORDS.test(rest.split(/,(?! (?:is|are|will|has))/)[0])) return 'unclear';
  if (after.some((c) => c.kind === 'open')) return 'unclear';
  return MAYBE.test(near) || MAYBE.test(rest.slice(0, Math.max(0, cue.start - end))) ? 'unclear' : 'closed';
}

/// A sentence cut to the column, keeping the name in it.
function excerpt(sentence: string, start: number): string {
  if (sentence.length <= EVIDENCE_MAX) return sentence;
  const from = Math.max(0, Math.min(start - 100, sentence.length - EVIDENCE_MAX));
  return sentence.slice(from, from + EVIDENCE_MAX).trim();
}

const SUBJECTLESS = /^(?:(?:temporarily|partially|currently) )?(?:closed|open)\b|^(?:(?:the|this) )?trail (?:(?:is|will be|remains) |(?:temporarily |currently )?(?:closed|open)\b)/i;
/// How many sentences down a headline that is only a name is still the subject.
const SUBJECT_REACH = 3;
/// A longer line under a "following trails are closed:" is a sentence of its own.
const ITEM_WORDS = 12;

/// "The following trails are closed:" and the lines listed under it, each
/// joined to the lead-in so it is read with the verb it was written with.
function joinLists(all: string[]): string[] {
  let lead: string | null = null;
  return all.map((s) => {
    const cued = cuesOf(s).length > 0;
    if (/:$/.test(s)) {
      lead = cued && /\b(?:following|these|trails?|closures?)\b/i.test(s) ? s : null;
      return s;
    }
    if (lead === null || cued) return s;
    if (/[.!?]$/.test(s) || wordsOf(s).length > ITEM_WORDS) {
      lead = null;
      return s;
    }
    return `${lead} ${s}`;
  });
}

/// The strongest hit among a course's trails: a closure over an unclear one,
/// then the first in the alert. One trail stated both shut whole and shut in
/// part is `unclear`: the headline says "X Trail Closure" and the text says
/// which part.
export function matchTrails(title: string, description: string, trailNames: readonly string[]): TrailHit | null {
  const names = trailNames.map(trailPhrases).filter((n): n is TrailName => n !== null);
  if (names.length === 0) return null;
  const all = joinLists(sentences(title, description));
  const headline = cuesOf(all[0] ?? '').some((c) => c.kind === 'closed');
  // "Ira Trail" over "Closed until further notice.": the title is the subject.
  // Not past a sentence naming another trail, which "the trail" would then mean.
  if (all.length > 1 && cuesOf(all[0]).length === 0) {
    const at = all.findIndex((s, i) => i > 0 && i <= SUBJECT_REACH && SUBJECTLESS.test(s));
    const between = all.slice(1, Math.max(1, at));
    if (at > 0 && !between.some((s) => wordsOf(s).some((w) => w.capital && KIND.has(w.w)))) {
      const joined = `${all[0]}: ${all[at]}`;
      all.splice(at, 1);
      all[0] = joined;
    }
  }
  const parsed = all.map((s) => ({ s, ws: wordsOf(s) }));
  let best: TrailHit | null = null;
  for (const name of names) {
    let hit: TrailHit | null = null;
    for (const [at, { s, ws }] of parsed.entries()) {
      for (let i = 0; i < ws.length; i++) {
        for (const phrase of name.phrases) {
          const stands = standsAt(s, ws, i, phrase, name.landform);
          if (!stands) continue;
          const reading = read(s, ws[i].start, ws[stands.end].end, headline && at > 0);
          if (reading === 'not') break;
          const unclear = reading === 'unclear' || stands.loose || (name.road && !ON_FOOT.test(s));
          if (!hit || (unclear && !hit.unclear)) hit = { trail: name.name, text: excerpt(s, ws[i].start), unclear };
          break;
        }
      }
    }
    if (hit && (!best || (best.unclear && !hit.unclear))) best = hit;
  }
  return best;
}
