import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/gym_logged_history.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/screens/gym_session_screen.dart';

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

Map<String, dynamic> _older(String lift, int index, num reps, num weight,
        String type, num? rpe) =>
    {
      'id': '$lift-$index',
      'workout_id': 'old',
      'set_index': index,
      'exercise_name': lift,
      'reps': reps,
      'weight_kg': weight,
      'rpe': rpe,
      'set_type': type,
      'gym_workouts': {'started_at': '2024-03-01T08:00:00+00:00'},
    };

/// The squat and the row were last done behind the newest hundred workouts, each
/// with a ramp-up short of the target reps.
class _Api extends ApiClient {
  bool fail = false;
  int reads = 0;
  Completer<void>? hold;

  @override
  String? get userId => 'u1';

  @override
  Future<List<Map<String, dynamic>>> fetchGymSetsUpTo(DateTime at) async {
    reads++;
    await hold?.future;
    if (fail) throw Exception('offline');
    return [
      _older('Squat', 0, 3, 60, 'warmup', null),
      _older('Squat', 1, 5, 100, 'working', 8),
      _older('Row', 2, 3, 40, 'warmup', null),
      _older('Row', 3, 5, 70, 'working', 8),
    ];
  }
}

StoredRoutineExercise _lift(String name, double weight) => StoredRoutineExercise(
      exerciseName: name,
      exerciseKey: name.toLowerCase(),
      progression: 'linear',
      sets: [
        StoredRoutineSet(targetRepsMin: 5, targetWeightKg: weight, restS: 0),
      ],
    );

final _routine = StoredRoutine(
  row: {'id': 'routine-1', 'title': 'Legs and back', 'exercise_count': 2},
  exercises: [_lift('Squat', 50), _lift('Row', 30)],
  syncState: RoutineSyncState.synced,
);

void main() {
  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
  });

  late LocalGymStore store;
  late _Api api;

  Future<void> seed(WidgetTester tester, {int count = kGymFetchLimit}) =>
      tester.runAsync(() async {
        final dir = Directory.systemTemp.createTempSync('gym_older_lift_');
        addTearDown(() => dir.deleteSync(recursive: true));
        store = LocalGymStore();
        api = _Api();
        await store.init(overrideDirectory: dir);
        await store.replaceFromServer([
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
                {'exercise_name': 'Bench', 'reps': 5, 'weight_kg': 100},
              ],
            ),
        ], fetchLimit: kGymFetchLimit);
      });

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: GymSessionScreen(api: api, routine: _routine, gymStore: store),
    ));
    await tester.pump();
  }

  String weight(WidgetTester tester) => tester
      .widget<TextField>(find.widgetWithText(TextField, 'kg'))
      .controller!
      .text;

  Future<void> completeSet(WidgetTester tester) async {
    await tester.tap(find.widgetWithText(FilledButton, 'Complete set'));
    await tester.pump();
  }

  testWidgets('older sets already read are suggested from at the start',
      (tester) async {
    await seed(tester);
    await store.ensureOlderSets(api);
    await show(tester);
    expect(weight(tester), '102.5');
    expect(api.reads, 1);
    final squat = gymLoggedHistory(store)
        .where((s) => s.exerciseName == 'Squat')
        .toList();
    expect([for (final s in squat) (s.setType, s.rpe)],
        [('warmup', null), ('working', 8)]);
  });

  testWidgets('a session starts before the read and takes its answer',
      (tester) async {
    await seed(tester);
    api.hold = Completer();
    await show(tester);
    expect(weight(tester), '50.0');
    api.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(weight(tester), '102.5');
    await completeSet(tester);
    expect(weight(tester), '72.5');
    expect(api.reads, 1);
  });

  testWidgets('a set typed into is left alone, the next lift is not',
      (tester) async {
    await seed(tester);
    api.hold = Completer();
    await show(tester);
    await tester.enterText(find.widgetWithText(TextField, 'kg'), '55');
    api.hold!.complete();
    await tester.pump();
    await tester.pump();
    expect(weight(tester), '55');
    await completeSet(tester);
    expect(weight(tester), '72.5');
  });

  testWidgets('a failed read leaves the routine\'s own targets', (tester) async {
    await seed(tester);
    api.fail = true;
    await show(tester);
    await tester.pump();
    expect(weight(tester), '50.0');
    await completeSet(tester);
    expect(weight(tester), '30.0');
  });

  testWidgets('a store that holds everything asks for nothing', (tester) async {
    await seed(tester, count: 3);
    await show(tester);
    expect(weight(tester), '50.0');
    expect(api.reads, 0);
  });

  testWidgets('restored workouts not sent yet do not stand for the account '
      'signed in since', (tester) async {
    await tester.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('gym_older_lift_');
      addTearDown(() => dir.deleteSync(recursive: true));
      store = LocalGymStore();
      api = _Api();
      await store.init(overrideDirectory: dir);
      await store.restoreFromBackup([
        {
          'row': {'id': 'mine', 'started_at': '2026-06-01T00:00:00Z'},
          'sets': <Map<String, dynamic>>[],
        },
      ], mark: store.accountMark());
    });
    await show(tester);
    await tester.pump();
    await tester.pump();
    expect(api.reads, 1);
    expect(weight(tester), '102.5');
  });
}
