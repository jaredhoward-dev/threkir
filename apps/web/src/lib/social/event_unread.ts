import type { EventWithMeta } from '../types';

export interface UnreadEventReads {
	/// The going count was not read: no number may be shown, least of all 0.
	count: boolean;
	/// A signed-in reader's own answer was not read, which is not "not going".
	answer: boolean;
	/// The called-off dates were not read, so the date shown may be one of them.
	calledOff: boolean;
}

type Marked = Pick<EventWithMeta, 'attendee_count' | 'viewer_rsvp_known' | 'cancellations_known' | 'next_instance_start'>;

/// Which of an event's side reads failed (decisions § 3634, § 3635). A page
/// that reads the called-off dates itself passes what it knows.
export function unreadEventReads(
	event: Marked,
	o: { signedIn: boolean; cancellationsKnown?: boolean },
): UnreadEventReads {
	const calledOffKnown = o.cancellationsKnown ?? event.cancellations_known;
	return {
		count: event.attendee_count === null,
		answer: o.signedIn && !event.viewer_rsvp_known,
		calledOff: event.next_instance_start !== null && !calledOffKnown,
	};
}
