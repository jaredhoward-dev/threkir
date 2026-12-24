// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/auth_stream_error.dart' show appNavigatorKey;
import '../lib/deleted_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/store_notices.dart';
import '../lib/widgets/top_banner.dart';
import 'pump_until.dart';

/// Refuses whatever the drain sends: no trash to take a delete, and a newer
/// version of the routine than the one edited.
class _RefusingApi extends ApiClient {
  _RefusingApi({this.refuseDelete = false});

  final bool refuseDelete;

  @override
  String? get userId => 'u1';

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteGymRoutine(String id) async {
    if (refuseDelete) throw GymRoutineDeleteRefused(id);
  }

  @override
  Future<({GymRoutineSaveStatus status, String? lastModifiedAt})>
      saveGymRoutine({
    required String id,
    required String expectedLastModifiedAt,
    required String title,
    String? notes,
    required List<Map<String, dynamic>> exercises,
  }) async =>
          (
            status: GymRoutineSaveStatus.changed,
            lastModifiedAt: '2027-02-01T00:00:00.000Z',
          );

  @override
  Future<
      ({
        GymRoutineRow routine,
        List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
            exercises,
      })?> fetchGymRoutineDetail(String id) async => null;
}

void main() {
  late Directory dir;
  late LocalRoutineStore store;

  setUp(() => dir = Directory.systemTemp.createTempSync('store_notices_'));
  tearDown(() {
    LocalRoutineStore.onDeleteRefused = null;
    LocalRoutineStore.onEditConflict = null;
    OfflineSyncStore.onDeleteNotKept = null;
    hideTopBanner();
    dir.deleteSync(recursive: true);
  });

  Future<void> start(WidgetTester tester) async {
    wireStoreNotices();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ));
    store = LocalRoutineStore();
    await tester.runAsync(() async {
      await store.init(overrideDirectory: dir);
      await store.replaceFromServer([
        (
          routine: {
            'id': 'r',
            'title': 'Push day',
            'exercise_count': 0,
            'last_modified_at': '2027-01-09T10:00:00Z',
            'created_at': '2027-01-09T10:00:00Z',
          },
          exercises: const <StoredRoutineExercise>[],
        ),
      ]);
    });
  }

  Future<void> expectNotice(WidgetTester tester, String text) async {
    await pumpUntil(tester, () => tester.any(find.text(text)),
        describe: 'the notice "$text"');
    hideTopBanner();
    await tester.pump();
  }

  testWidgets('a promised delete with no trash to take it is said',
      (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      await store.deleteLocal('r', promise: DeletePromise.restorable);
      await store.syncWithServer(_RefusingApi());
    });
    await expectNotice(
        tester,
        "Push day is back. It couldn't go to Recently deleted, so it wasn't "
        'deleted.');
    expect(store.byId('r'), isNotNull);
  });

  testWidgets('a refused routine edit is said', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      final opened = store.byId('r')!;
      await store.updateLocal(opened,
          openedAtWipe: store.wipes,
          title: 'Pull day',
          exercises: opened.exercises);
      await store.syncWithServer(_RefusingApi());
    });
    final l10n = lookupAppLocalizations(const Locale('en'));
    await expectNotice(
        tester, 'Pull day · ${l10n.gymRoutineEditorChangedTitle}');
  });

  testWidgets('a refused routine delete is said', (tester) async {
    await start(tester);
    await tester.runAsync(() async {
      await store.deleteLocal('r');
      await store.syncWithServer(_RefusingApi(refuseDelete: true));
    });
    final l10n = lookupAppLocalizations(const Locale('en'));
    await expectNotice(tester, 'Push day · ${l10n.gymRoutineDeleteFailed}');
  });

  test('the app connects them before it starts', () {
    final main = File('lib/main.dart').readAsStringSync();
    final wired = main.indexOf('  wireStoreNotices();');
    expect(wired, isNot(-1));
    expect(main.indexOf('runApp('), greaterThan(wired));
  });
}
