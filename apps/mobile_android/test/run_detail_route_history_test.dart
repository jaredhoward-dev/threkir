import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import 'pump_until.dart';

// The Route History card ranks the runs on one route by duration. A run still
// holding the ten-day repair placeholder (864000 s, decisions § 2464) has no
// time to rank, so it is neither an attempt nor given a card of its own:
// `qualifyingAttempts` in apps/web/src/lib/routes/route_history.ts.

Run _onRoute(String id, Duration duration, int day) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 4, day, 7, 30),
      duration: duration,
      distanceMetres: 5000,
      source: RunSource.app,
      routeId: 'route-1',
      metadata: const {'activity_type': 'run'},
    );

final _fast = _onRoute('fast', const Duration(minutes: 22), 10);
final _slow = _onRoute('slow', const Duration(minutes: 25), 11);
final _capped = _onRoute('capped', const Duration(seconds: 864000), 12);

/// The server's verdict on each run: all three covered the route, so only the
/// time keeps the capped one out.
class _Api extends ApiClient {
  int attemptReads = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<RunMatchInfo?> fetchRunMatchedTrack(String runId) async => null;

  @override
  Future<Map<String, RouteAttempt>> fetchRouteAttempts(String routeId) async {
    attemptReads++;
    return {
      for (final id in ['fast', 'slow', 'capped'])
        id: RouteAttempt(runId: id, scored: true, isAttempt: true),
    };
  }
}

Future<void> _pump(WidgetTester tester, Run run) async {
  final api = _Api();
  tester.view.physicalSize = const Size(360, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();

  final dir = Directory.systemTemp.createTempSync('run_detail_route_history_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final runStore = LocalRunStore();
  await runStore.init(overrideDirectory: dir);
  await tester
      .runAsync(() => runStore.saveManyFromRemote([_fast, _slow, _capped]));

  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunDetailScreen(
        apiClient: api,
        run: run,
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ),
  );
  // Timed pumps only — pumpAndSettle spins LiveRunMap's pulse animation.
  await pumpUntil(tester, () => api.attemptReads > 0,
      describe: 'the attempts read');
  await tester.pump();
}

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  testWidgets('a capped run on the route is not counted as an attempt',
      (tester) async {
    await _pump(tester, _slow);

    expect(find.text('Route History'), findsOneWidget);
    expect(find.textContaining('Attempt 2 of 2'), findsOneWidget);
    // The gap prints as web's `formatSignedDelta` does, not as "+3m 0s".
    expect(find.text('+3:00 behind PB'), findsOneWidget);
  });

  testWidgets('a capped run gets no route ranking of its own', (tester) async {
    await _pump(tester, _capped);

    expect(find.text('Route History'), findsNothing);
    expect(find.textContaining('Attempt'), findsNothing);
  });
}
