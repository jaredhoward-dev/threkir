// A group run a runner posts without a club (issue #1623, decisions § 2982,
// docs/features/clubless_group_runs.md). The run is an ordinary event inside a
// hidden host club (`clubs.kind = 'host'`), so the event readers carry a
// `host_run` mark and every link to one goes to `/events/<id>`, never to a
// club page. Pure: the posting form, the run's page and the link builders read
// these, and `tsx --test` runs them without the Svelte compiler.

import { withinChars } from '../util/char_limit.ts';
import { METRES_PER_MILE, paceParts, paceSecPerKmHundredths, paceSecPerUnit } from '../format/pace_format';
import type { MessageKey } from '../i18n/messages';
import type { Weekday } from '../types';
import { instantForWallClock, isKnownTimeZone, wallClockIn } from './zoned_time';

/// Live posted runs one account may have at a time. The server holds the
/// rule (`c_live_limit` in `post_group_run`); the form only says it.
export const GROUP_RUN_LIMIT = 3;
export const GROUP_RUN_TITLE_MAX = 120;
/// The place name is also the host club's `location_label`, which keeps 80.
export const GROUP_RUN_PLACE_MAX = 80;

export type GroupRunCadence = 'weekly' | 'biweekly' | 'once';
export const GROUP_RUN_CADENCES: readonly GroupRunCadence[] = ['weekly', 'biweekly', 'once'];

const ISO_WEEKDAYS: readonly Weekday[] = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];
const DAY_MS = 86_400_000;

/// The page an event opens. A posted run (its club is a host club) and an
/// event whose club slug is unknown open the stable-id `/events/<id>`, which
/// renders the run and forwards a club event to its club's page.
export function eventPath(
	eventId: string,
	club?: { slug?: string | null; kind?: string | null; hostRun?: boolean | null } | null,
): string {
	if (!club || club.hostRun === true || club.kind === 'host' || !club.slug) return `/events/${eventId}`;
	return `/clubs/${club.slug}/events/${eventId}`;
}

/// The cadence a posted run's recurrence reads as. A run is weekly, every two
/// weeks, or a one-off; anything else the form never wrote.
export function groupRunCadence(freq: string | null | undefined): GroupRunCadence {
	if (freq === 'weekly') return 'weekly';
	if (freq === 'biweekly') return 'biweekly';
	return 'once';
}

function refusalText(e: unknown): { code: string; message: string } {
	if (e && typeof e === 'object') {
		const { code, message } = e as { code?: unknown; message?: unknown };
		return {
			code: typeof code === 'string' ? code : '',
			message: typeof message === 'string' ? message : '',
		};
	}
	return { code: '', message: typeof e === 'string' ? e : '' };
}

/// The sentence for a refusal `post_group_run` or the host-run event triggers
/// raise, or null for any other failure (the caller hands that to
/// `errorCopy`). The raise text is the machine code, so it is matched as a
/// whole word, never as part of a longer one.
export function groupRunRefusalKey(e: unknown): MessageKey | null {
	const { code, message } = refusalText(e);
	const says = (token: string) => new RegExp(`(^|[^a-z_])${token}([^a-z_]|$)`).test(message);
	if (says('group_runs_disabled')) return 'groupRun.errorDisabled';
	if (says('public_place_ack_required')) return 'groupRun.errorAck';
	if (says('group_run_limit_reached')) return 'groupRun.errorLimit';
	if (says('host_run_public')) return 'groupRun.errorStaysPublic';
	if (says('host_run_meeting_point_required')) return 'groupRun.errorPlaceRequired';
	if (code === '22023' && message.includes('display name required')) return 'groupRun.errorDisplayName';
	if (code === '22023' && message.includes('post_group_run:')) return 'groupRun.errorInvalid';
	return null;
}

/// What the form holds. Distance and pace are in the reader's unit; the
/// numeric inputs bind `number | null`, a cleared one sometimes `''`.
export interface GroupRunDraft {
	title: string;
	weekday: Weekday | '';
	/** `HH:MM`, as `<input type="time">` binds it. */
	time: string;
	cadence: GroupRunCadence;
	place: string;
	lat: number | null;
	lng: number | null;
	distance: number | string | null;
	paceMin: number | string | null;
	paceSec: number | string | null;
	ack: boolean;
}

export type GroupRunProblem = 'title' | 'weekday' | 'time' | 'place' | 'point' | 'distance' | 'pace' | 'ack';

function num(v: number | string | null | undefined): number | null {
	if (v == null) return null;
	if (typeof v === 'number') return Number.isFinite(v) ? v : NaN;
	const t = v.trim();
	if (t === '') return null;
	const n = Number(t.replace(',', '.'));
	return Number.isFinite(n) ? n : NaN;
}

/// Metres for a distance typed in `unit`; null when blank, NaN when not a
/// number.
export function groupRunDistanceMetres(v: GroupRunDraft['distance'], unit: 'km' | 'mi'): number | null {
	const n = num(v);
	if (n == null || Number.isNaN(n)) return n;
	return Math.round(n * (unit === 'mi' ? METRES_PER_MILE : 1000));
}

/// Seconds per kilometre for a pace typed as minutes and seconds per `unit`,
/// to the hundredth `events.pace_target_sec` stores, so 9:00/mi reads back
/// as 9:00/mi (decisions § 2991); null when both are blank, NaN when
/// either is not a whole, in-range number.
export function groupRunPaceSecPerKm(
	min: GroupRunDraft['paceMin'],
	sec: GroupRunDraft['paceSec'],
	unit: 'km' | 'mi',
): number | null {
	const m = num(min);
	const s = num(sec);
	if (m == null && s == null) return null;
	const mm = m ?? 0;
	const ss = s ?? 0;
	if (Number.isNaN(mm) || Number.isNaN(ss) || !Number.isInteger(mm) || !Number.isInteger(ss)) return NaN;
	if (mm < 0 || ss < 0 || ss > 59) return NaN;
	const perUnit = mm * 60 + ss;
	if (perUnit <= 0) return NaN;
	return paceSecPerKmHundredths(perUnit, unit);
}

/// The distance and pace fields an edit opens with, in `unit`: the stored
/// metres to two decimals, the stored seconds per km as whole minutes and
/// seconds per `unit`; null for what the run does not set.
export function groupRunFieldsFrom(
	distanceM: number | null | undefined,
	paceSecPerKm: number | null | undefined,
	unit: 'km' | 'mi',
): { distance: number | null; paceMin: number | null; paceSec: number | null } {
	const distance = distanceM != null ? +(distanceM / (unit === 'mi' ? METRES_PER_MILE : 1000)).toFixed(2) : null;
	if (paceSecPerKm == null || !(paceSecPerKm > 0)) return { distance, paceMin: null, paceSec: null };
	const { minutes, seconds } = paceParts(paceSecPerUnit(paceSecPerKm, unit));
	return { distance, paceMin: minutes, paceSec: seconds };
}

function validTime(t: string): boolean {
	const match = /^(\d{2}):(\d{2})$/.exec(t);
	return !!match && Number(match[1]) < 24 && Number(match[2]) < 60;
}

/// Every reason the draft cannot be posted yet, in the form's order; empty
/// when it can. The server checks the same bounds (`post_group_run`).
export function groupRunProblems(d: GroupRunDraft, unit: 'km' | 'mi', opts: { needAck?: boolean } = {}): GroupRunProblem[] {
	const out: GroupRunProblem[] = [];
	const title = d.title.trim();
	if (title.length === 0 || !withinChars(title, GROUP_RUN_TITLE_MAX)) out.push('title');
	if (!ISO_WEEKDAYS.includes(d.weekday as Weekday)) out.push('weekday');
	if (!validTime(d.time)) out.push('time');
	const place = d.place.trim();
	if (place.length === 0 || !withinChars(place, GROUP_RUN_PLACE_MAX)) out.push('place');
	if (
		d.lat == null ||
		d.lng == null ||
		!Number.isFinite(d.lat) ||
		!Number.isFinite(d.lng) ||
		Math.abs(d.lat) > 90 ||
		Math.abs(d.lng) > 180
	) {
		out.push('point');
	}
	const metres = groupRunDistanceMetres(d.distance, unit);
	if (metres != null && (Number.isNaN(metres) || metres <= 0 || metres > 500_000)) out.push('distance');
	const pace = groupRunPaceSecPerKm(d.paceMin, d.paceSec, unit);
	if (pace != null && (Number.isNaN(pace) || pace > 3600)) out.push('pace');
	if ((opts.needAck ?? true) && !d.ack) out.push('ack');
	return out;
}

/// The first occurrence a run posted now on `weekday` at `time` starts: that
/// weekday's date in `zone` (today included), or a week later when that
/// instant has passed. The rule `post_group_run` applies, so an edit that
/// moves the day or time lands where a fresh post would.
export function nextGroupRunStart(weekday: Weekday, time: string, zone: string | null, now: Date = new Date()): Date {
	const [hour, minute] = time.split(':').map(Number);
	const target = ISO_WEEKDAYS.indexOf(weekday);
	const tz = isKnownTimeZone(zone) ? zone : null;
	const today = tz
		? wallClockIn(now, tz)
		: { year: now.getFullYear(), month: now.getMonth() + 1, day: now.getDate(), weekday: now.getDay() };
	const isoToday = (today.weekday + 6) % 7;
	const ahead = (target - isoToday + 7) % 7;
	const at = (days: number): Date => {
		const d = new Date(Date.UTC(today.year, today.month - 1, today.day) + days * DAY_MS);
		const w = { year: d.getUTCFullYear(), month: d.getUTCMonth() + 1, day: d.getUTCDate(), hour, minute, second: 0 };
		return tz ? instantForWallClock(w, tz) : new Date(w.year, w.month - 1, w.day, hour, minute);
	};
	const first = at(ahead);
	return first.getTime() > now.getTime() ? first : at(ahead + 7);
}

/// The weekday and `HH:MM` a run's start reads on its own clock, for the edit
/// form.
export function groupRunWeekdayTime(startsAt: string, zone: string | null): { weekday: Weekday; time: string } {
	const at = new Date(startsAt);
	const tz = isKnownTimeZone(zone) ? zone : null;
	const w = tz
		? wallClockIn(at, tz)
		: { hour: at.getHours(), minute: at.getMinutes(), weekday: at.getDay() };
	const p2 = (n: number) => String(n).padStart(2, '0');
	return { weekday: ISO_WEEKDAYS[(w.weekday + 6) % 7], time: `${p2(w.hour)}:${p2(w.minute)}` };
}
