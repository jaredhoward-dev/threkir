import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/screens/routine_library_screen.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

Future<({LocalRoutineStore store, LocalGymStore gym, Directory dir})> _fixture(
    String tag) async {
  final dir = Directory.systemTemp.createTempSync('routine_lib_$tag');
  final store = LocalRoutineStore();
  await store.init(overrideDirectory: Directory('${dir.path}/routines'));
  final gym = LocalGymStore();
  await gym.init(overrideDirectory: Directory('${dir.path}/gym'));
  return (store: store, gym: gym, dir: dir);
}

Widget _app(LocalRoutineStore store, LocalGymStore gym, {ApiClient? api}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RoutineLibraryScreen(api: api, store: store, gymStore: gym),
    );

typedef _Detail = ({
  GymRoutineRow routine,
  List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
      exercises,
});

_Detail _detail(String id) => (
      routine: GymRoutineRow(
        id: id,
        authorId: 'u1',
        title: id,
        periodisation: 'none',
        exerciseCount: 1,
        isPublicTemplate: false,
        lastModifiedAt: DateTime.utc(2026, 5, 1),
        createdAt: DateTime.utc(2026, 5, 1),
      ),
      exercises: [
        (
          exercise: GymRoutineExerciseRow(
            id: '$id-e',
            routineId: id,
            exerciseName: 'Row',
            exerciseKey: 'row',
            position: 0,
            modality: 'weight_reps',
            progression: 'none',
            progressionParams: const <String, dynamic>{},
          ),
          sets: const [],
        ),
      ],
    );

class _Api extends ApiClient {
  _Api(this.answer);
  final Future<List<_Detail>> Function() answer;
  bool answered = false;

  @override
  String? get userId => 'u1';

  @override
  Future<List<_Detail>> fetchAllGymRoutines() async {
    try {
      return await answer();
    } finally {
      answered = true;
    }
  }
}

void main() {
  setUpAll(() => initializeDateFormatting());

  worstCaseTestWidgets('the routine cards', (tester, locale) async {
    final f = await _fixture('wc');
    addTearDown(() => f.dir.deleteSync(recursive: true));
    await tester.runAsync(() => f.store.replaceFromServer([
          (
            routine: <String, dynamic>{
              'id': 'r-1',
              'title': 'Upper body push with a long accessory finisher',
              'exercise_count': 12,
              'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
              'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
            },
            exercises: const [],
          ),
        ]));
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: RoutineLibraryScreen(api: null, store: f.store, gymStore: f.gym),
    ));
    await tester.pump();
    await walkScrollable(tester, primaryScrollable(), 'Routines');
  });

  testWidgets('empty library renders the self-hiding onboarding state',
      (tester) async {
    final f = await _fixture('empty');
    try {
      await tester.pumpWidget(_app(f.store, f.gym));
      await tester.pump();
      expect(find.text('No routines yet'), findsOneWidget);
      // No routine rows.
      expect(find.byType(Card), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a seeded routine renders a row with title + exercise count',
      (tester) async {
    final f = await _fixture('seeded');
    try {
      await tester.runAsync(() => f.store.replaceFromServer([
            (
              routine: <String, dynamic>{
                'id': 'r-1',
                'title': 'Push day A',
                'exercise_count': 2,
                'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
                'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
              },
              exercises: [
                StoredRoutineExercise(
                    exerciseName: 'Bench', exerciseKey: 'bench', sets: const []),
                StoredRoutineExercise(
                    exerciseName: 'Press', exerciseKey: 'press', sets: const []),
              ],
            ),
          ]));
      await tester.pumpWidget(_app(f.store, f.gym));
      await tester.pump();
      expect(find.text('Push day A'), findsOneWidget);
      expect(find.text('2 exercises'), findsOneWidget);
      expect(find.text('No routines yet'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  Map<String, dynamic> row(String id) => _detail(id).routine.toJson();

  testWidgets('opening it brings every routine and drops one deleted elsewhere',
      (tester) async {
    final f = await _fixture('whole');
    addTearDown(() => f.dir.deleteSync(recursive: true));
    await tester.runAsync(() => f.store.replaceFromServer([
          (routine: row('gone'), exercises: const []),
          (routine: row('r0'), exercises: const []),
        ]));
    final api =
        _Api(() async => [for (var i = 0; i < 150; i++) _detail('r$i')]);
    await tester.pumpWidget(_app(f.store, f.gym, api: api));
    await pumpUntil(tester, () => f.store.rowsById.length == 150,
        describe: 'the routines read');
    await tester.runAsync(f.store.debugWritesSettled);
    expect(f.store.byId('gone'), isNull);
    for (final r in f.store.routines) {
      expect(r.exercises.single.exerciseName, 'Row');
    }
  });

  testWidgets('a read that fails leaves the routines held here',
      (tester) async {
    final f = await _fixture('failed');
    addTearDown(() => f.dir.deleteSync(recursive: true));
    await tester.runAsync(() => f.store.replaceFromServer([
          (routine: row('kept'), exercises: const []),
        ]));
    final api = _Api(() async => throw const SocketException('no network'));
    await tester.pumpWidget(_app(f.store, f.gym, api: api));
    await pumpUntil(tester, () => api.answered, describe: 'the refused read');
    await tester.runAsync(f.store.debugWritesSettled);
    await tester.pump();
    expect(f.store.rowsById.keys, ['kept']);
    expect(find.text('kept'), findsOneWidget);
  });
}
