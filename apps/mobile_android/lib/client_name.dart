/// A connected app picks its own name when it registers, so the name is text a
/// stranger wrote. Every place that shows it reads it through here: control,
/// zero-width and text-direction characters are removed, runs of space become
/// one, and it is cut to 60 characters.
///
/// Web twin: `apps/web/src/lib/oauth/client_name.ts`.
library;

const int kClientNameMax = 60;

final RegExp _space = RegExp(r'[\s\p{Zl}\p{Zp}]+', unicode: true);
final RegExp _unseen = RegExp(r'[\p{Cc}\p{Cf}\p{Co}\p{Cs}]', unicode: true);

String? clientDisplayName(Object? raw) {
  if (raw is! String) return null;
  final clean = raw.replaceAll(_space, ' ').replaceAll(_unseen, '').trim();
  final chars = clean.runes;
  final name = chars.length > kClientNameMax
      ? '${String.fromCharCodes(chars.take(kClientNameMax - 1)).trimRight()}…'
      : clean;
  return name.isEmpty ? null : name;
}
