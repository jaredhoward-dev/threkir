import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/gym_detail_screen.dart';
import '../lib/screens/gym_exercise_screen.dart';
import '../lib/screens/gym_records_screen.dart';
import '../lib/screens/gym_screen.dart' show gymFullSetHistory, gymPrWorkoutIds;

const _failed =
    "Couldn't load your older workouts, so some records and sessions may be missing.";

/// Answers the sets older than the store's page, or fails.
class _Api extends ApiClient {
  bool fail = false;
  int reads = 0;
  DateTime? upTo;

  @override
  String? get userId => 'u1';

  @override
  Future<List<Map<String, dynamic>>> fetchGymSetsUpTo(DateTime at) async {
    reads++;
    upTo = at;
    if (fail) throw Exception('offline');
    return [
      _olderSet('old', 'Bench', 140),
      // The newest page's own oldest workout comes back too.
      _olderSet('w99', 'Bench', 100),
    ];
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
        int count) =>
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

  testWidgets('records keep what loaded, say the rest did not, and retry',
      (tester) async {
    await seed(tester);
    api.fail = true;
    await show(tester, GymRecordsScreen(api: api, store: store));
    expect(find.text(_failed), findsOneWidget);
    expect(find.text('100 sessions'), findsOneWidget);

    api.fail = false;
    await tester.tap(find.text('Retry'));
    await tester.pump();
    await tester.pump();
    expect(find.text(_failed), findsNothing);
    expect(find.text('101 sessions'), findsOneWidget);
  });

  testWidgets('an exercise only the older sets hold is a failure, not "none"',
      (tester) async {
    await seed(tester);
    api.fail = true;
    await show(tester,
        GymExerciseScreen(api: api, store: store, exerciseName: 'Deadlift'));
    expect(find.text(_failed), findsOneWidget);
    expect(find.text('No history for this exercise yet.'), findsNothing);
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
}
