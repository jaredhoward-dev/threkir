/// The one way a page sends an RSVP (decisions § 3176).
///
/// Nothing but a decline goes to an occurrence that was called off. When the
/// page read the cancellations that is the answer; when it could not, the
/// check runs again here, and one that fails throws, exactly as a failed write
/// does. The server refuses such an RSVP too, which covers a run called off
/// after the page read them.

import type { RsvpStatus } from '../types';

/// The message `event_attendees_called_off_guard` (20280331100000) raises, and
/// the one `rsvpEvent` throws for it.
export const CALLED_OFF_REFUSAL = 'event_occurrence_called_off';

/// The message `event_attendees_occurrence_guard` (20280626100000) raises for a
/// date the event does not have: the organiser moved it after the page read it.
export const DATE_GONE_REFUSAL = 'event_occurrence_not_found';

export async function sendRsvp(input: {
	status: RsvpStatus;
	/** What the page knows; null when the cancellations could not be read. */
	calledOff: boolean | null;
	check: () => Promise<boolean>;
	send: () => Promise<unknown>;
}): Promise<'sent' | 'called_off' | 'date_gone'> {
	if (input.status !== 'declined' && (input.calledOff ?? (await input.check()))) return 'called_off';
	try {
		await input.send();
	} catch (e) {
		if (e instanceof Error && e.message === CALLED_OFF_REFUSAL) return 'called_off';
		if (e instanceof Error && e.message === DATE_GONE_REFUSAL) return 'date_gone';
		throw e;
	}
	return 'sent';
}
