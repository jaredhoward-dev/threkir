/// [spokenUnits] — text people type, made ready for a voice.
///
/// TypeScript twin: apps/web/src/lib/i18n/spoken_units.ts. Keep in lockstep.
library;

final _abbreviatedUnit = RegExp(
    r"(?<![\p{L}\d./,])(\d+(?:[.,]\d+)?)(\s?)(s|secs?|mins?|hrs?|kgs?|lbs?)(?![\p{L}\d'’])",
    unicode: true,
    caseSensitive: false);

const _unitWords = {
  's': 'second',
  'sec': 'second',
  'min': 'minute',
  'hr': 'hour',
  'kg': 'kilogram',
  'lb': 'pound',
};

/// [text] with a number's short unit spelled out for the voice: an engine
/// reads "10 s" as "ten ess". For text people type (a movement's cue, a note
/// beside a run); the text on screen stays as typed.
///
/// English only: another language is returned as typed, because its short
/// forms and plurals are its own. "m" is left alone, since it is metres or
/// minutes, and so is a decade ("1980s").
String spokenUnits(String text, String localeTag) {
  if (!localeTag.toLowerCase().startsWith('en')) return text;
  return text.replaceAllMapped(_abbreviatedUnit, (m) {
    final number = m[1]!;
    var unit = m[3]!.toLowerCase();
    if (unit == 's') {
      if (m[3] != 's') return m[0]!;
      if (m[2]!.isEmpty && RegExp(r'^(1[89]|20)\d0$').hasMatch(number)) {
        return m[0]!;
      }
    } else if (unit.endsWith('s')) {
      unit = unit.substring(0, unit.length - 1);
    }
    return '$number ${_unitWords[unit]}${number == '1' ? '' : 's'}';
  });
}
