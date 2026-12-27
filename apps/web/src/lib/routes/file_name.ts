export const FILE_STEM_MAX_BYTES = 200;

const REFUSED = new Set(['<', '>', ':', '"', '/', '\\', '|', '?', '*']);
const EDGES = /^[ .]+|[ .]+$/g;
const WINDOWS_DEVICE = /^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$/i;

function utf8Length(codePoint: number): number {
	if (codePoint < 0x80) return 1;
	if (codePoint < 0x800) return 2;
	if (codePoint < 0x10000) return 3;
	return 4;
}

/**
 * A file name (without its extension) made from a title a person wrote.
 * Only what a filesystem refuses goes: path separators, the characters
 * Windows reserves, control characters, dots and spaces at either end, and
 * anything past FILE_STEM_MAX_BYTES of UTF-8 (most filesystems stop at 255
 * bytes, and the extension needs room). Letters in every script stay.
 */
export function safeFileStem(name: string, fallback: string): string {
	let kept = '';
	for (const ch of name) {
		const cp = ch.codePointAt(0) ?? 0;
		const refused =
			cp < 0x20 || (cp >= 0x7f && cp <= 0x9f) || (cp >= 0xd800 && cp <= 0xdfff) || REFUSED.has(ch);
		kept += refused ? ' ' : ch;
	}
	kept = kept.replace(/\s+/g, ' ').replace(EDGES, '');

	let stem = '';
	let bytes = 0;
	for (const ch of kept) {
		bytes += utf8Length(ch.codePointAt(0) ?? 0);
		if (bytes > FILE_STEM_MAX_BYTES) break;
		stem += ch;
	}
	stem = stem.replace(EDGES, '');
	if (WINDOWS_DEVICE.test(stem)) stem = `_${stem}`;
	return stem.replace(/ /g, '_') || fallback;
}
