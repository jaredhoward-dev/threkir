import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/cutoff_plan.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/route_reverse.dart';

final Map<String, dynamic> _cases = jsonDecode(
        File('../../fixtures/route_reverse_cases.json').readAsStringSync())
    as Map<String, dynamic>;

List<Map<String, dynamic>> _list(Object? raw) =>
    (raw as List).cast<Map<String, dynamic>>();

const double _mPerDeg = 6371000 * math.pi / 180;

Waypoint _toPoint(Object? metres) {
  final [east, north] = (metres as List).cast<num>();
  return Waypoint(
    lat: 10 + north / _mPerDeg,
    lng: 20 + east / (_mPerDeg * math.cos(10 * math.pi / 180)),
  );
}

RouteMarkerRow _marker(Map<String, dynamic> m) => RouteMarkerRow(
      id: m['id'] as String,
      routeId: 'r1',
      userId: 'u1',
      kind: 'custom',
      label: 'x',
      lat: _toPoint(m['at']).lat,
      lng: _toPoint(m['at']).lng,
      positionM: (m['position_m'] as num?)?.toDouble(),
      meta: m['meta'],
      createdAt: DateTime.parse(m['created_at'] as String),
      updatedAt: DateTime.parse(m['created_at'] as String),
    );

const _line = [
  Waypoint(lat: 10, lng: 20, elevationMetres: 5),
  Waypoint(lat: 10.01, lng: 20, elevationMetres: 30),
  Waypoint(lat: 10.01, lng: 20.01, elevationMetres: 50),
];

const _route = Route(
  id: 'r1',
  userId: 'u1',
  name: 'Ridge',
  waypoints: _line,
  distanceMetres: 2200,
  elevationGainMetres: 60,
  clubId: 'c1',
  tags: ['hill'],
);

void main() {
  test('reverseLine turns the line end for end and leaves the saved one alone',
      () {
    final line = [1, 2, 3];
    final back = reverseLine(line);
    expect(back, [3, 2, 1]);
    expect(line, [1, 2, 3]);
    expect(reverseLine(back), line);
  });

  test('reverseClimbM answers every fixture case', () {
    for (final c in _list(_cases['climb'])) {
      final line = [
        for (final p in (c['line'] as List).cast<List<dynamic>>())
          Waypoint(
            lat: (p[0] as num).toDouble(),
            lng: (p[1] as num).toDouble(),
            elevationMetres: (p[2] as num?)?.toDouble(),
          ),
      ];
      expect(
          reverseClimbM((c['climb_m'] as num?)?.toDouble(), line,
              whole: c['whole'] as bool),
          (c['reversed_m'] as num?)?.toDouble(),
          reason: c['key'] as String);
    }
  });

  test('markersOnLine answers every fixture case', () {
    for (final c in _list(_cases['markers'])) {
      final key = c['key'] as String;
      final own = [for (final p in c['line'] as List) _toPoint(p)];
      final reversed = c['reversed'] as bool;
      final got = markersOnLine(
        [for (final m in _list(c['markers'])) _marker(m)],
        reversed ? reverseLine(own) : own,
        reversed: reversed,
      );
      final want = _list(c['placed']);
      expect([for (final m in got) (m.id, jsonEncode(m.meta))],
          [for (final m in want) (m['id'], jsonEncode(m['meta']))],
          reason: key);
      for (final (i, m) in want.indexed) {
        final at = (m['position_m'] as num?)?.toDouble();
        expect(got[i].positionM, at == null ? isNull : closeTo(at, 0.1),
            reason: key);
      }
    }
  });

  test('canReverseRoute answers every fixture case', () {
    for (final c in _list(_cases['reversible'])) {
      expect(
          canReverseRoute(
            points: c['points'] as int,
            official: c['official'] as bool,
            parkCourse: c['park_course'] as bool?,
          ),
          c['reversible'],
          reason: '$c');
    }
  });

  test('reverseDropsTimes answers every fixture case', () {
    for (final c in _list(_cases['markers'])) {
      expect(
          reverseDropsTimes([for (final m in _list(c['markers'])) _marker(m)]),
          c['drops_times'],
          reason: c['key'] as String);
    }
  });

  test('a cut-off plan measures from the line the runner was shown', () {
    const full = Route(
      id: 'r1',
      name: 'Ridge',
      waypoints: [],
      distanceMetres: 10000,
    );
    final gate = _marker({
      'id': 'a',
      'at': [0, 5000],
      'position_m': 5000,
      'created_at': '2026-01-01T00:00:00Z',
      'meta': {'cutoff_clock': '18:00'},
    });
    final shown = full.copyWith(waypoints: [
      _toPoint([0, 2000]),
      _toPoint([0, 9500]),
    ]);
    expect(CutoffPlan.forRoute(shown, [gate]).markers.single.positionM,
        closeTo(3000, 0.1));
    expect(CutoffPlan.forRoute(shown.turned, [gate]).markers.single.positionM,
        closeTo(4500, 0.1));
  });

  test('a runner setting off down the reversed line is following it forwards',
      () {
    final follower = RouteFollower(RouteLine.of(_route.turned.waypoints)!);
    for (var i = 0; i <= 40; i++) {
      follower.update((lat: 10.01, lng: 20.01 - i * 0.0001));
    }
    expect(follower.progress?.direction, RouteDirection.forward);
  });

  group('a reversed route is never what is saved', () {
    test('turned keeps the route and flips only the line', () {
      final turned = _route.turned;
      expect(turned.reversed, isTrue);
      expect(turned.waypoints.first, _line.last);
      expect((turned.id, turned.name, turned.clubId, turned.tags),
          (_route.id, _route.name, _route.clubId, _route.tags));
      expect(turned.asSaved.waypoints, _line);
      expect(turned.asSaved.reversed, isFalse);
      expect(_route.asSaved, same(_route));
    });

    test('an upload carries the saved direction', () {
      final body = ApiClient.buildSaveRouteBody(_route.turned, 'u1');
      expect(body['waypoints'],
          ApiClient.buildSaveRouteBody(_route, 'u1')['waypoints']);
      expect(body.containsKey('reversed'), isFalse);
    });

    test('every way into the store writes the saved direction', () async {
      final dir = await Directory.systemTemp.createTemp('route_reverse');
      addTearDown(() => dir.delete(recursive: true));
      for (final write in <Future<void> Function(LocalRouteStore)>[
        (s) => s.save(_route.turned),
        (s) => s.saveBatch([_route.turned]),
        (s) => s.saveImported(_route.turned, const [], readFor: null),
        (s) => s.keepOffline(_route.turned),
      ]) {
        final store = LocalRouteStore();
        await store.init(overrideDirectory: dir);
        await write(store);
        final again = LocalRouteStore();
        await again.init(overrideDirectory: dir);
        expect(again.routes.single.reversed, isFalse);
        expect(again.routes.single.waypoints.first.lat, _line.first.lat);
        await again.delete('r1');
      }
    });

    test('the line stored beside a run in progress keeps its direction',
        () async {
      final dir = await Directory.systemTemp.createTemp('route_reverse_run');
      addTearDown(() => dir.delete(recursive: true));
      final store = LocalRunStore();
      await store.init(overrideDirectory: dir);
      await store.saveInProgressRoute('run-1', _route.turned);
      final back = await store.loadInProgressRoute('run-1');
      expect(back?.reversed, isTrue);
      expect(back?.waypoints.first.lng, _line.last.lng);
    });
  });
}
