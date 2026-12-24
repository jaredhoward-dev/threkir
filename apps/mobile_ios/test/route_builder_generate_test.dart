import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart' show PolylineLayer;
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

  Future<void> pumpBuilder(WidgetTester tester, RouteGenerateFn generate) async {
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
            osrmFetcher: _stubOsrm,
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
      find.text('Unnamed road: no signal or crossing on the map'),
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
}
