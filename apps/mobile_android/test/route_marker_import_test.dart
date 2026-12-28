import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' show Route, Waypoint;
import 'package:flutter_test/flutter_test.dart';
import 'package:gpx_parser/gpx_parser.dart' show GpxWaypoint;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/local_route_store.dart';
import '../lib/route_gpx.dart';
import '../lib/route_marker_import.dart';
import '../lib/shared_file_import.dart';
import '../lib/sync_service.dart' show pushPendingRouteMarkers;

final Map<String, dynamic> _fixture = jsonDecode(
        File('../../fixtures/route_marker_import_cases.json')
            .readAsStringSync())
    as Map<String, dynamic>;

Map<String, dynamic> _json(ImportedMarker m) => {
      'kind': m.kind,
      'label': m.label,
      'lat': m.lat,
      'lng': m.lng,
      'meta': m.meta,
    };

List<List<Map<String, dynamic>>> _read(String gpx) => [
      for (final r in importedRoutesFromText(format: 'gpx', content: gpx))
        [for (final m in r.markers) _json(m)],
    ];

GpxWaypoint _wpt({String name = '', String desc = '', String type = ''}) =>
    GpxWaypoint(lat: 10, lng: 20, name: name, desc: desc, type: type);

const _route = Route(
  id: '9b2f9d3e-0000-4000-8000-000000000001',
  name: 'Ridge',
  waypoints: [Waypoint(lat: 10, lng: 20), Waypoint(lat: 10.01, lng: 20)],
  distanceMetres: 1112,
);

const _pending = PendingRouteMarker(
  id: '9b2f9d3e-0000-4000-8000-00000000000a',
  kind: 'aid_station',
  label: 'Spring',
  lat: 10.001,
  lng: 20,
  meta: {
    'services': ['water'],
  },
);

class _MarkerApi extends ApiClient {
  Object? fail;
  final List<(String, List<String>)> sent = [];

  @override
  String? get userId => 'u1';

  @override
  Future<void> addRouteMarkers(
    String routeId,
    List<
            ({
              String id,
              String kind,
              String label,
              double lat,
              double lng,
              Map<String, dynamic> meta
            })>
        markers,
  ) async {
    if (fail case final error?) throw error;
    sent.add((routeId, [for (final m in markers) m.id]));
  }
}

void main() {
  test('every fixture file reads to its markers', () {
    for (final c in (_fixture['cases'] as List).cast<Map<String, dynamic>>()) {
      expect(_read(c['gpx'] as String), c['routes'],
          reason: c['key'] as String);
    }
  });

  test('the app\'s own export comes back as it went out', () {
    final trip = _fixture['round_trip'] as Map<String, dynamic>;
    final markers = (trip['markers'] as List).cast<Map<String, dynamic>>();
    final gpx = toRouteGpxWithMarkers(
      'Ridge',
      [
        for (final p in (trip['line'] as List).cast<List<dynamic>>())
          [(p[1] as num).toDouble(), (p[0] as num).toDouble()],
      ],
      const [],
      [
        for (final m in markers)
          RouteGpxMarker(
            label: m['label'] as String,
            lat: (m['lat'] as num).toDouble(),
            lng: (m['lng'] as num).toDouble(),
            kind: m['kind'] as String,
            meta: m['meta'] as Map<String, dynamic>,
          ),
      ],
    );
    expect(_read(gpx), [markers]);
  });

  test('a service this build does not know is left out of the services', () {
    final marker = markerFromWaypoint(
        _wpt(type: 'aid_station', desc: 'Services: food, massage, water'));
    expect(marker?.meta, {
      'services': ['water', 'food'],
    });
  });

  test('a file with too many points stops where the fixture says', () {
    final caps = _fixture['caps'] as Map<String, dynamic>;
    final lines = [
      for (final line in (caps['lines'] as List).cast<List<dynamic>>())
        [
          for (final p in line.cast<List<dynamic>>())
            Waypoint(
                lat: (p[0] as num).toDouble(), lng: (p[1] as num).toDouble()),
        ],
    ];
    for (final c in (caps['cases'] as List).cast<Map<String, dynamic>>()) {
      final points = [
        for (final (r, run)
            in (c['runs'] as List).cast<Map<String, dynamic>>().indexed)
          for (var i = 0; i < (run['count'] as int); i++)
            GpxWaypoint(
              lat: lines[run['near'] as int? ?? 0].first.lat,
              lng: lines[run['near'] as int? ?? 0].first.lng,
              name: 'P$r-$i',
              type: run['turn'] == true ? 'Left' : '',
            ),
      ];
      expect([for (final m in markersForLines(points, lines)) m.length],
          c['kept'],
          reason: c['key'] as String);
    }
  });

  test('with no line to belong to, no point is a marker', () {
    expect(markersForLines([_wpt(name: 'A')], const []), isEmpty);
    expect(
        markersForLines([_wpt(name: 'A')], const [
          [Waypoint(lat: 10, lng: 20)],
        ]),
        [isEmpty]);
  });

  group('until the server has the route', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('route_marker_import');
    });
    tearDown(() => dir.delete(recursive: true));

    Future<LocalRouteStore> open() async {
      final store = LocalRouteStore();
      await store.init(overrideDirectory: dir);
      return store;
    }

    test('an imported file\'s markers are kept, and an unnamed one is named',
        () async {
      final store = await open();
      await saveImportedRoutes(
        store,
        importedRoutesFromText(
          format: 'gpx',
          content: '<gpx><wpt lat="10.001" lon="20"><type>hazard</type></wpt>'
              '<trk><trkseg><trkpt lat="10" lon="20"/>'
              '<trkpt lat="10.01" lon="20"/></trkseg></trk></gpx>',
        ),
        readFor: null,
      );
      final again = await open();
      final marker =
          again.pendingMarkersFor(again.routes.single.id).single;
      expect((marker.kind, marker.label), ('hazard', 'Hazard'));
      expect(again.pushableMarkers, isEmpty,
          reason: 'the server has no route to put them on yet');
    });

    test('they go up once the route has, once', () async {
      final store = await open();
      final api = _MarkerApi();
      await store.saveImported(_route, const [_pending], readFor: null);
      expect(await pushPendingRouteMarkers(api, store), isTrue);
      expect(api.sent, isEmpty);

      await store.markRouteSynced(_route.id);
      expect(await pushPendingRouteMarkers(api, store), isTrue);
      expect(api.sent.single.$1, _route.id);
      expect(api.sent.single.$2, [_pending.id]);
      expect(store.pendingMarkersFor(_route.id), isEmpty);
      expect((await open()).pendingMarkersFor(_route.id), isEmpty);
    });

    test('a push that fails keeps them, and one the server refuses lets go',
        () async {
      final store = await open();
      final api = _MarkerApi()..fail = const SocketException('offline');
      await store.saveImported(_route, const [_pending], readFor: null);
      await store.markRouteSynced(_route.id);
      expect(await pushPendingRouteMarkers(api, store), isFalse);
      expect((await open()).pendingMarkersFor(_route.id), hasLength(1));

      api.fail =
          const PostgrestException(message: 'row-level security', code: '42501');
      expect(await pushPendingRouteMarkers(api, store), isTrue);
      expect(store.pendingMarkersFor(_route.id), isEmpty);
    });

    test('deleting the route takes its waiting markers with it', () async {
      final store = await open();
      await store.saveImported(_route, const [_pending], readFor: null);
      await store.delete(_route.id);
      await store.save(_route);
      expect((await open()).pendingMarkersFor(_route.id), isEmpty);
    });

    test('another account on the phone neither sends nor loses them',
        () async {
      String? who = 'u1';
      final store = LocalRouteStore()..currentUserIdProvider = () => who;
      await store.init(overrideDirectory: dir);
      await store.saveImported(_route, const [_pending], readFor: null);
      await store.markRouteSynced(_route.id);
      who = 'u2';
      expect(store.pushableMarkers, isEmpty);
      who = 'u1';
      expect(store.pushableMarkers.keys, [_route.id]);
    });
  });
}
