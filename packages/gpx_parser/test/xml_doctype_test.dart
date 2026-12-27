import 'dart:io';

import 'package:gpx_parser/gpx_parser.dart';
import 'package:gpx_parser/src/xml_doctype.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

/// Files the parser reads today, DOCTYPE and all.
const _readToday = [
  '<!DOCTYPE a><a/>',
  '<?xml version="1.0"?>\n<!-- <!DOCTYPE b [ -->\n<!DOCTYPE a>\n<a/>',
  '<!DOCTYPE a SYSTEM "x>y[">\n<a>t</a>',
  '<!DOCTYPE a PUBLIC "-//x//y" \'http://x/y.dtd\' [ ]><a/>',
  '<!DOCTYPE a [ <!-- ] --> <!ENTITY x "]>"> <?p ]> ?> %y; ]  ><a>&x;</a>',
  '<!DOCTYPE a [ <!-- ]><a/>',
  "<!DOCTYPE a [ <!ENTITY x ' > ]><a/>",
  '<!DOCTYPE a [ <!ELEMENT b (c)> <!ATTLIST b c CDATA "]"> ]><a/>',
  "<a t='<!DOCTYPE a>' u=\">\"><![CDATA[<!DOCTYPE a [ ]]></a>",
  '<a><!-- <!DOCTYPE a [ --><?p <!DOCTYPE a [ ?></a>',
];

void main() {
  for (final xml in _readToday) {
    test('reads the same: $xml', () {
      final now = parseXml(xml);
      final before = XmlDocument.parse(xml);
      expect(now.rootElement.toXmlString(), before.rootElement.toXmlString());
      expect(now.children.whereType<XmlDoctype>(), isEmpty);
    });
  }

  for (final xml in [
    '<!DOCTYPE a [ <!ENTITY b "c"> <a/>',
    '<!DOCTYPE a "x><a/>',
    '<!DOCTYPE a><!DOCTYPE a><a/>',
    '<a><!DOCTYPE a><b/></a>',
    '<a/><!DOCTYPE a>',
  ]) {
    test('refuses, as before: $xml', () {
      expect(() => XmlDocument.parse(xml), throwsA(isA<XmlException>()));
      expect(() => parseXml(xml), throwsA(isA<XmlException>()));
      expect(() => RouteParser.routesFromGpx(xml), throwsA(isA<XmlException>()));
    });
  }

  // Counted, not timed: the parser is never given one of these, and the scan
  // gives up at a fixed amount of work for each character.
  for (final unit in ['<!ENTITY a ', '<!ENTITY a "', '<!-- ', '<?p ', '"', "<!ATTLIST '"]) {
    for (final lead in ['', '<a>']) {
      test('$lead with an unclosed DOCTYPE of $unit is refused unread', () {
        final xml = '$lead<!DOCTYPE a [${unit * 20000}';
        expect(
            () => withoutDoctype(xml),
            throwsA(isA<XmlParserException>()
                .having((e) => e.message, 'message', 'Unusable DOCTYPE')));
      });
    }
  }

  test('a file full of declarations costs a few looks a character', () {
    final xml = '<!DOCTYPE a [${'<!ENTITY a "b]>"> <!-- ] -->\n' * 20000}]><a/>';
    final scan = withoutDoctype(xml);
    expect(scan.text, '<a/>');
    expect(scan.looked, lessThan(3 * xml.length));
  });

  test('every read goes through it', () {
    final source = File('lib/src/route_parser.dart').readAsStringSync();
    expect(source, isNot(contains('XmlDocument.parse(')));
  });
}
