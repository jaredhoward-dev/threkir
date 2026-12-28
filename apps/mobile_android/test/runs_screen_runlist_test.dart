// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show ListSummary;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_route_store.dart';
import '../lib/local_run_store.dart';
import '../lib/preferences.dart';
import '../lib/screens/runs_screen.dart';
import '../lib/widgets/run_list_tile.dart';
import '../lib/widgets/top_banner.dart';
import 'pump_until.dart';

/// Signed-in fake with no remote runs — keeps `_fetchRemote` off the network
/// so the run-list mode renders purely from the seeded local store.
class _FakeApi extends ApiClient {
  @override
  String? get userId => 'u1';

  @override
  Future<({List<Run> runs, DateTime? cursor})> getRunsModifiedSince(
    DateTime? cursor,
  ) async =>
      (runs: const <Run>[], cursor: cursor);

  @override
  Future<List<Run>> getRuns({
    int limit = 50,
    DateTime? before,
  }) async =>
      const [];
}


class _SwitchApi extends _FakeApi {
  String? _user = 'u1';
  final _changes = StreamController<String?>.broadcast(sync: true);

  @override
  String? get userId => _user;

  @override
  Stream<String?> get authUserChanges => _changes.stream;

  void become(String? id) {
    _user = id;
    _changes.add(id);
  }
}

/// Holds `deleteRun` open so the in-flight window of the bulk delete can be
/// inspected. Each call parks on [gate]; completing it releases every one.
class _SlowDeleteApi extends _FakeApi {
  final Completer<void> gate = Completer<void>();
  int deleteCalls = 0;

  // A delete for good clears an older copy from Recently deleted first.
  @override
  Future<void> deleteFromTrash(String kind, String id) async {}

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteRunById(String runId, {bool Function()? stillWanted}) async {
    deleteCalls++;
    await gate.future;
  }
}

/// Answers "sync all" as an account holding the run `imported` in Recently
/// deleted, and failing the run `stuck`.
class _TrashedImportApi extends _FakeApi {
  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async =>
      RunPushOutcome(
        retryable: {
          for (final r in runs)
            if (r.id == 'stuck') r.id,
        },
        trackFailed: {
          for (final r in runs)
            if (r.id == 'stuck') r.id,
        },
        alreadyStored: const {'imported': 'imported'},
        inTrash: const {'imported'},
      );
}

/// Answers "sync all" as an account that could not be read, so every import
/// waits for the duplicate check, and failing the run `stuck`.
class _UncomparedImportsApi extends _FakeApi {
  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async {
    final uncompared = {
      for (final r in runs)
        if (r.source == RunSource.strava) r.id,
    };
    return RunPushOutcome(
      retryable: {
        ...uncompared,
        for (final r in runs)
          if (r.id == 'stuck') r.id,
      },
      trackFailed: {
        for (final r in runs)
          if (r.id == 'stuck') r.id,
      },
      uncompared: uncompared,
    );
  }
}

/// Answers "sync all" as a server that refuses the row of the run `refused`.
class _RefusingApi extends _FakeApi {
  @override
  Future<RunPushOutcome> saveRunsBatch(
    List<Run> runs, {
    int uploadConcurrency = 8,
    int rowChunkSize = 100,
    void Function(int saved)? onProgress,
  }) async =>
      const RunPushOutcome(
        retryable: {'refused'},
        refused: {'refused': '23514 runs_distance_check'},
      );
}

void main() {
  setUpAll(() => initializeDateFormatting());

  final tmpDirs = <Directory>[];
  tearDown(() {
    for (final d in tmpDirs) {
      if (d.existsSync()) d.deleteSync(recursive: true);
    }
    tmpDirs.clear();
  });

  Directory tmp(String prefix) {
    final d = Directory.systemTemp.createTempSync(prefix);
    tmpDirs.add(d);
    return d;
  }

  /// Mount the run-list surface (no gymStore) the way the Fitness hub's Runs
  /// sub-tab does.
  Future<void> pumpRunList(
    WidgetTester tester, {
    List<Run> runs = const [],
    Map<String, Object?>? filtersBlob,
  }) async {
    SharedPreferences.setMockInitialValues({
      if (filtersBlob != null) 'runs_filters_v1': jsonEncode(filtersBlob),
    });
    final prefs = Preferences();
    await prefs.init();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('runs_rl_'));
    if (runs.isNotEmpty) {
      await tester.runAsync(() async => runStore.saveManyFromRemote(runs));
    }

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunsScreen(
        apiClient: _FakeApi(),
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'a long custom date-range title does not overflow the crowded AppBar',
      (tester) async {
    // A realistic phone width where the AppBar actions (range, sort, refresh)
    // leave the title only a narrow slot —
    // enough room for the ellipsised label + count, but not for the full
    // two-date span, so the ellipsis is what keeps it from overflowing.
    await tester.binding.setSurfaceSize(const Size(420, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    // A two-year custom range renders the longest possible title ("Dec 15,
    // 2023 – Jan 20, 2024"); seed it through the persisted-filters blob so the
    // screen restores it on mount without driving the picker UI. No runs are
    // seeded so this isolates the AppBar title (the empty-state body carries no
    // competing rows). This layout previously tripped a RenderFlex overflow.
    await pumpRunList(
      tester,
      filtersBlob: {
        'range': 'custom',
        'customFromMs': DateTime(2023, 12, 15).millisecondsSinceEpoch,
        'customToMs': DateTime(2024, 1, 20).millisecondsSinceEpoch,
      },
    );

    // The range label ellipsises rather than overflowing the title slot.
    expect(tester.takeException(), isNull);
  });

  testWidgets('a standalone run-list mount keeps the cloud slot by default',
      (tester) async {
    // showSyncActions defaults to true: a signed-in, fully-synced store shows
    // the refresh state of the cloud slot. Only the Fitness hub's Runs
    // sub-tab opts out (pinned in fitness_hub_screen_test.dart).
    await pumpRunList(tester);
    expect(find.byIcon(Icons.cloud_download), findsOneWidget);
  });

  testWidgets('the count is one ListSummary line at the head of the list, '
      'the style Routes and Plans share (issue #1374)', (tester) async {
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('runs_summary_'));
    final now = DateTime.now().toUtc();
    await tester.runAsync(() async => runStore.saveManyFromRemote([
          for (final d in [1, 2])
            Run(
              id: 'r$d',
              startedAt: now.subtract(Duration(days: d)),
              duration: const Duration(seconds: 1500),
              distanceMetres: 5000,
              source: RunSource.app,
            ),
        ]));
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode({'range': 'all', 'sort': 'newest'}),
    });
    final prefs = Preferences();
    await prefs.init();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunsScreen(
        apiClient: _SlowDeleteApi(),
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ));
    await tester.pumpAndSettle();
    final summary = find.byKey(const ValueKey('runs-summary'));
    expect(tester.widget(summary), isA<ListSummary>());
    expect(
        find.descendant(of: summary, matching: find.textContaining('2 runs')),
        findsOneWidget);
    expect(find.byType(ListSummary), findsOneWidget);
  });

  testWidgets('bulk delete disables its own controls while in flight',
      (tester) async {
    // The trash action stayed live through the whole per-run loop with
    // `_selected` still populated, so a second tap re-opened the confirm on
    // the SAME set and a second confirm launched a concurrent delete pass.
    final api = _SlowDeleteApi();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('runs_del_'));
    Run mk(String id, DateTime at) => Run(
          id: id,
          startedAt: at,
          duration: const Duration(seconds: 1500),
          distanceMetres: 5000,
          source: RunSource.app,
        );
    final now = DateTime.now().toUtc();
    final runs = [
      mk('r1', now.subtract(const Duration(days: 1))),
      mk('r2', now.subtract(const Duration(days: 2))),
    ];
    await tester.runAsync(() async => runStore.saveManyFromRemote(runs));
    // Range pinned to 'all': a filtered-out row cannot be long-pressed into
    // selection, and the default "this week" window drops both of these on
    // the weekday the week rolls over (CI at 00:24 on a Monday saw no rows).
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode({'range': 'all', 'sort': 'newest'}),
    });
    final prefs = Preferences();
    await prefs.init();

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunsScreen(
        apiClient: api,
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ));
    await tester.pumpAndSettle();

    // Long-press enters selection mode with that row selected.
    await tester.longPress(find.byType(RunListTile).first);
    await tester.pumpAndSettle();

    expect(find.text('1 selected'), findsOneWidget,
        reason: 'long-press enters selection mode with that row selected');
    final deleteBtn = find.widgetWithIcon(IconButton, Icons.delete_outline);
    expect(deleteBtn, findsOneWidget);
    expect(tester.widget<IconButton>(deleteBtn).onPressed, isNotNull);

    await tester.tap(deleteBtn);
    await tester.pumpAndSettle();
    // Confirm — scoped to the dialog, the row action shares its label.
    await tester.runAsync(() async {
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, 'Delete')));
    });
    await tester.pump();

    // In flight: both the delete AND the close action are inert, so neither a
    // second delete nor a mid-flight cancel can race the loop.
    expect(api.deleteCalls, 1);
    expect(tester.widget<IconButton>(deleteBtn).onPressed, isNull,
        reason: 'a second tap must not be able to reach _deleteSelected');
    expect(
        tester
            .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.close))
            .onPressed,
        isNull);

    // Releasing the delete finishes the pass and leaves selection mode. The
    // tail does real store file I/O, which only completes on the real event
    // loop.
    await tester.runAsync(() async => api.gate.complete());
    await pumpUntil(tester, () => !tester.any(find.text('1 selected')),
        describe: 'the delete pass to finish and leave selection mode');
    expect(api.deleteCalls, 1, reason: 'exactly one pass over the selection');
    // Selection mode ended, so its AppBar (and with it the guarded controls)
    // is gone. Asserted on the selection title rather than the trash glyph,
    // which also appears outside selection mode.
    expect(find.text('1 selected'), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  // decisions § 3524
  testWidgets('a delete confirmed after the account left deletes nothing and '
      'says so', (tester) async {
    final dir = Directory.systemTemp.createTempSync('runs_delete_left_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final api = _SwitchApi();
    final runStore = LocalRunStore();
    await tester.runAsync(() async {
      await runStore.init(overrideDirectory: dir);
      await runStore.saveManyFromRemote([
        Run(
          id: 'r1',
          startedAt: DateTime.now().toUtc().subtract(const Duration(days: 1)),
          duration: const Duration(minutes: 25),
          distanceMetres: 5000,
          source: RunSource.app,
        ),
      ]);
    });
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode({'range': 'all', 'sort': 'newest'}),
    });
    final prefs = Preferences();
    await prefs.init();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunsScreen(
        apiClient: api,
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(RunListTile).first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithIcon(IconButton, Icons.delete_outline));
    await tester.pumpAndSettle();
    api.become(null);
    await tester.pump();
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.widgetWithText(TextButton, 'Delete')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('You were signed out, so nothing was deleted.'),
        findsOneWidget);
    expect(runStore.hasRun('r1'), isTrue);
    await tester.pump(const Duration(seconds: 7));
  });

  for (final stuck in [false, true]) {
    testWidgets(
        'sync all says an imported run in Recently deleted was not added'
        '${stuck ? ', and leaves it out of the failed total' : ''}',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      final runStore = LocalRunStore();
      await runStore.init(overrideDirectory: tmp('runs_trash_'));
      await tester.runAsync(() async {
        for (final (i, id) in ['new', 'imported', if (stuck) 'stuck'].indexed) {
          await runStore.save(Run(
            id: id,
            startedAt: DateTime.now().toUtc().subtract(Duration(days: i + 1)),
            duration: const Duration(minutes: 25),
            distanceMetres: 5000,
            source: id == 'imported' ? RunSource.strava : RunSource.app,
          ));
        }
      });
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RunsScreen(
          apiClient: _TrashedImportApi(),
          runStore: runStore,
          routeStore: LocalRouteStore(),
          preferences: prefs,
        ),
      ));
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(const Locale('en'));
      final said = stuck
          ? l10n.historySyncPartial(
              1,
              2,
              '${l10n.historySyncTrackFailed(1)}\n'
              '${l10n.historySyncTriesAgain}')
          : '${l10n.historySyncAllDone(1)}\n'
              '${l10n.recentlyDeletedRunsNotAdded(1)}';

      await tester.runAsync(
          () => tester.tap(find.byIcon(Icons.cloud_upload).hitTestable()));
      await pumpUntil(tester, () => tester.any(find.text(said)),
          describe: 'the sync summary "$said"');
      hideTopBanner();
      await tester.pump();
    });
  }

  for (final stuck in [false, true]) {
    testWidgets(
        'sync all says imports wait for the duplicate check'
        '${stuck ? ', apart from a run whose track failed' : ', not that a track failed'}',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      final runStore = LocalRunStore();
      await runStore.init(overrideDirectory: tmp('runs_uncompared_'));
      await tester.runAsync(() async {
        for (final (i, id)
            in ['new', 'import-a', 'import-b', if (stuck) 'stuck'].indexed) {
          await runStore.save(Run(
            id: id,
            startedAt: DateTime.now().toUtc().subtract(Duration(days: i + 1)),
            duration: const Duration(minutes: 25),
            distanceMetres: 5000,
            source: id.startsWith('import') ? RunSource.strava : RunSource.app,
          ));
        }
      });
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: RunsScreen(
          apiClient: _UncomparedImportsApi(),
          runStore: runStore,
          routeStore: LocalRouteStore(),
          preferences: prefs,
        ),
      ));
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(const Locale('en'));
      final said = stuck
          ? l10n.historySyncPartial(
              1,
              4,
              '${l10n.historySyncTrackFailed(1)}\n'
              '${l10n.historySyncImportsWaiting(2)}\n'
              '${l10n.historySyncTriesAgain}')
          : l10n.historySyncPartial(
              1,
              3,
              '${l10n.historySyncImportsWaiting(2)}\n'
              '${l10n.historySyncTriesAgain}');

      await tester.runAsync(
          () => tester.tap(find.byIcon(Icons.cloud_upload).hitTestable()));
      await pumpUntil(tester, () => tester.any(find.text(said)),
          describe: 'the sync summary "$said"');
      expect(runStore.unsyncedRuns.map((r) => r.id).toSet(),
          {'import-a', 'import-b', if (stuck) 'stuck'});
      hideTopBanner();
      await tester.pump();
    });
  }

  testWidgets(
      'sync all holds a run the server refused back from the automatic push',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = Preferences();
    await prefs.init();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('runs_refused_'));
    await tester.runAsync(() async {
      for (final (i, id) in ['new', 'refused'].indexed) {
        await runStore.save(Run(
          id: id,
          startedAt: DateTime.now().toUtc().subtract(Duration(days: i + 1)),
          duration: const Duration(minutes: 25),
          distanceMetres: 5000,
          source: RunSource.app,
        ));
      }
    });
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunsScreen(
        apiClient: _RefusingApi(),
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ));
    await tester.pumpAndSettle();
    expect(runStore.pushableRuns.map((r) => r.id), contains('refused'));
    final l10n = lookupAppLocalizations(const Locale('en'));
    final said = l10n.historySyncPartial(
        1, 2, '${l10n.historySyncRefused(1)}\n${l10n.historySyncTriesAgain}');

    await tester.runAsync(
        () => tester.tap(find.byIcon(Icons.cloud_upload).hitTestable()));
    await pumpUntil(tester, () => tester.any(find.text(said)),
        describe: 'the sync summary "$said"');
    expect(runStore.unsyncedRuns.map((r) => r.id), ['refused']);
    expect(runStore.pushableRuns, isEmpty);
    hideTopBanner();
    await tester.pump();
  });

  testWidgets('the search and filters go with the account, and a sign-in keeps '
      'one (decisions § 3435)', (tester) async {
    final now = DateTime.now().toUtc();
    final api = _SwitchApi();
    final runStore = LocalRunStore();
    await runStore.init(overrideDirectory: tmp('runs_leave_'));
    await tester.runAsync(() => runStore.saveManyFromRemote([
          for (final (id, type) in [('a', 'run'), ('b', 'walk')])
            Run(
              id: id,
              startedAt: now,
              duration: const Duration(minutes: 25),
              distanceMetres: 5000,
              source: RunSource.app,
              metadata: {'activity_type': type, 'title': 'Title $id'},
            ),
        ]));
    SharedPreferences.setMockInitialValues({
      'runs_filters_v1': jsonEncode(
          {'range': 'all', 'sort': 'longest', 'activity': 'walk'}),
    });
    final prefs = Preferences();
    await prefs.init();
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RunsScreen(
        apiClient: api,
        runStore: runStore,
        routeStore: LocalRouteStore(),
        preferences: prefs,
      ),
    ));
    await tester.pumpAndSettle();
    final l10n = lookupAppLocalizations(const Locale('en'));
    final sorted = find.byTooltip(l10n.filterBarRemoveFilter(l10n.historySortLongest));
    String shown() => tester
        .widget<TextField>(find.byType(TextField).first)
        .controller!
        .text;
    expect(find.byType(RunListTile), findsOneWidget);
    expect(sorted, findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'title b');
    await tester.pumpAndSettle();

    final stored = await SharedPreferences.getInstance();
    await stored.remove('runs_filters_v1');
    api.become(null);
    await tester.pumpAndSettle();
    expect(shown(), isEmpty);
    expect(sorted, findsNothing);
    expect(find.byType(RunListTile), findsNWidgets(2));
    expect(stored.getString('runs_filters_v1'), isNull,
        reason: 'clearing the screen does not write the key back');

    await tester.enterText(find.byType(TextField).first, 'title a');
    await tester.pumpAndSettle();
    api.become('u2');
    await tester.pumpAndSettle();
    expect(shown(), 'title a');
  });
}
