// "Flag this time" on a park course board entry (issue #1455, decisions
// § 2632). The server holds every rule (flag_segment_effort); this decides
// whether a row offers the action and whether the note can be sent, so the
// button and the RPC refuse the same things.

/** flag_segment_effort's bound on the note, after trimming. */
export const FLAG_NOTE_MAX = 500;

/** Signed in, and not the viewer's own time. */
export function canFlagEntry(entryUserId: string, viewerId: string | null | undefined): boolean {
	return !!viewerId && viewerId !== entryUserId;
}

/** The note as the server stores it: trimmed with Postgres's `^\s+|\s+$`. */
export function trimFlagNote(note: string): string {
	return note.replace(/^\s+|\s+$/g, '');
}

/** 1-500 characters after trimming, counted in code points like `length()`. */
export function flagNoteValid(note: string): boolean {
	const chars = [...trimFlagNote(note)].length;
	return chars >= 1 && chars <= FLAG_NOTE_MAX;
}
