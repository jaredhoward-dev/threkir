/// The one count behind every capped text field (decisions § 3492).
///
/// Postgres `char_length` counts code points. Flutter's `maxLength` counts
/// grapheme clusters, so it lets through joined emoji the server refuses, and
/// `String.length` counts UTF-16 units, which refuses emoji the server takes.
///
/// Dart twin of `apps/web/src/lib/util/char_limit.ts`.
library;

int charCount(String? text) => text?.runes.length ?? 0;

bool withinChars(String? text, int max) => charCount(text) <= max;

/// The first [max] characters. For text the app fills in itself or a last
/// bound before a server's own, never for what a person typed or pasted: that
/// is refused with a message and kept.
String clampChars(String text, int max) => withinChars(text, max)
    ? text
    : String.fromCharCodes(text.runes.take(max));
