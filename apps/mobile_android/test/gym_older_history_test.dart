import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:ui_kit/ui_kit.dart' show ListSkeleton;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/gym_detail_screen.dart';
import '../lib/screens/gym_exercise_screen.dart';
import '../lib/screens/gym_records_screen.dart';
import '../lib/screens/gym_screen.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';

const _failed =
    "Couldn't load your older workouts, so records are left out.";

/// Answers the sets older than the store's page, or fails.
class _Api extends ApiClient {
  bool fail = false;
  bool oldGone = false;
  bool failOpen = false;
  int reads = 0;
  DateTime? upTo;

  /// Holds the read open until completed.
  Completer<void>? hold;

  String? account = 'u1';

  @override
  String? get userId => account;

  @override
  Future<List<Map<String, dynamic>>> fetchGymSetsUpTo(DateTime at) async {
    reads++;
    upTo = at;
    final gone = oldGone;
    await hold?.future;
    if (fail) throw Exception('offline');
    olderAnswered++;
    return [
      if (!gone) _olderSet('old', 'Bench', 140),
      // The newest page's own oldest workout comes back too.
      _olderSet('w99', 'Bench', 100),
    ];
  }

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async {
    pageReads++;
    await holdPage?.future;
    return _page(limit);
  }

  int pageReads = 0;
  Completer<void>? holdPage;

  /// How far the older read had got at each read of the routine.
  final routineReads = <int>[];

  @override
  Future<
      ({
        GymRoutineRow routine,
        List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
            exercises,
      })?> fetchGymRoutineDetail(String id) async {
    routineReads.add(olderAnswered);
    return null;
  }

  int olderAnswered = 0;

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    if (failOpen) throw Exception('offline');
    if (oldGone) return null;
    final at = DateTime.utc(2024, 3, 1, 8);
    return (
      workout: GymWorkoutRow(
        id: id,
        userId: 'u1',
        title: 'The old one',
        startedAt: at,
        isPublic: false,
        setCount: 1,
        volumeKg: 700,
        lastModifiedAt: at,
        createdAt: at,
        metadata: const <String, dynamic>{},
      ),
      sets: [
        GymSetRow(
          id: 's-$id',
          workoutId: id,
          setIndex: 0,
          exerciseName: 'Bench',
          exerciseKey: 'bench',
          reps: 5,
          weightKg: 140,
          setType: 'working',
        ),
      ],
    );
  }
}

Map<String, dynamic> _olderSet(String workout, String name, num weight) => {
      'id': 's-$workout',
      'workout_id': workout,
      'exercise_name': name,
      'reps': 5,
      'weight_kg': weight,
      'gym_workouts': {'started_at': '2024-03-01T08:00:00+00:00'},
    };

/// [count] workouts a day apart, newest first: `w0` lifted 110, the rest 100.
List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})> _page(
        int count,
        {String? routineId}) =>
    [
      for (var i = 0; i < count; i++)
        (
          workout: {
            'id': 'w$i',
            'title': 'Push day',
            'started_at': DateTime.utc(2026, 6, 1)
                .subtract(Duration(days: i))
                .toIso8601String(),
            'is_public': false,
            'last_modified_at': '2026-06-01T00:00:00+00:00',
            if (routineId != null) 'metadata': {'routine_id': routineId},
          },
          sets: [
            {
              'exercise_name': 'Bench',
              'reps': 5,
              'weight_kg': i == 0 ? 110 : 100,
            },
          ],
        ),
    ];

void main() {
  setUpAll(() => initializeDateFormatting());

  late Directory dir;
  late LocalGymStore store;
  late _Api api;

  Future<void> seed(WidgetTester tester, {int count = kGymFetchLimit}) =>
      tester.runAsync(() async {
        dir = Directory.systemTemp.createTempSync('gym_older_');
        addTearDown(() => dir.deleteSync(recursive: true));
        store = LocalGymStore();
        api = _Api();
        await store.init(overrideDirectory: dir);
        await store.replaceFromServer(_page(count), fetchLimit: kGymFetchLimit);
      });

  Future<void> show(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: screen,
    ));
    await tester.pump();
    await tester.pump();
  }

  testWidgets('a store that holds everything asks for nothing', (tester) async {
    await seed(tester, count: 3);
    await store.ensureOlderSets(api);
    expect(api.reads, 0);
    expect(store.olderSetsMissing, isFalse);
  });

  testWidgets('a full page reads what is behind it once, without its overlap',
      (tester) async {
    await seed(tester);
    await store.ensureOlderSets(api);
    await store.ensureOlderSets(api);
    expect(api.reads, 1);
    expect(api.upTo,
        DateTime.utc(2026, 6, 1).subtract(const Duration(days: 99)));
    expect([for (final s in store.olderSets) s.workoutId], ['old']);
    expect(gymFullSetHistory(store), hasLength(kGymFetchLimit + 1));
  });

  testWidgets('sign-out drops the departed account\'s older sets',
      (tester) async {
    await seed(tester);
    await store.ensureOlderSets(api);
    await tester.runAsync(() => store.clear());
    expect(store.olderSets, isEmpty);
    expect(store.olderSetsMissing, isFalse);
  });

  for (final (name, screen) in <(String, Widget Function())>[
    ('the gym log', () => GymScreen(api: api, store: store)),
    (
      'a workout',
      () => GymDetailScreen(api: api, store: store, workoutId: 'elsewhere')
    ),
  ]) {
    testWidgets('sign-out while $name reads the account: its answer is not '
        'written for the next one', (tester) async {
      await seed(tester, count: 3);
      api.holdPage = Completer();
      await show(tester, screen());
      await pumpUntil(tester, () => api.pageReads > 0, describe: 'the read');
      await tester.runAsync(() => store.clear());
      expect(store.rowsById, isEmpty);

      api.holdPage!.complete();
      await tester.pump();
      await pumpUntilStoreWritesSettle(tester);
      expect(store.rowsById, isEmpty);
      expect(
        dir.listSync().where((f) => !f.path.endsWith('index.json')),
        isEmpty,
      );
    });
  }

  testWidgets('a badge is judged against the older record', (tester) async {
    await seed(tester);
    expect(gymPrWorkoutIds(store.workouts), contains('w0'));
    await store.ensureOlderSets(api);
    expect(gymPrWorkoutIds(store.workouts, older: store.olderSets), {'old'});
  });

  testWidgets('records count the lift from before the newest page',
      (tester) async {
    await seed(tester);
    await show(tester, GymRecordsScreen(api: api, store: store));
    expect(find.text('101 sessions'), findsOneWidget);
    expect(find.textContaining('140'), findsWidgets);
    expect(find.text(_failed), findsNothing);
  });

  testWidgets('a full page is incomplete before anything asks for the rest',
      (tester) async {
    await seed(tester);
    expect(store.olderSetsMissing, isTrue);
    expect(store.olderSetsFailed, isFalse);
  });

  testWidgets('records wait for the older read rather than show a smaller best',
      (tester) async {
    await seed(tester);
    api.hold = Completer();
    await show(tester, GymRecordsScreen(api: api, store: store));
    expect(find.byType(ListSkeleton), findsOneWidget);
    expect(find.text('100 sessions'), findsNothing);
    expect(find.textContaining('110'), findsNothing);

    api.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('101 sessions'), findsOneWidget);
  });

  testWidgets('a long history may take longer than one page is allowed',
      (tester) async {
    await seed(tester);
    api.hold = Completer();
    await show(tester, GymRecordsScreen(api: api, store: store));
    await tester.pump(const Duration(seconds: 40));
    expect(find.text(_failed), findsNothing);
    api.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text('101 sessions'), findsOneWidget);
  });

  testWidgets('a page that fills while records are open starts the older read',
      (tester) async {
    await seed(tester, count: 3);
    await show(tester, GymRecordsScreen(api: api, store: store));
    expect(api.reads, 0);
    await tester
        .runAsync(() => store.replaceFromServer(_page(kGymFetchLimit)));
    await tester.pump();
    await tester.pump();
    expect(api.reads, 1);
    expect(find.byType(ListSkeleton), findsNothing);
    expect(find.text('101 sessions'), findsOneWidget);
  });

  testWidgets('a failed older read hides every record, says so, and retries',
      (tester) async {
    await seed(tester);
    api.fail = true;
    await show(tester, GymRecordsScreen(api: api, store: store));
    expect(find.text(_failed), findsOneWidget);
    expect(find.text('100 sessions'), findsNothing);
    expect(find.textContaining('110'), findsNothing);

    api.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text(_failed), findsNothing);
    expect(find.text('101 sessions'), findsOneWidget);
  });

  testWidgets('signed out, a full store says so rather than waiting for ever',
      (tester) async {
    await seed(tester);
    await show(tester, GymRecordsScreen(api: null, store: store));
    expect(find.text(_failed), findsOneWidget);
    expect(find.byType(ListSkeleton), findsNothing);
  });

  testWidgets('an exercise waits, then without the rest lists its sessions only',
      (tester) async {
    await seed(tester);
    api
      ..hold = Completer()
      ..fail = true;
    await show(tester,
        GymExerciseScreen(api: api, store: store, exerciseName: 'Bench'));
    expect(find.byType(ListSkeleton), findsOneWidget);
    expect(find.text('110.0 kg × 5'), findsNothing);

    api.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text(_failed), findsOneWidget);
    expect(find.textContaining('× 5'), findsWidgets,
        reason: 'what was lifted that day is true whatever came before');
    expect(find.text('Heaviest'), findsNothing);
    expect(find.text('100 sessions'), findsNothing);
  });

  testWidgets('a deleted old workout stops holding the record', (tester) async {
    await seed(tester);
    await store.ensureOlderSets(api);
    expect(store.olderSets, hasLength(1));
    api.oldGone = true;
    await tester.runAsync(
        () => store.pullOne(api, 'old', mayWrite: () => true));
    expect(store.olderSets, isEmpty);
    expect(store.olderSetsMissing, isFalse);
  });

  testWidgets('told through another store over the same files, the app\'s own '
      'forgets it too', (tester) async {
    await seed(tester);
    await store.ensureOlderSets(api);
    LocalGymStore.app = store;
    addTearDown(() => LocalGymStore.app = null);
    api.oldGone = true;
    await tester.runAsync(() async {
      final other = LocalGymStore();
      await other.init(overrideDirectory: dir);
      await other.pullOne(api, 'old', mayWrite: () => true);
    });
    expect(store.olderSets, isEmpty);
  });

  testWidgets('a workout deleted while the read runs is not brought back by it',
      (tester) async {
    await seed(tester);
    api.hold = Completer();
    final read = store.ensureOlderSets(api);
    await tester.runAsync(() => store.dropGone('old'));
    api.hold!.complete();
    await read;
    expect(store.olderSetsMissing, isFalse);
    expect(store.olderSets, isEmpty);
  });

  testWidgets('an old workout opened here, then deleted here, is gone',
      (tester) async {
    await seed(tester);
    await store.ensureOlderSets(api);
    await tester.runAsync(() async {
      await store.pullOne(api, 'old', mayWrite: () => true);
      await store.deleteLocal('old');
      // What a sent delete leaves.
      store.rowsById.remove('old');
    });
    expect(store.olderSets, isEmpty);
  });

  testWidgets('a pull to refresh on the log asks for the older sets again',
      (tester) async {
    await seed(tester);
    await show(tester, GymScreen(api: api, store: store));
    await pumpUntil(tester, () => !store.olderSetsMissing,
        describe: 'the older sets');
    expect(store.olderSets, hasLength(1));
    final before = api.reads;

    api.oldGone = true;
    final refresh =
        tester.widget<RefreshIndicator>(find.byType(RefreshIndicator).first);
    unawaited(refresh.onRefresh());
    await pumpUntil(tester, () => api.reads > before,
        describe: 'the second read');
    await pumpUntil(tester, () => !store.olderSetsMissing,
        describe: 'its answer');
    expect(store.olderSets, isEmpty);
    await pumpUntilStoreWritesSettle(tester);
  });

  testWidgets('a session from the older read is fetched, then opens',
      (tester) async {
    await seed(tester);
    await show(tester,
        GymExerciseScreen(api: api, store: store, exerciseName: 'Bench'));
    final row = find.textContaining(RegExp(r'140.*× 5'));
    await tester.scrollUntilVisible(row, 600, maxScrolls: 200);
    await tester.tap(row);
    await pumpUntil(
        tester, () => find.byType(GymDetailScreen).evaluate().isNotEmpty,
        describe: 'the workout');
    expect(store.byId('old'), isNotNull);
    await pumpUntilStoreWritesSettle(tester);
  });

  for (final (what, gone, message) in [
    (
      'offline',
      false,
      "Couldn't open this workout. Check your connection and try again."
    ),
    ('deleted meanwhile', true, 'This workout has been deleted.'),
  ]) {
    testWidgets('an older session that cannot open says why: $what',
        (tester) async {
      await seed(tester);
      await show(tester,
          GymExerciseScreen(api: api, store: store, exerciseName: 'Bench'));
      final row = find.textContaining(RegExp(r'140.*× 5'));
      await tester.scrollUntilVisible(row, 600, maxScrolls: 200);
      api
        ..oldGone = gone
        ..failOpen = !gone;
      await tester.tap(row);
      await pumpUntil(tester, () => find.text(message).evaluate().isNotEmpty,
          describe: 'the message');
      expect(find.byType(GymDetailScreen), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await pumpUntilStoreWritesSettle(tester);
      await tester.pump(const Duration(seconds: 10));
    });
  }

  testWidgets('an exercise only the older sets hold is a failure, not "none"',
      (tester) async {
    await seed(tester);
    api.fail = true;
    await show(tester,
        GymExerciseScreen(api: api, store: store, exerciseName: 'Deadlift'));
    expect(find.text("Couldn't load this exercise's history."), findsOneWidget);
    expect(find.text(_failed), findsNothing);
    expect(find.text('No history for this exercise yet.'), findsNothing);
  });

  group('first launch after an update: synced workouts and no mark file', () {
    File mark() => File('${dir.path}/older_history.mark');

    Future<void> seedUnmarked(WidgetTester tester) async {
      await seed(tester, count: 3);
      await tester.runAsync(() async {
        mark().deleteSync();
        store = LocalGymStore();
        await store.init(overrideDirectory: dir);
      });
    }

    testWidgets('offline, records say they could not be checked and offer '
        'Retry', (tester) async {
      await seedUnmarked(tester);
      api.fail = true;
      await show(tester, GymRecordsScreen(api: api, store: store));
      expect(find.text(_failed), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('sessions'), findsNothing);
      expect(find.textContaining('110'), findsNothing);
    });

    testWidgets('offline, an exercise lists its sessions under the notice, '
        'with no headline', (tester) async {
      await seedUnmarked(tester);
      api.fail = true;
      await show(tester,
          GymExerciseScreen(api: api, store: store, exerciseName: 'Bench'));
      expect(find.text(_failed), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('× 5'), findsWidgets);
      expect(find.text('Heaviest'), findsNothing);
      expect(find.textContaining('sessions'), findsNothing);
    });

    testWidgets('online, one older read brings the records, and writes no mark',
        (tester) async {
      await seedUnmarked(tester);
      await show(tester, GymRecordsScreen(api: api, store: store));
      expect(api.reads, 1);
      // Up to now: with no mark, workouts newer than the ones here may be
      // missing too.
      expect(api.upTo!.isAfter(DateTime.utc(2026, 6, 1)), isTrue);
      expect(find.text(_failed), findsNothing);
      expect(find.byType(ListSkeleton), findsNothing);
      expect(find.textContaining('140'), findsWidgets);

      // Only an unwindowed refresh settles it: the next launch asks again.
      expect(mark().existsSync(), isFalse);
      late LocalGymStore next;
      await tester.runAsync(() async {
        next = LocalGymStore();
        await next.init(overrideDirectory: dir);
      });
      expect(next.olderSetsMissing, isTrue);
    });
  });

  group('a backup restored signed out (decisions § 3454)', () {
    Future<void> restored(WidgetTester tester) => tester.runAsync(() async {
          dir = Directory.systemTemp.createTempSync('gym_restored_');
          addTearDown(() => dir.deleteSync(recursive: true));
          store = LocalGymStore();
          api = _Api();
          await store.init(overrideDirectory: dir);
          await store.restoreFromBackup([
            for (final w in _page(3)) {'row': w.workout, 'sets': w.sets},
          ], mark: store.accountMark());
        });

    testWidgets('its records are shown for as long as nobody signs in',
        (tester) async {
      await restored(tester);
      await show(tester, GymRecordsScreen(api: null, store: store));
      expect(find.textContaining('110'), findsWidgets);
      expect(find.text(_failed), findsNothing);
    });

    testWidgets('the log, left open during the sign-in, drops its badges and '
        'reads the account', (tester) async {
      await restored(tester);
      api.account = null;
      await show(tester, GymScreen(api: api, store: store));
      expect(find.text('PR'), findsWidgets);
      expect(api.pageReads, 0);

      api
        ..account = 'u1'
        ..holdPage = Completer();
      store.onSignIn(api);
      await tester.pump();
      expect(find.text('PR'), findsNothing);
      expect(api.pageReads, 1);

      store.onSignIn(api);
      await tester.pump();
      expect(api.pageReads, 1);
      api.holdPage!.completeError(Exception('offline'));
      await tester.pump();
      await tester.pump();
    });

    testWidgets('signed in with no connection, records say they could not be '
        'checked, and Retry brings them', (tester) async {
      await restored(tester);
      api.fail = true;
      await show(tester, GymRecordsScreen(api: api, store: store));
      expect(find.text(_failed), findsOneWidget);
      expect(find.textContaining('110'), findsNothing);
      api.fail = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text(_failed), findsNothing);
      expect(find.textContaining('140'), findsWidgets);
    });

    testWidgets('an exercise still lists its restored sessions meanwhile',
        (tester) async {
      await restored(tester);
      api.fail = true;
      await show(tester,
          GymExerciseScreen(api: api, store: store, exerciseName: 'Bench'));
      expect(find.text(_failed), findsOneWidget);
      expect(find.textContaining('× 5'), findsWidgets);
      expect(find.text('Heaviest'), findsNothing);
    });
  });

  testWidgets('a workout keeps the record it can check', (tester) async {
    await seed(tester, count: 3);
    await show(
        tester, GymDetailScreen(api: api, store: store, workoutId: 'w0'));
    expect(find.text('Heaviest'), findsOneWidget);
  });

  testWidgets('a workout claims no record it could not check', (tester) async {
    await seed(tester);
    api.fail = true;
    await show(
        tester, GymDetailScreen(api: api, store: store, workoutId: 'w0'));
    expect(find.text(_failed), findsOneWidget);
    expect(find.text('Heaviest'), findsNothing);
  });

  testWidgets('next targets do not wait for the older read, then follow it',
      (tester) async {
    await seed(tester);
    await tester.runAsync(() => store.replaceFromServer(
        _page(kGymFetchLimit, routineId: 'r1'),
        fetchLimit: kGymFetchLimit));
    api.hold = Completer();
    await show(
        tester, GymDetailScreen(api: api, store: store, workoutId: 'w0'));
    expect(api.routineReads, [0]);
    api.fail = true;
    api.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(find.text(_failed), findsOneWidget);
    api
      ..fail = false
      ..routineReads.clear();
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(api.routineReads, [1]);
  });
}
