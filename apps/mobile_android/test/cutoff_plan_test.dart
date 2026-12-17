import 'dart:io';

import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/cutoff_plan.dart';

RouteMarkerRow _cutoffAt(String clock) => RouteMarkerRow(
      id: 'm1',
      routeId: 'route-1',
      userId: 'u1',
      kind: 'cutoff',
      label: 'Aid 1',
      lat: 0,
      lng: 0.036,
      positionM: 4000,
      meta: {'cutoff_clock': clock},
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

CutoffPlan _plan(List<RouteMarkerRow> markers) => CutoffPlan(
      routeId: 'route-1',
      waypoints: const [Waypoint(lat: 0, lng: 0), Waypoint(lat: 0, lng: 0.06)],
      markers: markers,
    );

int _limit(CutoffPlan plan, DateTime start) => plan
    .legsFrom(start)
    .firstWhere((l) => l.cutoff != null)
    .cutoff!
    .limitElapsedS;

void main() {
  test('a clock-time cut-off is measured from the start it is given', () {
    // The gate closes at 10:00. Chosen while staging at 08:40 it read as 80
    // minutes away; the run set off at 09:00, so the runner has 60.
    final plan = _plan([_cutoffAt('10:00')]);
    expect(_limit(plan, DateTime(2026, 5, 2, 8, 40)), 80 * 60);
    expect(_limit(plan, DateTime(2026, 5, 2, 9, 0)), 60 * 60);
  });

  test('a route with no cut-off has no legs to show', () {
    expect(_plan(const []).legsFrom(DateTime(2026, 5, 2, 9)), isEmpty);
  });

  test('a route run in reverse keeps its gates in the place they stand', () {
    const route = Route(
      id: 'route-1',
      name: 'Out',
      waypoints: [Waypoint(lat: 0, lng: 0), Waypoint(lat: 0, lng: 0.06)],
      distanceMetres: 6672,
    );
    final turned = CutoffPlan.forRoute(route.turned, [
      _cutoffAt('10:00'),
      _cutoffAt('10:00').copyWith(
          id: 'm2', positionM: 1000, meta: {'cutoff_elapsed_s': 3600}),
    ]);
    // 4,000 m along the saved line is 2,672 m from its far end.
    final legs = turned.legsFrom(DateTime(2026, 5, 2, 9));
    final gates = [for (final l in legs) if (l.cutoff != null) l];
    expect(gates, hasLength(1),
        reason: 'a limit counted from the start does not mirror');
    expect(gates.single.cumDistM, closeTo(2672, 5));
    expect(gates.single.cutoff!.limitElapsedS, 60 * 60);
  });

  test('limits held for a route are not used for it the other way round', () {
    const route = Route(
      id: 'route-1',
      name: 'Out',
      waypoints: [Waypoint(lat: 0, lng: 0), Waypoint(lat: 0, lng: 0.06)],
      distanceMetres: 6672,
    );
    final plan = CutoffPlan.forRoute(route, const []);
    expect(plan.isFor(route), isTrue);
    expect(plan.isFor(route.turned), isFalse);
    expect(plan.isFor(null), isFalse);
  });

  test('Start rebinds from the held markers before it asks the server', () {
    // The fetch can fail at a start line with no signal; the rebind must not
    // wait on it, or the limits stay counted from when the route was chosen.
    final src = File('lib/screens/run_screen.dart').readAsStringSync();
    final start = src.indexOf('    _runStartedAtWall = DateTime.now();\n');
    expect(start, greaterThan(0));
    final after = src.substring(start, start + 600);
    final rebind = after.indexOf('_rebindCutoffLegs();');
    final load = after.indexOf('_loadCutoffLegs();');
    expect(rebind, greaterThan(0));
    expect(load, greaterThan(rebind));

    final restore = src.indexOf('    _runStartedAtWall = partial.startedAt;\n');
    expect(restore, greaterThan(0));
    expect(
      src.substring(restore, restore + 120).contains('_rebindCutoffLegs();'),
      isTrue,
      reason: 'a restored run measures from when it began too',
    );
  });
}
