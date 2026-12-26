import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gpx_parser/gpx_parser.dart';

import '../lib/widgets/run_share_card.dart' show runToGpx, runToTcx;

const _id = '0b6f2d3e-6c1a-4f7e-9a51-2f9b0d2c7e11';

/// What web's `exportedRunId` looks for (`exported_run_id.ts`).
const _named =
    '<threkir:run xmlns:threkir="https://threkir.com/xmlschemas/run/1">$_id</threkir:run>';

void main() {
  final start = DateTime.utc(2026, 4, 1, 7);
  final run = Run(
    id: _id,
    startedAt: start,
    duration: const Duration(minutes: 5),
    distanceMetres: 1000,
    source: RunSource.app,
    track: [
      Waypoint(lat: 1, lng: 2, timestamp: start),
      Waypoint(
          lat: 1.001, lng: 2, timestamp: start.add(const Duration(minutes: 5))),
    ],
  );

  test("a run's GPX names the run once and still reads as a route", () {
    final gpx = runToGpx(run, 'A & B');
    expect(_named.allMatches(gpx), hasLength(1));
    expect(gpx, contains('<extensions>$_named</extensions>\n    <trkseg>'));
    final route = RouteParser.fromGpx(gpx);
    expect(route.name, 'A & B');
    expect(route.waypoints, hasLength(2));
  });

  test("a run's TCX names the run once, last in its activity", () {
    final tcx = runToTcx(run, 'A & B');
    expect(_named.allMatches(tcx), hasLength(1));
    expect(
        tcx,
        contains('</Lap>\n      <Extensions>$_named</Extensions>\n'
            '    </Activity>'));
    expect(RouteParser.tcxWithDistances(tcx).route.waypoints, hasLength(2));
  });
}
