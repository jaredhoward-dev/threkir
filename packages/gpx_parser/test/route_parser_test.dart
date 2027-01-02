import 'dart:convert';
import 'dart:typed_data';

import 'package:core_models/core_models.dart' show Route, Waypoint;
import 'package:gpx_parser/gpx_parser.dart';
import 'package:test/test.dart';

const _equatorOneThousandthDeg = 111.1949;

void main() {
  // Issue #1297: a course file sampled from a DEM wobbles a metre or two
  // between points, and the importer summed every rise (Honolulu's GPX read
  // 267 m of climb against 139 m through a 3 m band). A 40 m climb then a
  // flat, with a 2 m wobble on every other point, sums to 120 m raw. Mirrors
  // apps/web/src/lib/integrations/import_elevation.test.ts.
  group('imported climb goes through the noise band', () {
    Map<String, dynamic> wobblyCourse() => {
          'type': 'Feature',
          'properties': {'name': 'Ele test'},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (var i = 0; i <= 100; i++)
                [i * 0.001, 0, (i <= 40 ? 10 + i : 50) + (i.isOdd ? 2 : 0)],
            ],
          },
        };

    test('a wobbly 40 m climb reads 42 m, not the 120 m raw sum', () {
      final r = RouteParser.fromGeoJson(wobblyCourse());
      expect(r.elevationGainMetres, 42);
    });

    test('a rise inside the noise band is not climb', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"><ele>100</ele></trkpt>
  <trkpt lat="0.0" lon="0.001"><ele>102</ele></trkpt>
  <trkpt lat="0.0" lon="0.002"><ele>100</ele></trkpt>
  <trkpt lat="0.0" lon="0.003"><ele>102.5</ele></trkpt>
</trkseg></trk></gpx>''';
      expect(RouteParser.fromGpx(gpx).elevationGainMetres, 0);
    });
  });

  test('every parsed route gets its own uuid, as routes.id requires', () {
    final routes = RouteParser.routesFromGpx('<gpx>'
        '${[for (var i = 0; i < 20; i++) '<trk><trkseg>'
            '<trkpt lat="10.0" lon="$i"/><trkpt lat="10.1" lon="$i"/>'
            '</trkseg></trk>'].join()}</gpx>');
    expect(routes, hasLength(20));
    expect(routes.map((r) => r.id).toSet(), hasLength(20));
    for (final r in routes) {
      expect(
          r.id,
          matches(RegExp(
              r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    }
  });

  group('RouteParser.fromGpx', () {
    test('parses trkpt nodes with elevation, summing distance', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1">
  <metadata><name>Morning Run</name></metadata>
  <trk><trkseg>
    <trkpt lat="0.0" lon="0.0"><ele>10.0</ele></trkpt>
    <trkpt lat="0.0" lon="0.001"><ele>15.0</ele></trkpt>
    <trkpt lat="0.0" lon="0.002"><ele>12.0</ele></trkpt>
  </trkseg></trk>
</gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, 'Morning Run');
      expect(r.waypoints, hasLength(3));
      expect(r.waypoints[0].lat, 0.0);
      expect(r.waypoints[0].lng, 0.0);
      expect(r.waypoints[0].elevationMetres, 10.0);
      expect(r.distanceMetres, closeTo(2 * _equatorOneThousandthDeg, 0.01));
      expect(r.elevationGainMetres, 5.0);
    });

    test('falls back to rtept when no trkpt is present', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><rte>
  <name>Planned Loop</name>
  <rtept lat="0.0" lon="0.0"/>
  <rtept lat="0.0" lon="0.001"/>
</rte></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, 'Planned Loop');
      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('falls back to wpt when no trkpt or rtept', () {
      const gpx = '''<?xml version="1.0"?>
<gpx>
  <wpt lat="0.0" lon="0.0"/>
  <wpt lat="0.0" lon="0.001"/>
</gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('skips trkpt with non-numeric lat or lon', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"/>
  <trkpt lat="bad" lon="0.001"/>
  <trkpt lat="0.0" lon="0.002"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[1].lng, 0.002);
    });

    test('defaults name to "Imported route" when no <name> tag exists', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, 'Imported route');
    });

    test('uses the track name, not a <wpt> label appearing earlier in the doc', () {
      // The bug: the route name was the first <name> ANYWHERE, so a
      // waypoint label that precedes the track shadowed the real name.
      const gpx = '''<?xml version="1.0"?>
<gpx>
  <wpt lat="0.0" lon="0.0"><name>Start Flag</name></wpt>
  <trk><name>Saturday Long Run</name><trkseg>
    <trkpt lat="0.0" lon="0.0"/>
    <trkpt lat="0.0" lon="0.001"/>
  </trkseg></trk>
</gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, 'Saturday Long Run');
      expect(r.waypoints, hasLength(2));
    });

    test('ignores a per-trkpt <name> when the track itself has no name', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"><name>Mile 1 marker</name></trkpt>
  <trkpt lat="0.0" lon="0.001"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, 'Imported route');
    });

    test('elevationGain ignores descents — only positive deltas counted', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"><ele>100</ele></trkpt>
  <trkpt lat="0.0" lon="0.001"><ele>110</ele></trkpt>
  <trkpt lat="0.0" lon="0.002"><ele>50</ele></trkpt>
  <trkpt lat="0.0" lon="0.003"><ele>70</ele></trkpt>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.elevationGainMetres, closeTo(30.0, 1e-9));
    });

    test('parses <time> on each trkpt into Waypoint.timestamp', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
  <trkpt lat="0" lon="0"><time>2026-04-09T07:30:00Z</time></trkpt>
  <trkpt lat="0" lon="0.001"><time>2026-04-09T07:30:30Z</time></trkpt>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints[0].timestamp, DateTime.utc(2026, 4, 9, 7, 30, 0));
      expect(r.waypoints[1].timestamp, DateTime.utc(2026, 4, 9, 7, 30, 30));
    });

    test('trkpt without <time> leaves timestamp null', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><trk><trkseg>
  <trkpt lat="0" lon="0"><ele>10</ele></trkpt>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);
      expect(r.waypoints.single.timestamp, isNull);
    });

    test('returns empty waypoint list when GPX has no points at all', () {
      const gpx = '''<?xml version="1.0"?>
<gpx><metadata><name>Empty</name></metadata></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, 'Empty');
      expect(r.waypoints, isEmpty);
      expect(r.distanceMetres, 0.0);
      expect(r.elevationGainMetres, 0.0);
    });
  });

  group('RouteParser.waypointsFromGpx', () {
    const line = '<trk><trkseg><trkpt lat="1" lon="2"/>'
        '<trkpt lat="1.1" lon="2"/></trkseg></trk>';

    test('reads the points beside a line as written, skipping a bad position',
        () {
      final points = RouteParser.waypointsFromGpx(
          '<gpx><wpt lat="1" lon="2"><name> Aid </name><cmt>c</cmt>'
          '<desc>d</desc><sym>Water</sym><type>t</type></wpt>'
          '<wpt lat="91" lon="2"><name>Nowhere</name></wpt>$line</gpx>');
      final p = points.single;
      expect((p.lat, p.lng, p.name, p.cmt, p.desc, p.sym, p.type),
          (1.0, 2.0, 'Aid', 'c', 'd', 'Water', 't'));
    });

    test('is empty when the points are the line', () {
      const points = '<gpx><wpt lat="1" lon="2"/><wpt lat="1.1" lon="2"/></gpx>';
      expect(RouteParser.waypointsFromGpx(points), isEmpty);
      expect(RouteParser.routesFromGpx(points).single.waypoints, hasLength(2));
    });

    test('a namespace prefix on every element changes nothing', () {
      final prefixed = '<gpx>'
              '<wpt lat="1" lon="2"><name>Aid</name></wpt>$line</gpx>'
          .replaceAllMapped(RegExp('(</?)(?=[a-z])'), (m) => '${m[1]}g:')
          .replaceFirst('<g:gpx>', '<g:gpx xmlns:g="http://x">');
      expect(RouteParser.waypointsFromGpx(prefixed).single.name, 'Aid');
      expect(
          RouteParser.routesFromGpx(prefixed).single.waypoints, hasLength(2));
    });
  });

  group('RouteParser.routesFromGpx — one route per track', () {
    const twoTracks = '''<?xml version="1.0"?>
<gpx version="1.1">
  <trk><name>London loop</name><trkseg>
    <trkpt lat="51.5000" lon="-0.1200"/><trkpt lat="51.5010" lon="-0.1200"/>
  </trkseg></trk>
  <trk><name>NYC loop</name><trkseg>
    <trkpt lat="40.7000" lon="-74.0000"/><trkpt lat="40.7010" lon="-74.0000"/>
  </trkseg></trk>
</gpx>''';

    test('two tracks stay two routes, with no leg between them', () {
      // Regression: trkpt was collected document-wide, so these imported as
      // ONE 4-point route with a ~5,500 km transatlantic leg — which also
      // poisoned its distance, elevation and map.
      final routes = RouteParser.routesFromGpx(twoTracks);
      expect(routes.length, 2);
      expect(routes[0].name, 'London loop');
      expect(routes[1].name, 'NYC loop');
      for (final r in routes) {
        expect(r.waypoints.length, 2);
        expect(r.distanceMetres, lessThan(1000),
            reason: 'each loop is metres across, not thousands of km');
      }
    });

    test('fromGpx keeps the first track for single-route callers', () {
      final route = RouteParser.fromGpx(twoTracks);
      expect(route.name, 'London loop');
      expect(route.waypoints.length, 2);
      expect(route.distanceMetres, lessThan(1000));
    });

    test('a single-track file is unchanged', () {
      const one = '''<?xml version="1.0"?>
<gpx><trk><name>Solo</name><trkseg>
<trkpt lat="51.5" lon="-0.12"/><trkpt lat="51.501" lon="-0.12"/>
</trkseg></trk></gpx>''';
      final routes = RouteParser.routesFromGpx(one);
      expect(routes.length, 1);
      expect(routes.single.name, 'Solo');
    });

    test('several segments inside ONE track stay one route', () {
      const segs = '''<?xml version="1.0"?>
<gpx><trk><name>Paused run</name>
<trkseg><trkpt lat="51.5" lon="-0.12"/><trkpt lat="51.501" lon="-0.12"/></trkseg>
<trkseg><trkpt lat="51.502" lon="-0.12"/></trkseg>
</trk></gpx>''';
      final routes = RouteParser.routesFromGpx(segs);
      expect(routes.length, 1);
      expect(routes.single.waypoints.length, 3);
    });

    test('rte and loose wpt files still parse', () {
      const rte = '''<?xml version="1.0"?>
<gpx><rte><name>Planned</name>
<rtept lat="51.5" lon="-0.12"/><rtept lat="51.501" lon="-0.12"/>
</rte></gpx>''';
      expect(RouteParser.routesFromGpx(rte).single.name, 'Planned');
      const wpts = '''<?xml version="1.0"?>
<gpx><wpt lat="51.5" lon="-0.12"/><wpt lat="51.501" lon="-0.12"/></gpx>''';
      expect(RouteParser.routesFromGpx(wpts).single.waypoints.length, 2);
    });
  });

  group('RouteParser.routesFromKml — scoped to LineStrings', () {
    test('a Point placemark before the line no longer wins', () {
      // Regression: the first <coordinates> anywhere won, so a Google My Maps
      // export whose "start pin" precedes the track imported as a single
      // point with zero distance and the real line vanished.
      const kml = '''<?xml version="1.0"?>
<kml><Document><name>My map</name>
  <Placemark><name>Start pin</name><Point>
    <coordinates>-0.1200,51.5000,0</coordinates></Point></Placemark>
  <Placemark><name>The route</name><LineString>
    <coordinates>-0.1200,51.5000,0 -0.1210,51.5010,0 -0.1220,51.5020,0</coordinates>
  </LineString></Placemark>
</Document></kml>''';
      final routes = RouteParser.routesFromKml(kml);
      expect(routes.length, 1);
      expect(routes.single.name, 'The route');
      expect(routes.single.waypoints.length, 3);
      expect(routes.single.distanceMetres, greaterThan(0));
      expect(RouteParser.fromKml(kml).waypoints.length, 3);
    });

    test('two LineStrings become two routes', () {
      const kml = '''<?xml version="1.0"?>
<kml><Document>
  <Placemark><name>A</name><LineString><coordinates>
    -0.12,51.5,0 -0.121,51.501,0</coordinates></LineString></Placemark>
  <Placemark><name>B</name><LineString><coordinates>
    -74.0,40.7,0 -74.001,40.701,0</coordinates></LineString></Placemark>
</Document></kml>''';
      final routes = RouteParser.routesFromKml(kml);
      expect(routes.map((r) => r.name).toList(), ['A', 'B']);
      for (final r in routes) {
        expect(r.distanceMetres, lessThan(1000));
      }
    });

    test('a document with no LineString yields no routes', () {
      const kml = '''<?xml version="1.0"?>
<kml><Document><Placemark><Point>
<coordinates>-0.12,51.5,0</coordinates></Point></Placemark></Document></kml>''';
      expect(RouteParser.routesFromKml(kml), isEmpty);
      expect(RouteParser.fromKml(kml).waypoints, isEmpty);
    });
  });

  // The same documents the web importer reads this way
  // (apps/web/src/lib/integrations/import.ts, parseKml / parseTcx).
  group('multi-route files read as on web', () {
    test('a KML Placemark of several lines is one route, joined in order', () {
      final routes = RouteParser.routesFromKml('''<?xml version="1.0"?>
<kml><Document><name>Map</name>
  <Placemark><name>Split loop</name><MultiGeometry>
    <LineString><coordinates>20.0,10.0 20.001,10.0</coordinates></LineString>
    <LineString><coordinates>20.002,10.0 20.003,10.0</coordinates></LineString>
  </MultiGeometry></Placemark>
  <Placemark><LineString><coordinates>21.0,11.0 21.001,11.0</coordinates>
  </LineString></Placemark>
  <Placemark><name>Stub</name><LineString><coordinates>22.0,12.0</coordinates>
  </LineString></Placemark>
</Document></kml>''');
      expect(routes.map((r) => r.name), ['Split loop', 'Map']);
      expect(routes.first.waypoints.map((w) => w.lng),
          [20.0, 20.001, 20.002, 20.003]);
    });

    test('a KML with no Placemark reads its bare coordinates as one route', () {
      final routes = RouteParser.routesFromKml(
          '<kml><Document><LineString><coordinates>20.0,10.0 20.001,10.0'
          '</coordinates></LineString></Document></kml>');
      expect(routes.single.waypoints, hasLength(2));
    });

    String point(double lng) => '<Trackpoint><Position><LatitudeDegrees>10.0'
        '</LatitudeDegrees><LongitudeDegrees>$lng</LongitudeDegrees></Position>'
        '</Trackpoint>';

    test('each TCX course and activity is its own route', () {
      final tcx = '<TrainingCenterDatabase>'
          '<Activities><Activity><Id>2026-01-01T00:00:00Z</Id><Lap><Track>'
          '${point(20.0)}${point(20.001)}</Track></Lap>'
          '<Creator><Name>Some watch</Name></Creator></Activity></Activities>'
          '<Courses><Course><Name>North</Name><Track>'
          '${point(21.0)}${point(21.001)}</Track></Course>'
          '<Course><Name>Empty</Name><Track></Track></Course>'
          '<Course><Name>South</Name><Track>'
          '${point(22.0)}${point(22.001)}${point(22.002)}</Track></Course>'
          '</Courses></TrainingCenterDatabase>';

      final routes = RouteParser.routesFromTcx(tcx);

      expect(routes.map((r) => r.name),
          ['Imported route', 'North', 'South'],
          reason: "an activity's Id is its start time, not a name, and the "
              "Creator's Name is the watch's");
      expect(routes.map((r) => r.waypoints.length), [2, 2, 3]);
      expect(routes.every((r) => r.distanceMetres < 1000), isTrue);
      expect(RouteParser.fromTcx(tcx).name, 'Imported route');
    });

    test('a TCX with no course or activity is one route', () {
      final routes = RouteParser.routesFromTcx(
          '<Track>${point(20.0)}${point(20.001)}</Track>');
      expect(routes.single.waypoints, hasLength(2));
    });
  });

  group('RouteParser.fromKml', () {
    test('parses LineString coordinates with elevation', () {
      const kml = '''<?xml version="1.0"?>
<kml><Document><name>KML Run</name><Placemark>
  <LineString><coordinates>
    0.0,0.0,10
    0.001,0.0,15
    0.002,0.0,12
  </coordinates></LineString>
</Placemark></Document></kml>''';

      final r = RouteParser.fromKml(kml);

      expect(r.name, 'KML Run');
      expect(r.waypoints, hasLength(3));
      expect(r.waypoints[0].lat, 0.0);
      expect(r.waypoints[0].lng, 0.0);
      expect(r.waypoints[0].elevationMetres, 10.0);
      expect(r.distanceMetres, closeTo(2 * _equatorOneThousandthDeg, 0.01));
      expect(r.elevationGainMetres, 5.0);
    });

    test('returns empty Route when no <coordinates> element present', () {
      const kml = '''<?xml version="1.0"?>
<kml><Document><name>No coords</name></Document></kml>''';

      final r = RouteParser.fromKml(kml);

      expect(r.name, 'No coords');
      expect(r.waypoints, isEmpty);
      expect(r.distanceMetres, 0.0);
    });

    test('silently drops triples with non-numeric values', () {
      const kml = '''<?xml version="1.0"?>
<kml><Placemark><LineString><coordinates>
  0.0,0.0
  bad,0.0
  0.001,0.0
</coordinates></LineString></Placemark></kml>''';

      final r = RouteParser.fromKml(kml);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[1].lng, 0.001);
    });

    test('handles coordinates without elevation — null on every waypoint', () {
      const kml = '''<?xml version="1.0"?>
<kml><Placemark><LineString><coordinates>
  0.0,0.0
  0.001,0.0
</coordinates></LineString></Placemark></kml>''';

      final r = RouteParser.fromKml(kml);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[0].elevationMetres, isNull);
      expect(r.elevationGainMetres, 0.0);
    });
  });

  group('RouteParser.fromTcx', () {
    test('parses Trackpoint Position with altitude and timestamp', () {
      const tcx = '''<?xml version="1.0"?>
<TrainingCenterDatabase><Activities><Activity><Lap><Track>
  <Trackpoint>
    <Time>2026-04-10T10:00:00Z</Time>
    <Position><LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.0</LongitudeDegrees></Position>
    <AltitudeMeters>10.0</AltitudeMeters>
  </Trackpoint>
  <Trackpoint>
    <Time>2026-04-10T10:00:30Z</Time>
    <Position><LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.001</LongitudeDegrees></Position>
    <AltitudeMeters>15.0</AltitudeMeters>
  </Trackpoint>
</Track></Lap></Activity></Activities></TrainingCenterDatabase>''';

      final r = RouteParser.fromTcx(tcx);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[0].timestamp, DateTime.utc(2026, 4, 10, 10, 0, 0));
      expect(r.waypoints[1].timestamp, DateTime.utc(2026, 4, 10, 10, 0, 30));
      expect(r.waypoints[0].elevationMetres, 10.0);
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
      expect(r.elevationGainMetres, 5.0);
    });

    test('skips Trackpoint with no Position element', () {
      const tcx = '''<?xml version="1.0"?>
<TrainingCenterDatabase><Activities><Activity><Lap><Track>
  <Trackpoint><Time>2026-04-10T10:00:00Z</Time></Trackpoint>
  <Trackpoint>
    <Position><LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.0</LongitudeDegrees></Position>
  </Trackpoint>
</Track></Lap></Activity></Activities></TrainingCenterDatabase>''';

      final r = RouteParser.fromTcx(tcx);

      expect(r.waypoints, hasLength(1));
    });

    test('falls back to <Notes> when <Name> is absent', () {
      const tcx = '''<?xml version="1.0"?>
<TrainingCenterDatabase><Activities><Activity>
  <Notes>Tempo intervals</Notes>
  <Lap><Track>
    <Trackpoint>
      <Position><LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.0</LongitudeDegrees></Position>
    </Trackpoint>
  </Track></Lap>
</Activity></Activities></TrainingCenterDatabase>''';

      final r = RouteParser.fromTcx(tcx);

      expect(r.name, 'Tempo intervals');
    });
  });

  group('RouteParser.tcxWithDistances', () {
    String tcx(List<String?> distances, {String lap = ''}) {
      final pts = StringBuffer();
      for (var i = 0; i < distances.length; i++) {
        final d = distances[i];
        pts.write('<Trackpoint><Time>2026-04-10T10:00:${(i * 10).toString().padLeft(2, '0')}Z</Time>'
            '<Position><LatitudeDegrees>0.0</LatitudeDegrees>'
            '<LongitudeDegrees>${i * 0.001}</LongitudeDegrees></Position>'
            '${d == null ? '' : '<DistanceMeters>$d</DistanceMeters>'}</Trackpoint>');
      }
      return '<?xml version="1.0"?><TrainingCenterDatabase><Activities>'
          '<Activity><Lap>$lap<Track>$pts</Track></Lap></Activity>'
          '</Activities></TrainingCenterDatabase>';
    }

    test('reads each Trackpoint\'s own <DistanceMeters>, index-aligned', () {
      final r = RouteParser.tcxWithDistances(
          tcx(['12.0', ' 130.5 ', '250'], lap: '<DistanceMeters>9999</DistanceMeters>'));
      expect(r.route.waypoints, hasLength(3));
      expect(r.distancesMetres, [12.0, 130.5, 250.0]);
    });

    test('null where a point carries none or an unreadable one', () {
      final r = RouteParser.tcxWithDistances(tcx(['0', null, 'abc', '300']));
      expect(r.distancesMetres, [0.0, null, null, 300.0]);
    });

    test('null list when no point carries one; fromTcx is its route', () {
      final r = RouteParser.tcxWithDistances(tcx([null, null]));
      expect(r.distancesMetres, isNull);
      expect(RouteParser.fromTcx(tcx([null, null])).waypoints, hasLength(2));
    });
  });

  // Lockstep with `isContinuation` in apps/web/src/lib/integrations/import.ts.
  group('RouteParser.recordingFromGpx', () {
    const id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
    String mark(String id) => '<extensions><threkir:run '
        'xmlns:threkir="https://threkir.com/xmlschemas/run/1">$id</threkir:run>'
        '</extensions>';

    /// Two minutes of running north from [lat], starting [at] seconds in.
    String trk(int at,
        {double lat = 51.5,
        String? name = 'Run',
        String sport = '',
        String extra = '',
        int points = 3}) {
      String time(int s) => DateTime.utc(2026, 4, 10, 10)
          .add(Duration(seconds: s))
          .toIso8601String();
      return '<trk>${name == null ? '' : '<name>$name</name>'}'
          '${sport.isEmpty ? '' : '<type>$sport</type>'}$extra<trkseg>'
          '${[
        for (var i = 0; i < points; i++)
          '<trkpt lat="${lat + i * 0.001}" lon="0"><time>${time(at + i * 60)}</time></trkpt>',
      ].join()}</trkseg></trk>';
    }

    ({Route route, String? exportedRunId, List<Waypoint>? firstTrack}) read(
            List<String> tracks) =>
        RouteParser.recordingFromGpx('<gpx>${tracks.join()}</gpx>');

    test('joins tracks that carry each other on, across several pauses', () {
      final r = read([
        trk(0),
        trk(120, lat: 51.502),
        trk(240 + 600, lat: 51.5048),
      ]);
      expect(r.route.waypoints, hasLength(9));
      expect(r.route.waypoints.last.timestamp,
          DateTime.utc(2026, 4, 10, 10, 16));
      expect(r.route.distanceMetres, closeTo(756, 5));
      expect(r.firstTrack, r.route.waypoints.sublist(0, 3));
    });

    test('keeps apart tracks that anything tells apart', () {
      for (final (why, next) in [
        ('a longer pause', trk(120 + 601, lat: 51.502)),
        ('an earlier start', trk(119, lat: 51.502)),
        ('a move', trk(180, lat: 51.504)),
        ('another name', trk(180, lat: 51.502, name: 'Ride home')),
        ('another sport', trk(180, lat: 51.502, sport: 'cycling')),
        ('a run id of ours', trk(180, lat: 51.502, extra: mark(id))),
        ('no times', trk(180, lat: 51.502).replaceAll(RegExp('<time>.*?</time>'), '')),
      ]) {
        final r = read([trk(0), next]);
        expect(r.route.waypoints, hasLength(3), reason: why);
        expect(r.route.waypoints.first.lat, 51.5, reason: why);
        expect(r.firstTrack, isNull, reason: why);
        expect(r.exportedRunId, isNull, reason: why);
      }
    });

    test('takes the first recording with a line in it', () {
      final r = read([
        trk(0, points: 0),
        trk(0, lat: 10, points: 1),
        trk(5000, extra: mark(id)),
        trk(9000, lat: 20),
      ]);
      expect(r.route.waypoints.map((w) => w.lat).first, 51.5);
      expect(r.exportedRunId, id);
      expect(read([trk(0, points: 1), trk(9000, points: 1)]).route.waypoints,
          hasLength(1));
    });

    test('a file with one track, or none, reads as fromGpx does', () {
      final one = read([trk(0, extra: mark(id))]);
      expect(one.route.waypoints, hasLength(3));
      expect(one.exportedRunId, id);
      final planned = RouteParser.recordingFromGpx(
          '<gpx><rte><rtept lat="1" lon="1"/><rtept lat="2" lon="1"/></rte></gpx>');
      expect(planned.route.waypoints, hasLength(2));
      expect(read(const []).route.waypoints, isEmpty);
    });
  });

  group('a TCX with several activities', () {
    String activity({int points = 0, double lat = 51.5, int lap = 0, int? bpm, String extra = ''}) =>
        '<Activity Sport="Running"><Lap><DistanceMeters>$lap</DistanceMeters><Track>'
        '${[
      for (var i = 0; i < points; i++)
        '<Trackpoint><Position><LatitudeDegrees>${lat + i * 0.001}</LatitudeDegrees>'
            '<LongitudeDegrees>0</LongitudeDegrees></Position>'
            '<DistanceMeters>${i * 110}</DistanceMeters></Trackpoint>',
      if (bpm != null)
        '<Trackpoint><HeartRateBpm><Value>$bpm</Value></HeartRateBpm></Trackpoint>',
    ].join()}</Track></Lap>$extra</Activity>';
    String file(List<String> activities) =>
        '<TrainingCenterDatabase><Activities>${activities.join()}</Activities></TrainingCenterDatabase>';
    String mark(String id) => '<Extensions><threkir:run '
        'xmlns:threkir="https://threkir.com/xmlschemas/run/1">$id</threkir:run></Extensions>';

    test('is read as the first with a line, never joined to the next', () {
      const id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
      const other = '1b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
      final xml = file([
        activity(lap: 900),
        activity(points: 1, lat: 10, extra: mark(other)),
        activity(points: 3, extra: mark(id)),
        activity(points: 3, lat: 40),
      ]);
      final r = RouteParser.tcxWithDistances(xml);
      expect(r.route.waypoints.map((w) => w.lat), [51.5, 51.501, 51.502]);
      expect(r.distancesMetres, [0, 110, 220]);
      expect(RouteParser.exportedRunId(xml), id);
      expect(RouteParser.routesFromTcx(xml), hasLength(3),
          reason: 'a route import still offers each');
    });

    test('with no position in any gives the first one\'s laps and heart rate',
        () {
      final xml =
          file([activity(lap: 900, bpm: 140), activity(lap: 400, bpm: 150)]);
      expect(RouteParser.tcxLapDistanceMetres(xml), 900);
      expect(RouteParser.tcxHeartRateSeries(xml).map((s) => s.bpm), [140]);
    });
  });

  group('RouteParser.tcxLapDistanceMetres', () {
    String tcx(String laps) =>
        '<TrainingCenterDatabase><Activities><Activity Sport="Running">'
        '$laps</Activity></Activities></TrainingCenterDatabase>';

    test('sums each lap by its own total, else its furthest trackpoint', () {
      final metres = RouteParser.tcxLapDistanceMetres(tcx(
        '<Lap><DistanceMeters>2500</DistanceMeters><Track>'
        '<Trackpoint><DistanceMeters>2400</DistanceMeters></Trackpoint>'
        '</Track></Lap>'
        '<Lap><Track>'
        '<Trackpoint><DistanceMeters>2400</DistanceMeters></Trackpoint>'
        '<Trackpoint><DistanceMeters>1200</DistanceMeters></Trackpoint>'
        '<Trackpoint><DistanceMeters>nope</DistanceMeters></Trackpoint>'
        '</Track></Lap>',
      ));
      expect(metres, 4900);
    });

    test('an activity with no laps totals zero', () {
      expect(RouteParser.tcxLapDistanceMetres(tcx('')), 0);
    });

    test('a file with no activity has no total', () {
      expect(
        RouteParser.tcxLapDistanceMetres(
            '<TrainingCenterDatabase><Courses/></TrainingCenterDatabase>'),
        isNull,
      );
    });
  });

  group('FitParser.parseActivity', () {
    List<int> u32(int v) =>
        [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
    // Session definition, local type 1: total_distance (field 9, uint32).
    const sessionDef = [0x41, 0, 0, 18, 0, 1, 9, 4, 0x86];

    test('reads the first session total_distance of a positionless file', () {
      final file = FitParser.parseActivity(_fitFile([
        // Record definition, local type 0: heart_rate only.
        0x40, 0, 0, 20, 0, 1, 3, 1, 0x02,
        0x00, 140,
        ...sessionDef,
        0x01, ...u32(500049),
        0x01, ...u32(900000),
      ]));
      expect(file.route.waypoints, isEmpty);
      expect(file.distancesMetres, isNull);
      expect(file.sessionDistanceMetres, 5000);
    });

    test('a session with no distance, or no session, has no total', () {
      expect(
        FitParser.parseActivity(_fitFile([...sessionDef, 0x01, ...u32(0xFFFFFFFF)]))
            .sessionDistanceMetres,
        isNull,
      );
      expect(FitParser.parseActivity(_fitFile([])).sessionDistanceMetres, isNull);
    });

    test('indoor follows the session sub_sport, never the missing positions',
        () {
      // Session definition, local type 1: sub_sport (field 6, enum).
      bool indoor(int subSport) => FitParser.parseActivity(
              _fitFile([0x41, 0, 0, 18, 0, 1, 6, 1, 0x00, 0x01, subSport]))
          .indoor;
      for (final code in [1, 27, 45, 58]) {
        expect(indoor(code), isTrue, reason: 'sub_sport $code');
      }
      for (final code in [0, 2, 3, 4, 0xFF]) {
        expect(indoor(code), isFalse, reason: 'sub_sport $code');
      }
      expect(FitParser.parseActivity(_fitFile([])).indoor, isFalse);
    });
  });

  group('heart rate of a file with no positions', () {
    List<int> u32(int v) =>
        [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
    // FIT seconds of 2021-09-08T01:46:40Z.
    const t0 = 1000000000;
    final start = DateTime.utc(2021, 9, 8, 1, 46, 40);

    test('FIT: every plausible reading, with its time, in file order', () {
      final file = FitParser.parseActivity(_fitFile([
        // Record definition, local type 0: timestamp, heart_rate.
        0x40, 0, 0, 20, 0, 2, 253, 4, 0x86, 3, 1, 0x02,
        0x00, ...u32(t0), 140,
        0x00, ...u32(t0 + 1), 0xFF,
        0x00, ...u32(t0 + 2), 29,
        0x00, ...u32(t0 + 3), 231,
        0x00, ...u32(t0 + 4), 230,
        0x00, ...u32(0xFFFFFFFF), 150,
      ]));
      expect(file.route.waypoints, isEmpty);
      expect(file.heartRateSeries, [
        (bpm: 140, timestamp: start),
        (bpm: 230, timestamp: start.add(const Duration(seconds: 4))),
        (bpm: 150, timestamp: null),
      ]);
    });

    test('FIT: a record with a position keeps its reading on the waypoint', () {
      final file = FitParser.parseActivity(_fitFile([
        // Record definition, local type 0: lat, lng, heart_rate.
        0x40, 0, 0, 20, 0, 3, 0, 4, 0x85, 1, 4, 0x85, 3, 1, 0x02,
        0x00, ...u32(0x10000000), ...u32(0x10000000), 152,
        0x00, ...u32(0x7FFFFFFF), ...u32(0x7FFFFFFF), 148,
        0x00, ...u32(0x10000000), ...u32(0x10000000), 153,
      ]));
      expect(file.route.waypoints.map((w) => w.bpm), [152, 153]);
      expect(file.heartRateSeries, [(bpm: 148, timestamp: null)]);
    });

    String tcx(String points) => '<TrainingCenterDatabase><Activities>'
        '<Activity Sport="Running"><Lap><Track>$points</Track></Lap>'
        '</Activity></Activities></TrainingCenterDatabase>';
    String point(String? time, String? bpm, {bool position = false}) =>
        '<Trackpoint>${time == null ? '' : '<Time>$time</Time>'}'
        '${position ? '<Position><LatitudeDegrees>1</LatitudeDegrees><LongitudeDegrees>2</LongitudeDegrees></Position>' : ''}'
        '${bpm == null ? '' : '<HeartRateBpm><Value>$bpm</Value></HeartRateBpm>'}'
        '</Trackpoint>';

    test('TCX: every plausible reading, with its time, in file order', () {
      final series = RouteParser.tcxHeartRateSeries(tcx([
        point('2026-04-09T07:30:00Z', '140'),
        point('2026-04-09T07:30:01Z', null),
        point('2026-04-09T07:30:02Z', '0'),
        point(null, '150'),
      ].join()));
      expect(series, [
        (bpm: 140, timestamp: DateTime.utc(2026, 4, 9, 7, 30)),
        (bpm: 150, timestamp: null),
      ]);
    });

    test('TCX: a file with a position has no separate series', () {
      final xml = tcx(point('2026-04-09T07:30:00Z', '140', position: true) +
          point('2026-04-09T07:30:01Z', '141'));
      expect(RouteParser.tcxHeartRateSeries(xml), isEmpty);
      final track = RouteParser.tcxWithDistances(xml).route.waypoints;
      expect(track.single.bpm, 140);
      expect(track.single.timestamp, DateTime.utc(2026, 4, 9, 7, 30));
    });
  });

  group('RouteParser.fromGeoJson', () {
    test('parses LineString with [lng, lat, ele] coordinate order', () {
      final geojson = {
        'type': 'Feature',
        'properties': {'name': 'Geo Run'},
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            [0.0, 0.0, 10.0],
            [0.001, 0.0, 15.0],
            [0.002, 0.0, 8.0],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.name, 'Geo Run');
      expect(r.waypoints, hasLength(3));
      expect(r.waypoints[0].lat, 0.0);
      expect(r.waypoints[0].lng, 0.0);
      expect(r.waypoints[1].lng, 0.001);
      expect(r.waypoints[0].elevationMetres, 10.0);
      expect(r.distanceMetres, closeTo(2 * _equatorOneThousandthDeg, 0.01));
      expect(r.elevationGainMetres, 5.0);
    });

    test('handles 2D coordinates (no elevation)', () {
      final geojson = {
        'properties': {'name': 'Flat'},
        'geometry': {
          'coordinates': [
            [0.0, 0.0],
            [0.001, 0.0],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[0].elevationMetres, isNull);
      expect(r.elevationGainMetres, 0.0);
    });

    test('returns empty Route when geometry is missing', () {
      final geojson = {
        'properties': {'name': 'Headless'},
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.name, 'Headless');
      expect(r.waypoints, isEmpty);
      expect(r.distanceMetres, 0.0);
    });

    test('defaults name to "Imported route" when properties.name is absent', () {
      final geojson = {
        'geometry': {
          'coordinates': [
            [0.0, 0.0],
            [0.001, 0.0],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.name, 'Imported route');
    });

    test('skips coordinate entries that are not 2-element lists', () {
      final geojson = {
        'geometry': {
          'coordinates': [
            [0.0, 0.0],
            [0.001],
            [0.002, 0.0],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[1].lng, 0.002);
    });

    test('skips coordinates with non-numeric lng/lat instead of crashing', () {
      final geojson = {
        'geometry': {
          'coordinates': [
            ['1.5', '2.5'],
            [null, 2.5],
            [0.0, 0.0],
            [0.001, 0.0],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[0].lng, 0.0);
      expect(r.waypoints[1].lng, 0.001);
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('drops a non-numeric elevation but keeps the point', () {
      final geojson = {
        'geometry': {
          'coordinates': [
            [0.0, 0.0, '100'],
            [0.001, 0.0, 110],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(geojson);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[0].elevationMetres, isNull);
      expect(r.waypoints[1].elevationMetres, 110.0);
    });
  });

  group('FitParser', () {
    test('throws FormatException when bytes are too short', () {
      expect(
        () => FitParser.parse(Uint8List(8)),
        throwsA(isA<FormatException>()),
      );
    });

    test('throws FormatException when signature is not ".FIT"', () {
      final bytes = Uint8List(14);
      bytes[0] = 14;
      bytes[8] = 0x42;
      bytes[9] = 0x41;
      bytes[10] = 0x44;
      bytes[11] = 0x21;

      expect(
        () => FitParser.parse(bytes),
        throwsA(isA<FormatException>()),
      );
    });

    test('throws FormatException when header size is not 12 or 14', () {
      final bytes = Uint8List(20);
      bytes[0] = 16;
      expect(
        () => FitParser.parse(bytes),
        throwsA(isA<FormatException>()),
      );
    });

    test('parses valid empty FIT file (just the header) into empty route', () {
      final bytes = Uint8List(14);
      bytes[0] = 14;
      bytes[1] = 0x10;
      bytes[2] = 0x00;
      bytes[3] = 0x00;
      bytes[4] = 0;
      bytes[5] = 0;
      bytes[6] = 0;
      bytes[7] = 0;
      bytes[8] = 0x2E;
      bytes[9] = 0x46;
      bytes[10] = 0x49;
      bytes[11] = 0x54;

      final r = FitParser.parse(bytes);
      expect(r.waypoints, isEmpty);
      expect(r.distanceMetres, 0.0);
      expect(r.name, 'FIT activity');
    });

    test('decodes lat/lng from compressed-timestamp record messages', () {
      // Synthetic FIT file: one record definition (lat field 0 + lng field 1,
      // both sint32, no timestamp field) followed by two data records that use
      // the *compressed-timestamp* record header (bit 7 set). Before this fix
      // these records were skipped, so the file parsed to zero waypoints.
      const semicirclesPerDegree = (1 << 31) / 180.0;
      int sc(double deg) => (deg * semicirclesPerDegree).round();

      int4le(int v) {
        final u = v < 0 ? v + 0x100000000 : v;
        return u;
      }

      void addSint32LE(List<int> out, double deg) {
        final u = int4le(sc(deg));
        out.add(u & 0xFF);
        out.add((u >> 8) & 0xFF);
        out.add((u >> 16) & 0xFF);
        out.add((u >> 24) & 0xFF);
      }

      final body = <int>[];

      // Definition message, local type 0:
      //   header 0x40, reserved, arch (0 = LE), global mesg num 20 (record),
      //   2 fields: (num 0, size 4, baseType 0x85=sint32), (num 1, size 4, 0x85)
      body.addAll([
        0x40, // definition message, local type 0
        0x00, // reserved
        0x00, // little-endian
        20, 0, // global mesg num = 20 (record), LE
        2, // num fields
        0, 4, 0x85, // field 0 (lat), 4 bytes, sint32
        1, 4, 0x85, // field 1 (lng), 4 bytes, sint32
      ]);

      // Compressed-timestamp data record, local type 0, time offset 5.
      //   header = 0x80 | (localType << 5) | timeOffset = 0x80 | 0x00 | 0x05.
      body.add(0x85);
      addSint32LE(body, 51.5);
      addSint32LE(body, -0.12);

      // A second compressed-timestamp record with a later time offset.
      body.add(0x87);
      addSint32LE(body, 51.6);
      addSint32LE(body, -0.13);

      final dataSize = body.length;
      final bytes = Uint8List(14 + dataSize);
      bytes[0] = 14; // header size
      bytes[1] = 0x10; // protocol version
      bytes[2] = 0x00; // profile version LE
      bytes[3] = 0x00;
      bytes[4] = dataSize & 0xFF;
      bytes[5] = (dataSize >> 8) & 0xFF;
      bytes[6] = (dataSize >> 16) & 0xFF;
      bytes[7] = (dataSize >> 24) & 0xFF;
      bytes[8] = 0x2E; // '.'
      bytes[9] = 0x46; // 'F'
      bytes[10] = 0x49; // 'I'
      bytes[11] = 0x54; // 'T'
      // bytes 12-13 = header CRC, left zero (parser doesn't verify it).
      for (var i = 0; i < dataSize; i++) {
        bytes[14 + i] = body[i];
      }

      final r = FitParser.parse(bytes);
      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[0].lat, closeTo(51.5, 1e-4));
      expect(r.waypoints[0].lng, closeTo(-0.12, 1e-4));
      expect(r.waypoints[1].lat, closeTo(51.6, 1e-4));
      expect(r.waypoints[1].lng, closeTo(-0.13, 1e-4));
    });
  });

  // `double.tryParse` accepts the literals `NaN`, `Infinity` and
  // `-Infinity`, so a null-check alone let a non-finite coordinate through
  // into a Waypoint on every text format. Nothing downstream re-checked: the
  // route's own haversine distance went NaN, and once such a route was
  // selected for a run the recorder's off-route projection collapsed to a
  // non-finite reading. The web importer has guarded every coordinate site
  // with `Number.isFinite` since it was written.
  group('non-finite coordinates are refused', () {
    test('GPX: a NaN or Infinity trkpt is dropped, the rest survive', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><name>Bad</name><trkseg>
  <trkpt lat="0.0" lon="0.0"/>
  <trkpt lat="NaN" lon="0.001"/>
  <trkpt lat="0.0" lon="Infinity"/>
  <trkpt lat="-Infinity" lon="-Infinity"/>
  <trkpt lat="0.0" lon="0.001"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      for (final w in r.waypoints) {
        expect(w.lat.isFinite, isTrue);
        expect(w.lng.isFinite, isTrue);
      }
      expect(r.distanceMetres.isFinite, isTrue,
          reason: 'one bad point used to poison the whole route distance');
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('GPX: a non-finite <ele> drops the elevation, not the point', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"><ele>10.0</ele></trkpt>
  <trkpt lat="0.0" lon="0.001"><ele>NaN</ele></trkpt>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[1].elevationMetres, isNull);
      expect(r.elevationGainMetres.isFinite, isTrue);
    });

    test('GPX: a loose <wpt> with a non-finite coordinate is dropped', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1">
  <wpt lat="0.0" lon="0.0"/>
  <wpt lat="Infinity" lon="0.001"/>
  <wpt lat="0.0" lon="0.001"/>
</gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres.isFinite, isTrue);
    });

    test('KML: a non-finite coordinate triple is dropped', () {
      const kml = '''<?xml version="1.0"?>
<kml><Document><Placemark><name>Bad</name><LineString><coordinates>
0.0,0.0,10 0.001,NaN,10 Infinity,0.0,10 0.001,0.0,10
</coordinates></LineString></Placemark></Document></kml>''';

      final r = RouteParser.fromKml(kml);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres.isFinite, isTrue);
    });

    test('TCX: a non-finite trackpoint is dropped', () {
      const tcx = '''<?xml version="1.0"?>
<TrainingCenterDatabase><Activities><Activity><Lap><Track>
  <Trackpoint><Position><LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.0</LongitudeDegrees></Position></Trackpoint>
  <Trackpoint><Position><LatitudeDegrees>NaN</LatitudeDegrees><LongitudeDegrees>0.001</LongitudeDegrees></Position></Trackpoint>
  <Trackpoint><Position><LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.001</LongitudeDegrees></Position><AltitudeMeters>Infinity</AltitudeMeters></Trackpoint>
</Track></Lap></Activity></Activities></TrainingCenterDatabase>''';

      final r = RouteParser.fromTcx(tcx);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[1].elevationMetres, isNull);
      expect(r.distanceMetres.isFinite, isTrue);
    });

    test('GeoJSON: a non-finite coordinate pair is dropped', () {
      final json = <String, dynamic>{
        'properties': <String, dynamic>{'name': 'Bad'},
        'geometry': <String, dynamic>{
          'type': 'LineString',
          'coordinates': <dynamic>[
            <dynamic>[0.0, 0.0],
            <dynamic>[0.001, double.nan],
            <dynamic>[double.infinity, 0.0],
            <dynamic>[0.001, 0.0, double.nan],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(json);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints[1].elevationMetres, isNull);
      expect(r.distanceMetres.isFinite, isTrue);
    });
  });
  // Only a bare `Feature` was ever read, so the three other shapes RFC 7946
  // defines — and the one geojson.io / QGIS / Overpass turbo actually emit —
  // came back as a route with zero waypoints and zero distance, reported as a
  // successful import. The container reads were also blind casts, so a
  // document whose `geometry` was a list threw a TypeError (an Error, not an
  // Exception) out of a parser whose coordinate reads a level down had already
  // been hardened against exactly that.
  group('RouteParser GeoJSON document shapes', () {
    List<dynamic> line(double lngOffset) => <dynamic>[
          <dynamic>[lngOffset, 0.0],
          <dynamic>[lngOffset + 0.001, 0.0],
        ];

    test('a FeatureCollection is read, not silently empty', () {
      final json = <String, dynamic>{
        'type': 'FeatureCollection',
        'features': <dynamic>[
          <String, dynamic>{
            'type': 'Feature',
            'properties': <String, dynamic>{'name': 'Loop'},
            'geometry': <String, dynamic>{
              'type': 'LineString',
              'coordinates': line(0.0),
            },
          },
        ],
      };

      final r = RouteParser.fromGeoJson(json);

      expect(r.name, 'Loop');
      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('a FeatureCollection yields one route per feature', () {
      final json = <String, dynamic>{
        'type': 'FeatureCollection',
        'features': <dynamic>[
          <String, dynamic>{
            'properties': <String, dynamic>{'name': 'First'},
            'geometry': <String, dynamic>{'coordinates': line(0.0)},
          },
          <String, dynamic>{
            'properties': <String, dynamic>{'name': 'Second'},
            'geometry': <String, dynamic>{'coordinates': line(10.0)},
          },
        ],
      };

      final routes = RouteParser.routesFromGeoJson(json);

      expect(routes, hasLength(2));
      expect(routes.map((r) => r.name), ['First', 'Second']);
      // Never one polyline through both — that invents a leg between two
      // unrelated lines, the way a document-wide trkpt sweep once did.
      for (final r in routes) {
        expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
      }
    });

    test('a bare LineString geometry is read', () {
      final json = <String, dynamic>{
        'type': 'LineString',
        'coordinates': line(0.0),
      };

      final r = RouteParser.fromGeoJson(json);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('a MultiLineString becomes one route per member line', () {
      final json = <String, dynamic>{
        'type': 'Feature',
        'properties': <String, dynamic>{'name': 'Split'},
        'geometry': <String, dynamic>{
          'type': 'MultiLineString',
          'coordinates': <dynamic>[line(0.0), line(10.0)],
        },
      };

      final routes = RouteParser.routesFromGeoJson(json);

      expect(routes, hasLength(2));
      for (final r in routes) {
        expect(r.waypoints, hasLength(2));
        expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
      }
      expect(RouteParser.fromGeoJson(json).waypoints, hasLength(2));
    });

    test('a malformed container is an empty import, never a TypeError', () {
      final malformed = <Map<String, dynamic>>[
        <String, dynamic>{'geometry': <dynamic>[]},
        <String, dynamic>{
          'geometry': <String, dynamic>{
            'coordinates': <String, dynamic>{'a': 1},
          },
        },
        <String, dynamic>{'properties': 'not-a-map'},
        <String, dynamic>{
          'properties': <String, dynamic>{'name': 7},
        },
        <String, dynamic>{'type': 'FeatureCollection', 'features': 'nope'},
        <String, dynamic>{
          'type': 'FeatureCollection',
          'features': <dynamic>['nope'],
        },
      ];

      for (final json in malformed) {
        final r = RouteParser.fromGeoJson(json);
        expect(r.waypoints, isEmpty, reason: '$json');
        expect(r.distanceMetres, 0.0, reason: '$json');
      }
    });
  });

  // A finite coordinate is not automatically a coordinate. `lat="1e308"`
  // clears every null / NaN check and then overflows the haversine's
  // `lat2 - lat1` to infinity, so `sin(infinity)` puts the route's own
  // `distanceMetres` back at the NaN the finiteness guard exists to prevent
  // — and a non-finite double is one `jsonEncode` refuses, so the route
  // parses "successfully" and then cannot be written to disk. GPX's
  // `latitudeType`, RFC 7946 and the KML spec all bound latitude at ±90 and
  // longitude at ±180.
  group('out-of-range coordinates are refused', () {
    test('GPX: a trkpt outside the WGS84 bounds is dropped', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"/>
  <trkpt lat="500" lon="0.001"/>
  <trkpt lat="0.0" lon="900"/>
  <trkpt lat="0.0" lon="0.001"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('GPX: a finite-but-absurd coordinate leaves a saveable route', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"/>
  <trkpt lat="1e308" lon="1e308"/>
  <trkpt lat="0.0" lon="0.001"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.distanceMetres.isFinite, isTrue);
      expect(r.waypoints, hasLength(2));
      // The local route store writes `route.toJson()` through `jsonEncode`,
      // which throws on a non-finite double — a NaN distance made the import
      // unsaveable rather than merely wrong.
      expect(() => jsonEncode(r.toJson()), returnsNormally);
    });

    test('GPX: the exact WGS84 bounds are still accepted', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
  <trkpt lat="-90" lon="-180"/>
  <trkpt lat="90" lon="180"/>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.waypoints.first.lat, -90.0);
      expect(r.waypoints.last.lng, 180.0);
    });

    test('GPX: an absurd elevation pair cannot make the gain non-finite', () {
      const gpx = '''<?xml version="1.0"?>
<gpx version="1.1"><trk><trkseg>
  <trkpt lat="0.0" lon="0.0"><ele>-1e308</ele></trkpt>
  <trkpt lat="0.0" lon="0.001"><ele>1e308</ele></trkpt>
</trkseg></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.waypoints, hasLength(2));
      expect(r.elevationGainMetres.isFinite, isTrue);
      expect(() => jsonEncode(r.toJson()), returnsNormally);
    });

    test('KML: an out-of-range coordinate triple is dropped', () {
      const kml = '''<?xml version="1.0"?>
<kml><Document><Placemark><LineString><coordinates>
0.0,0.0 0.001,500 900,0.0 0.001,0.0
</coordinates></LineString></Placemark></Document></kml>''';

      final r = RouteParser.fromKml(kml);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres.isFinite, isTrue);
    });

    test('TCX: an out-of-range trackpoint is dropped', () {
      const tcx = '''<?xml version="1.0"?>
<TrainingCenterDatabase><Activities><Activity><Lap><Track>
  <Trackpoint><Position>
    <LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.0</LongitudeDegrees>
  </Position></Trackpoint>
  <Trackpoint><Position>
    <LatitudeDegrees>91</LatitudeDegrees><LongitudeDegrees>0.001</LongitudeDegrees>
  </Position></Trackpoint>
  <Trackpoint><Position>
    <LatitudeDegrees>0.0</LatitudeDegrees><LongitudeDegrees>0.001</LongitudeDegrees>
  </Position></Trackpoint>
</Track></Lap></Activity></Activities></TrainingCenterDatabase>''';

      final r = RouteParser.fromTcx(tcx);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('GeoJSON: an out-of-range coordinate pair is dropped', () {
      final json = <String, dynamic>{
        'geometry': <String, dynamic>{
          'type': 'LineString',
          'coordinates': <dynamic>[
            <dynamic>[0.0, 0.0],
            <dynamic>[0.001, 90.001],
            <dynamic>[180.001, 0.0],
            <dynamic>[0.001, 0.0],
          ],
        },
      };

      final r = RouteParser.fromGeoJson(json);

      expect(r.waypoints, hasLength(2));
      expect(r.distanceMetres, closeTo(_equatorOneThousandthDeg, 0.01));
    });

    test('FIT: a record decoding past ±90 latitude is dropped', () {
      // Semicircles span the whole signed 32-bit range, so a mislabelled or
      // byte-shifted field decodes as a finite latitude anywhere in
      // [-180, 180) — 0x7EFFFFFF is 178.59 degrees, not a place.
      final body = <int>[
        0x40, 0x00, 0x00, 20, 0, 2, //
        0, 4, 0x85, //
        1, 4, 0x85, //
        0x00, 0xFF, 0xFF, 0xFF, 0x7E, 0x00, 0x00, 0x00, 0x00,
      ];

      final r = FitParser.parse(_fitFile(body));

      expect(r.waypoints, isEmpty);
    });

    test('FIT: a legitimate high-latitude record survives', () {
      const semicirclesPerDegree = (1 << 31) / 180.0;
      final lat = (69.0 * semicirclesPerDegree).round();
      final body = <int>[
        0x40, 0x00, 0x00, 20, 0, 2, //
        0, 4, 0x85, //
        1, 4, 0x85, //
        0x00,
        lat & 0xFF, (lat >> 8) & 0xFF, (lat >> 16) & 0xFF, (lat >> 24) & 0xFF,
        0x00, 0x00, 0x00, 0x00,
      ];

      final r = FitParser.parse(_fitFile(body));

      expect(r.waypoints, hasLength(1));
      expect(r.waypoints.single.lat, closeTo(69.0, 1e-4));
    });

    test('FIT: parseWithDistances carries record.distance per waypoint', () {
      List<int> u32(int v) =>
          [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
      const semicirclesPerDegree = (1 << 31) / 180.0;
      final lat = (51.5 * semicirclesPerDegree).round();
      final lng = (10.0 * semicirclesPerDegree).round();
      final body = <int>[
        0x40, 0x00, 0x00, 20, 0, 3, //
        0, 4, 0x85, //
        1, 4, 0x85, //
        5, 4, 0x86, //
        0x00, ...u32(lat), ...u32(lng), ...u32(1200), //
        0x00, ...u32(lat), ...u32(lng + 1000), ...u32(0xFFFFFFFF), //
        0x00, ...u32(lat), ...u32(lng + 2000), ...u32(31050),
      ];

      final parsed = FitParser.parseWithDistances(_fitFile(body));

      expect(parsed.route.waypoints, hasLength(3));
      expect(parsed.distancesMetres, [12.0, null, 310.5]);
      expect(FitParser.parse(_fitFile(body)).waypoints, hasLength(3));
    });

    test('heart rate is kept per point from FIT, TCX and GPX', () {
      final fit = FitParser.parse(_fitFile(<int>[
        0x40, 0x00, 0x00, 20, 0, 3, //
        0, 4, 0x85, //
        1, 4, 0x85, //
        3, 1, 0x02, //
        0x00, 0, 0, 0, 0x10, 0, 0, 0, 0x10, 152, //
        0x00, 0, 0, 0, 0x10, 0, 0, 0, 0x10, 0xFF,
      ]));
      expect(fit.waypoints.map((w) => w.bpm), [152, null]);

      final tcx = RouteParser.fromTcx('<TrainingCenterDatabase><Track>'
          '<Trackpoint><Position><LatitudeDegrees>1</LatitudeDegrees>'
          '<LongitudeDegrees>2</LongitudeDegrees></Position>'
          '<HeartRateBpm><Value>148</Value></HeartRateBpm></Trackpoint>'
          '<Trackpoint><Position><LatitudeDegrees>1</LatitudeDegrees>'
          '<LongitudeDegrees>2</LongitudeDegrees></Position></Trackpoint>'
          '</Track></TrainingCenterDatabase>');
      expect(tcx.waypoints.map((w) => w.bpm), [148, null]);

      final gpx = RouteParser.fromGpx('<gpx xmlns:g="x"><trk><trkseg>'
          '<trkpt lat="1" lon="2"><extensions><g:TrackPointExtension>'
          '<g:hr>151</g:hr></g:TrackPointExtension></extensions></trkpt>'
          '<trkpt lat="1" lon="2"><extensions><g:hr>0</g:hr></extensions>'
          '</trkpt></trkseg></trk></gpx>');
      expect(gpx.waypoints.map((w) => w.bpm), [151, null]);
    });

    test('FIT: parseWithDistances is null when no record carried distance', () {
      final body = <int>[
        0x40, 0x00, 0x00, 20, 0, 2, //
        0, 4, 0x85, //
        1, 4, 0x85, //
        0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x10,
      ];

      final parsed = FitParser.parseWithDistances(_fitFile(body));

      expect(parsed.route.waypoints, hasLength(1));
      expect(parsed.distancesMetres, isNull);
    });
  });

  // package:xml resolves only the five predefined entities and numeric
  // character references; a DTD-declared one is left as literal text. Both
  // cases are pinned because that is the default of an `entityMapping`
  // argument the parser does not pass — a later call that did pass one would
  // open a route file, which arrives from an OS "Open with" share and is
  // therefore attacker-supplied, to entity expansion and local file
  // disclosure.
  group('exportedRunId', () {
    const id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';
    String mark(String id, [String ns = 'https://threkir.com/xmlschemas/run/1']) =>
        '<threkir:run xmlns:threkir="$ns">$id</threkir:run>';
    String gpx(String inside) =>
        '<gpx><trk><extensions>$inside</extensions><trkseg/></trk></gpx>';

    test('reads the run this app wrote a GPX or TCX from', () {
      expect(RouteParser.exportedRunId(gpx(mark(' ${id.toUpperCase()}\n'))), id);
      expect(
          RouteParser.exportedRunId('<TrainingCenterDatabase><Activities>'
              '<Activity><Lap/><Extensions>${mark(id)}</Extensions></Activity>'
              '</Activities></TrainingCenterDatabase>'),
          id);
    });

    test('is null for any other file', () {
      for (final inside in [
        '',
        mark(id, 'http://example.com/run'),
        mark('not an id'),
        mark('../$id'),
        mark(id) + mark(id),
      ]) {
        expect(RouteParser.exportedRunId(gpx(inside)), isNull, reason: inside);
      }
    });
  });

  group('XML entity hostility', () {
    test('a billion-laughs DTD does not expand', () {
      const gpx = '''<?xml version="1.0"?>
<!DOCTYPE gpx [
  <!ENTITY a "aaaaaaaaaa">
  <!ENTITY b "&a;&a;&a;&a;&a;&a;&a;&a;&a;&a;">
  <!ENTITY c "&b;&b;&b;&b;&b;&b;&b;&b;&b;&b;">
  <!ENTITY d "&c;&c;&c;&c;&c;&c;&c;&c;&c;&c;">
]>
<gpx><trk><name>&d;</name><trkpt lat="1" lon="2"/></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name.length, lessThan(16));
      expect(r.waypoints, hasLength(1));
    });

    test('a DOCTYPE and text left over after the root do not stop a file', () {
      const gpx = '''<?xml version="1.0"?>
<!DOCTYPE gpx SYSTEM "http://example.invalid/gpx.dtd" [ <!ENTITY b "bbbb"> ]>
<gpx><trk><name>&b; run</name><trkpt lat="1" lon="2"/></trk></gpx>
left over\u0000''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, '&b; run');
      expect(r.waypoints, hasLength(1));
    });

    test('an external entity is not resolved', () {
      const gpx = '''<?xml version="1.0"?>
<!DOCTYPE gpx [ <!ENTITY xxe SYSTEM "file:///etc/passwd"> ]>
<gpx><trk><name>&xxe;</name><trkpt lat="1" lon="2"/></trk></gpx>''';

      final r = RouteParser.fromGpx(gpx);

      expect(r.name, isNot(contains('root:')));
      expect(r.waypoints, hasLength(1));
    });
  });

  // A compressed-timestamp header carries only the low 5 bits of the time;
  // the rest comes from the last full timestamp (field 253 of any message).
  group('FIT compressed timestamps', () {
    const base = 1000000010; // low 5 bits = 10
    DateTime at(int seconds) =>
        DateTime.utc(1989, 12, 31).add(Duration(seconds: base + seconds));
    const semicirclesPerDegree = (1 << 31) / 180.0;
    final lat = _fitU32((51.5 * semicirclesPerDegree).round());
    final lng = _fitU32((10.0 * semicirclesPerDegree).round());

    // Local 0: record with a full timestamp and a position.
    // Local 1: record with a position and heart rate, no timestamp field.
    // Local 2: record with heart rate only.
    // Local 3: event (21) with a full timestamp only.
    final definitions = <int>[
      0x40, 0x00, 0x00, 20, 0, 3, 253, 4, 0x86, 0, 4, 0x85, 1, 4, 0x85, //
      0x41, 0x00, 0x00, 20, 0, 3, 0, 4, 0x85, 1, 4, 0x85, 3, 1, 0x02, //
      0x42, 0x00, 0x00, 20, 0, 1, 3, 1, 0x02, //
      0x43, 0x00, 0x00, 21, 0, 1, 253, 4, 0x86,
    ];
    List<int> full(int timestamp) => [0x00, ..._fitU32(timestamp), ...lat, ...lng];
    List<int> point(int timeOffset, {int bpm = 0xFF}) =>
        [_fitCompressedHeader(1, timeOffset), ...lat, ...lng, bpm];
    List<int> beat(int timeOffset, int bpm) =>
        [_fitCompressedHeader(2, timeOffset), bpm];
    List<int> event(int timestamp) => [0x03, ..._fitU32(timestamp)];

    List<DateTime?> waypointTimes(List<int> messages) =>
        FitParser.parse(_fitFile([...definitions, ...messages]))
            .waypoints
            .map((w) => w.timestamp)
            .toList();

    test('records after a full timestamp take its high bits', () {
      expect(
        waypointTimes([...full(base), ...point(11), ...point(15), ...point(15)]),
        [at(0), at(1), at(5), at(5)],
      );
    });

    test('an offset below the last one has rolled over past 31 seconds', () {
      expect(waypointTimes([...full(base), ...point(3)]), [at(0), at(25)]);
    });

    test('each rollover in a row adds another 32 seconds', () {
      expect(
        waypointTimes([
          ...full(base),
          ...point(30),
          ...point(5),
          ...point(20),
          ...point(1),
          ...point(12),
          ...point(0),
        ]),
        [at(0), at(20), at(27), at(42), at(55), at(66), at(86)],
      );
    });

    test('a later full timestamp replaces the reference', () {
      expect(
        waypointTimes([
          ...full(base),
          ...point(3),
          ...full(base + 100), // low 5 bits = 14
          ...point(15),
          ...point(2),
        ]),
        [at(0), at(25), at(100), at(101), at(120)],
      );
    });

    test('a compressed record before any full timestamp has no time', () {
      final file = FitParser.parseActivity(_fitFile([
        ...definitions,
        ...point(7),
        ...beat(9, 140),
        ...full(base),
        ...point(11),
      ]));

      expect(file.route.waypoints.map((w) => w.timestamp),
          [null, at(0), at(1)]);
      expect(file.heartRateSeries, [(bpm: 140, timestamp: null)]);
    });

    test('an invalid full timestamp is not a reference', () {
      expect(
        waypointTimes([...full(0xFFFFFFFF), ...point(7)]),
        [null, null],
      );
    });

    test('the heart rate series and the waypoints carry the rebuilt times',
        () {
      final file = FitParser.parseActivity(_fitFile([
        ...definitions,
        ...full(base),
        ...beat(12, 150),
        ...point(14, bpm: 152),
        ...beat(1, 155),
      ]));

      expect(file.heartRateSeries, [
        (bpm: 150, timestamp: at(2)),
        (bpm: 155, timestamp: at(23)),
      ]);
      expect(file.route.waypoints.map((w) => (w.bpm, w.timestamp)),
          [(null, at(0)), (152, at(4))]);
    });

    test('the timestamp of a message that is not a record is a reference',
        () {
      final file = FitParser.parseActivity(
          _fitFile([...definitions, ...event(base), ...beat(13, 150)]));

      expect(file.heartRateSeries, [(bpm: 150, timestamp: at(3))]);
    });

    test('a compressed message that is not a record moves the reference', () {
      // Local 3 redefined as an event with one byte and no timestamp field.
      final file = FitParser.parseActivity(_fitFile([
        ...definitions,
        ...full(base),
        0x43, 0x00, 0x00, 21, 0, 1, 0, 1, 0x00, //
        _fitCompressedHeader(3, 30), 0,
        ...beat(20, 150),
      ]));

      expect(file.heartRateSeries, [(bpm: 150, timestamp: at(42))]);
    });

    test('a big-endian full timestamp is a reference', () {
      // Local 3 redefined big-endian: global number and timestamp both
      // most significant byte first.
      final file = FitParser.parseActivity(_fitFile([
        ...definitions,
        0x43, 0x00, 0x01, 0, 21, 1, 253, 4, 0x86, //
        0x03, ..._fitU32(base).reversed,
        ...beat(13, 150),
      ]));

      expect(file.heartRateSeries, [(bpm: 150, timestamp: at(3))]);
    });

    test('the header time wins over a timestamp field in the same record',
        () {
      final file = FitParser.parseActivity(_fitFile([
        ...definitions,
        ...full(base),
        _fitCompressedHeader(0, 12), ..._fitU32(base + 500), ...lat, ...lng,
        ...beat(13, 150),
      ]));

      expect(file.route.waypoints.map((w) => w.timestamp), [at(0), at(2)]);
      expect(file.heartRateSeries, [(bpm: 150, timestamp: at(3))]);
    });

    test('an invalid full timestamp leaves the earlier reference in place',
        () {
      expect(
        waypointTimes([...full(base), ...full(0xFFFFFFFF), ...point(11)]),
        [at(0), null, at(1)],
      );
    });
  });
}

List<int> _fitU32(int v) =>
    [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

/// The one-byte header of a compressed-timestamp data message: bit 7 set,
/// local message type (0-3) in bits 5-6, time offset (0-31 s) in bits 0-4.
int _fitCompressedHeader(int localType, int timeOffset) =>
    0x80 | (localType << 5) | timeOffset;

/// Wrap a FIT data-record body in the 14-byte file header the parser
/// validates (`.FIT` signature, little-endian declared data size).
Uint8List _fitFile(List<int> body) {
  final bytes = Uint8List(14 + body.length);
  bytes[0] = 14;
  bytes[1] = 0x10;
  bytes[4] = body.length & 0xFF;
  bytes[5] = (body.length >> 8) & 0xFF;
  bytes[6] = (body.length >> 16) & 0xFF;
  bytes[7] = (body.length >> 24) & 0xFF;
  bytes[8] = 0x2E;
  bytes[9] = 0x46;
  bytes[10] = 0x49;
  bytes[11] = 0x54;
  for (var i = 0; i < body.length; i++) {
    bytes[14 + i] = body[i];
  }
  return bytes;
}
