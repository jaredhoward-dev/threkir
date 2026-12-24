import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap, PolylineLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/route_generate_client.dart';
import '../lib/screens/route_builder_screen.dart';
import '../lib/widgets/top_banner.dart' show kTopBannerMaxDuration;
import 'pump_until.dart';
import 'supabase_test_init.dart';

class _FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final Directory _tmp;
  _FakePathProvider(this._tmp);
  @override
  Future<String?> getApplicationDocumentsPath() async => _tmp.path;
  @override
  Future<String?> getApplicationSupportPath() async => _tmp.path;
  @override
  Future<String?> getTemporaryPath() async => _tmp.path;
}

Future<String> _stubOsrm(Uri url) async {
  final last = url.path.split('/').last;
  if (url.path.contains('/nearest/')) {
    final c = last.split(',');
    return jsonEncode({
      'code': 'Ok',
      'waypoints': [
        {
          'location': [double.parse(c[0]), double.parse(c[1])],
        },
      ],
    });
  }
  final pairs = last.split(';');
  return jsonEncode({
    'code': 'Ok',
    'routes': [
      {
        'distance': (pairs.length - 1) * 100.0,
        'geometry': {
          'coordinates': [
            for (final pair in pairs)
              [
                double.parse(pair.split(',')[0]),
                double.parse(pair.split(',')[1]),
              ],
          ],
        },
      },
    ],
  });
}

Future<String> _stubElev(Uri url) async {
  final lats = (url.queryParameters['latitude'] ?? '').split(',');
  return jsonEncode({
    'elevation': [for (final _ in lats) 400.0],
  });
}

const _served = [
  LatLng(51.50, -0.10),
  LatLng(51.50, -0.09),
  LatLng(51.51, -0.09),
  LatLng(51.51, -0.10),
  LatLng(51.50, -0.10),
];

const _shorter = [
  LatLng(51.500, -0.100),
  LatLng(51.500, -0.095),
  LatLng(51.505, -0.095),
  LatLng(51.500, -0.100),
];

void main() {
  late Directory tmpDir;

  setUpAll(() async {
    dotenv.loadFromString(isOptional: true);
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('rb_generate_test_');
    PathProviderPlatform.instance = _FakePathProvider(tmpDir);
  });

  tearDown(() {
    try {
      tmpDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  final asked = <LoopPreference?>[];

  Future<void> pumpBuilder(
    WidgetTester tester,
    RouteGenerateFn generate, {
    Future<String> Function(Uri url) osrm = _stubOsrm,
  }) async {
    asked.clear();
    final store = LocalRouteStore();
    await tester.runAsync(() => store.init(
        overrideDirectory: Directory(p.join(tmpDir.path, 'routes'))));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SizedBox(
          width: 400,
          height: 800,
          child: RouteBuilderScreen(
            apiClient: ApiClient(),
            routeStore: store,
            initialCenter: const LatLng(51.5, -0.1),
            osrmFetcher: osrm,
            elevationFetcher: _stubElev,
            snapAvailableOverride: true,
            routeGenerateFn: ({
              required start,
              required targetDistanceM,
              preference,
            }) {
              asked.add(preference);
              return generate(
                start: start,
                targetDistanceM: targetDistanceM,
                preference: preference,
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(Duration.zero);
  }

  Future<void> generate(WidgetTester tester, {String? preference}) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Generate loop'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    if (preference != null) {
      final chip = find.byKey(ValueKey('loop-preference-$preference'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pump();
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
    await tester.pump();
  }

  // The on-device loop waits on OSRM's own timers between batches, so the
  // fake clock has to move; `pumpUntil` deliberately never moves it.
  Future<void> advanceUntil(
    WidgetTester tester,
    bool Function() condition, {
    required String describe,
  }) async {
    for (var i = 0; i < 400 && !condition(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(condition(), isTrue, reason: 'never reached: $describe');
  }

  final draft = find.byKey(const ValueKey('builder-draft-line'));
  final notice = find.byKey(const Key('route-builder-loop-notice'));

  int draftPoints(WidgetTester tester) =>
      tester.widget<PolylineLayer>(draft).polylines.last.points.length;

  testWidgets('a quiet-streets loop from the server lists its crossings',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        preferenceApplied: true,
        loop: ServedLoop(
          coordinates: _served,
          distanceM: 4200,
          crossings: [
            LoopCrossing(
              point: LatLng(51.50, -0.09),
              roadName: 'High Street',
              control: CrossingControl.signal,
            ),
            LoopCrossing(
              point: LatLng(51.51, -0.09),
              control: CrossingControl.noneMapped,
            ),
          ],
        ),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the crossings notice');

    expect(asked, [LoopPreference.quietStrict]);
    expect(draftPoints(tester), _served.length);
    expect(find.text('This loop crosses 2 busy roads.'), findsOneWidget);
    expect(find.text('High Street: traffic signal'), findsOneWidget);
    expect(
      find.text('Unnamed road: no signal, stop sign or marked crossing on the map'),
      findsOneWidget,
    );
  });

  testWidgets(
      'an unserved quiet-streets ask says which rule gave way and offers the '
      'shorter loop', (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        loop: ServedLoop(coordinates: _served, distanceM: 4200),
        strictFallbackReason: StrictFallbackReason.distance,
        shorterQuietLoop: ServedLoop(
          coordinates: _shorter,
          distanceM: 1500,
          crossings: [],
        ),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the relaxed-rule notice');

    expect(
      find.text('No quiet loop from here is close to that distance, so this '
          'loop may run along busy roads.'),
      findsOneWidget,
    );
    expect(find.textContaining('busy roads.'), findsOneWidget);
    expect(draftPoints(tester), _served.length);

    await tester.tap(find.byKey(const Key('route-builder-use-shorter-loop')));
    await tester.pump();
    expect(draftPoints(tester), _shorter.length);
    expect(find.text('This loop crosses no busy roads.'), findsOneWidget);
    expect(find.byKey(const Key('route-builder-use-shorter-loop')), findsNothing);
  });

  testWidgets(
      'a failed server call still builds a loop on the phone and says the '
      'preference was not used', (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) =>
          Future.error(const SocketException('offline')),
    );
    await generate(tester, preference: 'scenic');
    const banner = 'Your street preference could not be used. This loop was '
        'built on your phone without it.';
    await advanceUntil(tester, () => find.text(banner).evaluate().isNotEmpty,
        describe: 'the on-device loop and its banner');

    expect(asked, [LoopPreference.scenic]);
    expect(draftPoints(tester), greaterThanOrEqualTo(2));
    expect(notice, findsNothing);
    await tester.pump(kTopBannerMaxDuration + const Duration(seconds: 1));
  });

  testWidgets('with no preference a failed server call falls back silently',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) =>
          throw StateError('not_authenticated'),
    );
    await generate(tester);
    await advanceUntil(tester, () => draft.evaluate().isNotEmpty,
        describe: 'the on-device loop');
    await tester.pump(const Duration(seconds: 20));

    expect(asked, [null]);
    expect(notice, findsNothing);
    expect(find.textContaining('street preference'), findsNothing);
  });

  const padded = 'This loop runs out and back along dead-end streets to make '
      'up the distance.';
  const shorterPadded = 'The shorter loop runs out and back along dead-end '
      'streets to make up its distance.';

  testWidgets('a padded quiet-streets loop says it runs out and back',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        preferenceApplied: true,
        loop: ServedLoop(
          coordinates: _served,
          distanceM: 4200,
          crossings: [],
          padded: true,
        ),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the padded notice');
    expect(find.text(padded), findsOneWidget);
    expect(find.text(shorterPadded), findsNothing);
  });

  testWidgets('a padded shorter loop says so on offer and once it is used',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        loop: ServedLoop(coordinates: _served, distanceM: 4200),
        strictFallbackReason: StrictFallbackReason.distance,
        shorterQuietLoop: ServedLoop(
          coordinates: _shorter,
          distanceM: 1500,
          crossings: [],
          padded: true,
        ),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the offer notice');
    expect(find.text(shorterPadded), findsOneWidget);
    expect(find.text(padded), findsNothing);

    await tester.tap(find.byKey(const Key('route-builder-use-shorter-loop')));
    await tester.pump();
    expect(find.text(padded), findsOneWidget);
    expect(find.text(shorterPadded), findsNothing);
  });

  testWidgets(
      'a strict ask the server had no loop for keeps the phone\'s loop beside '
      'the reason and the shorter loop', (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        strictFallbackReason: StrictFallbackReason.crossingCap,
        shorterQuietLoop: ServedLoop(
          coordinates: _shorter,
          distanceM: 1500,
          crossings: [],
        ),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await advanceUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the reason beside the on-device loop');

    expect(find.textContaining('crosses too many busy roads'), findsOneWidget);
    expect(find.textContaining('This loop crosses'), findsNothing);
    expect(find.textContaining('street preference'), findsNothing);
    expect(draftPoints(tester), greaterThanOrEqualTo(2));
    expect(draftPoints(tester), isNot(_shorter.length));

    await tester.tap(find.byKey(const Key('route-builder-use-shorter-loop')));
    await tester.pump();
    expect(draftPoints(tester), _shorter.length);
    expect(find.text('This loop crosses no busy roads.'), findsOneWidget);
  });

  testWidgets('a map tap withdraws the crossings notice', (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        preferenceApplied: true,
        loop: ServedLoop(coordinates: _served, distanceM: 4200, crossings: []),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the crossings notice');

    final map = tester.getRect(find.byType(FlutterMap));
    await tester.tapAt(map.center.translate(-60, 0));
    await tester.pump(kDoubleTapTimeout);
    await advanceUntil(tester, () => notice.evaluate().isEmpty,
        describe: 'the notice withdrawn by the edit');
    await tester.pump(const Duration(seconds: 20));
    expect(notice, findsNothing);
  });

  testWidgets('a quiet-streets loop with unread crossings says they are unknown',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        preferenceApplied: true,
        loop: ServedLoop(coordinates: _served, distanceM: 4200),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the unknown-crossings notice');
    expect(find.text(AppLocalizations.of(tester.element(notice))
        .routeBuilderLoopCrossingsUnknown), findsOneWidget);
    expect(find.text('This loop crosses no busy roads.'), findsNothing);
  });

  testWidgets('a served loop that missed a soft preference says so',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        loop: ServedLoop(coordinates: _served, distanceM: 4200),
      ),
    );
    await generate(tester, preference: 'scenic');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the preference-not-followed notice');
    expect(draftPoints(tester), _served.length);
    expect(find.text(AppLocalizations.of(tester.element(notice))
        .routeBuilderLoopPreferenceNotFollowed), findsOneWidget);
    expect(find.textContaining('This loop crosses'), findsNothing);
  });

  Future<void> placeTwoPins(WidgetTester tester) async {
    final map = tester.getRect(find.byType(FlutterMap));
    for (final dx in [-60.0, 60.0]) {
      await tester.tapAt(map.center.translate(dx, 0));
      await tester.pump(kDoubleTapTimeout);
    }
    await pumpUntil(tester, () => draft.evaluate().isNotEmpty,
        describe: 'the route through the two tapped pins');
  }

  Finder pin(String label) => find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.label == label);

  Future<void> expectGenerateBlocked(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Generate loop'), warnIfMissed: false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.widgetWithText(FilledButton, 'Generate'), findsNothing);
  }

  for (final late in ['a loop', 'a failure']) {
    testWidgets(
        'pins placed while the server call is pending survive $late arriving '
        'late, and Generate cannot start twice', (tester) async {
      final pending = Completer<RouteGenerateReply>();
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) =>
            pending.future,
      );
      await generate(tester, preference: 'quiet_strict');
      expect(asked, hasLength(1));

      await placeTwoPins(tester);
      expect(draftPoints(tester), 2);
      expect(pin('Point 2 of 2, finish'), findsOneWidget);

      await expectGenerateBlocked(tester);
      expect(asked, hasLength(1));

      if (late == 'a loop') {
        pending.complete(const RouteGenerateReply(
          preferenceApplied: true,
          loop: ServedLoop(coordinates: _served, distanceM: 4200, crossings: []),
        ));
      } else {
        pending.completeError(const SocketException('offline'));
      }
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));

      expect(draftPoints(tester), 2);
      expect(pin('Point 2 of 2, finish'), findsOneWidget);
      expect(notice, findsNothing);
      expect(find.textContaining('street preference'), findsNothing);
    });
  }

  for (final served in [true, false]) {
    testWidgets(
        'pins placed while the phone builds its own loop are kept, '
        '${served ? 'after a strict refusal' : 'after a failed call'}',
        (tester) async {
      final routes = Completer<void>();
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async => served
            ? const RouteGenerateReply(
                strictFallbackReason: StrictFallbackReason.distance)
            : throw const SocketException('offline'),
        osrm: (url) async {
          if (!url.path.contains('/nearest/')) await routes.future;
          return _stubOsrm(url);
        },
      );
      await generate(tester, preference: 'quiet_strict');
      await tester.pump();
      expect(asked, hasLength(1));
      expect(draft, findsNothing);

      final map = tester.getRect(find.byType(FlutterMap));
      await tester.tapAt(map.center.translate(-60, 0));
      await tester.pump(kDoubleTapTimeout);
      await pumpUntil(
          tester, () => pin('Point 1 of 1, start').evaluate().isNotEmpty,
          describe: 'the tapped pin');
      routes.complete();
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(pin('Point 1 of 1, start'), findsOneWidget);
      expect(draft, findsNothing);
      expect(notice, findsNothing);
      expect(find.textContaining('street preference'), findsNothing);
    });
  }

  testWidgets('the crossings notice goes when Undo leaves one pin',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        preferenceApplied: true,
        loop: ServedLoop(
          coordinates: [
            LatLng(51.50, -0.10),
            LatLng(51.50, -0.09),
            LatLng(51.50, -0.10),
          ],
          distanceM: 1400,
          crossings: [],
        ),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the crossings notice');
    expect(pin('Point 2 of 2, finish'), findsOneWidget);

    await tester.tap(find.byTooltip('Undo'));
    await tester.pump();
    expect(draft, findsNothing);
    expect(notice, findsNothing);
  });

  testWidgets('the crossings notice goes when a drawing replaces the loop',
      (tester) async {
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        preferenceApplied: true,
        loop: ServedLoop(coordinates: _served, distanceM: 4200, crossings: []),
      ),
    );
    await generate(tester, preference: 'quiet_strict');
    await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
        describe: 'the crossings notice');

    await tester.tap(find.byKey(const Key('route-builder-draw-toggle')));
    await tester.pump();
    final c =
        tester.getCenter(find.byKey(const Key('route-builder-draw-surface')));
    const h = 75.0;
    final corners = [
      c + const Offset(-h, -h),
      c + const Offset(h, -h),
      c + const Offset(h, h),
      c + const Offset(-h, h),
      c + const Offset(-h, -h),
    ];
    final g = await tester.startGesture(corners.first);
    for (var k = 0; k < corners.length - 1; k++) {
      for (var i = 1; i <= 10; i++) {
        await g.moveTo(Offset.lerp(corners[k], corners[k + 1], i / 10)!);
      }
    }
    await g.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));

    expect(find.textContaining('Matches your drawing'), findsOneWidget);
    expect(notice, findsNothing);
  });
}
