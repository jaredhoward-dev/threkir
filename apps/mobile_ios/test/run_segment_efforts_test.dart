import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;
import '../lib/course_timing_note.dart';
import '../lib/fitness_surface_requests.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/global_segments_screen.dart';
import '../lib/widgets/run_segment_efforts.dart';
import 'supabase_test_init.dart';

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  dotenv.loadFromString(envString: '', isOptional: true);
  dotenv.env.clear();
  await initializeTestSupabase();
  _supabaseReady = true;
}

Future<void> _pump(WidgetTester tester) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunSegmentEfforts(
          api: ApiClient(),
          runId: 'fake-run-id',
          routeId: null,
        ),
      ),
    ),
  );
}

Future<void> _pumpWith(WidgetTester tester, ApiClient api) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunSegmentEfforts(
          api: api,
          runId: 'run-1',
          routeId: null,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

GlobalSegmentEffortWithSegment _catalogueEffort({
  int? rank = 4,
  String state = 'ok',
  String? stateReason,
}) =>
    GlobalSegmentEffortWithSegment(
      effort: GlobalSegmentEffortRow(
        id: 'ge-1',
        globalSegmentId: 'gs-1',
        runId: 'run-1',
        userId: 'viewer-1',
        timeSeconds: 305,
        startedAt: DateTime.parse('2026-02-01T00:00:00Z'),
        createdAt: DateTime.parse('2026-02-01T00:00:00Z'),
        matchedBy: 'zone',
        state: state,
        stateReason: stateReason,
      ),
      segment: GlobalSegmentRow(
        id: 'gs-1',
        name: 'Harlem Hill',
        waypoints: const [],
        distanceM: 857,
        elevationM: 18,
        surface: 'road',
        region: 'New York, US',
        isActive: true,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      ),
      rank: rank,
    );

SegmentEffortWithSegment _routeEffort({int? rank = 2}) =>
    SegmentEffortWithSegment(
      effort: SegmentEffortRow(
        id: 'se-1',
        segmentId: 'seg-1',
        runId: 'run-1',
        userId: 'viewer-1',
        timeSeconds: 420,
        startedAt: DateTime.parse('2026-02-01T00:00:00Z'),
        createdAt: DateTime.parse('2026-02-01T00:00:00Z'),
      ),
      segment: SegmentRow(
        id: 'seg-1',
        routeId: 'route-1',
        name: 'Canal Straight',
        startDistanceM: 0,
        endDistanceM: 1000,
        createdAt: DateTime.parse('2026-01-01T00:00:00Z'),
      ),
      rank: rank,
    );

class _EffortsApi extends ApiClient {
  _EffortsApi({this.routeEfforts = const [], this.globalEfforts = const []});

  final List<SegmentEffortWithSegment> routeEfforts;
  final List<GlobalSegmentEffortWithSegment> globalEfforts;

  @override
  String? get userId => 'viewer-1';

  @override
  Future<List<SegmentEffortWithSegment>> fetchEffortsForRunWithSegments(
    String runId,
  ) async =>
      routeEfforts;

  @override
  Future<List<GlobalSegmentEffortWithSegment>> fetchGlobalEffortsForRun(
    String runId,
  ) async =>
      globalEfforts;
}

class _ThrowingCatalogueApi extends _EffortsApi {
  _ThrowingCatalogueApi({super.routeEfforts});

  @override
  Future<List<GlobalSegmentEffortWithSegment>> fetchGlobalEffortsForRun(
    String runId,
  ) async =>
      throw StateError('catalogue efforts unavailable');
}

/// Serves [current] as the catalogue efforts, and fails while it is null.
class _ChangingApi extends _EffortsApi {
  _ChangingApi(this.current);

  List<GlobalSegmentEffortWithSegment>? current;

  @override
  Future<List<GlobalSegmentEffortWithSegment>> fetchGlobalEffortsForRun(
    String runId,
  ) async =>
      current ?? (throw StateError('offline'));
}

/// A run just linked to route-1: [scored] is whether the server has timed it
/// there, throwing while it is null, and [times] is what it has written.
class _LinkedApi extends _EffortsApi {
  _LinkedApi({super.globalEfforts});

  bool? scored = false;
  List<SegmentEffortWithSegment>? times = const [];
  int asked = 0;

  /// Whether the pass over the run's track is done, throwing while null.
  bool? passRan = false;

  /// Whether a pass over the run is on its way, null while the server cannot
  /// say.
  bool? pending;
  bool pendingFails = false;

  /// Runs as the answer about the pass is given.
  void Function()? onPending;

  /// The server holds the run on route-1 at all.
  bool onRoute = true;

  @override
  Future<bool> fetchRunParkCoursesScored(String runId) async =>
      passRan ?? (throw StateError('offline'));

  @override
  Future<bool?> fetchRunTimingPassPending(String runId) async {
    if (pendingFails) throw StateError('offline');
    onPending?.call();
    return pending;
  }

  @override
  Future<Map<String, RouteAttempt>> fetchRouteAttempts(String routeId) async {
    asked++;
    expect(routeId, 'route-1');
    final answer = scored ?? (throw StateError('offline'));
    return {
      'run-0': const RouteAttempt(runId: 'run-0', scored: true, isAttempt: true),
      if (onRoute)
        'run-1':
            RouteAttempt(runId: 'run-1', scored: answer, isAttempt: answer),
    };
  }

  @override
  Future<List<SegmentEffortWithSegment>> fetchEffortsForRunWithSegments(
    String runId,
  ) async =>
      times ?? (throw StateError('offline'));
}

/// Answers each route read when the test completes it.
class _HeldApi extends _EffortsApi {
  final reads = <Completer<List<SegmentEffortWithSegment>>>[];

  @override
  Future<List<SegmentEffortWithSegment>> fetchEffortsForRunWithSegments(
    String runId,
  ) {
    final read = Completer<List<SegmentEffortWithSegment>>();
    reads.add(read);
    return read.future;
  }
}

const _linkEvery = Duration(seconds: 30);

Future<void> _pumpLinked(
  WidgetTester tester,
  ApiClient api, {
  String? routeId = 'route-1',
  int routeLinks = 0,
  int refresh = 0,
  bool hasTrack = true,
  DateTime? dueFrom,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: RunSegmentEfforts(
          api: api,
          runId: 'run-1',
          routeId: routeId,
          hasTrack: hasTrack,
          dueFrom: dueFrom,
          refresh: refresh,
          routeLinks: routeLinks,
          recheckInterval: _linkEvery,
        ),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump();
  }
}

class _CatalogueBrowseApi extends _EffortsApi {
  _CatalogueBrowseApi({super.globalEfforts});

  @override
  Future<List<GlobalSegmentSummary>> fetchGlobalSegmentSummaries() async =>
      const [];

  @override
  Future<GlobalSegmentRow?> fetchGlobalSegment(String id) async => null;
}

void main() {
  setUpAll(_ensureSupabase);

  group('RunSegmentEfforts — initial render', () {
    testWidgets('shows the "Checking segments…" loading hint',
        (tester) async {
      // Reason: while _loading is true the widget renders just a
      // small text label — that's the only deterministic surface in
      // tests without a working Supabase backend.
      await _pump(tester);
      expect(find.text('Checking segments…'), findsOneWidget);
    });
  });

  group('RunSegmentEfforts — an unanswered rank', () {
    // `segment_effort_ranks` / `global_segment_effort_ranks` deliver the rank
    // separately from the effort row, so an effort the RPC did not answer for
    // has no known standing. Both clients used to spend that as `?? 1`, which
    // renders the crown — the most flattering claim the chip can make, from
    // having no answer at all (decisions §746). Against `main` every
    // expectation below fails: the pill read '#1' in crown colours.

    testWidgets('a route effort with no rank renders the placeholder, not #1',
        (tester) async {
      await _pumpWith(tester, _EffortsApi(routeEfforts: [_routeEffort(rank: null)]));
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text(kUnknownRankText), findsOneWidget);
      expect(find.text('#1'), findsNothing);
    });

    testWidgets('a catalogue effort with no rank renders the placeholder',
        (tester) async {
      await _pumpWith(
        tester,
        _EffortsApi(globalEfforts: [_catalogueEffort(rank: null)]),
      );
      expect(find.text('Harlem Hill'), findsOneWidget);
      expect(find.text(kUnknownRankText), findsOneWidget);
      expect(find.text('#1'), findsNothing);
    });

    testWidgets('the placeholder pill is named for assistive tech',
        (tester) async {
      // TalkBack reading out an em dash tells the runner nothing.
      final handle = tester.ensureSemantics();
      await _pumpWith(tester, _EffortsApi(routeEfforts: [_routeEffort(rank: null)]));
      expect(find.bySemanticsLabel('Rank unavailable'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('an unknown standing does not take the crown fill',
        (tester) async {
      await _pumpWith(tester, _EffortsApi(routeEfforts: [_routeEffort(rank: null)]));
      final theme = Theme.of(
        tester.element(find.text(kUnknownRankText)),
      );
      expect(rankPillColors(theme, null), isNot(rankPillColors(theme, 1)));
      expect(rankPillColors(theme, null), rankPillColors(theme, 99));
    });
  });

  group('RunSegmentEfforts — after the run is linked to a route', () {
    const checking = 'Checking segments…';
    const slow =
        'This is taking a while. Open this run again later to see its segment times.';
    const none = 'No segment efforts on this run.';

    testWidgets('the list is not called empty until the server has timed the run',
        (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, routeId: null);
      expect(api.asked, 0);
      await _pumpLinked(tester, api, routeLinks: 1);
      expect(find.text(checking), findsOneWidget);
      expect(find.text(none), findsNothing);

      api.scored = true;
      api.times = [_routeEffort()];
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text(checking), findsNothing);
      expect(api.asked, 2);

      await tester.pump(_linkEvery * 3);
      expect(api.asked, 2, reason: 'nothing is asked once the times are in');
    });

    testWidgets('a run the server timed over no segment then says so',
        (tester) async {
      final api = _LinkedApi()..scored = true;
      await _pumpLinked(tester, api, routeId: null);
      await _pumpLinked(tester, api, routeLinks: 1);
      expect(find.text(none), findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('a list first built after the link waits too', (tester) async {
      await _pumpLinked(tester, _LinkedApi(), routeLinks: 1);
      expect(find.text(checking), findsOneWidget);
      expect(find.text(none), findsNothing);
    });

    testWidgets('a times read that fails after the yes is not an empty list',
        (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, routeId: null);
      api.scored = true;
      api.times = null;
      await _pumpLinked(tester, api, routeLinks: 1);
      expect(find.text(checking), findsOneWidget);
      expect(find.text(none), findsNothing);
    });

    testWidgets('the catalogue rows stay beside the note', (tester) async {
      final api = _LinkedApi(globalEfforts: [_catalogueEffort()]);
      await _pumpLinked(tester, api, routeId: null);
      await _pumpLinked(tester, api, routeLinks: 1);
      expect(find.text('Harlem Hill'), findsOneWidget);
      expect(find.text(checking), findsOneWidget);
    });

    testWidgets('the checks stop at the cap and say it is taking a while',
        (tester) async {
      final api = _LinkedApi()..scored = null;
      await _pumpLinked(tester, api, routeId: null);
      await _pumpLinked(tester, api, routeLinks: 1);
      for (var i = 1; i < kCourseLinkRecheckCap; i++) {
        expect(find.text(checking), findsOneWidget);
        await tester.pump(_linkEvery);
        await _settle(tester);
      }
      expect(find.text(slow), findsOneWidget);
      expect(find.text(none), findsNothing);
      await tester.pump(_linkEvery * 3);
      expect(api.asked, kCourseLinkRecheckCap);
    });

    testWidgets('nothing is asked in the background, and the return asks at once',
        (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, routeId: null);
      await _pumpLinked(tester, api, routeLinks: 1);
      expect(api.asked, 1);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump(_linkEvery * 3);
      expect(api.asked, 1);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      // The resume also starts the auth client's own refresh timer.
      Supabase.instance.client.auth.stopAutoRefresh();
      await tester.pump(const Duration(milliseconds: 1));
      await _settle(tester);
      expect(api.asked, 2);
    });
  });

  group('RunSegmentEfforts — a linked run opened with no times', () {
    const checking = 'Checking segments…';
    const slow =
        'This is taking a while. Open this run again later to see its segment times.';
    const none = 'No segment efforts on this run.';
    const untimed = "This run hasn't been timed on this route's segments.";
    final justNow = DateTime.now().subtract(const Duration(minutes: 1));
    final error = find.byKey(const Key('run-segment-efforts-error'));

    testWidgets('one the server timed over no segment says so', (tester) async {
      final api = _LinkedApi()..scored = true;
      await _pumpLinked(tester, api, dueFrom: justNow);
      expect(find.text(none), findsOneWidget);
      expect(api.asked, 1);
    });

    testWidgets('one whose pass is still to come waits, then shows its times',
        (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, dueFrom: justNow);
      expect(find.text(checking), findsOneWidget);
      expect(find.text(none), findsNothing);

      api
        ..scored = true
        ..times = [_routeEffort()];
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('one the pass could not judge stops waiting a check later',
        (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, dueFrom: justNow);
      api.passRan = true;
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text(checking), findsOneWidget,
          reason: 'the pass writes the route last, so one yes is not enough');
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text(untimed), findsOneWidget);
      final asked = api.asked;
      await tester.pump(_linkEvery * 3);
      expect(api.asked, asked);
    });

    testWidgets('one opened while its pass is still writing waits for the times',
        (tester) async {
      final api = _LinkedApi()..passRan = true;
      await _pumpLinked(tester, api, dueFrom: justNow);
      expect(find.text(checking), findsOneWidget);
      expect(find.text(untimed), findsNothing);

      api
        ..scored = true
        ..times = [_routeEffort()];
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text('Canal Straight'), findsOneWidget);
    });

    testWidgets('one the pass was done with a day ago never waits',
        (tester) async {
      await _pumpLinked(tester, _LinkedApi()..passRan = true,
          dueFrom: DateTime.now().subtract(const Duration(hours: 25)));
      expect(find.text(untimed), findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('one with no track is not asked about', (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, hasTrack: false, dueFrom: justNow);
      expect(find.text(untimed), findsOneWidget);
      expect(api.asked, 0);
      await _pumpLinked(tester, api,
          hasTrack: false, dueFrom: justNow, routeLinks: 1);
      expect(find.text(untimed), findsOneWidget);
      expect(api.asked, 0);
    });

    testWidgets('a wait ends when the track is held back', (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, dueFrom: justNow);
      expect(find.text(checking), findsOneWidget);
      await _pumpLinked(tester, api, hasTrack: false, dueFrom: justNow);
      expect(find.text(checking), findsNothing);
      expect(find.text(untimed), findsOneWidget);
      final asked = api.asked;
      await tester.pump(_linkEvery * 2);
      await _settle(tester);
      expect(api.asked, asked);
    });

    testWidgets('one the server never scored does not wait after a day',
        (tester) async {
      await _pumpLinked(tester, _LinkedApi(),
          dueFrom: DateTime.now().subtract(const Duration(hours: 25)));
      expect(find.text(untimed), findsOneWidget);
    });

    testWidgets('one the server does not hold on the route does not wait',
        (tester) async {
      await _pumpLinked(tester, _LinkedApi()..onRoute = false,
          dueFrom: justNow);
      expect(find.text(untimed), findsOneWidget);
    });

    testWidgets('the wait ends at the cap', (tester) async {
      final api = _LinkedApi();
      await _pumpLinked(tester, api, dueFrom: justNow);
      for (var i = 1; i < kCourseLinkRecheckCap; i++) {
        await tester.pump(_linkEvery);
        await _settle(tester);
      }
      expect(find.text(slow), findsOneWidget);
      await tester.pump(_linkEvery * 3);
      expect(api.asked, kCourseLinkRecheckCap);
    });

    testWidgets(
        'one linked elsewhere waits for the queued pass, however old it is',
        (tester) async {
      final api = _LinkedApi()
        ..pending = true
        ..passRan = true;
      await _pumpLinked(tester, api,
          dueFrom: DateTime.now().subtract(const Duration(hours: 25)));
      for (var i = 1; i < 4; i++) {
        expect(find.text(checking), findsOneWidget);
        expect(find.text(untimed), findsNothing);
        await tester.pump(_linkEvery);
        await _settle(tester);
      }

      api
        ..scored = true
        ..pending = false
        ..times = [_routeEffort()];
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('a queued pass that never comes ends the wait at the cap',
        (tester) async {
      final api = _LinkedApi()..pending = true;
      await _pumpLinked(tester, api, dueFrom: justNow);
      for (var i = 1; i < kCourseLinkRecheckCap; i++) {
        await tester.pump(_linkEvery);
        await _settle(tester);
      }
      expect(find.text(slow), findsOneWidget);
      await tester.pump(_linkEvery * 3);
      expect(api.asked, kCourseLinkRecheckCap);
    });

    testWidgets('a recent run with no pass coming is not said to be checked',
        (tester) async {
      await _pumpLinked(tester, _LinkedApi()..pending = false,
          dueFrom: justNow);
      expect(find.text(untimed), findsOneWidget);
      expect(find.text(checking), findsNothing);
    });

    testWidgets('after a link the wait ends when no pass is coming any more',
        (tester) async {
      final api = _LinkedApi()..pending = true;
      await _pumpLinked(tester, api, routeId: null);
      await _pumpLinked(tester, api, routeLinks: 1);
      expect(find.text(checking), findsOneWidget);
      api.pending = false;
      await tester.pump(_linkEvery);
      await _settle(tester);
      expect(find.text(untimed), findsOneWidget);
      final asked = api.asked;
      await tester.pump(_linkEvery * 3);
      expect(api.asked, asked);
    });

    testWidgets('a pass that lands between the two reads is not missed',
        (tester) async {
      final api = _LinkedApi()..pending = false;
      api.onPending = () => api
        ..scored = true
        ..times = [_routeEffort()];
      await _pumpLinked(tester, api, dueFrom: justNow);
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text(untimed), findsNothing);
    });

    for (final (what, fail) in <(String, void Function(_LinkedApi))>[
      ('score', (api) => api.scored = null),
      ('pass', (api) => api.passRan = null),
      ('queue', (api) => api.pendingFails = true),
    ]) {
      testWidgets('a failed $what read is an error with Retry, not an answer',
          (tester) async {
        final api = _LinkedApi();
        fail(api);
        await _pumpLinked(tester, api, dueFrom: justNow);
        expect(error, findsOneWidget);
        expect(find.text(none), findsNothing);
        expect(find.text(untimed), findsNothing);

        api
          ..scored = true
          ..passRan = true;
        await tester.tap(find.text('Retry'));
        await _settle(tester);
        expect(error, findsNothing);
        expect(find.text(none), findsOneWidget);
      });
    }
  });

  group('RunSegmentEfforts — a failed first read', () {
    final error = find.byKey(const Key('run-segment-efforts-error'));
    const none = 'No segment efforts on this run.';

    testWidgets('of the route times says so, and Retry reads them again',
        (tester) async {
      final api = _LinkedApi(globalEfforts: [_catalogueEffort()])
        ..times = null;
      await _pumpLinked(tester, api);
      expect(error, findsOneWidget);
      expect(find.text("Couldn't load segments"), findsOneWidget);
      expect(find.text('Harlem Hill'), findsOneWidget);
      expect(find.text(none), findsNothing);

      await tester.tap(find.text('Retry'));
      await _settle(tester);
      expect(error, findsOneWidget, reason: 'still failing');

      api.times = [_routeEffort()];
      await tester.tap(find.text('Retry'));
      await _settle(tester);
      expect(error, findsNothing);
      expect(find.text('Canal Straight'), findsOneWidget);
    });

    testWidgets('of the catalogue times is not an empty list either',
        (tester) async {
      final api = _ChangingApi(null);
      await _pumpWith(tester, api);
      expect(error, findsOneWidget);
      expect(find.textContaining('Segments are matched per route'),
          findsNothing);
      api.current = [_catalogueEffort()];
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(error, findsNothing);
      expect(find.text('Harlem Hill'), findsOneWidget);
    });

    testWidgets('gives way to a refresh that answers', (tester) async {
      final api = _LinkedApi()..times = null;
      await _pumpLinked(tester, api);
      expect(error, findsOneWidget);
      api.times = [_routeEffort()];
      await _pumpLinked(tester, api, refresh: 1);
      expect(error, findsNothing);
      expect(find.text('Canal Straight'), findsOneWidget);
    });
  });

  testWidgets('a first read that answers after a refresh does not undo it',
      (tester) async {
    final api = _HeldApi();
    await _pumpLinked(tester, api);
    await _pumpLinked(tester, api, refresh: 1);
    expect(api.reads, hasLength(2));
    api.reads[1].complete([_routeEffort()]);
    await _settle(tester);
    expect(find.text('Canal Straight'), findsOneWidget);
    api.reads[0].complete(const []);
    await _settle(tester);
    expect(find.text('Canal Straight'), findsOneWidget);
  });

  group('RunSegmentEfforts — catalogue efforts', () {
    testWidgets('a catalogue effort renders under its own heading with a browse link',
        (tester) async {
      await _pumpWith(
        tester,
        _EffortsApi(globalEfforts: [_catalogueEffort()]),
      );
      expect(find.text('Famous segments'), findsOneWidget);
      expect(find.text('Browse all'), findsOneWidget);
      expect(find.text('Harlem Hill'), findsOneWidget);
      expect(find.text('#4'), findsOneWidget);
      expect(find.text('5:05'), findsOneWidget);
      // Must not read as a run with no efforts at all.
      expect(find.text('No segment efforts on this run.'), findsNothing);
    });

    testWidgets('a run with no catalogue effort renders no catalogue section',
        (tester) async {
      await _pumpWith(tester, _EffortsApi(routeEfforts: [_routeEffort()]));
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text('Famous segments'), findsNothing);
      expect(find.text('Browse all'), findsNothing);
    });

    testWidgets('tapping a catalogue row opens that segment', (tester) async {
      await _pumpWith(
        tester,
        _CatalogueBrowseApi(globalEfforts: [_catalogueEffort()]),
      );
      await tester.tap(find.text('Harlem Hill'));
      await tester.pumpAndSettle();
      expect(find.byType(GlobalSegmentDetailScreen), findsOneWidget);
    });

    testWidgets('Browse all opens the catalogue', (tester) async {
      await _pumpWith(
        tester,
        _CatalogueBrowseApi(globalEfforts: [_catalogueEffort()]),
      );
      await tester.tap(find.text('Browse all'));
      await tester.pumpAndSettle();
      expect(find.byType(GlobalSegmentsScreen), findsOneWidget);
    });

    // The catalogue is Routes → Explore on Segments (issue #1374), so with a
    // shell listening Browse all selects that tab and view and pushes nothing.
    testWidgets('with a shell listening, Browse all asks it for Routes on '
        'Explore → Segments', (tester) async {
      final drained = <FitnessSurfaceRequest?>[];
      void shell() => drained.add(fitnessSurfaceRequests.take());
      fitnessSurfaceRequests.addListener(shell);
      addTearDown(() => fitnessSurfaceRequests.removeListener(shell));
      await _pumpWith(
        tester,
        _CatalogueBrowseApi(globalEfforts: [_catalogueEffort()]),
      );
      await tester.tap(find.text('Browse all'));
      await tester.pumpAndSettle();
      expect(drained, [
        (
          tab: FitnessTab.routes,
          racesShow: null,
          routesShow: RoutesShow.segments,
        ),
      ]);
      expect(find.byType(GlobalSegmentsScreen), findsNothing);
    });

    // Issue #1494: the owner's own held effort used to read as "rank unknown"
    // with nothing about why. It now names its state in place of the rank and
    // shows the reason the decider wrote.
    testWidgets('an excluded effort shows its state and reason, not a rank',
        (tester) async {
      await _pumpWith(
        tester,
        _EffortsApi(globalEfforts: [
          _catalogueEffort(
            rank: null,
            state: 'excluded',
            stateReason: ' The GPS jumped across the park. ',
          ),
        ]),
      );
      expect(find.text('Harlem Hill'), findsOneWidget);
      expect(find.text('Excluded'), findsOneWidget);
      expect(find.text('The GPS jumped across the park.'), findsOneWidget);
      expect(find.text(kUnknownRankText), findsNothing);
    });

    testWidgets('an under-review effort with no reason shows its state only',
        (tester) async {
      await _pumpWith(
        tester,
        _EffortsApi(globalEfforts: [
          _catalogueEffort(rank: null, state: 'under_review'),
        ]),
      );
      expect(find.text('Under review'), findsOneWidget);
      expect(find.text(kUnknownRankText), findsNothing);
    });

    testWidgets('catalogueEffortHeld: ok keeps the rank pill, an unknown state never does',
        (tester) async {
      await _pumpWith(tester, _EffortsApi(globalEfforts: [_catalogueEffort()]));
      final l10n = AppLocalizations.of(tester.element(find.text('Harlem Hill')));
      expect(catalogueEffortHeld(_catalogueEffort().effort, l10n), isNull);
      expect(
        catalogueEffortHeld(
            _catalogueEffort(state: 'something_new', stateReason: 'x').effort,
            l10n),
        (label: 'Rank unavailable', reason: null),
      );
      expect(
        catalogueEffortHeld(
            _catalogueEffort(state: 'excluded', stateReason: '  ').effort, l10n),
        (label: 'Excluded', reason: null),
      );
      expect(find.text('#4'), findsOneWidget);
    });

    testWidgets('an unclaimed catalogue effort reads Not on the board, never an unknown rank',
        (tester) async {
      await _pumpWith(
        tester,
        _EffortsApi(globalEfforts: [_catalogueEffort(rank: null, state: 'unclaimed')]),
      );
      expect(find.text('Not on the board'), findsOneWidget);
      expect(find.text(kUnknownRankText), findsNothing);
      expect(find.textContaining('#'), findsNothing);
    });

    testWidgets('a state this build cannot name shows no place, even with a rank',
        (tester) async {
      await _pumpWith(
        tester,
        _EffortsApi(globalEfforts: [_catalogueEffort(rank: 1, state: 'something_new')]),
      );
      expect(find.text('Rank unavailable'), findsOneWidget);
      expect(find.textContaining('#'), findsNothing);
    });

    testWidgets('a refresh reads the efforts again and keeps them when it fails',
        (tester) async {
      final api = _ChangingApi([_catalogueEffort(rank: null, state: 'unclaimed')]);
      Future<void> show(int refresh) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: RunSegmentEfforts(
                api: api,
                runId: 'run-1',
                routeId: null,
                refresh: refresh,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(0);
      expect(find.text('Not on the board'), findsOneWidget);
      api.current = [_catalogueEffort(rank: 4)];
      await show(1);
      expect(find.text('Not on the board'), findsNothing);
      expect(find.text('#4'), findsOneWidget);
      api.current = null;
      await show(2);
      expect(find.text('#4'), findsOneWidget);
    });

    testWidgets('a failed catalogue read keeps the route-segment chips',
        (tester) async {
      // The catalogue list is the additive layer of this panel; its failure
      // must not cost the run the efforts it already had.
      await _pumpWith(
        tester,
        _ThrowingCatalogueApi(routeEfforts: [_routeEffort()]),
      );
      expect(find.text('Canal Straight'), findsOneWidget);
      expect(find.text('Famous segments'), findsNothing);
    });
  });
}
