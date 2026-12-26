import 'dart:convert';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_test/flutter_test.dart';

import '../lib/auth_stream_error.dart' show appNavigatorKey;
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_run_store.dart';
import '../lib/run_notice_log.dart';
import '../lib/run_notices.dart';
import '../lib/store_notices.dart';
import '../lib/strava_import_service.dart';
import '../lib/sync_service.dart';
import '../lib/widgets/top_banner.dart';

const _me = 'me';

Run _run(String id, [String? title]) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 12, 1, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      source: RunSource.app,
      metadata: {'title': ?title},
    );

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  late Directory dir;
  late LocalRunStore store;
  late String user;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('run_notices_');
    user = _me;
  });
  tearDown(() {
    hideTopBanner();
    SyncService.sayNotices = null;
    dir.deleteSync(recursive: true);
  });

  Future<LocalRunStore> open() async {
    final s = LocalRunStore()..currentUserIdProvider = () => user;
    await s.init(overrideDirectory: dir);
    return s;
  }

  Future<void> start(WidgetTester tester, List<Run> runs) async {
    await tester.runAsync(() async {
      store = await open();
      for (final r in runs) {
        await store.save(r);
      }
    });
    await tester.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ));
  }

  Future<void> say(WidgetTester tester) async {
    await tester.runAsync(() => showRunNotices(store, user));
    await tester.pump();
  }

  testWidgets('a run put back while the app was closed is named, once',
      (tester) async {
    await start(tester, [_run('a', 'Morning run')]);
    await tester.runAsync(() async =>
        (await open()).addNotice(RunNotice.back, ['a'], _me));
    await say(tester);
    expect(find.text(l10n.recentlyDeletedNotDeleted('Morning run')),
        findsOneWidget);

    hideTopBanner();
    await tester.pump();
    await say(tester);
    expect(find.textContaining('is back'), findsNothing);
  });

  testWidgets('several, and each reason, are in one banner', (tester) async {
    await start(tester, [_run('a'), _run('b'), _run('c')]);
    store
      ..addNotice(RunNotice.back, ['a', 'b'], _me)
      ..addNotice(RunNotice.inUse, ['c'], _me)
      ..addNotice(RunNotice.leftOut, ['x', 'y'], _me);
    await say(tester);
    expect(
        find.text([
          l10n.recentlyDeletedRunsNotDeleted(2),
          l10n.recentlyDeletedRunsInUse(1),
          l10n.recentlyDeletedRunsNotAdded(2),
        ].join('\n')),
        findsOneWidget);
  });

  testWidgets('it waits while the app is not in front', (tester) async {
    await start(tester, [_run('a')]);
    store.addNotice(RunNotice.back, ['a'], _me);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await say(tester);
    expect(store.noticesOf(RunNotice.back, _me), {'a'});
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await say(tester);
    expect(
        find.text(l10n.recentlyDeletedNotDeleted(l10n.recentlyDeletedKindRun)),
        findsOneWidget);
    expect(store.noticesOf(RunNotice.back, _me), isEmpty);
  });

  testWidgets('runs left out of a Strava import are said here only once its '
      'card is closed', (tester) async {
    await start(tester, []);
    final state = File('${dir.path}/strava_import.json');
    StravaImportService.debugUseStateFile(store, state);
    state.writeAsStringSync(jsonEncode({
      'v': 1,
      'owner': _me,
      'phase': 'done',
      'tries': 0,
      'rows': 2,
      'next_row': 2,
      'added': 2,
      'already_here': 0,
      'left_out': <String, int>{},
      'photos': 0,
      'heart_rate_dropped': 0,
      'failures': <Object>[],
      'failures_truncated': 0,
    }));
    store.addNotice(RunNotice.leftOutOfStrava, ['a', 'b'], _me);
    await say(tester);
    expect(find.text(l10n.recentlyDeletedRunsNotAdded(2)), findsNothing);
    expect(store.noticesOf(RunNotice.leftOutOfStrava, _me), {'a', 'b'});

    state.deleteSync();
    await say(tester);
    expect(find.text(l10n.recentlyDeletedRunsNotAdded(2)), findsOneWidget);
    expect(store.noticesOf(RunNotice.leftOutOfStrava, _me), isEmpty);
  });

  testWidgets('another account is told nothing, and the notice waits',
      (tester) async {
    await start(tester, [_run('a')]);
    store.addNotice(RunNotice.back, ['a'], _me);
    user = 'other';
    await say(tester);
    expect(find.textContaining('is back'), findsNothing);
    expect(store.noticesOf(RunNotice.back, _me), {'a'});
  });

  testWidgets('a run gone since is not called back; one being deleted again '
      'waits', (tester) async {
    await start(tester, [_run('again')]);
    store.addNotice(RunNotice.back, ['gone', 'again'], _me);
    await tester.runAsync(() =>
        store.markManyPendingRemoteDelete(['again'], ownerUserId: _me));
    await say(tester);
    expect(find.textContaining('back'), findsNothing);
    expect(store.noticesOf(RunNotice.back, _me), {'again'});
  });

  testWidgets('the sync says them when the app comes to the front',
      (tester) async {
    await start(tester, [_run('a', 'Morning run')]);
    wireStoreNotices();
    store.addNotice(RunNotice.back, ['a'], _me);
    final sync = SyncService(apiClient: _Api(), runStore: store);
    await tester.runAsync(() async {
      sync.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await sync.debugInFlightSync;
      // The first of its two says, which nothing hands back.
      await store.syncDeletes();
    });
    await tester.pump();
    expect(find.text(l10n.recentlyDeletedNotDeleted('Morning run')),
        findsOneWidget);
    expect(store.noticesOf(RunNotice.back, _me), isEmpty);
  });
}

class _Api extends ApiClient {
  @override
  String? get userId => _me;
}
