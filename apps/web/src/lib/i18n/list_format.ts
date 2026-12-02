import { activeFormatLocale } from '#lib/format/time.ts';

// A list of localised names is the locale's to punctuate, never a literal
// ", ": Japanese runs it with "、", German and French put their own word for
// "and" before the last item, Spanish turns "y" into "e" before an "i" sound
// (decisions § 2717). `and` is the sentence's list ("Hill block and Winter
// base"); `plain` is the same run without the last conjunction, for facts in
// a screen-reader label or numbers in a short label ("CP 1, 3"). The phone
// builds the same strings from its ARB templates in
// apps/mobile_android/lib/l10n/list_format.dart.
export type ListKind = 'and' | 'plain';

const conjunctions = new Map<string, Intl.ListFormat>();
const separators = new Map<string, string>();

function conjunction(locale: string | undefined): Intl.ListFormat {
	const key = locale ?? '';
	let f = conjunctions.get(key);
	if (!f) {
		f = new Intl.ListFormat(locale, { type: 'conjunction', style: 'long' });
		conjunctions.set(key, f);
	}
	return f;
}

/// The separator the locale puts between two items before the last, read off
/// the conjunction so it is CLDR's rather than a catalogue's copy of it.
function plainSeparator(locale: string | undefined): string {
	const key = locale ?? '';
	let sep = separators.get(key);
	if (sep === undefined) {
		const parts = conjunction(locale).formatToParts(['a', 'b', 'c']);
		sep = parts.find((p) => p.type === 'literal')?.value ?? ', ';
		separators.set(key, sep);
	}
	return sep;
}

export function formatList(
	items: readonly string[],
	kind: ListKind = 'and',
	locale: string | undefined = activeFormatLocale(),
): string {
	if (kind === 'plain') return items.join(plainSeparator(locale));
	return conjunction(locale).format(items);
}
