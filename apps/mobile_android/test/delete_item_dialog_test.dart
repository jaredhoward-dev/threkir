// ignore_for_file: avoid_relative_lib_imports
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/auth_stream_error.dart' show appNavigatorKey;
import '../lib/delete_not_kept.dart';
import '../lib/deleted_items.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/screens/gym_detail_screen.dart';
import '../lib/screens/routine_detail_screen.dart';
import '../lib/widgets/delete_item_dialog.dart';
import '../lib/widgets/top_banner.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

class _Api extends ApiClient {
  _Api({this.on});

  /// What the server says about the switch; null is no answer.
  final bool? on;
  final sent = <String>[];
  int moves = 0;

  @override
  String? get userId => 'u1';
  @override
  Future<bool?> recentlyDeletedOn() async => on;
  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    moves++;
    if (on == false) return TrashMove.off;
    sent.add('move $kind $id');
    return TrashMove.moved;
  }

  @override
  Future<void> deleteFromTrash(String kind, String id) async =>
      sent.add('erase $kind $id');
  @override
  Future<void> deleteGymWorkout(String id) async => sent.add('remove $id');
  @override
  Future<void> deleteGymRoutine(String id) async => sent.add('remove $id');
  @override
  Future<Map<String, dynamic>> fetchGymRoutineHistory(String routineId,
          {int recentLimit = 5}) async =>
      throw StateError('not under test');
}

const _stamp = '2027-01-09T10:00:00Z';

Widget _app(Widget home) => MaterialApp(
      navigatorKey: appNavigatorKey,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.push(
              context, MaterialPageRoute<void>(builder: (_) => home)),
          child: const Text('open'),
        ),
      ),
    );

Finder _button(String label) => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.widgetWithText(TextButton, label));

const _choice = 'It goes to Recently deleted, where you can restore it for 28 '
    'days. “Delete for good” removes it now, and you can\'t get it back.';

void main() {
  late Directory dir;
  late LocalGymStore gym;
  late LocalRoutineStore routines;

  setUp(() => recentlyDeletedSwitch.debugSet(null, null));

  Future<void> stores(WidgetTester tester,
      {bool synced = true, String title = 'Leg day'}) async {
    await tester.runAsync(() async {
      dir = Directory.systemTemp.createTempSync('delete_item_dialog');
      gym = LocalGymStore();
      await gym.init(overrideDirectory: Directory('${dir.path}/gym'));
      routines = LocalRoutineStore();
      await routines.init(overrideDirectory: Directory('${dir.path}/routines'));
      if (synced) {
        await gym.replaceFromServer([
          (
            workout: {
              'id': 'w',
              'user_id': 'u1',
              'title': title,
              'started_at': _stamp,
              'last_modified_at': _stamp,
              'created_at': _stamp,
            },
            sets: const [],
          ),
        ]);
        await routines.replaceFromServer([
          (
            routine: {
              'id': 'r',
              'title': 'Push day',
              'last_modified_at': _stamp,
            },
            exercises: const [],
          ),
        ]);
      }
    });
    addTearDown(() {
      hideTopBanner();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
  }

  Future<void> openWorkout(WidgetTester tester, ApiClient? api,
      [String id = 'w']) async {
    await tester.pumpWidget(
        _app(GymDetailScreen(api: api, store: gym, workoutId: id)));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
  }

  Future<void> choose(
      WidgetTester tester, String label, bool Function() done) async {
    await tester.runAsync(() => tester.tap(_button(label)));
    await pumpUntil(tester, done, describe: 'the delete to finish');
    await tester.pumpAndSettle(const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
  }

  testWidgets('a workout the trash can take is moved, and says so',
      (tester) async {
    await stores(tester);
    final api = _Api(on: true);
    await openWorkout(tester, api);
    expect(find.text(_choice), findsOneWidget);

    await choose(tester, 'Delete', () => gym.rowsById.isEmpty);
    expect(api.sent, ['move gym_workout w']);
    expect(find.text('Leg day is deleted. You can restore it for 28 days.'),
        findsOneWidget);
    expect(find.byType(GymDetailScreen), findsNothing);
    hideTopBanner();
    await tester.pump();
  });

  testWidgets('or deleted for good', (tester) async {
    await stores(tester);
    final api = _Api(on: true);
    await openWorkout(tester, api);
    await choose(tester, 'Delete for good', () => gym.rowsById.isEmpty);
    expect(api.sent, ['erase gym_workout w', 'remove w']);
    expect(find.text('Leg day is deleted for good.'), findsOneWidget);
    hideTopBanner();
    await tester.pump();
  });

  testWidgets('backing out keeps it', (tester) async {
    await stores(tester);
    final api = _Api(on: true);
    await openWorkout(tester, api);
    await tester.tap(_button('Cancel'));
    await tester.pumpAndSettle();
    expect(gym.byId('w'), isNotNull);
    expect(api.sent, isEmpty);
  });

  testWidgets('with the switch off the dialog is the one it always was',
      (tester) async {
    await stores(tester);
    final api = _Api(on: false);
    await openWorkout(tester, api);
    expect(find.text('This permanently removes the workout and its sets.'),
        findsOneWidget);
    expect(_button('Delete for good'), findsNothing);
    await choose(tester, 'Delete', () => gym.rowsById.isEmpty);
    expect(api.sent, ['erase gym_workout w', 'remove w'],
        reason: 'told it is permanent, so the trash is never asked to keep it');
  });

  testWidgets('told it is permanent, it is, though the switch came on since',
      (tester) async {
    await stores(tester);
    recentlyDeletedSwitch.debugSet('u1', false);
    final api = _Api(on: true);
    await openWorkout(tester, api);
    expect(find.text('This permanently removes the workout and its sets.'),
        findsOneWidget);
    await choose(tester, 'Delete', () => gym.rowsById.isEmpty);
    expect(api.sent, ['erase gym_workout w', 'remove w']);
  });

  for (final name in ['Leg day', '']) {
    testWidgets(
        'told it can be restored, it is put back when the trash has gone '
        '(${name.isEmpty ? 'no title' : name})', (tester) async {
      OfflineSyncStore.onDeleteNotKept = showDeleteNotKept;
      addTearDown(() => OfflineSyncStore.onDeleteNotKept = null);
      await stores(tester, title: name);
      recentlyDeletedSwitch.debugSet('u1', true);
      final api = _Api(on: false);
      await openWorkout(tester, api);
      await choose(tester, 'Delete', () => api.moves > 0);
      await pumpUntil(tester, () => gym.byId('w') != null,
          describe: 'the workout to come back');
      expect(api.sent, isEmpty);
      final said = "${name.isEmpty ? 'Gym workout' : name} is back. It couldn't "
          "go to Recently deleted, so it wasn't deleted.";
      await pumpUntil(tester, () => tester.any(find.text(said)),
          describe: 'the runner to be told');
      expect(find.byType(GymDetailScreen), findsOneWidget);
      hideTopBanner();
      await tester.pump();
    });
  }

  testWidgets('when the phone does not know, it promises neither',
      (tester) async {
    await stores(tester);
    await openWorkout(tester, _Api());
    expect(find.text('This deletes the workout and its sets.'), findsOneWidget);
    expect(find.textContaining('permanently'), findsNothing);
    expect(find.textContaining('28 days'), findsNothing);
    expect(_button('Delete for good'), findsNothing);
  });

  testWidgets('a workout only this phone has cannot be restored, and says so',
      (tester) async {
    await stores(tester, synced: false);
    late String id;
    await tester.runAsync(() async {
      id = (await gym.createLocal(mark: gym.accountMark(), startedAt: DateTime.utc(2027))).id;
    });
    await openWorkout(tester, _Api(on: true), id);
    expect(find.text('This permanently removes the workout and its sets.'),
        findsOneWidget);
    expect(_button('Delete for good'), findsNothing);
  });

  testWidgets('a routine offers the same choice', (tester) async {
    await stores(tester);
    final api = _Api(on: true);
    await tester.pumpWidget(_app(RoutineDetailScreen(
        api: api, store: routines, gymStore: gym, routineId: 'r')));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text(_choice), findsOneWidget);
    await choose(tester, 'Delete', () => routines.rowsById.isEmpty);
    expect(api.sent, ['move gym_routine r']);
    expect(find.text('Push day is deleted. You can restore it for 28 days.'),
        findsOneWidget);
    hideTopBanner();
    await tester.pump();
  });

  worstCaseTestWidgets('the choice between the two deletes',
      (tester, locale) async {
    await stores(tester);
    recentlyDeletedSwitch.debugSet('u1', true);
    final l10n = lookupAppLocalizations(locale);
    expect(l10n.recentlyDeletedChoice, contains(l10n.recentlyDeletedForGood),
        reason: 'the body names the button');
    late Future<DeleteChoice?> answer;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => answer = confirmDeleteItem(
            context,
            api: _Api(on: true),
            store: gym,
            id: 'w',
            title: l10n.gymDeleteConfirmTitle,
            permanentBody: l10n.gymDeleteConfirmBody,
            unsureBody: l10n.gymDeleteUnsureBody,
            confirmLabel: l10n.gymDelete,
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await expectDialogReadable(tester, l10n.recentlyDeletedChoice);
    final delete = find.widgetWithText(TextButton, l10n.gymDelete);
    await tester.tap(delete.hitTestable());
    await tester.pumpAndSettle();
    expect(await answer, DeleteChoice.restorable);
  });
}
