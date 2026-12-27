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

const int _zwnj = 0x200c;
const int _zwj = 0x200d;

/// Characters that draw nothing and can hide or reorder a name: bidi
/// controls, zero-width marks, tags.
bool _isInvisible(int cp) =>
    cp == 0xad ||
    cp == 0x61c ||
    cp == 0x180e ||
    (cp >= 0x200b && cp <= 0x200f) ||
    (cp >= 0x202a && cp <= 0x202e) ||
    (cp >= 0x2060 && cp <= 0x206f) ||
    cp == 0xfeff ||
    (cp >= 0xfff9 && cp <= 0xfffb) ||
    (cp >= 0x1d173 && cp <= 0x1d17a) ||
    (cp >= 0xe0000 && cp <= 0xe007f);

/// Arabic to Sinhala, Myanmar, Khmer to Mongolian, and the Arabic
/// presentation forms.
bool _isJoiningScript(int cp) =>
    (cp >= 0x600 && cp <= 0xdff && cp != 0x61c) ||
    (cp >= 0x1000 && cp <= 0x109f) ||
    (cp >= 0x1780 && cp <= 0x18af && cp != 0x180e) ||
    (cp >= 0xfb50 && cp <= 0xfdff) ||
    (cp >= 0xfe70 && cp <= 0xfefc);

/// The vowel-killing sign after which a joiner picks the letter's form, even
/// at the end of a word.
bool _isVirama(int cp) =>
    (cp >= 0x900 && cp <= 0xd7f && (cp & 0x7f) == 0x4d) || cp == 0xdca;

bool _isPictograph(int cp) =>
    (cp >= 0x2190 && cp <= 0x2bff) || (cp >= 0x1f000 && cp <= 0x1faff);

bool _joinerIsNeeded(int joiner, int before, int after) {
  if (_isVirama(before) ||
      (_isJoiningScript(before) && _isJoiningScript(after))) {
    return true;
  }
  return joiner == _zwj &&
      (_isPictograph(before) || before == 0xfe0f) &&
      _isPictograph(after);
}

String _dropInvisible(String name) {
  final cps = name.runes.toList();
  final kept = StringBuffer();
  var before = 0;
  for (var i = 0; i < cps.length; i++) {
    final cp = cps[i];
    final joins = cp == _zwnj || cp == _zwj;
    final after = i + 1 < cps.length ? cps[i + 1] : 0;
    if (joins ? !_joinerIsNeeded(cp, before, after) : _isInvisible(cp)) {
      continue;
    }
    kept.writeCharCode(cp);
    before = cp;
  }
  return kept.toString();
}

/// A file name (without its extension) made from a title a person wrote.
/// Only what a filesystem refuses goes: path separators, the characters
/// Windows reserves, control characters, dots and spaces at either end, and
/// anything past [fileStemMaxBytes] of UTF-8 (most filesystems stop at 255
/// bytes, and the extension needs room). Letters in every script stay.
/// Invisible format characters go too, since they can disguise a name; a
/// zero-width joiner or non-joiner stays only where it changes what is drawn.
String safeFileStem(String name, String fallback) {
  final kept = StringBuffer();
  for (final cp in _dropInvisible(name).runes) {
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
  var stem = _dropInvisible(cut.toString()).replaceAll(_edges, '');
  if (_windowsDevice.hasMatch(stem)) stem = '_$stem';
  stem = stem.replaceAll(' ', '_');
  return stem.isEmpty ? fallback : stem;
}
