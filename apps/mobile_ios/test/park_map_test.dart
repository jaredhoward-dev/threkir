import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import '../lib/park_map.dart';

/// The Dart reader of `fixtures/park_map_cases.json`, the case table the
/// `park_map` pair shares with web's `park_map.test.ts`.
final Map<String, dynamic> _fixture =
    jsonDecode(File('../../fixtures/park_map_cases.json').readAsStringSync())
        as Map<String, dynamic>;

({double? lat, double? lng}) _pt(Map<String, dynamic> p) => (
  lat: (p['lat'] as num?)?.toDouble(),
  lng: (p['lng'] as num?)?.toDouble(),
);

ParkMapPoint? _point(Object? p) {
  if (p == null) return null;
  final m = p as Map<String, dynamic>;
  return (lat: (m['lat'] as num).toDouble(), lng: (m['lng'] as num).toDouble());
}

({double width, double height}) _box(Object? raw) {
  final b = raw as Map<String, dynamic>;
  return (
    width: (b['width'] as num).toDouble(),
    height: (b['height'] as num).toDouble(),
  );
}

PlaceBox _placeBox(Object? raw) {
  final b = raw as Map<String, dynamic>;
  return (
    width: (b['width'] as num).toDouble(),
    height: (b['height'] as num).toDouble(),
    groupWidth: (b['groupWidth'] as num).toDouble(),
  );
}

/// The edge clamp a case's `slide` describes, as the maps hand it to
/// [groupByPlace]: a marker `w` wide less its air slides as a chip that wide.
double Function(double, double) _slideOf(Map<String, dynamic> s) {
  final viewWidth = (s['viewWidth'] as num).toDouble();
  final margin = (s['margin'] as num).toDouble();
  final air = (s['air'] as num).toDouble();
  final stemInset = (s['stemInset'] as num).toDouble();
  return (x, w) {
    final chip = w - air;
    final left = x - chip / 2;
    final hi = viewWidth - margin - chip;
    final target = hi < margin
        ? (viewWidth - chip) / 2
        : math.min(hi, math.max(margin, left));
    final limit = math.max(0.0, chip / 2 - stemInset);
    return math.min(limit, math.max(-limit, target - left));
  };
}

PlacePark _placePark(Map<String, dynamic> p, ParkScreenPoint at) => (
  id: p['id'] as String,
  name: p['name'] as String,
  regionCode: p['regionCode'] as String,
  courses: p['courses'] as int?,
  at: at,
);

ParkScreenPoint _screen(Object? raw) {
  final m = raw as Map<String, dynamic>;
  return (x: (m['x'] as num).toDouble(), y: (m['y'] as num).toDouble());
}

Map<String, Object?> _groupJson(PlaceGroup g) => {
  'level': g.level.name,
  'key': g.key,
  'members': g.members,
  'anchor': g.anchor,
};

typedef _Camera = ({ParkMapPoint center, double zoom});

FitFrame _frame(double minZoom) {
  final f = _fixture['fitFrame'] as Map<String, dynamic>;
  final p = f['padding'] as Map<String, dynamic>;
  return (
    width: (f['width'] as num).toDouble(),
    height: (f['height'] as num).toDouble(),
    padding: (
      top: (p['top'] as num).toDouble(),
      right: (p['right'] as num).toDouble(),
      bottom: (p['bottom'] as num).toDouble(),
      left: (p['left'] as num).toDouble(),
    ),
    tileSize: (f['tileSize'] as num).toDouble(),
    minZoom: minZoom,
    maxZoom: (f['maxZoom'] as num).toDouble(),
  );
}

_Camera? _camera(Object? raw) {
  if (raw == null) return null;
  final m = raw as Map<String, dynamic>;
  return (center: _point(m['center'])!, zoom: (m['zoom'] as num).toDouble());
}

void _expectCamera(_Camera? got, _Camera? want) {
  if (want == null) {
    expect(got, isNull);
    return;
  }
  expect(got, isNotNull);
  expect((got!.zoom - want.zoom).abs(), lessThan(1e-9));
  expect((got.center.lat - want.center.lat).abs(), lessThan(1e-9));
  expect((got.center.lng - want.center.lng).abs(), lessThan(1e-9));
}

/// Web Mercator, as both maps draw it: a point's pixel on a map of the fit
/// frame's size whose centre is the camera's.
ParkScreenPoint _screenAt(ParkMapPoint point, _Camera camera) {
  final frame = _frame(0);
  final world = frame.tileSize * math.pow(2, camera.zoom);
  double x(double lng) => (lng + 180) / 360;
  double y(double lat) {
    final phi = lat * math.pi / 180;
    return (1 - math.log(math.tan(math.pi / 4 + phi / 2)) / math.pi) / 2;
  }

  return (
    x: (x(point.lng) - x(camera.center.lng)) * world + frame.width / 2,
    y: (y(point.lat) - y(camera.center.lat)) * world + frame.height / 2,
  );
}

bool _before(PlacePark a, PlacePark b) {
  final ca = a.courses ?? 0;
  final cb = b.courses ?? 0;
  if (ca != cb) return ca > cb;
  if (a.name != b.name) return a.name.compareTo(b.name) < 0;
  return a.id.compareTo(b.id) < 0;
}

void main() {
  for (final c in (_fixture['markerCases'] as List).cast<Map<String, dynamic>>()) {
    test('marker: ${c['name']}', () {
      final centroid = c['centroid'] as Map<String, dynamic>?;
      final got = parkMarkerPoint(
        centroid == null ? null : _pt(centroid),
        [
          for (final line in c['lines'] as List)
            [for (final p in line as List) _pt(p as Map<String, dynamic>)],
        ],
      );
      final want = _point(c['point']);
      if (want == null) {
        expect(got, isNull);
        return;
      }
      expect(got, isNotNull);
      expect((got!.lat - want.lat).abs(), lessThan(1e-9));
      expect((got.lng - want.lng).abs(), lessThan(1e-9));
    });
  }

  for (final c in (_fixture['viewCases'] as List).cast<Map<String, dynamic>>()) {
    test('view: ${c['name']}', () {
      final b = c['bounds'] as Map<String, dynamic>;
      final ParkMapBounds view = (
        south: (b['south'] as num).toDouble(),
        west: (b['west'] as num).toDouble(),
        north: (b['north'] as num).toDouble(),
        east: (b['east'] as num).toDouble(),
      );
      final points = [for (final p in c['points'] as List) _point(p)];
      final want = (c['inView'] as List).cast<bool>();
      expect([for (final p in points) pointInView(p, view)], want);
      expect(countInView(points, view), want.where((v) => v).length);
    });
  }

  for (final c in (_fixture['overlapCases'] as List).cast<Map<String, dynamic>>()) {
    test('overlap: ${c['name']}', () {
      final box = c['box'] as Map<String, dynamic>;
      final points = [
        for (final p in (c['points'] as List).cast<Map<String, dynamic>>())
          (x: (p['x'] as num).toDouble(), y: (p['y'] as num).toDouble()),
      ];
      final want = [
        for (final g in c['groups'] as List) (g as List).cast<int>(),
      ];
      expect(
        groupOverlapping(
          points,
          width: (box['width'] as num).toDouble(),
          height: (box['height'] as num).toDouble(),
        ),
        want,
      );
    });
  }

  for (final c in (_fixture['previewCases'] as List).cast<Map<String, dynamic>>()) {
    test('preview: ${c['name']}', () {
      final got = parseCoursePreview(c['raw']);
      final want = c['preview'] as Map<String, dynamic>?;
      if (want == null) {
        expect(got, isNull);
      } else {
        final b = want['box'] as Map<String, dynamic>?;
        expect(got, isNotNull);
        expect(got!.line, [for (final p in want['line'] as List) _point(p)!]);
        expect(
          got.box,
          b == null
              ? null
              : (
                  south: (b['south'] as num).toDouble(),
                  west: (b['west'] as num).toDouble(),
                  north: (b['north'] as num).toDouble(),
                  east: (b['east'] as num).toDouble(),
                ),
        );
      }
      expect(
        coursePreviewExtent(got),
        [for (final p in c['extent'] as List) _point(p)!],
      );
    });
  }

  for (final c in (_fixture['placeCases'] as List).cast<Map<String, dynamic>>()) {
    test('place: ${c['name']}', () {
      final box = _placeBox(_fixture['placeBox']);
      final parks = [
        for (final p in (c['parks'] as List).cast<Map<String, dynamic>>())
          _placePark(p, _screen(p['at'])),
      ];
      final slide = c['slide'] as Map<String, dynamic>?;
      final got = groupByPlace(
        parks,
        box,
        slide: slide == null ? null : _slideOf(slide),
      );
      expect([for (final g in got) _groupJson(g)], c['groups']);
      expect(
        [for (final g in got) ...g.members]..sort(),
        [for (var i = 0; i < parks.length; i++) i],
      );
      for (final g in got) {
        final members = [for (final i in g.members) parks[i]];
        // Members are listed most courses first.
        for (final m in members.skip(1)) {
          expect(_before(members.first, m), isTrue,
              reason: '${members.first.id} leads ${m.id}');
        }
        // The marker sits on its anchor, the member nearest the middle.
        expect(g.members, contains(g.anchor));
        final midX =
            members.fold<double>(0, (t, m) => t + m.at.x) / members.length;
        final midY =
            members.fold<double>(0, (t, m) => t + m.at.y) / members.length;
        double dist(PlacePark p) =>
            (math.pow(p.at.x - midX, 2) + math.pow(p.at.y - midY, 2)).toDouble();
        for (final m in members) {
          expect(dist(parks[g.anchor]) <= dist(m), isTrue,
              reason: '${parks[g.anchor].id} is nearest the middle');
        }
        final codes = [for (final m in members) m.regionCode];
        if (g.level == PlaceLevel.park) expect(members.length, 1);
        // A group is named by a place every member is in, never by one of several.
        if (g.level == PlaceLevel.country) {
          expect(codes.every((r) => countryOf(r) == g.key), isTrue);
        }
        if (g.level == PlaceLevel.censusRegion) {
          expect(codes.every((r) => usCensusRegion(r) == g.key), isTrue);
        }
        if (g.level == PlaceLevel.region) {
          expect(codes.every((r) => r == g.key), isTrue);
        }
        if (g.level == PlaceLevel.area) {
          expect(g.key, isNull);
          expect(
            codes.every((r) => r == codes.first) ||
                !codes.every((r) => countryOf(r) == countryOf(codes.first)),
            isTrue,
            reason:
                'an area is nearby parks in one state, or neighbours in no one country',
          );
        }
      }
    });
  }

  for (final c in (_fixture['censusCases'] as List).cast<Map<String, dynamic>>()) {
    test('census region: ${c['regionCode']}', () {
      expect(usCensusRegion(c['regionCode'] as String), c['region']);
    });
  }

  for (final c in (_fixture['summaryCases'] as List).cast<Map<String, dynamic>>()) {
    test('summary: ${c['name']}', () {
      final got = summarisePlaces((c['regionCodes'] as List).cast<String>());
      final place = got.place;
      expect(
        place == null ? null : {'level': place.level.name, 'key': place.key},
        c['place'],
      );
      expect(
        [
          for (final r in got.regions)
            {'regionCode': r.regionCode, 'count': r.count},
        ],
        c['regions'],
      );
    });
  }

  for (final c in (_fixture['fitCases'] as List).cast<Map<String, dynamic>>()) {
    test('fit: ${c['name']}', () {
      _expectCamera(
        fitView(
          [for (final p in c['points'] as List) _point(p)!],
          _frame((c['minZoom'] as num).toDouble()),
        ),
        _camera(c['camera']),
      );
    });
  }

  for (final c in (_fixture['tapCases'] as List).cast<Map<String, dynamic>>()) {
    test('tap: ${c['name']}', () {
      final box = _placeBox(_fixture['tapBox']);
      final raw = (c['parks'] as List).cast<Map<String, dynamic>>();
      final points = [for (final p in raw) _point(p['point'])!];
      List<PlaceGroup> placed(_Camera camera) => groupByPlace(
            [
              for (var i = 0; i < raw.length; i++)
                _placePark(raw[i], _screenAt(points[i], camera)),
            ],
            box,
          );
      final camera = _camera(c['camera'])!;
      final maxZoom = _frame(0).maxZoom;
      final tapped = placed(camera)
          .where((g) => raw[g.members.first]['id'] == c['tap'])
          .firstOrNull;
      expect(tapped != null && tapped.members.length > 1, isTrue,
          reason: 'the tapped marker stands for several parks');
      final next = fitView(
        [for (final i in tapped!.members) points[i]],
        _frame(math.min(camera.zoom + 1, maxZoom)),
      );
      if (c['after'] == 'list') {
        expect(next, isNull);
        return;
      }
      expect(next, isNotNull);
      expect(next!.zoom, greaterThan(camera.zoom),
          reason: 'the tap always comes closer');
      expect(next.zoom >= camera.zoom + 1 || next.zoom == maxZoom, isTrue);
      expect(next.zoom, lessThanOrEqualTo(maxZoom));
      if (c['after'] == 'maxZoom') {
        expect(next.zoom, maxZoom);
        return;
      }
      final whole = placed(next)
          .any((g) => tapped.members.every((i) => g.members.contains(i)));
      expect(whole, isFalse, reason: 'the tapped group splits');
    });
  }
}
