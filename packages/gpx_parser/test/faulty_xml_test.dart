import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:gpx_parser/gpx_parser.dart';
import 'package:test/test.dart';
import 'package:xml/xml.dart';

/// Files a strict parser refuses, read here as they stand. The web importer
/// repairs them first (`integrations/xml_repair.ts`) and runs the same fixture
/// in `strava_archive_xml_members.test.ts`, so both clients give one answer.
void main() {
  final cases = (jsonDecode(File('test/fixtures/faulty_xml.json')
          .readAsStringSync()) as List)
      .cast<Map<String, dynamic>>();

  List<Route> read(Map<String, dynamic> c) => switch (c['format']) {
        'gpx' => RouteParser.routesFromGpx(c['xml'] as String),
        'tcx' => RouteParser.routesFromTcx(c['xml'] as String),
        _ => RouteParser.routesFromKml(c['xml'] as String),
      };

  for (final c in cases) {
    test(c['label'] as String, () {
      if (c['name'] == null) {
        expect(() => read(c), throwsA(isA<XmlException>()));
        return;
      }
      final route = read(c).single;
      expect(route.name, c['name']);
      expect(route.waypoints.map((w) => w.lat), [51.5, 51.501, 51.502]);
      expect(
        route.waypoints.map((w) => w.bpm),
        c['format'] == 'kml' ? [null, null, null] : [140, 141, 142],
      );
    });
  }
}
