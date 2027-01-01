/// `spokenUnits` — text people type, made ready for a voice.
///
/// Dart twin: apps/mobile_android/lib/spoken_units.dart. Keep in lockstep.

// The character before the number is captured, where the Dart half looks
// behind: a lookbehind is a syntax error in Safari before 16.4, and would take
// the page that imports this down with it.
const ABBREVIATED_UNIT =
	/(^|[^\p{L}\d./,])(\d+(?:[.,]\d+)?)(\s?)(s|secs?|mins?|hrs?|kgs?|lbs?)(?![\p{L}\d'’])/giu;

const UNIT_WORDS: Record<string, string> = {
	s: 'second',
	sec: 'second',
	min: 'minute',
	hr: 'hour',
	kg: 'kilogram',
	lb: 'pound'
};

/// `text` with a number's short unit spelled out: an engine reads "10 s" as
/// "ten ess". The text on screen stays as typed.
///
/// English only: another language is returned as typed, because its short
/// forms and plurals are its own. "m" is left alone, since it is metres or
/// minutes, and so is a decade ("1980s").
export function spokenUnits(text: string, localeTag: string): string {
	if (!localeTag.toLowerCase().startsWith('en')) return text;
	return text.replace(
		ABBREVIATED_UNIT,
		(whole: string, before: string, number: string, space: string, written: string) => {
			let unit = written.toLowerCase();
			if (unit === 's') {
				if (written !== 's') return whole;
				if (space === '' && /^(1[89]|20)\d0$/.test(number)) return whole;
			} else if (unit.endsWith('s')) {
				unit = unit.slice(0, -1);
			}
			return `${before}${number} ${UNIT_WORDS[unit]}${number === '1' ? '' : 's'}`;
		}
	);
}
