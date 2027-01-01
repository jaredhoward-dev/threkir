import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/run_detail_screen.dart';
import '../lib/widgets/run_segment_efforts.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';

const _url = 'user-1/run-1.json.gz';
final _start = DateTime.utc(2026, 4, 15, 7, 30);

/// Ten minutes due north from [lat], a point a minute.
List<Waypoint> _line(double lat) => [
      for (var i = 0; i <= 10; i++)
        Waypoint(
          lat: lat + i * 0.001,
          lng: 2,
          timestamp: _start.add(Duration(minutes: i)),
        ),
    ];

final _uncropped = _line(1);
final _cropped = _line(5);

Run _run({
  double metres = 5000,
  List<Waypoint> track = const [],
  String? url,
  String? title = 'Morning Tempo',
}) =>
    Run(
      id: 'run-1',
      startedAt: _start,
      duration: const Duration(minutes: 25),
      distanceMetres: metres,
      source: RunSource.strava,
      externalId: 'strava:1',
      track: track,
      metadata: {
        'title': ?title,
        MetadataKeys.activityType: 'run',
        MetadataKeys.trackUrl: ?url,
        MetadataKeys.serverUpdatedAt: '2026-04-15T09:00:00Z',
      },
    );

class _Api extends ApiClient {
  /// The account's run; null when the phone is offline.
  Run? account;

  /// The stored track, or null when it cannot be read.
  List<Waypoint>? stored;
  int asked = 0;

  @override
  String? get userId => 'user-1';

  @override
  Future<Run?> fetchRunById(String runId) async {
    asked++;
    return account ?? (throw const SocketException('offline'));
  }

  @override
  Future<List<Waypoint>> fetchTrack(Run run) async =>
      stored ?? (throw const SocketException('offline'));

  @override
  Future<List<Waypoint>> fetchTrackByPath(String path) => fetchTrack(_run());

  @override
  Future<Set<String>> goneOnStravaRunIds(Iterable<String> ids) async => {};

  @override
  Future<bool> restoreTrashedRun(String runId) async => true;
}

class _Routes extends LocalRouteStore {
  final List<Route> made = [];

  @override
  Future<bool> saveMade(Route route, {required String? owner}) async {
    made.add(route);
    return true;
  }
}

late LocalRunStore _store;
late _Routes _routes;
late Directory _dir;

/// The page over a run this phone holds with the track from before a crop.
Future<void> _open(WidgetTester tester, _Api api,
    {RunPushBlockReason? blocked}) async {
  tester.view.physicalSize = const Size(1200, 3300);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  const connectivity =
      EventChannel('dev.fluttercommunity.plus/connectivity_status');
  tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      connectivity, MockStreamHandler.inline(onListen: (_, _) {}));
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  _dir = Directory.systemTemp.createTempSync('run_detail_held_back_');
  _store = LocalRunStore();
  _routes = _Routes();
  final run = _run(track: _uncropped, url: _url);
  await tester.runAsync(() async {
    await prefs.init();
    await _store.init(overrideDirectory: _dir);
    await _store.save(run);
    await _store.markSynced(run.id);
    if (blocked != null) await _store.markBlocked({run.id: blocked});
  });
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: RunDetailScreen(
      run: run,
      runStore: _store,
      routeStore: _routes,
      preferences: prefs,
      apiClient: api,
    ),
  ));
  await tester.pump();
  await tester.pump(Duration.zero);
}

/// A sync on this phone brings in [run] while the page stands open.
Future<void> _pull(WidgetTester tester, Run run) =>
    tester.runAsync(() => _store.saveFromRemote(run));

Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await tester.runAsync(() => tester.tap(find.text(item).last));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _see(WidgetTester tester, Finder what) =>
    pumpUntil(tester, () => what.evaluate().isNotEmpty, describe: what.describeMatch(Plurality.one));

Future<void> _letBannerGo(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pump(const Duration(milliseconds: 300));
}

final _save = find.widgetWithText(FilledButton, 'Save');
final _nothingToSave =
    find.text('This run has no GPS track to save as a route');
final _noTrack = find.text('No GPS track for this run');

void main() {
  setUpAll(() => dotenv.loadFromString(isOptional: true));
  tearDown(() {
    if (_dir.existsSync()) _dir.deleteSync(recursive: true);
  });

  testWidgets('a track held back since the page opened is not made a route',
      (tester) async {
    await _open(tester, _Api());
    await _pull(tester, _run(metres: 4000));
    await _menu(tester, 'Save as route');
    await _see(tester, _nothingToSave);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
        tester
            .widget<RunSegmentEfforts>(
                find.byType(RunSegmentEfforts, skipOffstage: false))
            .hasTrack,
        isFalse,
        reason: 'the segments must not wait for a match it will not get');
    await _letBannerGo(tester);
  });

  testWidgets('nor one held back while the route is being named',
      (tester) async {
    await _open(tester, _Api());
    await _menu(tester, 'Save as route');
    await _see(tester, _save);
    await _pull(tester, _run(metres: 4000));
    await tester.runAsync(() => tester.tap(_save));
    await _see(tester, _nothingToSave);
    expect(_routes.made, isEmpty);
    await _letBannerGo(tester);
  });

  testWidgets('a crop only the account knows of is heard before the save',
      (tester) async {
    final api = _Api()..account = _run(metres: 4000);
    await _open(tester, api);
    await _menu(tester, 'Save as route');
    await _see(tester, _nothingToSave);
    expect(api.asked, 1);
    expect(_routes.made, isEmpty);
    await _letBannerGo(tester);
  });

  testWidgets("the route is made of the account's track once that is another",
      (tester) async {
    final api = _Api()
      ..account = _run(metres: 4000, url: _url)
      ..stored = _cropped;
    await _open(tester, api);
    await _menu(tester, 'Save as route');
    await _see(tester, _save);
    await tester.runAsync(() => tester.tap(_save));
    await pumpUntil(tester, () => _routes.made.isNotEmpty,
        describe: 'the route');
    expect(_routes.made.single.waypoints.first.lat, _cropped.first.lat);
    expect(_routes.made.single.distanceMetres, 4000);
    await _letBannerGo(tester);
  });

  testWidgets('a replaced track that cannot be read stops the save',
      (tester) async {
    await _open(tester, _Api());
    await _pull(tester, _run(metres: 4000, url: _url));
    await _menu(tester, 'Save as route');
    await _see(tester, find.text('GPS track unavailable offline'));
    expect(find.byType(AlertDialog), findsNothing);
    await _letBannerGo(tester);
  });

  testWidgets("offline, the runner's own track is still made a route",
      (tester) async {
    await _open(tester, _Api());
    await _menu(tester, 'Save as route');
    await _see(tester, _save);
    await tester.runAsync(() => tester.tap(_save));
    await pumpUntil(tester, () => _routes.made.isNotEmpty,
        describe: 'the route');
    expect(_routes.made.single.waypoints.first.lat, _uncropped.first.lat);
    await _letBannerGo(tester);
  });

  testWidgets('two taps on Edit open one form', (tester) async {
    await _open(tester, _Api());
    final edit = find.byTooltip('Edit run');
    await tester.runAsync(() async {
      await tester.tap(edit);
      await tester.tap(edit);
    });
    await _see(tester, _save);
    await tester.pump(const Duration(milliseconds: 300));
    expect(_save, findsOneWidget);
  });

  testWidgets('a track held back since the page opened is not shared',
      (tester) async {
    await _open(tester, _Api());
    await _pull(tester, _run(metres: 4000));
    await tester.runAsync(
        () => tester.tap(find.widgetWithIcon(IconButton, Icons.share_outlined)));
    await _see(tester, _noTrack);
    expect(find.text('Map card'), findsNothing);
    await _letBannerGo(tester);
  });

  testWidgets('Keep does not send the track from before a crop',
      (tester) async {
    final api = _Api()..stored = _cropped;
    await _open(tester, api);
    await _pull(tester, _run(metres: 4000, url: _url));
    await tester.runAsync(() => _store.parkDeletedElsewhere('run-1'));
    await tester.pump();
    // The page does not watch the store, so a change of its own redraws it.
    tester.element(find.byType(RunDetailScreen)).markNeedsBuild();
    await tester.pump();
    final keep = find.text('Keep this run');
    await tester.ensureVisible(keep);
    await tester.pump();
    await tester.runAsync(() => tester.tap(keep));
    await pumpUntil(tester, () => _store.unsyncedRuns.isNotEmpty,
        describe: 'the run to be kept');
    await pumpUntilStoreWritesSettle(tester);
    expect(_store.unsyncedRuns.single.track.first.lat, _cropped.first.lat);
    expect(_store.unsyncedRuns.single.distanceMetres, 4000);
    await _letBannerGo(tester);
  });

  testWidgets('an edit does not put the old figures or track back',
      (tester) async {
    await _open(tester, _Api());
    await _pull(tester, _run(metres: 4000));
    await tester.runAsync(() => tester.tap(find.byTooltip('Edit run')));
    await _see(tester, _save);
    await tester.enterText(
        find.widgetWithText(TextField, 'Morning Tempo'), 'Evening Tempo');
    await tester.runAsync(() => tester.tap(_save));
    await pumpUntil(
        tester,
        () =>
            _store.runs.single.metadata?[MetadataKeys.title] == 'Evening Tempo',
        describe: 'the edit');
    await pumpUntilStoreWritesSettle(tester);
    expect(_store.runs.single.distanceMetres, 4000);
    expect(runLeavingPhone(_store.runs.single).track, isEmpty);
    await _letBannerGo(tester);
  });
}
