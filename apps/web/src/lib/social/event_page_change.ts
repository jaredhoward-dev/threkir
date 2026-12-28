/// What a realtime change on an open event page is about (decisions §§ 3497,
/// 3505). A deleted row brings its key only: the user is in an attendee's, the
/// event is not in a post's.

export interface RowChange {
	eventType: string;
	new: object;
	old: object;
}

function changedRow(change: RowChange): Record<string, unknown> {
	return (change.eventType === 'DELETE' ? change.old : change.new) as Record<string, unknown>;
}

/// The viewer's own place is apart because the payment, the course offer and
/// the waitlist all follow from it.
export function isOwnPlace(change: RowChange, viewerId: string | null): boolean {
	return viewerId !== null && changedRow(change).user_id === viewerId;
}

/// Whether a post of the club may be one this event's page draws. A change that
/// does not say what it is about counts.
export function postMayBeOnPage(change: RowChange, eventId: string, shownIds: readonly string[]): boolean {
	const row = changedRow(change);
	if (typeof row.id === 'string' && shownIds.includes(row.id)) return true;
	if (change.eventType === 'DELETE') return row.id === undefined;
	return row.event_id === undefined || row.event_id === eventId;
}
