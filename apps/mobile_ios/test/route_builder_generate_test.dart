import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart'
    show FlutterMap, MapCamera, PolylineLayer, TileLayer;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppSearchField, AppTheme;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/route_generate_client.dart';
import '../lib/screens/route_builder_screen.dart';
import '../lib/widgets/top_banner.dart' show kTopBannerMaxDuration;
import 'app_font.dart';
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

/// [RouteGenerateFn] without the allowed streets, which the harness records.
typedef _Answer = Future<RouteGenerateReply> Function({
  required LatLng start,
  required double targetDistanceM,
  LoopPreference? preference,
});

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
  final asks = <({LatLng start, double metres, List<String> streets})>[];
  final dropped = <int>{};

  Future<void> pumpBuilder(
    WidgetTester tester,
    _Answer generate, {
    Future<String> Function(Uri url) osrm = _stubOsrm,
    Future<String> Function(Uri url) elevation = _stubElev,
    ThemeData? theme,
    Locale? locale,
    Future<bool> Function()? routeGenAvailable,
    bool snapAvailable = true,
  }) async {
    asked.clear();
    asks.clear();
    dropped.clear();
    final store = LocalRouteStore();
    await tester.runAsync(() => store.init(
        overrideDirectory: Directory(p.join(tmpDir.path, 'routes'))));
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        locale: locale,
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
            elevationFetcher: elevation,
            snapAvailableOverride: snapAvailable,
            routeGenAvailableFn: routeGenAvailable ?? () async => false,
            routeGenerateFn: ({
              required start,
              required targetDistanceM,
              preference,
              allowedStreets = const [],
              cancelled,
            }) {
              final call = asked.length;
              cancelled?.then((_) => dropped.add(call));
              asked.add(preference);
              asks.add((
                start: start,
                metres: targetDistanceM,
                streets: allowedStreets,
              ));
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

  group('a refusal because the runner is not Pro', () {
    const upsell = 'Loops traced on the real street network are a Pro perk — '
        'this one used the built-in generator.';
    const unused = 'Your street preference could not be used. This loop was '
        'built on your phone without it.';
    final link = find.byKey(const ValueKey('pro-upsell-link'));

    Future<RouteGenerateReply> refuse({
      required LatLng start,
      required double targetDistanceM,
      LoopPreference? preference,
    }) =>
        Future.error(const RouteGenerateProRequired());

    testWidgets('builds the loop on the phone and says so beside a Pro link',
        (tester) async {
      await pumpBuilder(tester, refuse, routeGenAvailable: () async => true);
      await generate(tester, preference: 'quiet');
      await advanceUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the on-device loop and the Pro notice');

      expect(asked, [LoopPreference.quiet]);
      expect(draftPoints(tester), greaterThanOrEqualTo(2));
      expect(find.descendant(of: notice, matching: find.text(upsell)),
          findsOneWidget);
      expect(find.descendant(of: notice, matching: link), findsOneWidget);
      expect(find.descendant(of: notice, matching: find.text('See Pro')),
          findsOneWidget);
      expect(find.text(unused), findsOneWidget);
      expect(find.descendant(of: notice, matching: find.text(unused)),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 20));
    });

    testWidgets('with no preference names Pro and no preference',
        (tester) async {
      await pumpBuilder(tester, refuse, routeGenAvailable: () async => true);
      await generate(tester);
      await advanceUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the on-device loop and the Pro notice');

      expect(find.text(upsell), findsOneWidget);
      expect(link, findsOneWidget);
      expect(find.textContaining('street preference'), findsNothing);
    });

    testWidgets('sells nothing on a deploy that does not advertise the perk',
        (tester) async {
      await pumpBuilder(tester, refuse);
      await generate(tester, preference: 'quiet');
      await advanceUntil(tester, () => find.text(unused).evaluate().isNotEmpty,
          describe: 'the on-device loop and its banner');

      expect(notice, findsNothing);
      expect(link, findsNothing);
      await tester.pump(kTopBannerMaxDuration + const Duration(seconds: 1));
    });

    testWidgets('sells nothing when the perk cannot be read', (tester) async {
      await pumpBuilder(tester, refuse,
          routeGenAvailable: () => Future.error(StateError('manifest')));
      await generate(tester);
      await advanceUntil(tester, () => draft.evaluate().isNotEmpty,
          describe: 'the on-device loop');
      await tester.pump(const Duration(seconds: 20));

      expect(notice, findsNothing);
      expect(link, findsNothing);
    });

    testWidgets('a map tap withdraws the Pro notice', (tester) async {
      await pumpBuilder(tester, refuse, routeGenAvailable: () async => true);
      await generate(tester);
      await advanceUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the Pro notice');

      final map = tester.getRect(find.byType(FlutterMap));
      await tester.tapAt(map.center.translate(-60, 0));
      await tester.pump(kDoubleTapTimeout);
      await advanceUntil(tester, () => notice.evaluate().isEmpty,
          describe: 'the notice withdrawn by the edit');
      await tester.pump(const Duration(seconds: 20));
      expect(notice, findsNothing);
    });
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

  testWidgets('a line never shows the climb of the line before it',
      (tester) async {
    final answers = <Completer<String>>[];
    String climbing(List<num> metres) => jsonEncode({'elevation': metres});
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          const RouteGenerateReply(
        loop: ServedLoop(coordinates: _served, distanceM: 4200),
      ),
      elevation: (_) {
        answers.add(Completer<String>());
        return answers.last.future;
      },
    );
    final climb = find.descendant(
      of: find.byKey(const Key('route-builder-status')),
      matching: find.textContaining('↑'),
    );

    await generate(tester);
    await pumpUntil(tester, () => answers.length == 1, describe: 'first line');
    answers[0].complete(climbing([0, 100, 200, 300, 400]));
    await pumpUntil(tester, () => climb.evaluate().isNotEmpty,
        describe: 'the climb of the first line');

    await generate(tester);
    await pumpUntil(tester, () => answers.length == 2, describe: 'second line');
    await tester.pump();
    expect(climb, findsNothing);

    await generate(tester);
    await pumpUntil(tester, () => answers.length == 3, describe: 'third line');
    answers[2].complete(climbing([5, 5, 5, 5, 5]));
    await tester.pump();
    answers[1].complete(climbing([0, 100, 200, 300, 400]));
    await tester.pump();
    await tester.pump();
    expect(climb, findsNothing);
    await tester.pump(const Duration(seconds: 20));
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
        'late, and Generate waits for the call only until then',
        (tester) async {
      final pending = Completer<RouteGenerateReply>();
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) =>
            pending.future,
      );
      await generate(tester, preference: 'quiet_strict');
      await expectGenerateBlocked(tester);
      expect(asked, hasLength(1));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await placeTwoPins(tester);
      expect(draftPoints(tester), 2);
      expect(pin('Point 2 of 2, finish'), findsOneWidget);
      expect(dropped, {0});

      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Generate loop'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.widgetWithText(FilledButton, 'Generate'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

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
      final held = Completer<void>();
      var holding = true;
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async => served
            ? const RouteGenerateReply(
                strictFallbackReason: StrictFallbackReason.distance)
            : throw const SocketException('offline'),
        osrm: (url) async {
          if (holding && !url.path.contains('/nearest/')) await held.future;
          return _stubOsrm(url);
        },
      );
      await generate(tester, preference: 'quiet_strict');
      await tester.pump();
      expect(asked, hasLength(1));
      expect(draft, findsNothing);

      holding = false;
      await placeTwoPins(tester);
      held.complete();
      var said = false;
      for (var i = 0; i < 100; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        said = said ||
            notice.evaluate().isNotEmpty ||
            find.textContaining('street preference').evaluate().isNotEmpty;
      }

      expect(draftPoints(tester), 2);
      expect(pin('Point 2 of 2, finish'), findsOneWidget);
      expect(said, isFalse, reason: 'the phone\'s loop was never drawn');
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

  testWidgets('a served loop run twice is marked with road snapping off too',
      (tester) async {
    final out = [for (var i = 0; i <= 20; i++) LatLng(51.5 + i * 0.001, -0.1)];
    await pumpBuilder(
      tester,
      ({required start, required targetDistanceM, preference}) async =>
          RouteGenerateReply(
        loop: ServedLoop(
          coordinates: [...out, ...out.reversed.skip(1)],
          distanceM: 4400,
        ),
      ),
      snapAvailable: false,
    );
    await generate(tester);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('builder-overlap-line')), findsOneWidget);
  });

  group('while a loop is on its way', () {
    final cancel = find.byKey(const Key('route-builder-cancel-generating'));
    final stopped = find.text('Stopped, because you changed what you asked '
        'for. Generate again for a new route.');
    const first = RouteGenerateReply(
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
        ],
      ),
    );

    MapCamera camera(WidgetTester tester) =>
        MapCamera.of(tester.element(find.descendant(
            of: find.byType(FlutterMap), matching: find.byType(TileLayer))));

    Future<void> run(WidgetTester tester, [int seconds = 8]) async {
      for (var i = 0; i < seconds * 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    for (final theme in [AppTheme.light, AppTheme.dark]) {
      testWidgets('Cancel reads on its panel in ${theme.brightness.name}',
          (tester) async {
        await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) =>
              Completer<RouteGenerateReply>().future,
          theme: theme,
        );
        await generate(tester);
        await tester.pump();
        final ink = tester
            .renderObject<RenderParagraph>(
                find.descendant(of: cancel, matching: find.byType(RichText)))
            .text
            .style!
            .color!
            .computeLuminance();
        final panel =
            theme.colorScheme.surfaceContainerHighest.computeLuminance();
        final ratio =
            (math.max(ink, panel) + 0.05) / (math.min(ink, panel) + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5));
      });
    }

    for (final onServer in [true, false]) {
      final where = onServer ? 'on the server' : 'on the phone';

      /// Opens the builder so that the first ask is answered with [first] when
      /// [withRoute], and the one after it is held until `land` is called.
      Future<Future<void> Function()> open(
        WidgetTester tester, {
        bool withRoute = false,
      }) async {
        final reply = Completer<RouteGenerateReply>();
        final roads = Completer<void>();
        await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) {
            if (withRoute && asked.length == 1) return Future.value(first);
            return onServer
                ? reply.future
                : Future.error(const SocketException('offline'));
          },
          osrm: (url) async {
            if (!onServer) await roads.future;
            return _stubOsrm(url);
          },
        );
        if (withRoute) {
          await generate(tester, preference: 'quiet_strict');
          await run(tester, 2);
          expect(draftPoints(tester), _served.length);
          expect(notice, findsOneWidget);
        }
        return () async {
          if (onServer) {
            reply.complete(const RouteGenerateReply(
              loop: ServedLoop(coordinates: _shorter, distanceM: 5000),
            ));
          } else {
            roads.complete();
          }
          await run(tester);
        };
      }

      testWidgets(
          'Cancel gives back the whole earlier route, and the late loop built '
          '$where changes nothing', (tester) async {
        final land = await open(tester, withRoute: true);
        final said = find.textContaining('4.20 km ·');
        expect(said, findsOneWidget);
        await generate(tester);
        await tester.pump();
        expect(cancel, findsOneWidget);
        expect(notice, findsNothing);
        expect(draftPoints(tester), _served.length);
        expect(dropped, isNot(contains(1)));

        await tester.tap(cancel);
        await tester.pump();
        expect(dropped, contains(1));
        void expectEarlier() {
          expect(cancel, findsNothing);
          expect(find.byType(CircularProgressIndicator), findsNothing);
          expect(draftPoints(tester), _served.length);
          expect(said, findsOneWidget);
          expect(find.text('High Street: traffic signal'), findsOneWidget);
          expect(stopped, findsNothing);
        }

        expectEarlier();
        await land();
        expectEarlier();
      });

      testWidgets(
          'an open points list follows the loop built $where, so an edit there '
          'changes the loop and not the route before it', (tester) async {
        final land = await open(tester, withRoute: true);
        await generate(tester);
        await tester.pump();
        await tester.tap(find.byTooltip('More'));
        await run(tester, 1);
        await tester.tap(find.text('Route points'));
        await run(tester, 1);
        final sheet = find.byType(WaypointListSheet);
        final old = find.descendant(
            of: sheet, matching: find.text('51.51000, -0.09000'));
        expect(old, findsOneWidget);

        await land();
        expect(cancel, findsNothing);
        expect(sheet, findsOneWidget);
        expect(old, findsNothing);
        final loop = tester
            .widget<PolylineLayer>(draft)
            .polylines
            .last
            .points
            .toList();

        await tester.tap(find.byTooltip('Delete point 2'));
        await run(tester, 1);
        final edited =
            tester.widget<PolylineLayer>(draft).polylines.last.points;
        expect(edited, isNot(contains(const LatLng(51.51, -0.09))));
        expect(edited.every(loop.contains), isTrue);
      });

      testWidgets(
          'another mode stops the loop built $where and says why; the same '
          'mode does not', (tester) async {
        final land = await open(tester);
        await generate(tester);
        await tester.pump();
        await tester.tap(find.text('Trail'));
        await tester.pump();
        expect(cancel, findsOneWidget);

        await tester.tap(find.text('Road'));
        await tester.pump();
        expect(cancel, findsNothing);
        expect(stopped, findsOneWidget);
        expect(dropped, {0});

        await land();
        expect(draft, findsNothing);

        await generate(tester);
        await run(tester);
        expect(draft, findsOneWidget);
      });

      testWidgets(
          'a map the runner moved stays there when the loop built $where '
          'lands', (tester) async {
        final land = await open(tester);
        await generate(tester);
        await tester.pump();
        await tester.drag(find.byType(FlutterMap), const Offset(-120, 40));
        await tester.pump();
        final moved = camera(tester);
        expect(moved.center.longitude, isNot(closeTo(-0.1, 1e-4)));

        await land();
        expect(draft, findsOneWidget);
        expect(camera(tester).center, moved.center);
        expect(camera(tester).zoom, moved.zoom);
      });

      testWidgets(
          'Undo works at once on the earlier route, and the late loop built '
          '$where does not land on it', (tester) async {
        final land = await open(tester, withRoute: true);
        final pins = find.byWidgetPredicate((w) =>
            w is Semantics &&
            (w.properties.label ?? '').startsWith('Point 1 of '));
        final before = tester.widget<Semantics>(pins).properties.label!;
        final count = int.parse(
            RegExp(r'of (\d+)').firstMatch(before)!.group(1)!);
        await generate(tester);
        await tester.pump();
        await tester.tap(find.byTooltip('Undo'));
        await tester.pump();
        expect(cancel, findsNothing);
        await land();
        expect(pin('Point 1 of ${count - 1}, start'), findsOneWidget);
      });
    }

    testWidgets('a loop that finds no road leaves the earlier route and says so',
        (tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            asked.length == 1
                ? first
                : throw const SocketException('offline'),
        osrm: (_) => Future.error(const SocketException('offline')),
      );
      await generate(tester, preference: 'quiet_strict');
      await run(tester, 2);
      await generate(tester);
      await advanceUntil(
        tester,
        () => find
            .textContaining("Couldn't generate a 5.00 km loop here")
            .evaluate()
            .isNotEmpty,
        describe: 'the failure banner',
      );
      expect(cancel, findsNothing);
      expect(draftPoints(tester), _served.length);
      expect(find.text('High Street: traffic signal'), findsOneWidget);
      await tester.pump(kTopBannerMaxDuration);
    });

    final offer = find.byKey(const Key('route-builder-use-shorter-loop'));
    final search = find.byType(AppSearchField);
    final modes = find.byWidgetPredicate(
        (w) => w.runtimeType.toString() == '_ModeToggle');

    /// Nothing over the map stands on anything else or under the bar: the
    /// round buttons, the search field, the mode selector and the notice.
    void expectControlsClear(WidgetTester tester, String when) {
      final bar = tester.getRect(find.byType(AppBar)).bottom;
      final drawn = <String, Rect>{};
      for (final key in const [
        Key('route-builder-draw-toggle'),
        ValueKey('route-builder-locate'),
        ValueKey('route-builder-zoom-in'),
        ValueKey('route-builder-zoom-out'),
      ]) {
        drawn['$key'] = tester.getRect(find.byKey(key));
        expect(find.byKey(key).hitTestable(), findsOneWidget,
            reason: '$when: $key');
      }
      for (final (name, finder) in [
        ('search', search),
        ('modes', modes),
        ('notice', notice),
      ]) {
        if (finder.evaluate().isNotEmpty) drawn[name] = tester.getRect(finder);
      }
      for (final MapEntry(key: name, value: rect) in drawn.entries) {
        expect(rect.top, greaterThanOrEqualTo(bar), reason: '$when: $name');
        for (final other in drawn.entries) {
          if (other.key == name) continue;
          expect(rect.overlaps(other.value), isFalse,
              reason: '$when: $name on ${other.key}');
        }
      }
    }

    for (final (screen, size, inset) in const [
      ('568 x 320 dp', Size(568, 320), FakeViewPadding()),
      (
        '568 x 320 dp with a gesture bar',
        Size(568, 320),
        FakeViewPadding(top: 24, bottom: 24)
      ),
      (
        '568 x 320 dp with a side bar',
        Size(568, 320),
        FakeViewPadding(top: 24, right: 48)
      ),
      (
        '780 x 360 dp',
        Size(780, 360),
        FakeViewPadding(top: 24, bottom: 24)
      ),
    ]) {
      for (final scale in [1.0, 1.5, 2.0]) {
        for (final locale in AppLocalizations.supportedLocales) {
          testWidgets(
              'on $screen at ${scale}x, $locale, a failed loop\'s offer is '
              'whole without scrolling and nothing stands on the notice',
              (tester) async {
            await tester.runAsync(loadAppFont);
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            tester.view.padding = inset;
            tester.view.viewPadding = inset;
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.view.reset);
            addTearDown(
                tester.platformDispatcher.clearTextScaleFactorTestValue);
            final l10n = lookupAppLocalizations(locale);
            await pumpBuilder(
              tester,
              ({required start, required targetDistanceM, preference}) async =>
                  const RouteGenerateReply(
                strictFallbackReason: StrictFallbackReason.distance,
                shorterQuietLoop: ServedLoop(
                    coordinates: _shorter, distanceM: 10500, crossings: []),
              ),
              osrm: (_) => Future.error(const SocketException('offline')),
              theme: AppTheme.light,
              locale: locale,
            );
            await run(tester, 1);
            await tester.tap(find.byTooltip(l10n.commonMore));
            await run(tester, 1);
            await tester.tap(find.text(l10n.routeBuilderGenerateLoop));
            await run(tester, 1);
            final chip =
                find.byKey(const ValueKey('loop-preference-quiet_strict'));
            await tester.ensureVisible(chip);
            await tester.tap(chip);
            await tester.pump();
            await tester.tap(
                find.widgetWithText(FilledButton, l10n.routeBuilderGenerate));
            await advanceUntil(tester, () => offer.evaluate().isNotEmpty,
                describe: 'the shorter loop on offer');
            await run(tester, 2);
            expect(tester.takeException(), isNull);

            expectControlsClear(tester, 'failed');
            final card = tester.getRect(notice).deflate(3);
            final button = tester.getRect(offer);
            expect(card.expandToInclude(button), card);
            expect(button.height, greaterThanOrEqualTo(48));
            for (final at in [
              button.topLeft + const Offset(12, 6),
              button.bottomRight - const Offset(12, 6),
            ]) {
              expect(
                tester.hitTestOnBinding(at).path.map((e) => e.target),
                contains(tester.renderObject(find.descendant(
                    of: offer, matching: find.byType(InkWell)))),
                reason: 'the whole button is in view',
              );
            }
            final label = tester.getRect(
                find.descendant(of: offer, matching: find.byType(Text)));
            expect(card.expandToInclude(label), card);

            final other = find.byKey(const Key('route-builder-try-other-start'));
            await tester.ensureVisible(other);
            await tester.pump();
            await tester.tap(other);
            await run(tester, 1);
            expect(find.byKey(const Key('route-builder-generate-here')),
                findsOneWidget);
            expectControlsClear(tester, 'moving the start');
            final close = find.byTooltip(l10n.commonDismiss);
            if (close.evaluate().isNotEmpty) {
              await tester.tap(close);
              await run(tester, 1);
              expect(notice, findsNothing);
              expect(search, findsOneWidget);
              expect(modes, findsOneWidget);
              expectControlsClear(tester, 'put away');
            }
          });
        }
      }
    }

    for (final size in const [
      Size(320, 568),
      Size(320, 640),
      Size(360, 780),
      Size(568, 320),
      Size(780, 360),
    ]) {
      testWidgets(
          'at 2x text on ${size.width} x ${size.height} dp the round buttons '
          'are clear of the search field, before a loop, with one on its way '
          'and under its notice', (tester) async {
        await tester.runAsync(loadAppFont);
        const inset = FakeViewPadding(top: 24, bottom: 24);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.view.padding = inset;
        tester.view.viewPadding = inset;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final reply = Completer<RouteGenerateReply>();
        await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) =>
              reply.future,
          theme: AppTheme.light,
        );
        await tester.pump();
        void expectClear(String when) => expectControlsClear(tester, when);

        expectClear('before');
        await tester.tap(find.byTooltip('More'));
        await run(tester, 1);
        await tester.tap(find.text('Generate loop'));
        await run(tester, 1);
        final go = find.widgetWithText(FilledButton, 'Generate');
        await tester.ensureVisible(go);
        await tester.tap(go);
        await run(tester, 1);
        expect(cancel, findsOneWidget);
        expectClear('on its way');
        reply.complete(const RouteGenerateReply(
          loop: ServedLoop(coordinates: _served, distanceM: 4200),
          largestLoopM: 9000,
        ));
        await run(tester, 2);
        expect(notice, findsOneWidget);
        expectClear('under its notice');
        final words = tester.getRect(
            find.descendant(of: notice, matching: find.byType(Text)).first);
        final card = tester.getRect(notice);
        expect(words.top, greaterThanOrEqualTo(card.top));
        expect(words.top + 40, lessThanOrEqualTo(card.bottom),
            reason: 'a whole line of the notice shows');
        if (size.width > size.height) {
          final choice = tester.getRect(
              find.byKey(const Key('route-builder-try-longer-loop')));
          expect(card.expandToInclude(choice), card,
              reason: 'the first choice is in view');
          // The shortest of them has no height for the field and the selector
          // until the notice is answered or closed.
          final waits = size.width == 568 ? findsNothing : findsOneWidget;
          expect(search, waits);
          expect(modes, waits);
          await tester.tap(find.byTooltip('Keep this loop'));
          await run(tester, 1);
          expect(notice, findsNothing);
          expect(search, findsOneWidget);
          expect(modes, findsOneWidget);
          expectClear('put away');
        }
      });
    }

    testWidgets(
        'a loop that finds no road keeps the shorter quiet loop the server '
        'offered', (tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            asked.length == 1
                ? first
                : const RouteGenerateReply(
                    strictFallbackReason: StrictFallbackReason.distance,
                    shorterQuietLoop: ServedLoop(
                      coordinates: _shorter,
                      distanceM: 1500,
                      crossings: [],
                    ),
                  ),
        osrm: (_) => Future.error(const SocketException('offline')),
      );
      final failed = find.textContaining("Couldn't generate a 5.00 km loop here");
      final offer = find.byKey(const Key('route-builder-use-shorter-loop'));

      await generate(tester, preference: 'quiet_strict');
      await run(tester, 2);
      final earlier = draftPoints(tester);
      await generate(tester, preference: 'quiet_strict');
      await advanceUntil(tester, () => offer.evaluate().isNotEmpty,
          describe: 'the shorter loop on offer');
      await run(tester, 2);
      expect(failed, findsOneWidget);
      expect(find.text('Use the quiet loop (1.50 km)'), findsOneWidget);
      // None of these is true with no loop drawn.
      expect(find.textContaining('this loop may run along'), findsNothing);
      expect(find.byTooltip('Keep this loop'), findsNothing);
      expect(draftPoints(tester), earlier);

      // Put away, the earlier route has its own notice back.
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(offer, findsNothing);
      expect(draftPoints(tester), earlier);
      expect(find.text('High Street: traffic signal'), findsOneWidget);

      await generate(tester, preference: 'quiet_strict');
      await advanceUntil(tester, () => offer.evaluate().isNotEmpty,
          describe: 'the shorter loop on offer again');
      await run(tester, 2);
      await tester.ensureVisible(offer);
      await tester.tap(offer);
      await run(tester, 2);
      expect(draftPoints(tester), _shorter.length);
      expect(find.text('This loop crosses no busy roads.'), findsOneWidget);
      expect(failed, findsNothing);
    });

    /// A quiet loop on the map, then an ask that finds no road.
    Future<void> failAfterQuietLoop(WidgetTester tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            asked.length == 1
                ? first
                : const RouteGenerateReply(
                    strictFallbackReason: StrictFallbackReason.distance,
                    shorterQuietLoop: ServedLoop(
                      coordinates: _shorter,
                      distanceM: 1500,
                      crossings: [],
                    ),
                  ),
        osrm: (_) => Future.error(const SocketException('offline')),
        theme: AppTheme.light,
      );
      await generate(tester, preference: 'quiet_strict');
      await run(tester, 2);
      expect(find.text('High Street: traffic signal'), findsOneWidget);
      await generate(tester, preference: 'quiet_strict');
      await advanceUntil(tester, () => offer.evaluate().isNotEmpty,
          describe: 'the shorter loop on offer');
      await run(tester, 2);
      final other = find.byKey(const Key('route-builder-try-other-start'));
      await tester.ensureVisible(other);
      await tester.pump();
      await tester.tap(other);
      await run(tester, 1);
      expect(find.textContaining('Move the map until its centre'),
          findsOneWidget);
    }

    testWidgets(
        'closing the ask for another start after a failed loop brings back '
        'the notice of the route on the map', (tester) async {
      await tester.runAsync(loadAppFont);
      const inset = FakeViewPadding(top: 24, bottom: 24);
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = inset;
      tester.view.viewPadding = inset;
      // The one screen where that notice has a close button.
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await failAfterQuietLoop(tester);
      await tester.tap(find.byTooltip('Dismiss'));
      await run(tester, 1);
      expect(find.textContaining('Move the map until its centre'),
          findsNothing);
      expect(find.text('High Street: traffic signal'), findsOneWidget);
      expect(draftPoints(tester), _served.length);
    });

    testWidgets(
        'a second failed loop, from another start, closes to the notice of '
        'the route on the map', (tester) async {
      await failAfterQuietLoop(tester);
      await tester.tap(find.byKey(const Key('route-builder-generate-here')));
      await run(tester, 1);
      await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
      await advanceUntil(tester, () => offer.evaluate().isNotEmpty,
          describe: 'the shorter loop on offer again');
      await run(tester, 2);
      await tester.tap(find.byTooltip('Dismiss'));
      await run(tester, 1);
      expect(find.textContaining('Move the map until its centre'),
          findsNothing);
      expect(find.text('High Street: traffic signal'), findsOneWidget);
    });

    testWidgets('a cancelled ask answering late does not end the next one',
        (tester) async {
      final replies = [
        Completer<RouteGenerateReply>(),
        Completer<RouteGenerateReply>(),
      ];
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) =>
            replies[asked.length - 1].future,
      );
      await generate(tester);
      await tester.tap(cancel);
      await tester.pump();
      await generate(tester);
      replies[0].complete(first);
      await run(tester, 1);
      expect(cancel, findsOneWidget);
      expect(draft, findsNothing);

      replies[1].complete(const RouteGenerateReply(
          loop: ServedLoop(coordinates: _shorter, distanceM: 5000)));
      await run(tester, 2);
      expect(cancel, findsNothing);
      expect(draftPoints(tester), _shorter.length);
    });

    testWidgets(
        'a longer loop on offer keeps its own start after another ask is '
        'cancelled', (tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) =>
            asked.length == 1
                ? Future.value(const RouteGenerateReply(
                    loop: ServedLoop(coordinates: _shorter, distanceM: 1500),
                    largestLoopM: 3000,
                  ))
                : Completer<RouteGenerateReply>().future,
      );
      await generate(tester);
      await run(tester, 2);
      await tester.drag(find.byType(FlutterMap), const Offset(-120, 40));
      await tester.pump();
      await generate(tester);
      await tester.tap(cancel);
      await tester.pump();
      await tester
          .tap(find.byKey(const Key('route-builder-try-longer-loop')));
      await tester.pump();
      expect(asks[1].start, isNot(asks[0].start));
      expect(asks[2].start, asks[0].start);
      expect(asks[2].metres, 3000);
    });

    for (final locale in AppLocalizations.supportedLocales) {
      for (final size in const [
        Size(320, 568),
        Size(568, 320),
        Size(780, 360),
      ]) {
        testWidgets(
            'Cancel is whole and in reach at 2x text, $locale, '
            '${size.width.round()} dp wide', (tester) async {
          await loadAppFont();
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          tester.view.padding = const FakeViewPadding(top: 24, bottom: 24);
          tester.platformDispatcher.textScaleFactorTestValue = 2;
          addTearDown(tester.view.reset);
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final semantics = tester.ensureSemantics();
          final reply = Completer<RouteGenerateReply>();
          await pumpBuilder(
            tester,
            ({required start, required targetDistanceM, preference}) =>
                reply.future,
            theme: AppTheme.light,
            locale: locale,
          );
          final l10n = lookupAppLocalizations(locale);
          final panel = find.byKey(const ValueKey('map-first-panel'));
          final idle = tester.getSize(panel).height;
          await tester.tap(find.byTooltip(l10n.commonMore));
          await run(tester, 1);
          await tester.tap(find.text(l10n.routeBuilderGenerateLoop));
          await run(tester, 1);
          await tester
              .tap(find.widgetWithText(FilledButton, l10n.routeBuilderGenerate));
          await run(tester, 1);

          expect(tester.takeException(), isNull);
          expect(tester.getSize(panel).height, lessThanOrEqualTo(idle));
          final box = tester.getRect(cancel);
          expect(box.height, greaterThanOrEqualTo(48));
          expect((Offset.zero & size).expandToInclude(box), Offset.zero & size);
          expect(
            tester.getSemantics(find.text(l10n.routeBuilderCancelGenerating)),
            isSemantics(
              label: l10n.routeBuilderCancelGenerating,
              isButton: true,
              hasTapAction: true,
            ),
          );
          // The map at 568 x 320 is too short for its buttons at this text
          // size with or without a loop on its way.
          for (final key in [
            if (size.width != 568) ...['locate', 'zoom-in', 'zoom-out'],
          ]) {
            expect(find.byKey(ValueKey('route-builder-$key')).hitTestable(),
                findsOneWidget,
                reason: '$key is covered');
          }
          await tester.tap(cancel);
          await tester.pump();
          expect(cancel, findsNothing);
          expect(dropped, {0});
          semantics.dispose();
        });
      }
    }
  });

  group('a loop that misses the length asked for', () {
    final longer = find.byKey(const Key('route-builder-try-longer-loop'));
    final keep = find.byKey(const Key('route-builder-keep-loop'));
    final other = find.byKey(const Key('route-builder-try-other-start'));

    _Answer answering(RouteGenerateReply reply) =>
        ({required start, required targetDistanceM, preference}) async => reply;

    const short = RouteGenerateReply(
      loop: ServedLoop(coordinates: _served, distanceM: 2600),
      largestLoopM: 3900,
    );

    testWidgets('says so, and the longer loop is asked for from the same start',
        (tester) async {
      await pumpBuilder(tester, answering(short));
      await generate(tester);
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the length notice');
      expect(
        find.text('No 5.00 km loop fits the streets here, so this one is '
            '2.60 km.'),
        findsOneWidget,
      );
      expect(find.text('Try a longer loop (3.90 km)'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));

      await tester.tap(longer);
      await tester.pump();
      expect(asks, hasLength(2));
      expect(asks.last.metres, 3900);
      expect(asks.last.start, asks.first.start);
    });

    testWidgets('keeping it puts the notice away and leaves the loop',
        (tester) async {
      await pumpBuilder(tester, answering(short));
      await generate(tester);
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the length notice');
      await tester.tap(keep);
      await tester.pump();
      expect(notice, findsNothing);
      expect(draftPoints(tester), _served.length);
    });

    testWidgets('a loop of the right length offers nothing', (tester) async {
      await pumpBuilder(
        tester,
        answering(const RouteGenerateReply(
          loop: ServedLoop(coordinates: _served, distanceM: 5100),
          largestLoopM: 6000,
        )),
      );
      await generate(tester);
      await pumpUntil(tester, () => draft.evaluate().isNotEmpty,
          describe: 'the served loop');
      expect(notice, findsNothing);
    });

    testWidgets(
        'another start keeps the loop until the next one, and the dialog '
        'opens on the last ask', (tester) async {
      await pumpBuilder(tester, answering(short));
      await generate(tester, preference: 'scenic');
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the length notice');
      await tester.pump(const Duration(seconds: 2));
      await tester.tap(other);
      await tester.pump();
      expect(find.textContaining('Move the map until its centre'),
          findsOneWidget);
      expect(draftPoints(tester), _served.length);

      final map = tester.getRect(find.byType(FlutterMap));
      await tester.dragFrom(
          map.center.translate(-90, -80), const Offset(80, 60));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.byKey(const Key('route-builder-generate-here')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        tester
            .widget<ChoiceChip>(
                find.byKey(const ValueKey('loop-preference-scenic')))
            .selected,
        isTrue,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
      await tester.pump();
      expect(asks.map((a) => a.metres), [5000, 5000]);
      expect(asked, [LoopPreference.scenic, LoopPreference.scenic]);
      expect(asks.last.start, isNot(asks.first.start));
    });

    testWidgets(
        'an unserved strict ask says why once, offers the quiet loop and no '
        'other length, and keeping the loop keeps the warning', (tester) async {
      await pumpBuilder(
        tester,
        answering(const RouteGenerateReply(
          loop: ServedLoop(coordinates: _served, distanceM: 2600),
          largestLoopM: 3900,
          strictFallbackReason: StrictFallbackReason.distance,
          quietNetworkM: 2100,
          shorterQuietLoop: ServedLoop(
              coordinates: _shorter, distanceM: 1500, crossings: []),
        )),
      );
      await generate(tester, preference: 'quiet_strict');
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the reason');
      expect(find.byKey(const Key('route-builder-use-shorter-loop')),
          findsOneWidget);
      expect(longer, findsNothing);
      expect(find.textContaining('loop fits the streets'), findsNothing);
      expect(find.textContaining('can be reached'), findsNothing);

      await tester.tap(keep);
      await tester.pump();
      expect(find.textContaining('may run along busy roads'), findsOneWidget);
      expect(find.byKey(const Key('route-builder-use-shorter-loop')),
          findsNothing);
      expect(other, findsNothing);
      expect(keep, findsNothing);
    });

    for (final (capped, says) in [
      (false, 'About 2.10 km of quiet streets can be reached from this start.'),
      (
        true,
        'At least 2.10 km of quiet streets can be reached from this start.'
      ),
    ]) {
      testWidgets(
          'with no quiet loop to offer it says how much quiet street there is, '
          'capped: $capped', (tester) async {
        await pumpBuilder(
          tester,
          answering(RouteGenerateReply(
            loop: const ServedLoop(coordinates: _served, distanceM: 5000),
            strictFallbackReason: StrictFallbackReason.distance,
            quietNetworkM: 2100,
            quietNetworkCapped: capped,
          )),
        );
        await generate(tester, preference: 'quiet_strict');
        await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
            describe: 'the reason');
        expect(find.text(says), findsOneWidget);
        expect(other, findsOneWidget);
      });
    }
  });

  group('allowing a busier street', () {
    final field = find.byKey(const Key('route-builder-allow-street'));

    Future<void> openDialog(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Generate loop'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> pick(WidgetTester tester, String preference) async {
      final chip = find.byKey(ValueKey('loop-preference-$preference'));
      await tester.ensureVisible(chip);
      await tester.tap(chip);
      await tester.pump();
    }

    Future<void> send(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    const strictLoop =
        ServedLoop(coordinates: _served, distanceM: 5000, crossings: []);

    testWidgets(
        'shows with quiet streets only, and sends the names added and the one '
        'still being typed', (tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            const RouteGenerateReply(
          preferenceApplied: true,
          loop: strictLoop,
          allowedStreetsUsed: ['Mill Road'],
          allowedStreetsNotFound: ['Hope Street'],
        ),
      );
      await openDialog(tester);
      expect(field, findsNothing);
      await pick(tester, 'quiet_strict');
      await tester.ensureVisible(field);
      await tester.enterText(field, ' Mill Road ');
      await tester.tap(find.byTooltip('Allow'));
      await tester.pump();
      expect(find.text('Mill Road'), findsOneWidget);
      await tester.enterText(field, 'Hope Street');
      await send(tester);
      expect(asks.single.streets, ['Mill Road', 'Hope Street']);
      expect(find.text('Runs along streets you allowed: Mill Road'),
          findsOneWidget);
      expect(find.text('Not found near this start: Hope Street'),
          findsOneWidget);

      // The next dialog opens with them; another preference sends none.
      await openDialog(tester);
      await tester.ensureVisible(find.byTooltip('Stop allowing Mill Road'));
      await tester.tap(find.byTooltip('Stop allowing Mill Road'));
      await tester.pump();
      expect(find.text('Mill Road'), findsNothing);
      await pick(tester, 'quiet');
      expect(field, findsNothing);
      await send(tester);
      expect(asks.last.streets, isEmpty);
    });

    testWidgets('takes three at most', (tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            const RouteGenerateReply(preferenceApplied: true, loop: strictLoop),
      );
      await openDialog(tester);
      await pick(tester, 'quiet_strict');
      for (final name in ['A Road', 'B Road', 'C Road']) {
        await tester.ensureVisible(field);
        await tester.enterText(field, name);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pump();
      }
      expect(field, findsNothing);
      await send(tester);
      expect(asks.single.streets, ['A Road', 'B Road', 'C Road']);
      // The reply names no list at all: an older server.
      expect(
        find.text('The streets you allowed could not be taken into account.'),
        findsOneWidget,
      );
    });

    testWidgets('a loop that needed none of them says so', (tester) async {
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            const RouteGenerateReply(
          preferenceApplied: true,
          loop: strictLoop,
          allowedStreetsUsed: [],
          allowedStreetsNotFound: [],
        ),
      );
      await openDialog(tester);
      await pick(tester, 'quiet_strict');
      await tester.enterText(field, 'Mill Road');
      await send(tester);
      expect(find.text('This loop did not need the streets you allowed.'),
          findsOneWidget);
    });
  });

  group('busy-road crossings on the map', () {
    final layer = find.byKey(const ValueKey('builder-crossings'));
    const crossed = RouteGenerateReply(
      preferenceApplied: true,
      loop: ServedLoop(
        coordinates: _served,
        distanceM: 5000,
        deadEnds: 2,
        runTwiceM: 640,
        crossings: [
          LoopCrossing(
            point: LatLng(51.505, -0.09),
            roadName: 'High Street',
            control: CrossingControl.signal,
          ),
        ],
      ),
    );

    testWidgets('carry the same words as the list, and a row shows its own',
        (tester) async {
      await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) async =>
              crossed);
      await generate(tester, preference: 'quiet_strict');
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the crossings notice');
      await tester.pump(const Duration(seconds: 2));
      const line = 'High Street: traffic signal';
      final badge = find.descendant(
          of: layer, matching: find.byIcon(Icons.traffic));
      expect(badge, findsOneWidget);
      expect(find.text(line), findsOneWidget);
      expect(
        find.text('This loop runs to the end of 2 dead-end streets and back.'),
        findsOneWidget,
      );
      expect(find.text('You run 640 m of street twice.').evaluate().length +
          find.text('You run 0.64 km of street twice.').evaluate().length, 1);

      final before = MapCamera.of(tester.element(draft)).zoom;
      await tester.tap(find.text(line));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(MapCamera.of(tester.element(draft)).zoom, greaterThan(before));
      expect(tester.takeException(), isNull);
      expect(badge, findsOneWidget);

      await tester.tap(badge);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(line), findsNWidgets(2));
      expect(notice, findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('go with the notice when the runner edits the loop',
        (tester) async {
      await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) async =>
              crossed);
      await generate(tester, preference: 'quiet_strict');
      await pumpUntil(tester, () => layer.evaluate().isNotEmpty,
          describe: 'the crossing markers');
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump();
      await advanceUntil(tester, () => layer.evaluate().isEmpty,
          describe: 'the markers withdrawn');
      await tester.pump(const Duration(seconds: 20));
    });
  });

  for (final locale in AppLocalizations.supportedLocales) {
    for (final scale in [1.5, 2.0]) {
      testWidgets(
          'the choices and the street field fit a 320 dp phone in $locale at '
          '${scale}x text', (tester) async {
        await loadAppFont();
        tester.view.physicalSize = const Size(640, 1136);
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final l10n = lookupAppLocalizations(locale);
        await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) async =>
              const RouteGenerateReply(
            loop: ServedLoop(coordinates: _served, distanceM: 2600),
            strictFallbackReason: StrictFallbackReason.crossingCap,
            largestLoopM: 13900,
            quietNetworkM: 12100,
            allowedStreetsNotFound: ['Old Kent Road'],
          ),
          theme: AppTheme.light,
          locale: locale,
        );
        await tester.tap(find.byTooltip(l10n.commonMore));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text(l10n.routeBuilderGenerateLoop));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final chip =
            find.byKey(const ValueKey('loop-preference-quiet_strict'));
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pump();
        final field = find.byKey(const Key('route-builder-allow-street'));
        await tester.ensureVisible(field);
        await tester.enterText(field, 'Old Kent Road');
        await tester.tap(find.byTooltip(l10n.routeBuilderAllowStreetAdd));
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester
            .tap(find.widgetWithText(FilledButton, l10n.routeBuilderGenerate));
        await tester.pump();
        await tester.pump(const Duration(seconds: 2));
        expect(notice, findsOneWidget);
        expect(tester.takeException(), isNull);

        // The last of the heights the page measures itself by.
        await tester.pump();
        await tester.pump();
        final card = tester.getRect(notice);
        final longer = find.byKey(const Key('route-builder-try-longer-loop'));
        expect(tester.getRect(longer).top, lessThan(card.bottom - 24));
        // The choices need the height the mode selector stands in at 2x text.
        final modes = find.text(l10n.routeBuilderModeTrail);
        expect(modes, scale == 2 ? findsNothing : findsOneWidget);
        final other = find.byKey(const Key('route-builder-try-other-start'));
        await tester.ensureVisible(other);
        await tester.pump();
        await tester.tap(other);
        await tester.pump();
        expect(find.text(l10n.routeBuilderLoopMoveMap), findsOneWidget);
        expect(modes, findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }

  for (final locale in AppLocalizations.supportedLocales) {
    for (final width in [320.0, 360.0]) {
      testWidgets(
          'every loop choice shows its whole name while selected, in $locale '
          'on a $width dp phone at 2x text', (tester) async {
        await loadAppFont();
        tester.view.physicalSize = Size(width * 2, 1560);
        tester.view.devicePixelRatio = 2;
        tester.platformDispatcher.textScaleFactorTestValue = 2;
        addTearDown(tester.view.reset);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final l10n = lookupAppLocalizations(locale);
        await pumpBuilder(
          tester,
          ({required start, required targetDistanceM, preference}) =>
              throw StateError('not asked'),
          theme: AppTheme.light,
          locale: locale,
        );
        await tester.tap(find.byTooltip(l10n.commonMore));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text(l10n.routeBuilderGenerateLoop));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        for (final wire in [
          for (final p in LoopPreference.values) p.wire,
          'none',
        ]) {
          final chip = find.byKey(ValueKey('loop-preference-$wire'));
          await tester.ensureVisible(chip);
          await tester.tap(chip);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
          final name = tester.renderObject<RenderParagraph>(find.descendant(
            of: find.descendant(of: chip, matching: find.byType(Text)),
            matching: find.byType(RichText),
          ));
          final whole = TextPainter(
            text: name.text,
            textDirection: name.textDirection,
            textScaler: name.textScaler,
            locale: name.locale,
          )..layout(maxWidth: name.size.width);
          expect(name.didExceedMaxLines, isFalse, reason: wire);
          expect(name.size.height, greaterThanOrEqualTo(whole.height - 0.5),
              reason: '$wire is cut off');
          whole.dispose();
          expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  group('the camera frames a generated loop', () {
    void phone(WidgetTester tester, double textScale) {
      tester.view.physicalSize = const Size(720, 1560);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    MapCamera camera(WidgetTester tester) =>
        MapCamera.of(tester.element(draft));

    /// Every point of the drawn loop, its start pin's whole disc included,
    /// stands between the search field and [below], clear of the buttons.
    void expectLoopClear(WidgetTester tester, Finder below) {
      final origin = tester.getTopLeft(find.byType(FlutterMap));
      final cam = camera(tester);
      final points = [
        for (final p
            in tester.widget<PolylineLayer>(draft).polylines.last.points)
          origin + cam.latLngToScreenOffset(p),
      ];
      final top = tester.getRect(find.byType(TextField)).bottom;
      final foot = tester.getRect(below).top;
      final side = tester
          .getRect(find.byKey(const ValueKey('route-builder-zoom-in')))
          .left;
      for (final at in points) {
        expect(at.dy - 18, greaterThanOrEqualTo(top), reason: '$at, field');
        expect(at.dy + 18, lessThanOrEqualTo(foot), reason: '$at, foot');
        expect(at.dx - 18, greaterThanOrEqualTo(origin.dx), reason: '$at');
        expect(at.dx + 18, lessThanOrEqualTo(side), reason: '$at, buttons');
      }
    }

    Future<RouteGenerateReply> crossed({
      required LatLng start,
      required double targetDistanceM,
      LoopPreference? preference,
    }) async =>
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
        );

    for (final scale in [1.0, 1.5]) {
      testWidgets('above the crossings card at ${scale}x text', (tester) async {
        await loadAppFont();
        phone(tester, scale);
        await pumpBuilder(tester, crossed, theme: AppTheme.light);
        await generate(tester, preference: 'quiet_strict');
        await settle(tester);
        expect(notice, findsOneWidget);
        expectLoopClear(tester, notice);
      });

      testWidgets(
          'above the reason card, and again when the shorter loop is taken, '
          'at ${scale}x text', (tester) async {
        await loadAppFont();
        phone(tester, scale);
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
          theme: AppTheme.light,
        );
        await generate(tester, preference: 'quiet_strict');
        await settle(tester);
        expectLoopClear(tester, notice);
        final wide = camera(tester).zoom;

        await tester
            .tap(find.byKey(const Key('route-builder-use-shorter-loop')));
        await settle(tester);
        expect(draftPoints(tester), _shorter.length);
        expectLoopClear(tester, notice);
        expect(camera(tester).zoom, greaterThan(wide));
      });
    }

    testWidgets('clear of a side bar the map runs under', (tester) async {
      phone(tester, 1);
      tester.view.padding = const FakeViewPadding(left: 96);
      tester.view.viewPadding = const FakeViewPadding(left: 96);
      await pumpBuilder(tester, crossed, theme: AppTheme.light);
      await generate(tester, preference: 'quiet_strict');
      await settle(tester);
      expectLoopClear(tester, notice);
      final left = [
        for (final p
            in tester.widget<PolylineLayer>(draft).polylines.last.points)
          camera(tester).latLngToScreenOffset(p).dx,
      ].reduce((a, b) => a < b ? a : b);
      expect(left - 18, greaterThanOrEqualTo(48));
    });

    testWidgets('built on the phone, with no card', (tester) async {
      phone(tester, 1);
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) =>
            throw StateError('not_authenticated'),
      );
      final before = MapCamera.of(tester.element(find.byType(TileLayer)));
      await generate(tester);
      await advanceUntil(tester, () => draft.evaluate().isNotEmpty,
          describe: 'the on-device loop');
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(notice, findsNothing);
      expectLoopClear(tester, find.text('Trail'));
      expect(camera(tester).center, isNot(before.center));
    });

    testWidgets('until the runner moves the map: a zoom is kept when the '
        'text grows', (tester) async {
      await loadAppFont();
      phone(tester, 1);
      await pumpBuilder(tester, crossed, theme: AppTheme.light);
      await generate(tester, preference: 'quiet_strict');
      await settle(tester);
      final framed = camera(tester);

      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      await settle(tester);
      final again = camera(tester);
      expect(again.center, isNot(framed.center));
      expectLoopClear(tester, notice);

      await tester.tap(find.byKey(const ValueKey('route-builder-zoom-in')));
      await settle(tester);
      final own = camera(tester);
      expect(own.zoom, greaterThan(again.zoom));
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await settle(tester);
      expect(camera(tester).zoom, own.zoom);
      expect(camera(tester).center, own.center);
    });

    testWidgets('a drag while the camera is still easing stops it',
        (tester) async {
      phone(tester, 1);
      await pumpBuilder(tester, crossed, theme: AppTheme.light);
      await generate(tester, preference: 'quiet_strict');
      await pumpUntil(tester, () => notice.evaluate().isNotEmpty,
          describe: 'the crossings notice');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.dragFrom(const Offset(120, 300), const Offset(60, 0));
      await tester.pump();
      final own = camera(tester);
      await settle(tester);
      expect(camera(tester).zoom, own.zoom);
      expect(camera(tester).center, own.center);
    });

    testWidgets('an undo leaves the camera alone', (tester) async {
      phone(tester, 1);
      await pumpBuilder(tester, crossed, theme: AppTheme.light);
      await generate(tester, preference: 'quiet_strict');
      await settle(tester);
      final framed = camera(tester);
      await tester.tap(find.byTooltip('Undo'));
      await tester.pump(const Duration(seconds: 1));
      await advanceUntil(tester, () => notice.evaluate().isEmpty,
          describe: 'the notice withdrawn by the undo');
      await tester.pump(const Duration(seconds: 20));
      await settle(tester);
      expect(camera(tester).zoom, framed.zoom);
      expect(camera(tester).center, framed.center);
    });
  
    testWidgets('and a list too long for the map scrolls inside its card',
        (tester) async {
      phone(tester, 1.5);
      await pumpBuilder(
        tester,
        ({required start, required targetDistanceM, preference}) async =>
            RouteGenerateReply(
          preferenceApplied: true,
          loop: ServedLoop(
            coordinates: _served,
            distanceM: 4200,
            crossings: [
              for (var i = 1; i <= 20; i++)
                LoopCrossing(
                  point: const LatLng(51.50, -0.09),
                  roadName: 'Road $i',
                  control: CrossingControl.noneMapped,
                ),
            ],
          ),
        ),
        theme: AppTheme.light,
      );
      await generate(tester, preference: 'quiet_strict');
      await settle(tester);
      expectLoopClear(tester, notice);
      final last = find.textContaining('Road 20:');
      await tester.scrollUntilVisible(last, 200,
          scrollable: find
              .descendant(
                  of: notice, matching: find.byType(Scrollable))
              .first);
      expect(tester.getRect(last).bottom,
          lessThanOrEqualTo(tester.getRect(notice).bottom));
    });
  });
}
