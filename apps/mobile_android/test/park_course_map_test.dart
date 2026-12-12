import 'dart:math' as math;

import 'package:core_models/core_models.dart' show Waypoint;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_map/flutter_map.dart'
    show
        FlutterMap,
        MarkerLayer,
        PolylineLayer,
        TileCoordinates,
        TileLayer,
        TileProvider;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart' show LatLng;
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/course_jump.dart';
import '../lib/course_line_geometry.dart' show checkpointNumbersZoom;
import '../lib/gate_crossing.dart' show Gate;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/park_courses.dart' show CourseCheckpoint;
import '../lib/tile_cache.dart';
import '../lib/widgets/park_course_map.dart';
import 'hermetic_tile_provider.dart';

const _lat = 37.4;
const _lng = -78.4;
const _mPerDegLat = 111320.0;

final _line = [
  const Waypoint(lat: _lat, lng: _lng),
  const Waypoint(lat: _lat + 500 / _mPerDegLat, lng: _lng + 0.002),
  const Waypoint(lat: _lat + 1000 / _mPerDegLat, lng: _lng),
];

Gate _gate(double lat, double bearing) =>
    Gate(lat: lat, lng: _lng, bearingDeg: bearing, halfWidthM: 15);

final _mapKey = GlobalKey<ParkCourseMapState>();

Future<void> _pump(
  WidgetTester tester, {
  required ({Gate start, Gate finish})? zones,
  bool reduceMotion = false,
}) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: MediaQuery(
      data: MediaQueryData(
          size: const Size(400, 800), disableAnimations: reduceMotion),
      child: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: 400,
            child: Column(
              children: [
                ParkCourseMap(key: _mapKey, line: _line, zones: zones),
                ParkCourseMapLegend(
                  line: _line,
                  checkpointCount: 0,
                  zones: zones,
                  onJump: (t) => _mapKey.currentState?.jumpTo(t),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  ));
  await tester.pump();
}

/// The tile layer's load and retry timers outlive the frame; unmount the map
/// and let them run out so the test ends with none pending.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 5));
}

Finder _tag(String which) => find.byKey(ValueKey('park-course-box-$which'));
final _wholeCourse = find.byKey(const ValueKey('park-course-jump-course'));

/// Tap a tag above its middle: the start sits at the foot of this map, where
/// the map's credit line overlaps the lower half of its tag.
Future<void> _tapTag(WidgetTester tester, String which) =>
    tester.tapAt(tester.getRect(_tag(which)).center.translate(0, -12));

/// A button named [label]: its Semantics widget, read whether or not the map
/// clips its node.
Finder _named(String label) => find.byWidgetPredicate(
    (w) => w is Semantics && w.properties.button == true && w.properties.label == label);

Future<void> _settle(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// A tile image that tells [onLoad] when a tile asks for it: the tile layer
/// is handed one when it creates a tile, and resolves it only when it loads.
class _RecordingImage extends MemoryImage {
  _RecordingImage(this.onLoad) : super(HermeticTileProvider.png);

  final VoidCallback onLoad;

  @override
  ImageStreamCompleter loadImage(MemoryImage key, ImageDecoderCallback decode) {
    onLoad();
    return super.loadImage(key, decode);
  }

  // One image per tile, so a request for one is not read as a request for all.
  @override
  bool operator ==(Object other) => identical(this, other);

  @override
  int get hashCode => identityHashCode(this);
}

/// The basemap provider of a test that reads which tiles the layer asked for:
/// every tile created, in order, and whether the latest one asked for its image.
class _RecordingTileProvider extends TileProvider {
  final List<TileCoordinates> created = [];
  final Map<TileCoordinates, _RecordingImage> _latest = {};
  final Set<_RecordingImage> _requested = {};

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    created.add(coordinates);
    late final _RecordingImage image;
    image = _RecordingImage(() => _requested.add(image));
    return _latest[coordinates] = image;
  }

  /// Whether the tile at [c], as the layer holds it now, has asked for its image.
  bool requested(TileCoordinates c) => _requested.contains(_latest[c]);
}

/// The slippy-map tile under ([lat], [lng]) at zoom [z].
(int, int) _tileAt(double lat, double lng, int z) {
  final n = 1 << z;
  final x = ((lng + 180) / 360 * n).floor();
  final latRad = lat * math.pi / 180;
  final y = ((1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) /
          2 *
          n)
      .floor();
  return (x.clamp(0, n - 1), y.clamp(0, n - 1));
}

void main() {
  group('tappedCourse', () {
    test('a tap on no line picks nothing', () {
      expect(tappedCourse(const [], null), isNull);
      expect(tappedCourse(const [], 1), isNull);
    });

    test('where courses share a trail the one drawn on top is picked, '
        'whatever order the hits arrive in', () {
      expect(tappedCourse(const [1, 0], null), 0);
      expect(tappedCourse(const [0, 1], null), 0);
      expect(tappedCourse(const [2], null), 2);
    });

    test('a tap on the picked course steps to the next one on that trail '
        'and wraps round', () {
      expect(tappedCourse(const [1, 0, 2], 0), 1);
      expect(tappedCourse(const [1, 0, 2], 1), 2);
      expect(tappedCourse(const [1, 0, 2], 2), 0);
      expect(tappedCourse(const [0], 0), 0);
    });

    test('a tap away from the picked course picks the top line there', () {
      expect(tappedCourse(const [3, 1], 0), 1);
    });
  });

  testWidgets('the start and finish tags on the map, their key entries and '
      'the whole-course control each move the map', (tester) async {
    await _pump(tester, zones: (
      start: _gate(_lat, 0),
      finish: _gate(_lat + 1000 / _mPerDegLat, 0),
    ));
    // No row of buttons under the map any more.
    expect(find.text('Show on the map'), findsNothing);
    expect(find.text('Whole course'), findsNothing);
    // The tags and the key's entries are buttons named for what they do.
    expect(_named('Show the start on the map'), findsNWidgets(2));
    expect(_named('Show the finish on the map'), findsNWidgets(2));
    expect(find.byTooltip('Show the whole course'), findsOneWidget);
    // Big enough to hit, the key's entries without looking bigger.
    expect(tester.getSize(_wholeCourse).height, greaterThanOrEqualTo(48));
    final keyStart = find.byKey(const Key('park-course-legend-start-box'));
    expect(tester.getSize(keyStart).height, greaterThanOrEqualTo(48));

    final state = _mapKey.currentState!;
    final whole = state.camera.zoom;

    await _tapTag(tester, 'start');
    await _settle(tester);
    final atStart = state.camera;
    expect(atStart.zoom, greaterThan(whole));
    expect(atStart.zoom, lessThanOrEqualTo(kCourseJumpMaxZoom));
    expect(atStart.center.latitude, closeTo(_lat, 0.001));

    await tester.tap(_wholeCourse);
    await _settle(tester);
    expect(state.camera.zoom, closeTo(whole, 0.01));

    await _tapTag(tester, 'finish');
    await _settle(tester);
    expect(state.camera.center.latitude,
        closeTo(_lat + 1000 / _mPerDegLat, 0.001));

    await tester.tap(_wholeCourse);
    await _settle(tester);
    await tester.tap(find.byKey(const Key('park-course-legend-finish-box')));
    await _settle(tester);
    expect(state.camera.zoom, greaterThan(whole));
    expect(state.camera.center.latitude,
        closeTo(_lat + 1000 / _mPerDegLat, 0.001));

    await tester.tap(keyStart);
    await _settle(tester);
    expect(state.camera.center.latitude, closeTo(_lat, 0.001));
    await _unmount(tester);
  });

  testWidgets('a start and finish at one spot is one Start and finish tag',
      (tester) async {
    await _pump(tester, zones: (start: _gate(_lat, 0), finish: _gate(_lat, 180)));
    expect(_tag('both'), findsOneWidget);
    expect(_tag('start'), findsNothing);
    expect(_tag('finish'), findsNothing);
    expect(_named('Show the start and finish on the map'),
        findsNWidgets(2));
    final state = _mapKey.currentState!;
    final whole = state.camera.zoom;
    await _tapTag(tester, 'both');
    await _settle(tester);
    expect(state.camera.zoom, greaterThan(whole));
    await _unmount(tester);
  });

  group('the key reads the shared start and finish rule', () {
    // A loop that closes on its start, as the four catalogue loops in
    // fixtures/course_ends_cases.json do.
    final loop = [
      const Waypoint(lat: _lat, lng: _lng),
      const Waypoint(lat: _lat + 500 / _mPerDegLat, lng: _lng + 0.002),
      const Waypoint(lat: _lat + 500 / _mPerDegLat, lng: _lng - 0.002),
      const Waypoint(lat: _lat, lng: _lng),
    ];

    Future<void> pumpKey(WidgetTester tester, double finishBearing) =>
        tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ParkCourseMapLegend(
              line: loop,
              checkpointCount: 0,
              zones: (
                start: _gate(_lat, 153.1),
                finish: _gate(_lat, finishBearing),
              ),
              onJump: (_) {},
            ),
          ),
        ));

    Finder entry(String which) =>
        find.byKey(Key('park-course-legend-$which'));

    testWidgets('lines at one centre facing more than 20 degrees apart are a '
        'start box and a finish box', (tester) async {
      await pumpKey(tester, 191.5);
      expect(entry('start-box'), findsOneWidget);
      expect(entry('finish-box'), findsOneWidget);
      expect(entry('start-finish-box'), findsNothing);
      expect(_named('Show the start on the map'), findsOneWidget);
      expect(_named('Show the finish on the map'), findsOneWidget);
    });

    testWidgets('lines at one centre facing the same way are one box',
        (tester) async {
      await pumpKey(tester, 153.1);
      expect(entry('start-finish-box'), findsOneWidget);
      expect(entry('start-box'), findsNothing);
      expect(entry('finish-box'), findsNothing);
      expect(_named('Show the start and finish on the map'), findsOneWidget);
    });
  });

  testWidgets('with less motion asked for, a jump lands at once',
      (tester) async {
    await _pump(
      tester,
      zones: (start: _gate(_lat, 0), finish: _gate(_lat + 1000 / _mPerDegLat, 0)),
      reduceMotion: true,
    );
    final state = _mapKey.currentState!;
    final whole = state.camera.zoom;
    await _tapTag(tester, 'start');
    await tester.pump();
    expect(state.camera.zoom, greaterThan(whole));
    await _unmount(tester);
  });

  group('the course line (issue #1601, decisions § 2920)', () {
    // 2.2 km north in 100 m steps, so the line carries two kilometre marks.
    final longLine = [
      for (var i = 0; i <= 22; i++)
        Waypoint(lat: _lat + 100.0 * i / _mPerDegLat, lng: _lng),
    ];
    // Two checkpoints 150 m apart, 500 m up: too far to share a marker
    // (`checkpointMarks` merges within 110 m here), ~14 px apart at the
    // framed zoom.
    const close = [
      CourseCheckpoint(lat: _lat + 500 / _mPerDegLat, lng: _lng),
      CourseCheckpoint(lat: _lat + 650 / _mPerDegLat, lng: _lng),
    ];
    final zones = (
      start: _gate(_lat, 0),
      finish: _gate(_lat + 2200 / _mPerDegLat, 0),
    );

    Future<void> pumpCourse(
      WidgetTester tester, {
      List<CourseCheckpoint> checkpoints = const [],
      VoidCallback? onLookAround,
    }) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: const MediaQueryData(
              size: Size(400, 800), disableAnimations: true),
          child: Scaffold(
            body: SizedBox(
              width: 400,
              child: ParkCourseMap(
                key: _mapKey,
                line: longLine,
                checkpoints: checkpoints,
                zones: zones,
                distanceM: 2200,
                onLookAround: onLookAround,
              ),
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    Finder dot(String id) =>
        find.byKey(ValueKey('park-course-checkpoint-dot-$id'));
    Finder tag(String id) => find.byKey(ValueKey('park-course-checkpoint-$id'));

    testWidgets('a narrow cased line, white chevrons with a dark edge and '
        'kilometre marks, with the line 3.5 dp over a 6 dp casing at the '
        'framed zoom', (tester) async {
      await pumpCourse(tester);
      final layer = tester.widget<PolylineLayer>(
          find.byKey(const ValueKey('park-course-line')));
      expect(layer.polylines, hasLength(2));
      expect(layer.polylines[0].strokeWidth, closeTo(6, 1e-9));
      expect(layer.polylines[1].strokeWidth, closeTo(3.5, 1e-9));
      final chevrons = find.byKey(const ValueKey('park-course-chevrons'));
      expect(tester.widget<MarkerLayer>(chevrons).markers, isNotEmpty);
      final glyph = tester.widget<Icon>(
          find.descendant(of: chevrons, matching: find.byType(Icon)).first);
      expect(glyph.color, Colors.white);
      expect(glyph.shadows, isNotEmpty);
      expect(find.text('1 km'), findsOneWidget);
      expect(find.text('2 km'), findsOneWidget);
      // Zoomed in two levels, the line is 6 dp.
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final camera = map.mapController!.camera;
      map.mapController!.move(camera.center, camera.zoom + 2);
      await tester.pump();
      final closer = tester.widget<PolylineLayer>(
          find.byKey(const ValueKey('park-course-line')));
      expect(closer.polylines[1].strokeWidth, closeTo(6, 1e-9));
      await _unmount(tester);
    });

    testWidgets('checkpoints are dots at the framed zoom and numbered tags '
        'once 24 dp apart, kept until half a zoom level back out',
        (tester) async {
      await pumpCourse(tester, checkpoints: close);
      expect(dot('1'), findsOneWidget);
      expect(dot('2'), findsOneWidget);
      expect(tag('1'), findsNothing);
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final controller = map.mapController!;
      final numbersAt = checkpointNumbersZoom(
          [for (final c in close) (lat: c.lat, lng: c.lng)]);
      expect(controller.camera.zoom, lessThan(numbersAt));
      final centre = LatLng(_lat + 575 / _mPerDegLat, _lng);
      controller.move(centre, numbersAt + 0.1);
      await tester.pump();
      expect(tag('1'), findsOneWidget);
      expect(tag('2'), findsOneWidget);
      expect(dot('1'), findsNothing);
      // A little back out keeps the numbers.
      controller.move(centre, numbersAt - 0.3);
      await tester.pump();
      expect(tag('1'), findsOneWidget);
      // Half a level out and they are dots again.
      controller.move(centre, numbersAt - 0.6);
      await tester.pump();
      expect(dot('1'), findsOneWidget);
      expect(tag('1'), findsNothing);
      await _unmount(tester);
    });

    testWidgets('the Look around chip and a tap on the map both open the '
        'movable map; without a handler there is no chip', (tester) async {
      var opened = 0;
      await pumpCourse(tester, onLookAround: () => opened++);
      final chip = find.byKey(const ValueKey('park-course-look-around'));
      expect(chip, findsOneWidget);
      expect(find.text('Look around'), findsOneWidget);
      await tester.tap(chip);
      expect(opened, 1);
      // Away from the chip, the tags and the whole-course control. The map
      // reports a tap once its double-tap window (none here) has passed.
      await tester.tapAt(tester.getRect(find.byType(FlutterMap)).center +
          const Offset(-120, 0));
      await tester.pump(const Duration(milliseconds: 100));
      expect(opened, 2);
      await pumpCourse(tester);
      expect(chip, findsNothing);
      await _unmount(tester);
    });
  });

  group('ParksMap markers (issue #1508, decisions § 2663)', () {
    // The chip's fill is opaque `surface`, white in light and nightRaised in
    // dark, so on a tile that matches it the edge is the whole boundary. A
    // tile can be anything, so the edge is measured against both extremes;
    // passing at both bounds passes for every tile between them.
    for (final (name, theme) in [
      ('light', AppTheme.light),
      ('dark', AppTheme.dark),
    ]) {
      test('$name: the chip edge clears 3:1 over white and black tiles', () {
        final scheme = theme.colorScheme;
        final edge = Color.alphaBlend(parkChipEdge(scheme), scheme.surface);
        for (final tile in const [Color(0xFFFFFFFF), Color(0xFF000000)]) {
          expect(_contrast(edge, tile), greaterThanOrEqualTo(3.0),
              reason: '$name chip edge over $tile');
        }
      });

      test('$name: the onSurface@0.10 hairline it replaced did not', () {
        final scheme = theme.colorScheme;
        final old = Color.alphaBlend(
            scheme.onSurface.withValues(alpha: 0.10), scheme.surface);
        final matching = theme.brightness == Brightness.light
            ? const Color(0xFFFFFFFF)
            : const Color(0xFF000000);
        expect(_contrast(old, matching), lessThan(3.0));
      });
    }

    const longName = 'Sir Walter Raleigh Memorial State Recreation Area';

    ParkMapPin pin(
      String id,
      String name,
      int courses,
      double lng, {
      double lat = 37.4,
      String region = 'US-VA',
      bool done = false,
    }) =>
        ParkMapPin(
          id: id,
          name: name,
          regionCode: region,
          courseCount: courses,
          point: (lat: lat, lng: lng),
          done: done,
        );

    final mapKey = GlobalKey<ParksMapState>();

    Future<void> pumpParks(
      WidgetTester tester,
      List<ParkMapPin> pins, {
      double textScale = 1,
      ValueChanged<List<String>>? onSpot,
    }) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, inner) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: inner!,
        ),
        home: Scaffold(
          body: ParksMap(
            key: mapKey,
            pins: pins,
            onOpen: (_) {},
            onSpot: onSpot,
          ),
        ),
      ));
      await _settle(tester);
    }

    Finder chip(String id) => find.byKey(ValueKey('parks-map-pin-$id'));

    /// Every park and group chip on the map.
    final chips = find.byWidgetPredicate((w) {
      final key = w.key;
      if (key is! ValueKey<String>) return false;
      final v = key.value;
      return (v.startsWith('parks-map-pin-') ||
              v.startsWith('parks-map-group-')) &&
          !v.contains('-name-');
    });

    testWidgets('a park chip is one line: the name ellipsized within 168 dp, '
        'then "{n} courses"', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpParks(tester, [pin('a', longName, 12, -78.4)]);
      expect(tester.getSize(chip('a')).width, lessThanOrEqualTo(168));
      expect(tester.getSize(chip('a')).height, 48);
      final name = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.byKey(const ValueKey('parks-map-pin-name-a')),
        matching: find.byType(RichText),
      ));
      expect(name.didExceedMaxLines, isTrue);
      expect(find.text('12 courses'), findsOneWidget);
      expect(find.bySemanticsLabel('$longName, 12 courses'), findsOneWidget);
      semantics.dispose();
      await _unmount(tester);
    });

    // Decisions § 2945: a done park's chip carries a check and is read as
    // Done, as web's ParksMap pill; never colour alone.
    testWidgets("a done park's chip carries a check and Done in its name, "
        'still one line within 168 dp', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpParks(tester, [
        pin('a', longName, 12, -78.4, done: true),
        pin('b', 'Douthat', 3, -79.8, lat: 37.9),
      ]);
      expect(find.byKey(const ValueKey('parks-map-pin-done-a')), findsOneWidget);
      expect(find.byKey(const ValueKey('parks-map-pin-done-b')), findsNothing);
      expect(tester.getSize(chip('a')).width, lessThanOrEqualTo(168));
      expect(tester.getSize(chip('a')).height, 48);
      expect(find.bySemanticsLabel('$longName, 12 courses, Done'),
          findsOneWidget);
      expect(find.bySemanticsLabel('Douthat, 3 courses'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await _unmount(tester);
    });

    testWidgets('a short name shows whole beside its count, in a chip no '
        'wider than the two', (tester) async {
      // The test font is a full em per letter, so only the shortest text
      // leaves the name any room inside the 168 dp chip.
      await pumpParks(tester, [pin('a', 'A', 1, -78.4)]);
      final name = find.descendant(
        of: find.byKey(const ValueKey('parks-map-pin-name-a')),
        matching: find.byType(RichText),
      );
      expect(tester.renderObject<RenderParagraph>(name).didExceedMaxLines,
          isFalse);
      final nameWidth = tester.getSize(name).width;
      final tagWidth = tester.getSize(find.text('1 course')).width;
      expect(nameWidth, greaterThan(0));
      // Name, gap, tag and the chip's own padding: nothing spare.
      expect(
        tester.getSize(chip('a')).width,
        lessThanOrEqualTo(nameWidth + tagWidth + 14 + 8 + 20 + 6 + 2),
      );
      await _unmount(tester);
    });

    testWidgets('a long name keeps the room the count does not use',
        (tester) async {
      await pumpParks(tester, [pin('a', longName, 1, -78.4)]);
      final name = find.byKey(const ValueKey('parks-map-pin-name-a'));
      expect(tester.getSize(name).width, greaterThanOrEqualTo(20));
      await _unmount(tester);
    });

    for (final (name, pins) in [
      ('one park', [pin('a', 'A', 1, -78.4)]),
      ('two parks', [pin('a', 'A', 1, -78.4), pin('b', 'B', 2, -78.9, lat: 37.7)]),
    ]) {
      testWidgets('on opening with $name, every tile of the framed view is '
          'requested, not only the opening view\'s (issue #1598)',
          (tester) async {
        final provider = _RecordingTileProvider();
        final previous = TileCache.debugTileProviderOverride;
        TileCache.debugTileProviderOverride = provider;
        addTearDown(() => TileCache.debugTileProviderOverride = previous);
        await pumpParks(tester, pins);
        final camera = tester
            .widget<FlutterMap>(find.byType(FlutterMap))
            .mapController!
            .camera;
        // The frame happened: the map left its opening zoom.
        expect(camera.zoom, greaterThan(5));
        final z = camera.zoom.round();
        // A hair inside the view, so a bound on a tile's edge asks nothing of
        // the tile beyond it.
        final b = camera.visibleBounds;
        final (x0, y0) = _tileAt(b.north - 1e-6, b.west + 1e-6, z);
        final (x1, y1) = _tileAt(b.south + 1e-6, b.east - 1e-6, z);
        expect(x1 - x0 + 1, greaterThan(0));
        final missing = <TileCoordinates>[
          for (var x = x0; x <= x1; x++)
            for (var y = y0; y <= y1; y++)
              if (!provider.requested(TileCoordinates(x, y, z)))
                TileCoordinates(x, y, z),
        ];
        expect(
          missing,
          isEmpty,
          reason: 'tiles of the framed view (zoom ${camera.zoom}) never '
              'requested; tiles created, in order: ${provider.created}',
        );
        await _unmount(tester);
      });
    }

    testWidgets('one course reads "1 course"', (tester) async {
      await pumpParks(tester, [pin('a', 'Pocahontas', 1, -78.4)]);
      expect(find.text('1 course'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('crowded parks of one state share a count bubble, its state '
        'in its name for a screen reader', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpParks(tester, [
        pin('n1', 'North Park', 2, -78.4),
        pin('n2', 'South Park', 3, -78.401),
      ]);
      expect(chip('n1'), findsNothing);
      final group = find.byKey(const ValueKey('parks-map-group-n2'));
      expect(group, findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      // A bubble, not a pill named by its place (issue #1556): narrow enough
      // that neighbouring states keep their own markers on a phone.
      expect(find.text('Virginia'), findsNothing);
      expect(tester.getSize(group).width, lessThanOrEqualTo(56));
      expect(
        find.bySemanticsLabel('2 parks in Virginia. Zoom in to see them'),
        findsOneWidget,
      );
      semantics.dispose();
      await _unmount(tester);
    });

    /// The screen point of the marker dot under [marker].
    Offset dotOf(WidgetTester tester, Finder marker) => tester.getCenter(
          find.descendant(
            of: find.ancestor(of: marker, matching: find.byType(Column)).first,
            matching: find.byWidgetPredicate((w) =>
                w is Container &&
                w.decoration is BoxDecoration &&
                (w.decoration! as BoxDecoration).shape == BoxShape.circle),
          ),
        );

    testWidgets('zoomed out, a census region stands on one of its parks, and '
        'its tap fits exactly its parks, closer, until they part',
        (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpParks(tester, [
        pin('v', 'Pocahontas', 3, -78.4),
        pin('n', 'Umstead', 1, -78.6, lat: 35.8, region: 'US-NC'),
        pin('w', 'Yosemite', 2, -119.5, lat: 37.8, region: 'US-CA'),
      ]);
      // Framed across the country, Virginia's and North Carolina's chips
      // meet: one marker for the South, on Pocahontas (both are equally
      // near their middle, so the one with more courses), not between the
      // two; Yosemite keeps its own.
      final south = find.byKey(const ValueKey('parks-map-group-v'));
      expect(south, findsOneWidget);
      expect(
        find.bySemanticsLabel('2 parks in South. Zoom in to see them'),
        findsOneWidget,
      );
      expect(chip('w'), findsOneWidget);
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final before = map.mapController!.camera;
      // The dot's centre stands half its 10 dp above the point it marks.
      final lead = before.latLngToScreenOffset(const LatLng(37.4, -78.4)) -
          const Offset(0, 5);
      final mean = before.latLngToScreenOffset(const LatLng(36.6, -78.5)) -
          const Offset(0, 5);
      expect((dotOf(tester, south) - lead).distance, lessThan(1));
      expect((dotOf(tester, south) - mean).distance, greaterThan(5));
      await tester.tap(south);
      await _settle(tester);
      final after = map.mapController!.camera;
      expect(after.zoom, greaterThanOrEqualTo(before.zoom + 1));
      expect(south, findsNothing);
      expect(chip('v'), findsOneWidget);
      expect(chip('n'), findsOneWidget);
      // Both parks are in the map, clear of its edges.
      for (final id in ['v', 'n']) {
        final d = dotOf(tester, chip(id));
        expect(d.dx, inInclusiveRange(0, 360), reason: id);
        expect(d.dy, inInclusiveRange(0, 640), reason: id);
      }
      semantics.dispose();
      await _unmount(tester);
    });

    testWidgets('a group stands on the park nearest its middle, not on the '
        'one with the most courses (issue #1556)', (tester) async {
      await pumpParks(tester, [
        pin('east', 'East Park', 9, -78.396),
        pin('mid', 'Middle Park', 1, -78.4),
        pin('west', 'West Park', 1, -78.404),
        pin('far', 'Far Park', 1, -77.0),
      ]);
      final group = find.byKey(const ValueKey('parks-map-group-east'));
      expect(group, findsOneWidget);
      final camera = tester
          .widget<FlutterMap>(find.byType(FlutterMap))
          .mapController!
          .camera;
      final middle = camera.latLngToScreenOffset(const LatLng(37.4, -78.4)) -
          const Offset(0, 5);
      expect((dotOf(tester, group) - middle).distance, lessThan(1));
      await _unmount(tester);
    });

    testWidgets('parks on one spot, which no zoom parts, are handed to the '
        'page to list rather than zoomed', (tester) async {
      final semantics = tester.ensureSemantics();
      List<String>? listed;
      await pumpParks(
        tester,
        [
          pin('a', 'East Park', 2, -78.4),
          pin('b', 'West Park', 1, -78.4),
        ],
        onSpot: (ids) => listed = ids,
      );
      final group = find.byKey(const ValueKey('parks-map-group-a'));
      expect(group, findsOneWidget);
      expect(
        find.bySemanticsLabel('2 parks here. Show them in the list'),
        findsOneWidget,
      );
      final map = tester.widget<FlutterMap>(find.byType(FlutterMap));
      final zoom = map.mapController!.camera.zoom;
      await tester.tap(group);
      await _settle(tester);
      expect(listed, ['a', 'b']);
      expect(map.mapController!.camera.zoom, zoom);
      semantics.dispose();
      await _unmount(tester);
    });

    for (final scale in [1.0, 2.0]) {
      testWidgets('nothing overflows or leaves a 360 dp screen at ${scale}x',
          (tester) async {
        await pumpParks(
          tester,
          [
            pin('a', longName, 12, -78.4),
            pin('b', 'Umstead State Park', 1, -77.4),
          ],
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
        expect(chips, findsWidgets);
        for (final e in chips.evaluate()) {
          final r = tester.getRect(find.byWidget(e.widget));
          expect(r.left, greaterThanOrEqualTo(0), reason: '$r');
          expect(r.right, lessThanOrEqualTo(360), reason: '$r');
          expect(r.height, greaterThanOrEqualTo(48), reason: '$r');
        }
        await _unmount(tester);
      });
    }

    testWidgets('a chip whose park sits near the edge slides inside it, '
        'its dot left on the spot', (tester) async {
      // Framed with 56 dp of padding, the two parks land ~56 dp from each
      // edge: a 168 dp chip centred there would hang off the screen.
      await pumpParks(tester, [
        pin('a', longName, 12, -78.4),
        pin('b', longName, 3, -77.4),
      ]);
      final left = tester.getRect(chip('a'));
      final right = tester.getRect(chip('b'));
      expect(left.left, closeTo(kParkChipEdgeInset, 0.5));
      expect(right.right, closeTo(360 - kParkChipEdgeInset, 0.5));
      // The dot stays on the true point, left of the slid chip's centre.
      final dot = find.descendant(
        of: find.ancestor(of: chip('a'), matching: find.byType(Column)).first,
        matching: find.byWidgetPredicate((w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).shape == BoxShape.circle),
      );
      expect(tester.getCenter(dot).dx, lessThan(left.center.dx - 10));
      await _unmount(tester);
    });

    test('the clamp slides a chip in from either edge, at most half the chip '
        'less the stem inset, and centres one too wide for the map', () {
      // Fits: no slide.
      expect(parkChipShift(180, 168, 360), 0);
      // Near the left edge: in to 8 dp from it.
      expect(parkChipShift(56, 168, 360), 36);
      // Near the right edge: in to 8 dp from it.
      expect(parkChipShift(304, 168, 360), -36);
      // Off screen: capped at 84 - 16, so the chip stays off screen too.
      expect(parkChipShift(-120, 168, 360), 68);
      // Wider than the room between the margins: centred in the map.
      expect(parkChipShift(180, 350, 360), 0);
    });

    /// How far above the flat underside a pill [height] tall is, [inset] in
    /// from its end.
    double sag(double height, double inset) {
      final r = height / 2;
      return r - math.sqrt(r * r - (r - inset) * (r - inset));
    }

    test('the stem inset grows with the chip, so the stem meets it near flat '
        'at any text size', () {
      expect(parkChipStemInset(48), kParkChipStemInset);
      expect(sag(48, parkChipStemInset(48)), lessThan(2));
      // A 96 dp chip (its text at about 3.4x): a fixed 16 dp inset sits
      // 12 dp up the curve, the scaled one within 3 dp of flat.
      expect(sag(96, 16), greaterThan(10));
      expect(sag(96, parkChipStemInset(96)), lessThanOrEqualTo(3));
      // The slide cap is half the chip less that inset: 84 - 32.
      expect(parkChipShift(-120, 168, 360, chipHeight: 96), 52);
    });

    for (final scale in [1.0, 2.0, 3.5]) {
      testWidgets('at ${scale}x the grouping box takes the chip\'s real '
          'height', (tester) async {
        await pumpParks(
          tester,
          [pin('a', 'Pocahontas', 3, -78.4)],
          textScale: scale,
        );
        final context = tester.element(chip('a'));
        final expected = parkChipHeight(
          Theme.of(context).textTheme.labelLarge,
          MediaQuery.textScalerOf(context),
        );
        expect(tester.getSize(chip('a')).height, closeTo(expected, 0.5));
        if (scale <= 2) expect(expected, 48);
        if (scale > 3) expect(expected, greaterThan(48));
        await _unmount(tester);
      });
    }

    testWidgets('a park off screen keeps its chip off screen, and one far '
        'off is not drawn', (tester) async {
      await pumpParks(tester, [pin('a', longName, 12, -78.4)]);
      // A locate comes in to zoom 12, where a degree of longitude is
      // 256 * 4096 / 360 dp wide.
      const dpPerDeg = 256 * 4096 / 360;
      mapKey.currentState!.showPlace((lat: 37.4, lng: -78.4 + 300 / dpPerDeg));
      await _settle(tester);
      // The point is 120 dp left of the screen: the chip slides only 68 dp,
      // so it is not parked at the 8 dp margin with nothing under it.
      expect(tester.getRect(chip('a')).left, lessThan(0));
      mapKey.currentState!.showPlace((lat: 37.4, lng: -78.4 + 520 / dpPerDeg));
      await _settle(tester);
      // 340 dp off: the chip could not reach the screen, so it is culled.
      expect(chip('a'), findsNothing);
      await _unmount(tester);
    });

    test('a park takes part in grouping within one map of the screen', () {
      const size = Size(360, 640);
      expect(parkPinNearView(const Offset(180, 320), size), isTrue);
      expect(parkPinNearView(const Offset(-360, -640), size), isTrue);
      expect(parkPinNearView(const Offset(720, 1280), size), isTrue);
      expect(parkPinNearView(const Offset(-361, 320), size), isFalse);
      expect(parkPinNearView(const Offset(721, 320), size), isFalse);
      expect(parkPinNearView(const Offset(180, -641), size), isFalse);
      expect(parkPinNearView(const Offset(180, 1281), size), isFalse);
    });

    testWidgets('zoomed in on a catalogue of 2,500 parks, only the parks near '
        'the view are grouped and marked (decisions § 2699)', (tester) async {
      // A degree apart on a 50 x 50 grid: at zoom 12 a degree is ~2,913 dp, so
      // no two chips touch and every park grouped would be a marker of its
      // own. Within a map of the 360 x 640 screen there are at most four
      // columns by four rows of them.
      await pumpParks(tester, [
        for (var i = 0; i < 50; i++)
          for (var j = 0; j < 50; j++)
            pin('g$i-$j', 'Park $i $j', 1, -100.0 + j, lat: 20.0 + i * 0.8),
      ]);
      mapKey.currentState!.showPlace((lat: 40, lng: -75));
      await _settle(tester);
      final layer = tester.widget<MarkerLayer>(
          find.byKey(const ValueKey('parks-map-pins')));
      expect(layer.markers.length, inInclusiveRange(1, 25));
      expect(chip('g25-25'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('parks are grouped where their chips are drawn: two whose '
        'points are a box apart but whose clamped chips would touch share one',
        (tester) async {
      // Framed at 56 dp of padding: a at x 56, c at x 304 and 156 dp lower,
      // b at x 240, 184 dp from a (more than the 176 dp box), but a's chip
      // slides 36 dp in from the edge to centre 92, 148 dp from b's.
      await pumpParks(tester, [
        pin('a', longName, 3, -78.4),
        pin('b', longName, 2, -78.4 + 184 / 248),
        pin('c', 'Umstead', 1, -77.4, lat: 36.9),
      ]);
      expect(chip('a'), findsNothing);
      expect(chip('b'), findsNothing);
      expect(find.byKey(const ValueKey('parks-map-group-a')), findsOneWidget);
      expect(chip('c'), findsOneWidget);
      await _unmount(tester);
    });

    testWidgets('at 2x a crowd near another park and an edge-clamped chip '
        'stay whole, on screen and apart', (tester) async {
      await pumpParks(
        tester,
        [
          pin('a', longName, 4, -78.4),
          pin('b', 'Pocahontas', 3, -78.39),
          pin('d', 'Belle Isle', 2, -77.4, lat: 37.25),
          pin('c', 'Umstead', 1, -77.4, lat: 36.9),
        ],
        textScale: 2,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('parks-map-group-a')), findsOneWidget);
      // c, alone at the bottom right, slides in to 8 dp from the edge.
      expect(tester.getRect(chip('c')).right, closeTo(352, 0.5));
      final rects = [
        for (final e in chips.evaluate()) tester.getRect(find.byWidget(e.widget)),
      ];
      expect(rects.length, greaterThanOrEqualTo(2));
      for (var i = 0; i < rects.length; i++) {
        expect(rects[i].left, greaterThanOrEqualTo(0), reason: '${rects[i]}');
        expect(rects[i].right, lessThanOrEqualTo(360), reason: '${rects[i]}');
        for (var j = i + 1; j < rects.length; j++) {
          expect(
            rects[i].overlaps(rects[j]),
            isFalse,
            reason: '${rects[i]} and ${rects[j]}',
          );
        }
      }
      await _unmount(tester);
    });
  });
  group('ParkCoursesOverviewMap (issue #1601, decisions § 2919)', () {
    final overviewKey = GlobalKey<ParkCoursesOverviewMapState>();

    /// A short course [northKm] north of the first line.
    List<Waypoint> course(double northKm) => [
          for (var i = 0; i <= 4; i++)
            Waypoint(
              lat: _lat + (northKm * 1000 + (i < 2 ? i : 4 - i) * 150) / _mPerDegLat,
              lng: _lng + (i == 1 || i == 2 ? 0.002 : 0),
            ),
        ];

    Future<void> pumpOverview(
      WidgetTester tester, {
      required List<List<Waypoint>> lines,
      int? selected,
      double covered = 0,
      ValueChanged<int>? onSelect,
      bool reduceMotion = true,
    }) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(
              size: const Size(400, 800), disableAnimations: reduceMotion),
          child: Scaffold(
            body: ParkCoursesOverviewMap(
              key: overviewKey,
              lines: lines,
              selected: selected,
              onSelect: onSelect ?? (_) {},
              coveredBottom: () => covered,
            ),
          ),
        ),
      ));
      // The map is ready a frame after its first, and frames the frame after.
      await tester.pump();
      await tester.pump();
      await tester.pump();
    }

    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    /// Where [points] land on the map, with the camera as it stands.
    Iterable<Offset> onScreen(List<Waypoint> points) {
      final camera = overviewKey.currentState!.camera;
      return points.map((w) => camera.latLngToScreenOffset(LatLng(w.lat, w.lng)));
    }

    testWidgets('opens framing every course above what covers its foot',
        (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      await pumpOverview(tester, lines: lines, covered: 300);
      final state = overviewKey.currentState!;
      expect(state.readerMoved, isFalse);
      for (final p in onScreen([...lines[0], ...lines[1]])) {
        expect(p.dx, inInclusiveRange(0, 400));
        // Above the sheet's cover, inside the frame's own padding.
        expect(p.dy, inInclusiveRange(0, 800 - 300 - 20));
      }
      await _unmount(tester);
    });

    testWidgets('a pick frames that course alone, and unpicking frames every '
        'course again', (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      await pumpOverview(tester, lines: lines, covered: 200);
      final state = overviewKey.currentState!;
      final every = state.camera;

      await pumpOverview(tester, lines: lines, selected: 0, covered: 200);
      final picked = state.camera;
      expect(picked.zoom, greaterThan(every.zoom + 0.5));
      for (final p in onScreen(lines[0])) {
        expect(p.dx, inInclusiveRange(0, 400));
        expect(p.dy, inInclusiveRange(0, 600));
      }
      // The other course is out of the frame.
      expect(onScreen(lines[1]).every((p) => p.dy < 0), isTrue);

      await pumpOverview(tester, lines: lines, covered: 200);
      expect(state.camera.zoom, closeTo(every.zoom, 0.01));
      expect(state.camera.center.latitude, closeTo(every.center.latitude, 1e-6));
      await _unmount(tester);
    });

    testWidgets('after a drag, Whole course frames the courses again',
        (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      await pumpOverview(tester, lines: lines, covered: 200);
      final state = overviewKey.currentState!;
      final framed = state.camera;

      await tester.drag(find.byType(FlutterMap), const Offset(120, -90));
      await tester.pump();
      expect(state.readerMoved, isTrue);
      expect(state.camera.center.longitude,
          isNot(closeTo(framed.center.longitude, 1e-5)));

      state.frame();
      await tester.pump();
      expect(state.camera.center.latitude, closeTo(framed.center.latitude, 1e-6));
      expect(state.camera.center.longitude, closeTo(framed.center.longitude, 1e-6));
      expect(state.camera.zoom, closeTo(framed.zoom, 0.01));
      await _unmount(tester);
    });

    testWidgets('a line arriving late frames the map only while the reader '
        'has not moved it', (tester) async {
      phone(tester);
      await pumpOverview(tester, lines: [course(0)], covered: 200);
      final state = overviewKey.currentState!;
      final one = state.camera;
      await pumpOverview(tester, lines: [course(0), course(3)], covered: 200);
      expect(state.camera.zoom, lessThan(one.zoom - 0.5),
          reason: 'untouched, the map frames the course that arrived');

      await pumpOverview(tester, lines: [course(0)], covered: 200);
      await tester.drag(find.byType(FlutterMap), const Offset(80, 60));
      await tester.pump();
      final moved = state.camera;
      await pumpOverview(tester, lines: [course(0), course(3)], covered: 200);
      expect(state.camera.zoom, closeTo(moved.zoom, 1e-9));
      expect(state.camera.center.latitude, closeTo(moved.center.latitude, 1e-9));
      expect(state.camera.center.longitude,
          closeTo(moved.center.longitude, 1e-9),
          reason: 'once moved by hand, late data leaves the camera alone');
      await _unmount(tester);
    });

    testWidgets('the zoom buttons step one level and count as the reader\'s '
        'move; Where I am marks the place and goes there', (tester) async {
      phone(tester);
      await pumpOverview(tester, lines: [course(0)], covered: 200);
      final state = overviewKey.currentState!;
      final framed = state.camera.zoom;
      state.zoomBy(-1);
      await tester.pump();
      expect(state.camera.zoom, closeTo(framed - 1, 1e-9));
      expect(state.readerMoved, isTrue);
      state.zoomBy(1);
      await tester.pump();
      expect(state.camera.zoom, closeTo(framed, 1e-9));

      expect(find.byKey(const ValueKey('park-reader-place')), findsNothing);
      state.showPlace((lat: _lat + 0.02, lng: _lng - 0.02), accuracyM: 30);
      await tester.pump();
      expect(find.byKey(const ValueKey('park-reader-place')), findsOneWidget);
      expect(state.camera.zoom, greaterThanOrEqualTo(15));
      final dot = state.camera.latLngToScreenOffset(LatLng(_lat + 0.02, _lng - 0.02));
      // Centred in the map left above the cover.
      expect(dot.dx, closeTo(200, 1));
      expect(dot.dy, closeTo((800 - 200) / 2, 1));
      await _unmount(tester);
    });

    testWidgets('a tap on a line picks its course', (tester) async {
      phone(tester);
      final lines = [course(0), course(3)];
      int? picked;
      await pumpOverview(
        tester,
        lines: lines,
        covered: 200,
        onSelect: (i) => picked = i,
      );
      final at = overviewKey.currentState!.camera
          .latLngToScreenOffset(LatLng(lines[1][0].lat, lines[1][0].lng));
      // Exactly on the start marker, which lets the tap through to the line.
      await tester.tapAt(at);
      await tester.pump();
      expect(picked, 1);
      await _unmount(tester);
    });
  });
}

double _luminance(Color c) {
  double chan(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * chan(c.r) + 0.7152 * chan(c.g) + 0.0722 * chan(c.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}
