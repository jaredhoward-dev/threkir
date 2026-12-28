/// The one count behind every capped text field (decisions § 3492).
///
/// Postgres `char_length` counts code points. `string.length` and the
/// `maxlength` attribute count UTF-16 units, where one emoji is two or more,
/// so a field held to either refuses text the server takes.
///
/// Mirrored in `apps/mobile_android/lib/char_limit.dart`.

export function charCount(text: string | null | undefined): number {
	let n = 0;
	for (const _ of text ?? '') n++;
	return n;
}

export function withinChars(text: string | null | undefined, max: number): boolean {
	return charCount(text) <= max;
}

/// The first `max` characters. For text the app fills in itself or a server's
/// last bound, never for what a person typed or pasted: that is refused with a
/// message and kept.
export function clampChars(text: string, max: number): string {
	return withinChars(text, max) ? text : Array.from(text).slice(0, max).join('');
}
