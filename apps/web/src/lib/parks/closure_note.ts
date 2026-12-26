// A course closed for a land manager's alert carries its source inside
// `park_courses.status_note`, written by close_park_courses_for_alerts as
// "<what is closed>. Source: <name>, <address>" (decisions § 3268). The note
// is the only place the source is kept, so it is read back out here and shown
// as a link rather than as an address in the sentence (decisions § 3344).
//
// Parity pair with apps/mobile_android/lib/closure_note.dart; both tests read
// fixtures/closure_note_cases.json.

export interface ClosureSource {
	name: string;
	url: string;
}

export interface ClosureNote {
	/** The note without its source, or the whole note when it names none. */
	text: string;
	source: ClosureSource | null;
}

const SOURCE_TAIL = /^([\s\S]*?)\s*\bSource: ([^,\n]{1,80}), (\S+)$/;

/** The address as the browser will follow it, or null unless it is a plain
 *  http(s) address with a host and no sign-in part. */
function httpAddress(raw: string): string | null {
	if (!/^https?:\/\//i.test(raw) || raw.includes('\\')) return null;
	let url: URL;
	try {
		url = new URL(raw);
	} catch {
		return null;
	}
	if (url.protocol !== 'https:' && url.protocol !== 'http:') return null;
	if (!url.hostname || url.username || url.password) return null;
	return url.href;
}

export function readClosureNote(note: string | null | undefined): ClosureNote {
	const whole = note?.trim() ?? '';
	const found = SOURCE_TAIL.exec(whole);
	const url = found ? httpAddress(found[3]) : null;
	const name = found?.[2].trim();
	if (!found || !url || !name) return { text: whole, source: null };
	return { text: found[1], source: { name, url } };
}
