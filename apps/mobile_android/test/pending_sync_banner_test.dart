import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_run_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/widgets/pending_sync_banner.dart';

class _TestEntry implements SyncEntry {
  @override
  final String id;
  @override
  final SyncState syncState;
  @override
  final DateTime lastModifiedAt;

  _TestEntry(this.id, this.syncState) : lastModifiedAt = DateTime.utc(2026);

  @override
  bool get isTombstone => syncState == SyncState.pendingDelete;

  @override
  Map<String, dynamic> toJson() => {'id': id, 'sync_state': syncState.wire};
}

/// In-memory [OfflineSyncStore]: persistence is overridden away so the widget
/// tests run entirely inside the fake-async zone (no tester.runAsync needed).
class _TestStore extends OfflineSyncStore<_TestEntry> {
  bool failPushes = false;
  int pushes = 0;

  @override
  String get storeSubdir => 'pending_banner_test';

  @override
  String get debugLabel => 'pending_banner_test_store';

  @override
  Map<String, dynamic> summaryOf(_TestEntry entry) => entry.toJson();

  @override
  _TestEntry entryFromJson(Map<String, dynamic> json) => _TestEntry(
      json['id'] as String, syncStateFromWire(json['sync_state'] as String?));

  @override
  _TestEntry asSynced(_TestEntry entry) =>
      _TestEntry(entry.id, SyncState.synced);

  @override
  _TestEntry asPendingCreate(_TestEntry entry) =>
      _TestEntry(entry.id, SyncState.pendingCreate);

  Future<void> _push() async {
    pushes++;
    if (failPushes) throw StateError('server rejected');
  }

  @override
  Future<void> pushCreate(ApiClient api, _TestEntry entry) => _push();

  @override
  Future<void> pushUpdate(ApiClient api, _TestEntry entry) => _push();

  @override
  Future<void> pushDelete(ApiClient api, _TestEntry entry) => _push();

  @override
  Future<void> persist(_TestEntry stored) async {
    rowsById[stored.id] = stored;
    notifyListeners();
  }

  @override
  Future<void> dropRow(String id) async {
    rowsById.remove(id);
    notifyListeners();
  }

  void seed(String id, SyncState state) {
    rowsById[id] = _TestEntry(id, state);
    notifyListeners();
  }
}

/// The run queue's two counts, without the disk: the banner reads nothing
/// else from [LocalRunStore].
class _RunQueue extends LocalRunStore {
  int unsynced;
  int parked;

  int deletedElsewhere;

  _RunQueue({this.unsynced = 0, this.parked = 0, this.deletedElsewhere = 0});

  @override
  int get unsyncedCount => unsynced;

  @override
  int get blockedCount => parked + deletedElsewhere;

  @override
  int get deletedElsewhereCount => deletedElsewhere;

  void drain() {
    unsynced = 0;
    notifyListeners();
  }
}

class _SignedOutApi extends ApiClient {
  @override
  String? get userId => null;
}

class _SignedInApi extends ApiClient {
  @override
  String? get userId => 'user-1';
}

Widget _app({
  required ApiClient? api,
  required bool isOnline,
  required List<OfflineSyncStore<SyncEntry>> stores,
  Locale? locale,
  LocalRunStore? runStore,
  Future<void> Function()? onRetryRuns,
  ValueListenable<bool>? runsSyncing,
  EdgeInsetsGeometry margin = EdgeInsets.zero,
}) =>
    MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: PendingSyncBanner(
          api: api,
          isOnline: isOnline,
          stores: stores,
          runStore: runStore,
          onRetryRuns: onRetryRuns,
          runsSyncing: runsSyncing,
          margin: margin,
        ),
      ),
    );

void main() {
  test('pendingCount counts every non-synced state, hasPending mirrors it', () {
    final store = _TestStore();
    expect(store.pendingCount, 0);
    expect(store.hasPending, isFalse);
    store.rowsById['a'] = _TestEntry('a', SyncState.synced);
    store.rowsById['b'] = _TestEntry('b', SyncState.pendingCreate);
    store.rowsById['c'] = _TestEntry('c', SyncState.pendingUpdate);
    store.rowsById['d'] = _TestEntry('d', SyncState.pendingDelete);
    expect(store.pendingCount, 3);
    expect(store.hasPending, isTrue);
  });

  testWidgets('renders nothing when no rows are pending', (tester) async {
    final store = _TestStore()..rowsById['a'] = _TestEntry('a', SyncState.synced);
    await tester.pumpWidget(
        _app(api: _SignedInApi(), isOnline: true, stores: [store]));
    expect(find.byIcon(Icons.sync_problem), findsNothing);
    expect(find.byIcon(Icons.cloud_off), findsNothing);
    expect(find.byTooltip('Retry'), findsNothing);
  });

  testWidgets('pending while offline shows the saved-on-device copy, no retry',
      (tester) async {
    final store = _TestStore()
      ..seed('a', SyncState.pendingCreate)
      ..seed('b', SyncState.pendingUpdate);
    await tester.pumpWidget(
        _app(api: _SignedInApi(), isOnline: false, stores: [store]));
    expect(
      find.text('2 changes saved on this device — will sync when online'),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.cloud_off), findsOneWidget);
    expect(find.byTooltip('Retry'), findsNothing);
  });

  testWidgets('pending while signed out shows the offline copy even if online',
      (tester) async {
    final store = _TestStore()..seed('a', SyncState.pendingCreate);
    await tester.pumpWidget(
        _app(api: _SignedOutApi(), isOnline: true, stores: [store]));
    expect(
      find.text('1 change saved on this device — will sync when online'),
      findsOneWidget,
    );
    expect(find.byTooltip('Retry'), findsNothing);
  });

  testWidgets('pending while online shows the failed copy; retry drains and '
      'clears the banner', (tester) async {
    final store = _TestStore()..seed('a', SyncState.pendingCreate);
    await tester.pumpWidget(
        _app(api: _SignedInApi(), isOnline: true, stores: [store]));
    expect(find.text("1 change hasn't synced"), findsOneWidget);
    expect(find.byIcon(Icons.sync_problem), findsOneWidget);

    await tester.tap(find.byTooltip('Retry'));
    await tester.pump();
    await tester.pump();

    expect(store.pushes, 1);
    expect(store.hasPending, isFalse);
    expect(find.text("1 change hasn't synced"), findsNothing);
    expect(find.byTooltip('Retry'), findsNothing);
  });

  testWidgets('retry leaves the banner up when the server keeps rejecting',
      (tester) async {
    final store = _TestStore()
      ..failPushes = true
      ..seed('a', SyncState.pendingCreate);
    await tester.pumpWidget(
        _app(api: _SignedInApi(), isOnline: true, stores: [store]));

    await tester.tap(find.byTooltip('Retry'));
    await tester.pump();
    await tester.pump();

    expect(store.pushes, 1);
    expect(store.hasPending, isTrue);
    expect(find.text("1 change hasn't synced"), findsOneWidget);
    expect(find.byTooltip('Retry'), findsOneWidget);
  });

  testWidgets('a long German retry label cannot starve the message at 320dp',
      (tester) async {
    // A `TextButton` at the tail of the message row took its intrinsic width
    // first, so a long German label starved the `Expanded` message down to a
    // few pixels and the banner grew several hundred pixels tall (decisions
    // § 488). The action is a fixed-width icon with the label as its tooltip.
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final store = _TestStore()..seed('a', SyncState.pendingCreate);
    await tester.pumpWidget(_app(
      api: _SignedInApi(),
      isOnline: true,
      stores: [store],
      locale: const Locale('de'),
    ));
    expect(find.byTooltip('Erneut versuchen'), findsOneWidget);
    expect(tester.getSize(find.byType(PendingSyncBanner)).height, lessThan(120));
  });

  testWidgets('sums pending rows across several stores and retries them all',
      (tester) async {
    final a = _TestStore()..seed('a', SyncState.pendingCreate);
    final b = _TestStore()..seed('b', SyncState.pendingDelete);
    await tester.pumpWidget(
        _app(api: _SignedInApi(), isOnline: true, stores: [a, b]));
    expect(find.text("2 changes haven't synced"), findsOneWidget);

    await tester.tap(find.byTooltip('Retry'));
    await tester.pump();
    await tester.pump();

    expect(a.pushes, 1);
    expect(b.pushes, 1);
    expect(a.hasPending, isFalse);
    expect(b.hasPending, isFalse);
    expect(find.byTooltip('Retry'), findsNothing);
  });

  group('runs', () {
    testWidgets('an unsynced run counts with the other pending rows, and Retry '
        'hands it to the run drain', (tester) async {
      final store = _TestStore()..seed('a', SyncState.pendingCreate);
      final runs = _RunQueue(unsynced: 1);
      var drains = 0;
      await tester.pumpWidget(_app(
        api: _SignedInApi(),
        isOnline: true,
        stores: [store],
        runStore: runs,
        onRetryRuns: () async {
          drains++;
          runs.drain();
        },
      ));
      expect(find.text("2 changes haven't synced"), findsOneWidget);

      await tester.tap(find.byTooltip('Retry'));
      await tester.pump();
      await tester.pump();

      expect(drains, 1);
      expect(store.pushes, 1);
      expect(find.byTooltip('Retry'), findsNothing);
    });

    testWidgets('a runner with nothing but an unsynced run still gets the '
        'banner', (tester) async {
      await tester.pumpWidget(_app(
        api: _SignedInApi(),
        isOnline: false,
        stores: [_TestStore()],
        runStore: _RunQueue(unsynced: 1),
      ));
      expect(
        find.text('1 change saved on this device — will sync when online'),
        findsOneWidget,
      );
    });

    testWidgets('a run deleted elsewhere says so, not that it cannot upload',
        (tester) async {
      await tester.pumpWidget(_app(
        api: _SignedInApi(),
        isOnline: true,
        stores: const [],
        runStore: _RunQueue(deletedElsewhere: 1),
      ));
      expect(find.textContaining('1 run was deleted on another device'),
          findsOneWidget);
      expect(find.textContaining("can't be uploaded"), findsNothing);
      expect(find.byIcon(Icons.refresh), findsNothing);
    });

    testWidgets('a parked run gets its own line and no Retry, since a retry '
        'will not move it', (tester) async {
      var drains = 0;
      await tester.pumpWidget(_app(
        api: _SignedInApi(),
        isOnline: true,
        stores: [_TestStore()],
        runStore: _RunQueue(parked: 1),
        onRetryRuns: () async => drains++,
      ));
      expect(
        find.text("1 run can't be uploaded and won't be retried. Open it to "
            'choose what to do.'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.error_outline), findsOneWidget);
      expect(find.byTooltip('Retry'), findsNothing);
      expect(drains, 0);
    });
  });
  group('in flight', () {
    testWidgets('a run that is uploading reads "Syncing…", not as a failure, '
        'and offers no Retry until the push ends', (tester) async {
      final syncing = ValueNotifier(true);
      final runs = _RunQueue(unsynced: 1);
      await tester.pumpWidget(
        _app(
          api: _SignedInApi(),
          isOnline: true,
          stores: [_TestStore()],
          runStore: runs,
          runsSyncing: syncing,
          onRetryRuns: () async {},
        ),
      );
      expect(find.text('Syncing…'), findsOneWidget);
      expect(find.text("1 change hasn't synced"), findsNothing);
      expect(find.byTooltip('Retry'), findsNothing);

      syncing.value = false;
      await tester.pump();
      expect(find.text("1 change hasn't synced"), findsOneWidget);
      expect(find.byTooltip('Retry'), findsOneWidget);
    });

    testWidgets('a successful upload clears the banner outright', (
      tester,
    ) async {
      final syncing = ValueNotifier(true);
      final runs = _RunQueue(unsynced: 1);
      await tester.pumpWidget(
        _app(
          api: _SignedInApi(),
          isOnline: true,
          stores: [_TestStore()],
          runStore: runs,
          runsSyncing: syncing,
        ),
      );
      runs.drain();
      syncing.value = false;
      await tester.pump();
      expect(find.text('Syncing…'), findsNothing);
      expect(find.text("1 change hasn't synced"), findsNothing);
    });

    testWidgets('offline, a run still reads as saved on the device', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(
          api: _SignedInApi(),
          isOnline: false,
          stores: [_TestStore()],
          runStore: _RunQueue(unsynced: 1),
          runsSyncing: ValueNotifier(true),
        ),
      );
      expect(
        find.text('1 change saved on this device — will sync when online'),
        findsOneWidget,
      );
    });
  });

  testWidgets('the margin applies only while the banner shows', (tester) async {
    final store = _TestStore();
    await tester.pumpWidget(
      _app(
        api: _SignedInApi(),
        isOnline: true,
        stores: [store],
        margin: const EdgeInsets.only(bottom: 16),
      ),
    );
    expect(tester.getSize(find.byType(PendingSyncBanner)).height, 0);

    store.seed('a', SyncState.pendingCreate);
    await tester.pump();
    final banner = tester.getSize(find.byType(PendingSyncBanner)).height;
    final card = tester
        .getSize(
          find.descendant(
            of: find.byType(PendingSyncBanner),
            matching: find.byType(InkWell),
          ).first,
        )
        .height;
    expect(banner - card, 16);
  });
}
