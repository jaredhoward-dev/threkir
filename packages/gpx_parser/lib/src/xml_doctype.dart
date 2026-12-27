import 'package:xml/xml.dart';

/// [XmlDocument.parse] on [xml] without its DOCTYPE.
///
/// The `xml` package reads a declaration in the DOCTYPE to the end of the text
/// before it gives up on it, and does so for each one, so an unclosed DOCTYPE
/// of many declarations takes time that grows with the square of its length:
/// seconds of a frozen phone for a small file (decisions § 3421). It also
/// ignores what a DOCTYPE declares, entities included, so nothing is lost
/// without it.
XmlDocument parseXml(String xml) => XmlDocument.parse(withoutDoctype(xml).text);

/// [xml] without its DOCTYPE, and how many characters were looked at to find
/// it, which is never more than [_workPerCharacter] for each of its own.
///
/// Throws an [XmlParserException] for a DOCTYPE that never closes, a second
/// one, or one inside or after the root element: the parser refuses all three.
({String text, int looked}) withoutDoctype(String xml) {
  if (!xml.contains(_open)) return (text: xml, looked: 0);
  return _DoctypeScan(xml).run();
}

const _open = '<!DOCTYPE';
const _workPerCharacter = 16;

class _DoctypeScan {
  _DoctypeScan(this.xml) : _left = xml.length * _workPerCharacter;

  final String xml;
  int _left;

  int get _looked => xml.length * _workPerCharacter - _left;

  static final _declaration = RegExp('<!(?:ELEMENT|ATTLIST|ENTITY|NOTATION)');

  Never _refuse(int at) =>
      throw XmlParserException('Unusable DOCTYPE', buffer: xml, position: at);

  void _spend(int characters, int at) {
    _left -= characters;
    if (_left < 0) _refuse(at);
  }

  /// Where the next [mark] from [from] ends, or null.
  int? _past(String mark, int from) {
    final at = xml.indexOf(mark, from);
    _spend((at < 0 ? xml.length : at + mark.length) - from, from);
    return at < 0 ? null : at + mark.length;
  }

  ({String text, int looked}) run() {
    (int, int)? doctype;
    var inRoot = false;
    int? at = 0;
    while (at != null) {
      final next = _past('<', at);
      if (next == null) break;
      final start = next - 1;
      if (xml.startsWith('<!--', start)) {
        at = _past('-->', start + 4);
      } else if (xml.startsWith('<![CDATA[', start)) {
        at = _past(']]>', start);
      } else if (xml.startsWith('<?', start)) {
        at = _past('?>', start);
      } else if (xml.startsWith(_open, start)) {
        if (inRoot || doctype != null) _refuse(start);
        final end = _doctypeEnd(start);
        doctype = (start, end);
        at = end;
      } else {
        inRoot = true;
        at = _closing('>', start);
      }
    }
    final (start, end) = doctype ?? (0, 0);
    return (text: xml.replaceRange(start, end, ''), looked: _looked);
  }

  int _doctypeEnd(int start) {
    int? at = start + _open.length;
    while (at != null && at < xml.length) {
      _spend(1, start);
      switch (xml[at]) {
        case '>':
          return at + 1;
        case '"' || "'":
          at = _past(xml[at], at + 1);
        case '[':
          at = _subsetEnd(at + 1);
        default:
          at++;
      }
    }
    _refuse(start);
  }

  /// Past the `]` that ends the declarations from [from]. A `]` in a comment, a
  /// processing instruction or a declaration does not; one that never closes is
  /// plain text, as the parser reads it.
  int? _subsetEnd(int from) {
    var at = from;
    while (at < xml.length) {
      _spend(1, at);
      final c = xml[at];
      if (c == ']') return at + 1;
      int? past;
      if (c == '<') {
        if (_declaration.matchAsPrefix(xml, at) case final m?) {
          past = _closing('>', m.end);
        } else if (xml.startsWith('<!--', at)) {
          past = _past('-->', at + 4);
        } else if (xml.startsWith('<?', at)) {
          past = _past('?>', at + 2);
        }
      }
      at = past ?? at + 1;
    }
    return null;
  }

  /// Past the next [mark] from [from] that is not between quotes.
  int? _closing(String mark, int from) {
    var at = from;
    while (at < xml.length) {
      _spend(1, at);
      final c = xml[at];
      if (c == mark) return at + 1;
      at = (c == '"' || c == "'" ? _past(c, at + 1) : null) ?? at + 1;
    }
    return null;
  }
}
