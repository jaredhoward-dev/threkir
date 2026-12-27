/// Reads the source of a park course closure back out of
/// `park_courses.status_note`, so it is shown as a link rather than as an
/// address in the sentence (decisions § 3383).
///
/// Parity pair with `apps/web/src/lib/parks/closure_note.ts`; both tests read
/// `fixtures/closure_note_cases.json`.
library;

typedef ClosureSource = ({String name, String url});

/// `text` is the note without its source, or the whole note when it names none.
typedef ClosureNote = ({String text, ClosureSource? source});

final _sourceTail = RegExp(r'^([\s\S]*?)\s*\bSource: ([^,\n]{1,80}), (\S+)$');
final _httpStart = RegExp(r'^https?://', caseSensitive: false);

/// The address as the browser will follow it, or null unless it is a plain
/// http(s) address with a host and no sign-in part.
String? _httpAddress(String raw) {
  if (!_httpStart.hasMatch(raw) || raw.contains(r'\')) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  return (uri.path.isEmpty ? uri.replace(path: '/') : uri).toString();
}

ClosureNote readClosureNote(String? note) {
  final whole = note?.trim() ?? '';
  final found = _sourceTail.firstMatch(whole);
  if (found == null) return (text: whole, source: null);
  final url = _httpAddress(found.group(3)!);
  final name = found.group(2)!.trim();
  if (url == null || name.isEmpty) return (text: whole, source: null);
  return (text: found.group(1)!, source: (name: name, url: url));
}
