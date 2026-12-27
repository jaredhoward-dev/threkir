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

const ZWNJ = 0x200c;
const ZWJ = 0x200d;

/** Characters that draw nothing and can hide or reorder a name: bidi controls, zero-width marks, tags. */
function isInvisible(cp: number): boolean {
	return (
		cp === 0xad ||
		cp === 0x61c ||
		cp === 0x180e ||
		(cp >= 0x200b && cp <= 0x200f) ||
		(cp >= 0x202a && cp <= 0x202e) ||
		(cp >= 0x2060 && cp <= 0x206f) ||
		cp === 0xfeff ||
		(cp >= 0xfff9 && cp <= 0xfffb) ||
		(cp >= 0x1d173 && cp <= 0x1d17a) ||
		(cp >= 0xe0000 && cp <= 0xe007f)
	);
}

/** Arabic to Sinhala, Myanmar, Khmer to Mongolian, and the Arabic presentation forms. */
function isJoiningScript(cp: number): boolean {
	return (
		(cp >= 0x600 && cp <= 0xdff && cp !== 0x61c) ||
		(cp >= 0x1000 && cp <= 0x109f) ||
		(cp >= 0x1780 && cp <= 0x18af && cp !== 0x180e) ||
		(cp >= 0xfb50 && cp <= 0xfdff) ||
		(cp >= 0xfe70 && cp <= 0xfefc)
	);
}

/** The vowel-killing sign after which a joiner picks the letter's form, even at the end of a word. */
function isVirama(cp: number): boolean {
	return (cp >= 0x900 && cp <= 0xd7f && (cp & 0x7f) === 0x4d) || cp === 0xdca;
}

function isPictograph(cp: number): boolean {
	return (cp >= 0x2190 && cp <= 0x2bff) || (cp >= 0x1f000 && cp <= 0x1faff);
}

function joinerIsNeeded(joiner: number, before: number, after: number): boolean {
	if (isVirama(before) || (isJoiningScript(before) && isJoiningScript(after))) return true;
	return joiner === ZWJ && (isPictograph(before) || before === 0xfe0f) && isPictograph(after);
}

function dropInvisible(name: string): string {
	const cps = Array.from(name, (ch) => ch.codePointAt(0) ?? 0);
	let kept = '';
	let before = 0;
	cps.forEach((cp, i) => {
		const joins = cp === ZWNJ || cp === ZWJ;
		if (joins ? !joinerIsNeeded(cp, before, cps[i + 1] ?? 0) : isInvisible(cp)) return;
		kept += String.fromCodePoint(cp);
		before = cp;
	});
	return kept;
}

/**
 * A file name (without its extension) made from a title a person wrote.
 * Only what a filesystem refuses goes: path separators, the characters
 * Windows reserves, control characters, dots and spaces at either end, and
 * anything past FILE_STEM_MAX_BYTES of UTF-8 (most filesystems stop at 255
 * bytes, and the extension needs room). Letters in every script stay.
 * Invisible format characters go too, since they can disguise a name; a
 * zero-width joiner or non-joiner stays only where it changes what is drawn.
 */
export function safeFileStem(name: string, fallback: string): string {
	let kept = '';
	for (const ch of dropInvisible(name)) {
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
	stem = dropInvisible(stem).replace(EDGES, '');
	if (WINDOWS_DEVICE.test(stem)) stem = `_${stem}`;
	return stem.replace(/ /g, '_') || fallback;
}
