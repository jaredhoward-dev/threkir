// Explore's Events layer (issue #1596): `public_events_in_bbox` rows grouped
// into one pin per club, at the club's public point (never the meeting
// point, which the read does not return). Each club lists its upcoming public
// events soonest first, a recurring series as its next occurrence in its own
// timezone (the `recurrence` parity pair), skipping an occurrence the
// organiser called off, as the server's ordering does. The phone groups the same way in
// `apps/mobile_android/lib/club_events_layer.dart`.

import type { Event } from '#lib/types.ts';
import { expandInstances } from '#lib/social/recurrence.ts';
import { compareFoldedNames } from '../segments/catalogue_browse';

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
}

export interface ClubEvent {
	id: string;
	title: string;
	/** The next occurrence not called off: the one-off's start, or a series' next instance. */
	next: Date;
	timezone: string | null;
	recurring: boolean;
}

export interface ClubEventsPin {
	clubId: string;
	clubName: string;
	clubSlug: string | null;
	lat: number;
	lng: number;
	/** Soonest first; never empty. */
	events: ClubEvent[];
}

/** A pin's events are capped so a club with a long calendar stays one short card. */
export const CLUB_EVENTS_SHOWN = 5;

const TEN_YEARS_MS = 10 * 365 * 24 * 3600 * 1000;

/**
 * The first occurrence at or after `now` that is not in `cancelled`. At most
 * `cancelled.length` occurrences can be skipped, so expanding one more than
 * that finds it.
 */
export function nextUncancelledInstance(event: Event, cancelled: readonly string[] | null, now: Date): Date | null {
	const skip = new Set((cancelled ?? []).map((s) => new Date(s).getTime()));
	const xs = expandInstances(event, now, new Date(now.getTime() + TEN_YEARS_MS), skip.size + 1);
	return xs.find((d) => !skip.has(d.getTime())) ?? null;
}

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
		const next = nextUncancelledInstance(
			{
				starts_at: r.starts_at,
				timezone: r.timezone,
				recurrence_freq: r.recurrence_freq,
				recurrence_byday: r.recurrence_byday,
				recurrence_until: r.recurrence_until,
				recurrence_count: r.recurrence_count,
			} as unknown as Event,
			r.cancelled_starts,
			now,
		);
		if (!next) continue;
		let pin = byClub.get(r.club_id);
		if (!pin) {
			pin = { clubId: r.club_id, clubName: r.club_name, clubSlug: r.club_slug, lat: r.lat, lng: r.lng, events: [] };
			byClub.set(r.club_id, pin);
		}
		pin.events.push({ id: r.id, title: r.title, next, timezone: r.timezone, recurring: r.recurrence_freq != null });
	}
	const pins = [...byClub.values()];
	for (const p of pins) p.events.sort((a, b) => a.next.getTime() - b.next.getTime() || (a.id === b.id ? 0 : a.id < b.id ? -1 : 1));
	return pins.sort(
		(a, b) =>
			a.events[0].next.getTime() - b.events[0].next.getTime() ||
			compareFoldedNames(a.clubName, a.clubId, b.clubName, b.clubId),
	);
}

/** An event's page; a club with no slug is addressed by its id, as the club page is. */
export function clubEventHref(pin: Pick<ClubEventsPin, 'clubId' | 'clubSlug'>, eventId: string): string {
	return `/clubs/${pin.clubSlug ?? pin.clubId}/events/${eventId}`;
}

/** "Sat, Dec 19, 8:00 AM" on the event's own clock, in the reader's locale. */
export function formatClubEventStart(e: Pick<ClubEvent, 'next' | 'timezone'>, locale: string | undefined): string {
	const opts: Intl.DateTimeFormatOptions = {
		weekday: 'short',
		month: 'short',
		day: 'numeric',
		hour: 'numeric',
		minute: '2-digit',
	};
	try {
		return new Intl.DateTimeFormat(locale, { ...opts, timeZone: e.timezone ?? undefined }).format(e.next);
	} catch {
		return new Intl.DateTimeFormat(locale, opts).format(e.next);
	}
}
