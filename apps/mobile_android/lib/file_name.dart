const int fileStemMaxBytes = 200;

const Set<int> _refused = {
  0x3c, // <
  0x3e, // >
  0x3a, // :
  0x22, // "
  0x2f, // /
  0x5c, // \
  0x7c, // |
  0x3f, // ?
  0x2a, // *
};
final RegExp _edges = RegExp(r'^[ .]+|[ .]+$');
final RegExp _windowsDevice = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?$',
  caseSensitive: false,
);

int _utf8Length(int codePoint) {
  if (codePoint < 0x80) return 1;
  if (codePoint < 0x800) return 2;
  if (codePoint < 0x10000) return 3;
  return 4;
}

/// A file name (without its extension) made from a title a person wrote.
/// Only what a filesystem refuses goes: path separators, the characters
/// Windows reserves, control characters, dots and spaces at either end, and
/// anything past [fileStemMaxBytes] of UTF-8 (most filesystems stop at 255
/// bytes, and the extension needs room). Letters in every script stay.
String safeFileStem(String name, String fallback) {
  final kept = StringBuffer();
  for (final cp in name.runes) {
    final refused = cp < 0x20 ||
        (cp >= 0x7f && cp <= 0x9f) ||
        (cp >= 0xd800 && cp <= 0xdfff) ||
        _refused.contains(cp);
    kept.writeCharCode(refused ? 0x20 : cp);
  }
  final folded = kept
      .toString()
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_edges, '');

  final cut = StringBuffer();
  var bytes = 0;
  for (final cp in folded.runes) {
    bytes += _utf8Length(cp);
    if (bytes > fileStemMaxBytes) break;
    cut.writeCharCode(cp);
  }
  var stem = cut.toString().replaceAll(_edges, '');
  if (_windowsDevice.hasMatch(stem)) stem = '_$stem';
  stem = stem.replaceAll(' ', '_');
  return stem.isEmpty ? fallback : stem;
}
