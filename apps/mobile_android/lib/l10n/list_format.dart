import 'gen/app_localizations.dart';

/// How [formatList] joins its items: [and] is the sentence's list ("Hill
/// block and Winter base"); [plain] is the same run without the last
/// conjunction, for facts in a screen-reader label or numbers in a short
/// label ("CP 1, 3").
enum ListKind { and, plain }

/// A list of localised names is the locale's to punctuate, never a literal
/// ", ": Japanese runs it with "、", German and French put their own word for
/// "and" before the last item, Spanish turns "y" into "e" before an "i" sound
/// (decisions § 2717). Dart's intl has no list formatter, so the three CLDR
/// patterns live in the ARBs (`listAndPair`, `listAndMiddle`, `listAndEnd`)
/// and this applies them as ICU does. Web twin: apps/web/src/lib/i18n/
/// list_format.ts, on `Intl.ListFormat`; its test holds every ARB's
/// templates to the browser's output.
String formatList(
  AppLocalizations l10n,
  List<String> items, {
  ListKind kind = ListKind.and,
}) {
  if (items.isEmpty) return '';
  if (items.length == 1) return items.first;
  if (kind == ListKind.plain) {
    return items.reduce((a, b) => l10n.listAndMiddle(a, b));
  }
  final last = items.last;
  if (items.length == 2) {
    return _apply(l10n, l10n.listAndPair(_a, _b), items.first, last);
  }
  final end = _apply(l10n, l10n.listAndEnd(_a, _b), items[items.length - 2], last);
  return items
      .sublist(0, items.length - 2)
      .reversed
      .fold(end, (rest, item) => l10n.listAndMiddle(item, rest));
}

const _a = '\u0000';
const _b = '\u0001';

/// Fills a pattern read with sentinels, after Spanish's "y" becomes "e"
/// before a word that starts with an "i" sound ("e hijo", but "y hielo"),
/// the rule ICU applies to the same CLDR pattern.
String _apply(AppLocalizations l10n, String pattern, String first, String last) {
  var p = pattern;
  if (l10n.localeName.split('_').first == 'es' && _spanishE.hasMatch(last)) {
    p = p.replaceFirst('$_a y $_b', '$_a e $_b');
  }
  return p.replaceFirst(_a, first).replaceFirst(_b, last);
}

final _spanishE = RegExp(r'^(?:i|hi$|hi[^ae])', caseSensitive: false);
