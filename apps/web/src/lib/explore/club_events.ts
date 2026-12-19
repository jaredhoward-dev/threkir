// Explore's Events layer (issue #1596): `public_events_in_bbox` rows grouped
// into one pin per club, at the club's public point (never the meeting point,
// which the read does not return). Each club lists its upcoming public events
// soonest first, a recurring series as its next occurrence in its own timezone
// (the `recurrence` parity pair), skipping an occurrence the organiser called
// off as the server's ordering does (`nextLiveInstance`, the
// `event_occurrence` pair). The phone groups the same way in
// `apps/mobile_android/lib/club_events_layer.dart`.

import type { Event } from '#lib/types.ts';
import { nextLiveInstance } from '#lib/social/event_occurrence.ts';
import { parseEventParkCourse } from '#lib/social/event_park_course.ts';
import { compareFoldedNames } from '../segments/catalogue_browse';
import { eventPath } from '../social/group_run';

export interface ClubEventRow {
	id: string;
	title: string;
	category: string | null;
	starts_at: string;
	timezone: string | null;
	duration_min: number | null;
	recurrence_freq: string | null;
	recurrence_byday: string[] | null;
	recurrence_until: string | null;
	recurrence_count: number | null;
	/** Occurrences called off (`event_exceptions`), from now on. */
	cancelled_starts: string[] | null;
	club_id: string;
	club_name: string;
	club_slug: string | null;
	lng: number;
	lat: number;
	/** A runner's posted group run (decisions § 2982): `club_name` is the host's name. */
	host_run: boolean;
	/** The park course the event names (issue #1627), in the event reads' embed shape. */
	park_course?: unknown;
}

export interface ClubEvent {
	id: string;
	title: string;
	/** The next occurrence not called off: the one-off's start, or a series' next instance. */
	next: Date;
	timezone: string | null;
	recurring: boolean;
	/** The park course the event runs (issue #1627); null when it names none or the read could not give it whole. */
	courseName: string | null;
}

export interface ClubEventsPin {
	clubId: string;
	clubName: string;
	clubSlug: string | null;
	/** The club is a posted run's hidden host club: its one event is the pin, and it has no club page. */
	hostRun: boolean;
	lat: number;
	lng: number;
	/** Soonest first; never empty. */
	events: ClubEvent[];
}

/** A pin's events are capped so a club with a long calendar stays one short card. */
export const CLUB_EVENTS_SHOWN = 5;

/**
 * One pin per club with at least one upcoming event. An event whose series
 * has ended (by `recurrence_until` or `recurrence_count`), whose one-off
 * start has passed, or whose every remaining occurrence is called off is
 * dropped; a club left with none is not pinned. Clubs come back soonest-next
 * first, ties by name then id.
 */
export function groupClubEvents(rows: readonly ClubEventRow[], now: Date = new Date()): ClubEventsPin[] {
	const byClub = new Map<string, ClubEventsPin>();
	for (const r of rows) {
		const next = nextLiveInstance(
			{
				starts_at: r.starts_at,
				timezone: r.timezone,
				recurrence_freq: r.recurrence_freq,
				recurrence_byday: r.recurrence_byday,
				recurrence_until: r.recurrence_until,
				recurrence_count: r.recurrence_count,
			} as unknown as Event,
			r.cancelled_starts ?? [],
			now,
		);
		if (!next) continue;
		let pin = byClub.get(r.club_id);
		if (!pin) {
			pin = {
				clubId: r.club_id,
				clubName: r.club_name,
				clubSlug: r.club_slug,
				hostRun: r.host_run === true,
				lat: r.lat,
				lng: r.lng,
				events: [],
			};
			byClub.set(r.club_id, pin);
		}
		pin.events.push({
			id: r.id,
			title: r.title,
			next,
			timezone: r.timezone,
			recurring: r.recurrence_freq != null,
			courseName: parseEventParkCourse(r.park_course)?.name ?? null,
		});
	}
	const pins = [...byClub.values()];
	for (const p of pins) p.events.sort((a, b) => a.next.getTime() - b.next.getTime() || (a.id === b.id ? 0 : a.id < b.id ? -1 : 1));
	return pins.sort(
		(a, b) =>
			a.events[0].next.getTime() - b.events[0].next.getTime() ||
			compareFoldedNames(a.clubName, a.clubId, b.clubName, b.clubId),
	);
}

/** An event's page; a club with no slug is addressed by its id, as the club
 * page is, and a posted group run opens its own page. */
export function clubEventHref(pin: Pick<ClubEventsPin, 'clubId' | 'clubSlug' | 'hostRun'>, eventId: string): string {
	if (pin.hostRun) return eventPath(eventId, { hostRun: true });
	return `/clubs/${pin.clubSlug ?? pin.clubId}/events/${eventId}`;
}

/** "Sat, Dec 19, 8:00 AM" on the event's own clock, in the reader's locale. */
export function formatClubEventStart(e: Pick<ClubEvent, 'next' | 'timezone'>, locale: string | undefined): string {
	return formatOnEventClock(e, locale, {
		weekday: 'short',
		month: 'short',
		day: 'numeric',
		hour: 'numeric',
		minute: '2-digit',
	});
}

/** "8:00 AM" on the event's own clock, in the reader's locale. */
export function formatClubEventTime(e: Pick<ClubEvent, 'next' | 'timezone'>, locale: string | undefined): string {
	return formatOnEventClock(e, locale, { hour: 'numeric', minute: '2-digit' });
}

function formatOnEventClock(
	e: Pick<ClubEvent, 'next' | 'timezone'>,
	locale: string | undefined,
	opts: Intl.DateTimeFormatOptions,
): string {
	try {
		return new Intl.DateTimeFormat(locale, { ...opts, timeZone: e.timezone ?? undefined }).format(e.next);
	} catch {
		return new Intl.DateTimeFormat(locale, opts).format(e.next);
	}
}
