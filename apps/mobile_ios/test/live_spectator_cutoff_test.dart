import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' hide Route;
import 'package:core_models/core_models.dart' as cm show Route;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/live_spectator_screen.dart';
import '../lib/widgets/capture_png.dart';
import 'pump_until.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';

/// Drives the predictive next-cutoff card on `live_spectator_screen.dart`.
/// The fake api returns a live (non-terminal) run linked to a public route
/// carrying one cutoff marker, plus a backlog of pings, so the card's two
/// states can be asserted without a backend: a fresh runner shows the
/// coloured margin chip; a stale fixture suppresses the verdict.
class _FakeApi extends ApiClient {
  final RunRow? run;
  final List<Map<String, dynamic>> pings;
  final cm.Route? route;
  final List<RouteMarkerRow> markers;
  final bool failMarkers;

  /// What the runner sends after the viewer opened the screen, one batch per
  /// catch-up read.
  final List<List<Map<String, dynamic>>> later;
  _FakeApi({
    this.run,
    this.pings = const [],
    this.route,
    this.markers = const [],
    this.failMarkers = false,
    List<List<Map<String, dynamic>>>? later,
  }) : later = later ?? [];

  @override
  Future<RunRow?> fetchPublicRunById(String runId) async => run;

  @override
  Future<List<Map<String, dynamic>>> fetchLiveRunPings(String runId,
      {String? since}) async {
    if (since == null) return pings;
    return later.isEmpty ? const [] : later.removeAt(0);
  }

  @override
  Future<({cm.Route? route, String? ownerId})> fetchRouteById(
    String routeId,
  ) async => (route: route, ownerId: route?.userId);

  @override
  Future<List<RouteMarkerRow>> fetchRouteMarkers(String routeId) async {
    if (failMarkers) throw Exception('502 upstream');
    return markers;
  }
}

/// A live, never-finished run linked to [routeId] (started 5 min ago, no
/// saved duration) so the screen takes the predictive path, not a terminal
/// freeze.
RunRow _liveRun(String routeId) => RunRow(safetyAudience: false, 
  id: 'r1',
  userId: 'u1',
  startedAt: DateTime.now().toUtc().subtract(const Duration(minutes: 5)),
  durationS: 0,
  distanceM: 2000,
  source: 'app',
  activityType: 'run',
  isDnf: false,
  followersOnly: false,
  routeId: routeId,
);

/// A ~6.6 km west→east line at the equator. 0.06° of longitude ≈ 6677 m, so
/// a position fix near 0.018° lng projects to ~2000 m along the route.
cm.Route _route(String id) => cm.Route(
  id: id,
  userId: 'u1',
  name: 'Cutoff course',
  distanceMetres: 6677,
  isPublic: true,
  waypoints: const [Waypoint(lat: 0, lng: 0), Waypoint(lat: 0, lng: 0.06)],
);

/// One cutoff marker placed 4000 m along the line, with an elapsed-from-start
/// limit of [limitS] seconds.
RouteMarkerRow _cutoff({required int limitS}) => RouteMarkerRow(
  id: 'm1',
  routeId: 'route-1',
  userId: 'u1',
  kind: 'cutoff',
  label: 'Aid 1',
  lat: 0,
  lng: 0.036,
  positionM: 4000,
  meta: {'cutoff_elapsed_s': limitS},
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
);

/// The same marker, but expressing its limit the way BOTH editors actually
/// author one: a wall-clock `cutoff_clock`. Resolving this to an elapsed
/// limit needs the run's start time of day, so it is the case that catches a
/// screen forgetting to pass `startClockMin`.
RouteMarkerRow _cutoffAtClock(DateTime limit) {
  final l = limit.toLocal();
  final hh = l.hour.toString().padLeft(2, '0');
  final mm = l.minute.toString().padLeft(2, '0');
  return RouteMarkerRow(
    id: 'm1',
    routeId: 'route-1',
    userId: 'u1',
    kind: 'cutoff',
    label: 'Aid 1',
    lat: 0,
    lng: 0.036,
    positionM: 4000,
    meta: {'cutoff_clock': '$hh:$mm'},
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );
}

/// A ping ~2000 m along the route (lng 0.018), carrying distance/elapsed so
/// the recent-pace buffer can derive a pace. [at] drives the freshness clock.
Map<String, dynamic> _ping({
  required DateTime at,
  required double distanceM,
  required int elapsedS,
  double lat = 0.0,
  double lng = 0.018,
}) => {
  'lat': lat,
  'lng': lng,
  'distance_m': distanceM,
  'elapsed_s': elapsedS,
  'at': at.toUtc().toIso8601String(),
};

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  dotenv.loadFromString(isOptional: true);
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

final _shot = GlobalKey();

Future<void> _pump(WidgetTester tester, ApiClient api, {double textScale = 1}) {
  return tester.pumpWidget(
    RepaintBoundary(
      key: _shot,
      child: MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: LiveSpectatorScreen(api: api, runId: 'fake-run-id'),
      ),
    ),
  );
}

/// Writes the mounted screen to `$LIVE_SPECTATOR_RENDER_DIR/<name>.png` when
/// that is set, for a person to look at; a no-op otherwise.
Future<void> _render(WidgetTester tester, String name) async {
  final dir = Platform.environment['LIVE_SPECTATOR_RENDER_DIR'];
  if (dir == null || dir.isEmpty) return;
  final bytes = await capturePngBytes(_shot, pixelRatio: 2);
  File('$dir/$name.png').writeAsBytesSync(bytes);
}

void main() {
  setUpAll(_ensureSupabase);
  // The test font draws every glyph a full em wide, nearly twice Manrope's
  // average, so whether a line fits is measured in the app's own font.
  setUpAll(() async {
    for (final family in ['Manrope', 'packages/ui_kit/Manrope']) {
      await (FontLoader(family)
            ..addFont(
                rootBundle.load('packages/ui_kit/fonts/Manrope-Regular.ttf')))
          .load();
    }
  });

  group('LiveSpectatorScreen — next-cutoff card', () {
    realtimeWidgetTest(
      'a fresh runner shows the cutoff card with a margin chip',
      (tester) async {
        // Two pings two minutes apart → recent pace derivable. The cutoff limit
        // is generous (3 h elapsed) so the projection lands comfortably "on",
        // surfacing the green "to spare" chip. runAsync because the live path
        // opens the Supabase realtime channel (a real heartbeat Timer).
        final now = DateTime.now();
        final api = _FakeApi(
          run: _liveRun('route-1'),
          route: _route('route-1'),
          markers: [_cutoff(limitS: 3 * 3600)],
          pings: [
            _ping(
              at: now.subtract(const Duration(minutes: 2)),
              distanceM: 1500,
              elapsedS: 480,
            ),
            _ping(at: now, distanceM: 2000, elapsedS: 600),
          ],
        );
        await tester.runAsync(() async {
          await _pump(tester, api);
          await tester.pump();
          await tester.pump();
          expect(find.text('Aid 1'), findsOneWidget);
          expect(find.textContaining('to spare'), findsOneWidget);
          expect(
            find.textContaining('Waiting for a fresh signal'),
            findsNothing,
          );
          await tester.pumpWidget(const SizedBox());
        });
      },
    );

    realtimeWidgetTest('a wall-clock cutoff resolves against the run start', (
      tester,
    ) async {
      // Regression: the screen built the roadbook without `startClockMin`, so
      // a `cutoff_clock` marker produced no cutoff leg at all and the card
      // silently never mounted — for every cut-off either editor can author,
      // since neither writes `cutoff_elapsed_s`.
      final now = DateTime.now();
      final start = now.subtract(const Duration(minutes: 5));
      final api = _FakeApi(
        run: _liveRun('route-1'),
        route: _route('route-1'),
        markers: [_cutoffAtClock(start.add(const Duration(hours: 3)))],
        pings: [
          _ping(
            at: now.subtract(const Duration(minutes: 2)),
            distanceM: 1500,
            elapsedS: 480,
          ),
          _ping(at: now, distanceM: 2000, elapsedS: 600),
        ],
      );
      await tester.runAsync(() async {
        await _pump(tester, api);
        await tester.pump();
        await tester.pump();
        expect(find.text('Aid 1'), findsOneWidget);
        expect(find.textContaining('to spare'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    });

    realtimeWidgetTest(
      'a failed marker read hides the card and leaves the live view standing',
      (tester) async {
        final now = DateTime.now();
        final api = _FakeApi(
          run: _liveRun('route-1'),
          route: _route('route-1'),
          markers: [_cutoff(limitS: 3 * 3600)],
          failMarkers: true,
          pings: [
            _ping(
              at: now.subtract(const Duration(minutes: 2)),
              distanceM: 1500,
              elapsedS: 480,
            ),
            _ping(at: now, distanceM: 2000, elapsedS: 600),
          ],
        );
        await tester.runAsync(() async {
          await _pump(tester, api);
          await tester.pump();
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.byType(LiveSpectatorScreen), findsOneWidget);
          expect(find.text('Aid 1'), findsNothing);
          expect(find.textContaining('to spare'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        });
      },
    );

    realtimeWidgetTest(
      'a stale fixture suppresses the verdict with the signal-lost line',
      (tester) async {
        // The only ping is > 90 s old → freshness is stale → nextCutoffEta
        // returns `unknown`. The suppressed state must read "signal lost"
        // (amber, mirroring the DELAYED treatment), not the still-connecting
        // "waiting" copy — a runner who went dark mid-race isn't starting up.
        final api = _FakeApi(
          run: _liveRun('route-1'),
          route: _route('route-1'),
          markers: [_cutoff(limitS: 3 * 3600)],
          pings: [
            _ping(
              at: DateTime.now().subtract(const Duration(minutes: 3)),
              distanceM: 2000,
              elapsedS: 600,
            ),
          ],
        );
        await tester.runAsync(() async {
          await _pump(tester, api);
          await tester.pump();
          await tester.pump();
          expect(find.text('Aid 1'), findsOneWidget);
          expect(find.textContaining('Signal lost'), findsOneWidget);
          expect(
            find.textContaining('Waiting for a fresh signal'),
            findsNothing,
          );
          expect(find.textContaining('to spare'), findsNothing);
          expect(find.textContaining('behind'), findsNothing);
          final lost = tester.widget<Text>(find.textContaining('Signal lost'));
          expect(lost.style?.color, AppSemanticColors.light.warning);
          await tester.pumpWidget(const SizedBox());
        });
      },
    );

    realtimeWidgetTest(
      'a fresh fix with no pace yet keeps the neutral waiting line',
      (tester) async {
        // A single just-arrived ping is fresh but yields no recent pace →
        // nextCutoffEta returns `unknown` for the still-connecting cause, so
        // the card keeps the muted "waiting" copy — not the signal-lost alarm.
        final api = _FakeApi(
          run: _liveRun('route-1'),
          route: _route('route-1'),
          markers: [_cutoff(limitS: 3 * 3600)],
          pings: [_ping(at: DateTime.now(), distanceM: 2000, elapsedS: 600)],
        );
        await tester.runAsync(() async {
          await _pump(tester, api);
          await tester.pump();
          await tester.pump();
          expect(find.text('Aid 1'), findsOneWidget);
          expect(
            find.textContaining('Waiting for a fresh signal'),
            findsOneWidget,
          );
          expect(find.textContaining('Signal lost'), findsNothing);
          expect(find.textContaining('to spare'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        });
      },
    );

    realtimeWidgetTest('no card when the run is not linked to a route', (
      tester,
    ) async {
      // A live run without a route_id can't resolve cutoff legs, so the
      // predictive card never mounts — only the trace + freshness baseline.
      final api = _FakeApi(
        run: RunRow(safetyAudience: false, 
          id: 'r1',
          userId: 'u1',
          startedAt: DateTime.now().toUtc().subtract(
            const Duration(minutes: 5),
          ),
          durationS: 0,
          distanceM: 2000,
          source: 'app',
          activityType: 'run',
          isDnf: false,
          followersOnly: false,
        ),
        pings: [_ping(at: DateTime.now(), distanceM: 2000, elapsedS: 600)],
      );
      await tester.runAsync(() async {
        await _pump(tester, api);
        await tester.pump();
        await tester.pump();
        expect(find.text('Aid 1'), findsNothing);
        expect(find.textContaining('to spare'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    });

    for (final textScale in [1.0, 1.5]) {
      realtimeWidgetTest(
        'a runner who leaves the course: off route is said and the estimate '
        'withheld, then both return (text x$textScale)',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          final now = DateTime.now();
          final api = _FakeApi(
            run: _liveRun('route-1'),
            route: _route('route-1'),
            markers: [_cutoff(limitS: 3 * 3600)],
            pings: [
              _ping(
                at: now.subtract(const Duration(seconds: 12)),
                distanceM: 1500,
                elapsedS: 480,
              ),
              _ping(
                at: now.subtract(const Duration(seconds: 6)),
                distanceM: 2000,
                elapsedS: 600,
              ),
            ],
          );
          final state = await tester.runAsync(() async {
            await _pump(tester, api, textScale: textScale);
            await tester.pump();
            await tester.pump();
            return tester.state(find.byType(LiveSpectatorScreen));
          });
          expect(find.text('Aid 1'), findsOneWidget);
          expect(find.textContaining('to spare'), findsOneWidget);
          expect(find.byKey(const Key('off-route')), findsNothing);

          // ~220 m north of the line, a little further on.
          api.later.add([
            _ping(
              at: now.subtract(const Duration(seconds: 3)),
              distanceM: 2300,
              elapsedS: 690,
              lat: 0.002,
              lng: 0.02,
            ),
          ]);
          // ignore: avoid_dynamic_calls
          await tester.runAsync(() => (state as dynamic).debugPollPings());
          await pumpUntil(
            tester,
            () => find.byKey(const Key('off-route')).evaluate().isNotEmpty,
            describe: 'the off-route line',
          );
          expect(find.textContaining('Off the route, about'), findsOneWidget);
          expect(find.text('Aid 1'), findsOneWidget,
              reason: 'the checkpoint is still named');
          expect(find.text('No estimate while off the route'), findsOneWidget);
          expect(find.textContaining('to spare'), findsNothing);
          expect(find.textContaining('to go'), findsNothing);
          expect(find.textContaining('Projected arrival'), findsNothing);
          expect(tester.takeException(), isNull,
              reason: 'nothing overflows at text x$textScale');
          await tester.runAsync(
              () => _render(tester, 'off-route-x$textScale'));

          api.later.add([
            _ping(at: now, distanceM: 2600, elapsedS: 780, lng: 0.022),
          ]);
          // ignore: avoid_dynamic_calls
          await tester.runAsync(() => (state as dynamic).debugPollPings());
          await pumpUntil(
            tester,
            () => find.byKey(const Key('off-route')).evaluate().isEmpty,
            describe: 'the off-route line to clear',
          );
          expect(find.textContaining('to spare'), findsOneWidget);
          expect(find.textContaining('to go'), findsOneWidget);
          await tester.runAsync(() => tester.pumpWidget(const SizedBox()));
        },
      );
    }
  });
}
