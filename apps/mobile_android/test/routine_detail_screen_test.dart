import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show PageHeading;
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import '../lib/auth_stream_error.dart' show appNavigatorKey;
import '../lib/backend_timeout.dart' show kLocalSaveSyncWait;
import '../lib/exercise_demo_gate.dart';
import '../lib/gym_routine_edit_gate.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/routine_delete_refused.dart';
import '../lib/gym_session_draft.dart';
import '../lib/screens/routine_detail_screen.dart';
import '../lib/social_service.dart';
import 'exercise_demo_gate_on.dart';
import 'pump_until.dart';
import 'worst_case_layout.dart';

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

Future<({LocalRoutineStore store, LocalGymStore gym, Directory dir})> _fixture(
    String tag) async {
  final dir = Directory.systemTemp.createTempSync('routine_detail_$tag');
  final store = LocalRoutineStore();
  await store.init(overrideDirectory: Directory('${dir.path}/routines'));
  final gym = LocalGymStore();
  await gym.init(overrideDirectory: Directory('${dir.path}/gym'));
  return (store: store, gym: gym, dir: dir);
}

Widget _app(LocalRoutineStore store, LocalGymStore gym, String id,
        {SocialService? social, String? viewerId, ApiClient? api}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RoutineDetailScreen(
          api: api,
          store: store,
          gymStore: gym,
          routineId: id,
          social: social,
          viewerIdOverride: viewerId),
    );

class _FakeSocial extends SocialService {
  final List<ClubView> clubs;
  bool fails = false;
  _FakeSocial(this.clubs);
  @override
  Future<List<ClubView>> fetchMyClubs() async =>
      fails ? throw Exception('offline') : clubs;
}

class _HistoryApi extends ApiClient {
  _HistoryApi({this.aggregate, this.throwUntilCall = 0});

  final Map<String, dynamic>? aggregate;
  final int throwUntilCall;
  int calls = 0;
  int? lastRecentLimit;

  @override
  Future<Map<String, dynamic>> fetchGymRoutineHistory(
    String routineId, {
    int recentLimit = 5,
  }) async {
    calls++;
    lastRecentLimit = recentLimit;
    if (calls <= throwUntilCall) throw StateError('offline');
    return aggregate ?? _aggregate(const []);
  }
}

/// Row security answers a refused delete with no rows; the client turns that
/// into [GymRoutineDeleteRefused].
class _DeleteApi extends _HistoryApi {
  _DeleteApi({required this.refuse});

  final bool refuse;
  final deleted = <String>[];

  /// Holds the answer back, for a server slower than the screen waits.
  Completer<void>? hold;
  bool asked = false;

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteGymRoutine(String id) async {
    asked = true;
    await hold?.future;
    if (refuse) throw GymRoutineDeleteRefused(id);
    deleted.add(id);
  }
}

Map<String, dynamic> _session(String id, String startedAt,
        {String? title, Object? metadata}) =>
    <String, dynamic>{
      'id': id,
      'started_at': startedAt,
      'title': title,
      'metadata': metadata ?? <String, dynamic>{},
    };

/// One `gym_routine_history` row. The tallies default to what the RPC would
/// report for exactly these rows, so a case that only cares about rendering
/// doesn't have to restate them; a case about the count outrunning the page
/// overrides them.
Map<String, dynamic> _aggregate(
  List<Map<String, dynamic>> recent, {
  int? sessionCount,
  String? lastPerformedAt,
  int? gradedCount,
  int? completedCount,
}) {
  const graded = {'completed', 'partial', 'abandoned'};
  final performed = [
    for (final r in recent)
      if ((r['metadata'] as Map?)?['gym_session_draft'] is! Map) r,
  ]..sort((a, b) =>
      (b['started_at'] as String).compareTo(a['started_at'] as String));
  final verdicts = [
    for (final r in performed) (r['metadata'] as Map?)?['gym_adherence'],
  ];
  return <String, dynamic>{
    'session_count': sessionCount ?? performed.length,
    'last_performed_at': lastPerformedAt ??
        (performed.isEmpty ? null : performed.first['started_at']),
    'graded_count':
        gradedCount ?? verdicts.where(graded.contains).length,
    'completed_count':
        completedCount ?? verdicts.where((v) => v == 'completed').length,
    'recent_sessions': recent,
  };
}

class _EditApi extends _HistoryApi {
  _EditApi(this.answer);

  static const newer = '2026-07-01T00:00:00.000Z';
  GymRoutineSaveStatus answer;
  final versions = <String>[];

  @override
  Future<({GymRoutineSaveStatus status, String? lastModifiedAt})>
      saveGymRoutine({
    required String id,
    required String expectedLastModifiedAt,
    required String title,
    String? notes,
    required List<Map<String, dynamic>> exercises,
  }) async {
    versions.add(expectedLastModifiedAt);
    return (
      status: answer,
      lastModifiedAt: answer == GymRoutineSaveStatus.gone ? null : newer,
    );
  }

  @override
  Future<
      ({
        GymRoutineRow routine,
        List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
            exercises,
      })?> fetchGymRoutineDetail(String id) async => null;

  @override
  Future<GymRoutineRow> createGymRoutine({
    String? id,
    required String title,
    String? notes,
    DateTime? lastModifiedAt,
    List<GymRoutineExerciseInput> exercises = const [],
  }) async =>
      GymRoutineRow.fromJson(
          {..._row(id!, title, authorId: 'me'), 'periodisation': 'none'});
}

class _PolicyApi extends _HistoryApi {
  _PolicyApi({required this.android, required this.ios});

  final String android;
  final String ios;
  final asked = <String>[];

  @override
  Future<AppVersionPolicy?> fetchAppVersionPolicy(String platform) async {
    asked.add(platform);
    return AppVersionPolicy(
        minimum: platform == 'android' ? android : ios);
  }
}

ClubView _club(String id, String name, String role) => ClubView(
      row: ClubRow(kind: 'club', shadowHidden: false, 
        id: id,
        ownerId: 'owner',
        name: name,
        slug: name.toLowerCase(),
        isPublic: true,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
        joinPolicy: 'open',
        memberCount: 3,
        isVerified: false,
        requiresActivityWaiver: false,
      ),
      memberCount: 3,
      viewerRole: role,
      viewerStatus: 'active',
      joinPolicy: 'open',
    );

Map<String, dynamic> _row(String id, String title,
        {String? authorId, String? clubId, bool isPublic = false}) =>
    <String, dynamic>{
      'id': id,
      'author_id': authorId,
      'club_id': clubId,
      'is_public_template': isPublic,
      'title': title,
      'exercise_count': 1,
      'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
      'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
    };

List<({Map<String, dynamic> routine, List<StoredRoutineExercise> exercises})>
    _seed(Map<String, dynamic> row) => [
          (
            routine: row,
            exercises: [
              StoredRoutineExercise(
                exerciseName: 'Squat',
                exerciseKey: 'squat',
                sets: [StoredRoutineSet(targetRepsMin: 5, targetWeightKg: 100)],
              ),
            ],
          ),
        ];

void main() {
  testWidgets('an exercise with a drawing gets the way to its how-to, only '
      'behind the gate', (tester) async {
    final f = await _fixture('howto');
    try {
      await tester.runAsync(() => f.store.replaceFromServer([
            (
              routine: <String, dynamic>{
                'id': 'r-1',
                'title': 'Leg day',
                'exercise_count': 2,
                'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
                'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
              },
              exercises: [
                StoredRoutineExercise(
                  exerciseName: 'Squat',
                  exerciseKey: 'squat',
                  sets: [StoredRoutineSet(targetRepsMin: 5)],
                ),
                StoredRoutineExercise(
                  exerciseName: 'Hip Thrust',
                  exerciseKey: 'hip thrust',
                  sets: [StoredRoutineSet(targetRepsMin: 5)],
                ),
              ],
            ),
          ]));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1'));
      await tester.pump();
      expect(find.text('Squat'), findsOneWidget);
      expect(find.text('Hip Thrust'), findsOneWidget);
      expect(exerciseHowToEntry, findsNothing);

      exerciseDemosOnFor(['Squat']);
      await tester.pump();
      expect(exerciseHowToEntry, findsOneWidget);
      expect(find.byKey(const Key('exercise-demo-figure')), findsNothing);

      exerciseDemosGateValue.value = false;
      await tester.pump();
      expect(exerciseHowToEntry, findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  worstCaseTestWidgets('Routine detail', (tester, locale) async {
    final f = await _fixture('wc');
    addTearDown(() => f.dir.deleteSync(recursive: true));
    await tester.runAsync(() => f.store.replaceFromServer([
          (
            routine: _row('r-wc',
                'Upper body strength and conditioning, heavy week four',
                authorId: 'me'),
            exercises: [
              StoredRoutineExercise(
                exerciseName: 'Barbell Romanian deadlift with pause at knee',
                exerciseKey: 'romanian_deadlift',
                supersetGroup: 1,
                supersetOrder: 0,
                progression: 'double_progression',
                sets: [
                  StoredRoutineSet(
                      setType: 'warmup', targetRepsMin: 5, targetWeightKg: 60),
                  StoredRoutineSet(
                      targetRepsMin: 8,
                      targetRepsMax: 12,
                      targetWeightKg: 142.5,
                      targetRpe: 8.5,
                      restS: 180),
                ],
              ),
              StoredRoutineExercise(
                exerciseName: 'Weighted plank hold',
                exerciseKey: 'plank',
                supersetGroup: 1,
                supersetOrder: 1,
                modality: 'duration',
                sets: [StoredRoutineSet(targetDurationS: 95)],
              ),
              StoredRoutineExercise(
                exerciseName: 'Rowing machine intervals',
                exerciseKey: 'row',
                modality: 'distance_duration',
                sets: [
                  StoredRoutineSet(targetDistanceM: 2000, targetDurationS: 480),
                ],
              ),
            ],
          ),
        ]));
    final api = _HistoryApi(
      aggregate: _aggregate([
        _session('s1', '2026-05-03T09:00:00Z',
            title: 'Upper body strength and conditioning, heavy week four',
            metadata: {'routine_id': 'r-wc', 'gym_adherence': 'partial'}),
        _session('s2', '2026-04-26T09:00:00Z',
            metadata: {'routine_id': 'r-wc', 'gym_adherence': 'completed'}),
      ]),
    );
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: RoutineDetailScreen(
        api: api,
        store: f.store,
        gymStore: f.gym,
        routineId: 'r-wc',
        social: _FakeSocial(const []),
        viewerIdOverride: 'me',
      ),
    ));
    await pumpUntil(tester, () => api.calls > 0,
        describe: 'the routine history read');
    await tester.pump();
    await walkScrollable(tester, primaryScrollable(), 'Routine detail');
  });

  testWidgets('renders planned targets + the Start FAB', (tester) async {
    final f = await _fixture('targets');
    try {
      await tester.runAsync(() => f.store.replaceFromServer([
            (
              routine: <String, dynamic>{
                'id': 'r-1',
                'title': 'Leg day',
                'exercise_count': 1,
                'last_modified_at': DateTime.utc(2026, 5, 1).toIso8601String(),
                'created_at': DateTime.utc(2026, 5, 1).toIso8601String(),
              },
              exercises: [
                StoredRoutineExercise(
                  exerciseName: 'Squat',
                  exerciseKey: 'squat',
                  supersetGroup: 1,
                  supersetOrder: 0,
                  progression: 'linear',
                  sets: [
                    StoredRoutineSet(
                        setType: 'warmup', targetRepsMin: 5, targetWeightKg: 100),
                    StoredRoutineSet(
                        targetRepsMin: 8, targetRepsMax: 12, targetWeightKg: 80),
                  ],
                ),
              ],
            ),
          ]));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1'));
      await tester.pump();

      expect(find.descendant(of: find.byType(PageHeading), matching: find.text('Leg day')),
          findsOneWidget);
      expect(find.text('Squat'), findsOneWidget);
      // Modality-aware target: reps × weight (single combined cell).
      expect(find.text('5 × 100.0 kg'), findsOneWidget);
      expect(find.text('8–12 × 80.0 kg'), findsOneWidget);
      // Set type + superset badge + progression chip render (P2/P4).
      expect(find.text('Warm-up'), findsOneWidget);
      expect(find.text('Superset 1'), findsOneWidget);
      expect(find.text('Linear'), findsOneWidget);
      // ONE primary action, matching web's single Start: the guided runner.
      // The P1 prefill-only 'Start routine' FAB used to stack above it with
      // nothing distinguishing the two.
      expect(find.text('Start session'), findsOneWidget);
      expect(find.text('Start routine'), findsNothing);
      expect(find.byType(FloatingActionButton), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  group('delete', () {
    setUp(() => LocalRoutineStore.onDeleteRefused = showRoutineDeleteRefused);
    tearDown(() => LocalRoutineStore.onDeleteRefused = null);

    // The app's own navigator, under which the notice is shown.
    Widget hosted(LocalRoutineStore store, LocalGymStore gym, ApiClient api) =>
        MaterialApp(
          navigatorKey: appNavigatorKey,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => RoutineDetailScreen(
                    api: api,
                    store: store,
                    gymStore: gym,
                    routineId: 'r-1',
                    viewerIdOverride: 'me',
                  ),
                ),
              ),
              child: const Text('open routine'),
            ),
          ),
        );

    Future<void> confirmDelete(WidgetTester tester) async {
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Delete')));
    }

    testWidgets('is offered to the author and for a routine not synced yet',
        (tester) async {
      final f = await _fixture('delete_offered');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      late String localId;
      await tester.runAsync(() async {
        await f.store.replaceFromServer(_seed(_row('r-1', 'Mine', authorId: 'me')));
        localId = (await f.store.createLocal(mark: f.store.accountMark(), title: 'Built here')).id;
      });
      for (final id in ['r-1', localId]) {
        await tester.pumpWidget(
            KeyedSubtree(key: ValueKey(id), child: _app(f.store, f.gym, id, viewerId: 'me')));
        await tester.pump();
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        expect(find.text('Delete'), findsOneWidget, reason: id);
      }
    });

    testWidgets('is not offered for someone else\'s routine', (tester) async {
      final f = await _fixture('delete_hidden');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Theirs', authorId: 'them'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me'));
      await tester.pump();
      expect(find.text('Squat'), findsOneWidget);
      expect(find.byTooltip('More'), findsNothing,
          reason: 'Delete is the only action the menu holds');
    });

    testWidgets('the server refuses is reported, and the routine stays',
        (tester) async {
      final f = await _fixture('delete_refused');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(
          hosted(f.store, f.gym, _DeleteApi(refuse: true)));
      await tester.tap(find.text('open routine'));
      await tester.pumpAndSettle();
      await confirmDelete(tester);
      await pumpUntil(tester,
          () => tester.any(find.textContaining('delete this routine.')),
          describe: 'the failure banner');
      expect(find.text('Routine deleted'), findsNothing);
      expect(find.text('Squat'), findsOneWidget);
      final kept = f.store.byId('r-1')!;
      expect(kept.syncState, RoutineSyncState.synced);
      expect(kept.lastModifiedAt, DateTime.utc(2026, 5, 1),
          reason: 'a later stamp would shut out the server copy');
    });

    testWidgets('the server refuses after the screen has gone is still reported',
        (tester) async {
      final f = await _fixture('delete_refused_late');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      final api = _DeleteApi(refuse: true)..hold = Completer<void>();
      await tester.pumpWidget(hosted(f.store, f.gym, api));
      await tester.tap(find.text('open routine'));
      await tester.pumpAndSettle();
      await confirmDelete(tester);
      await pumpUntil(tester, () => api.asked,
          describe: 'the delete to reach the server');
      await tester.pump(kLocalSaveSyncWait);
      await pumpUntil(tester,
          () => tester.any(find.textContaining('Deleted on this phone.')),
          describe: 'the screen to stop waiting for the server');
      await tester.pumpAndSettle();
      expect(find.text('open routine'), findsOneWidget);
      expect(f.store.byId('r-1'), isNull);

      api.hold!.complete();
      await pumpUntil(
          tester,
          () => tester.any(
              find.textContaining(RegExp('^Push day · .*delete this routine'))),
          describe: 'the notice that the routine was kept');
      expect(f.store.byId('r-1')?.syncState, RoutineSyncState.synced);
    });

    testWidgets('asked before a sign-out says nothing was deleted',
        (tester) async {
      final f = await _fixture('delete_signed_out');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      final api = _DeleteApi(refuse: false);
      await tester.pumpWidget(hosted(f.store, f.gym, api));
      await tester.tap(find.text('open routine'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.runAsync(f.store.clear);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Delete')));
      await pumpUntil(
          tester,
          () => tester.any(
              find.text('You were signed out, so nothing was deleted.')),
          describe: 'the banner');
      expect(find.text('Routine deleted'), findsNothing);
      expect(api.asked, isFalse);
    });

    testWidgets('the server accepts removes it', (tester) async {
      final f = await _fixture('delete_ok');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      final api = _DeleteApi(refuse: false);
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await confirmDelete(tester);
      await pumpUntil(tester, () => tester.any(find.text('Routine deleted')),
          describe: 'the deleted banner');
      expect(api.deleted, ['r-1']);
      expect(f.store.byId('r-1'), isNull);
    });
  });

  group('the version policy', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      gymRoutineEditGate.debugReset();
    });
    tearDown(gymRoutineEditGate.debugReset);

    Future<void> open(WidgetTester tester, _PolicyApi api) async {
      final f = await _fixture('policy');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester
          .pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await pumpUntil(tester, () => api.asked.length == 2,
          describe: 'both minimum versions to be read');
      await tester.pumpAndSettle();
    }

    testWidgets('that retires both old builds brings Edit', (tester) async {
      await open(tester, _PolicyApi(android: '99.0.0', ios: '99.0.0'));
      expect(find.byTooltip('Edit'), findsOneWidget);
    });

    testWidgets('that still lets one of them run keeps Edit away',
        (tester) async {
      await open(
          tester,
          _PolicyApi(
              android: '99.0.0', ios: kLastVersionsResumingByPosition['ios']!));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      expect(find.byTooltip('Edit'), findsNothing);
    });
  });

  group('edit', () {
    setUp(() => gymRoutineEditGate.value = true);
    tearDown(() => gymRoutineEditGate.value = false);

    Future<LocalRoutineStore> show(
      WidgetTester tester, {
      String authorId = 'me',
      ApiClient? api,
      Future<void> Function(LocalRoutineStore store)? before,
    }) async {
      final f = await _fixture('edit');
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.runAsync(() async {
        await f.store
            .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: authorId)));
        await before?.call(f.store);
      });
      await tester
          .pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      return f.store;
    }

    Future<void> refusedEdit(LocalRoutineStore store, _EditApi api) async {
      final opened = store.byId('r-1')!;
      await store.updateLocal(opened,
          mark: store.accountMark(),
          title: 'Mine',
          exercises: opened.exercises);
      await store.syncWithServer(api);
      expect(store.byId('r-1')!.conflict, isNotNull);
    }

    testWidgets('is offered to the author once older versions have retired',
        (tester) async {
      await show(tester);
      expect(find.byTooltip('Edit'), findsOneWidget);
    });

    testWidgets('is not offered before that', (tester) async {
      gymRoutineEditGate.value = false;
      await show(tester);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsOneWidget);
      expect(find.text('Edit'), findsNothing);
      expect(find.byTooltip('Edit'), findsNothing);
    });

    testWidgets('is not offered for someone else\'s routine', (tester) async {
      await show(tester, authorId: 'them');
      expect(find.text('Squat'), findsOneWidget);
      expect(find.byTooltip('Edit'), findsNothing);
    });

    testWidgets('opens the routine in the form and saves it on this phone',
        (tester) async {
      final store = await show(tester);
      await tester.tap(find.byTooltip('Edit'));
      await tester.pumpAndSettle();
      expect(find.text('Edit routine'), findsWidgets);
      await tester.enterText(
          find.widgetWithText(TextField, 'Push day'), 'Chest day');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.ensureVisible(find.text('Save routine'));
      await tester.pump();
      await tester.tap(find.text('Save routine'));
      await pumpUntil(tester, () => tester.any(find.text('Routine saved')),
          describe: 'the saved banner');
      expect(store.byId('r-1')!.title, 'Chest day');
      expect(store.byId('r-1')!.syncState, RoutineSyncState.pendingUpdate);
    });

    testWidgets('a routine changed elsewhere asks which version to keep',
        (tester) async {
      final api = _EditApi(GymRoutineSaveStatus.changed);
      final store =
          await show(tester, api: api, before: (s) => refusedEdit(s, api));
      expect(find.text('This routine changed while you were editing'),
          findsOneWidget);
      expect(find.byTooltip('Edit'), findsNothing,
          reason: 'the refused edit is answered first');
      api.answer = GymRoutineSaveStatus.saved;
      await tester.tap(find.text('Save mine over it'));
      await pumpUntil(tester, () => tester.any(find.text('Routine saved')),
          describe: 'the edit saved over the newer version');
      expect(store.byId('r-1')!.syncState, RoutineSyncState.synced);
      expect(api.versions.last, _EditApi.newer);
      expect(find.text('This routine changed while you were editing'),
          findsNothing);
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });

    testWidgets('a routine deleted elsewhere can be saved as a new one',
        (tester) async {
      final api = _EditApi(GymRoutineSaveStatus.gone);
      final store =
          await show(tester, api: api, before: (s) => refusedEdit(s, api));
      expect(find.text('This routine was deleted while you were editing'),
          findsOneWidget);
      await tester.tap(find.text('Save as a new routine'));
      await pumpUntil(tester, () => store.byId('r-1') == null,
          describe: 'the old routine to go');
      await pumpUntil(tester, () => tester.any(find.text('Routine saved')),
          describe: 'the saved banner');
      expect(store.routines.single.title, 'Mine');
      await tester.pumpAndSettle(const Duration(seconds: 10));
    });
  });

  group('Start with a session of the routine unfinished (decisions § 3377)', () {
    setUp(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());

    const snapshot = <String, Object?>{
      'saved_at': '2026-03-01T10:05:00.000Z',
      'results': [
        {'status': 'completed', 'reps': 5, 'weight_kg': 80.0},
      ],
    };
    const step = {
      'exercise_name': 'Bench',
      'exercise_key': 'bench',
      'set_type': 'working',
      'target_reps_min': 5,
      'target_weight_kg': 80.0,
      'rest_s': 0,
    };
    final withSteps = <String, Object?>{
      ...snapshot,
      'steps': [
        {...step, 'set_index': 0},
        {...step, 'set_index': 1},
      ],
    };

    Future<({LocalRoutineStore store, LocalGymStore gym, Directory dir})> open(
      WidgetTester tester, {
      required Map<String, Object?> draft,
      String draftRoutine = 'r-1',
      bool edited = false,
    }) async {
      late final ({LocalRoutineStore store, LocalGymStore gym, Directory dir}) f;
      await tester.runAsync(() async {
        f = await _fixture('unfinished');
        await f.store.upsertFromServer(
          {
            'id': 'r-1',
            'title': 'Bench day',
            'exercise_count': 1,
            'last_modified_at': edited
                ? '2026-03-01T11:00:00.000Z'
                : '2026-03-01T09:00:00.000Z',
          },
          [
            if (edited)
              StoredRoutineExercise(
                exerciseName: 'Row',
                exerciseKey: 'row',
                sets: [StoredRoutineSet(targetRepsMin: 8, restS: 0)],
              ),
            StoredRoutineExercise(
              exerciseName: 'Bench',
              exerciseKey: 'bench',
              sets: [
                for (var i = 0; i < 2; i++)
                  StoredRoutineSet(
                      targetRepsMin: 5, targetWeightKg: 80, restS: 0),
              ],
            ),
          ],
        );
        await f.gym.createLocal(
          mark: f.gym.accountMark(),
          title: 'Bench day',
          startedAt: DateTime.utc(2026, 3, 1, 10),
          durationS: 300,
          sets: const [
            (
              exerciseName: 'Bench',
              reps: 5,
              weightKg: 80.0,
              rpe: null,
              setType: 'working',
              durationS: null,
              exerciseId: null,
            ),
          ],
          metadata: {
            'routine_id': draftRoutine,
            'gym_session_draft': draft,
          },
        );
      });
      addTearDown(() => f.dir.deleteSync(recursive: true));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1'));
      await tester.pump();
      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      return f;
    }

    testWidgets('carries it on, and finishing leaves one workout',
        (tester) async {
      final f = await open(tester, draft: withSteps, edited: true);
      expect(find.text('Set 2 of 2 · 2 of 2 in session'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Complete set'));
      await tester.pump();
      await tester.tap(find.text('Finish'));
      await pumpUntil(
        tester,
        () => !hasGymSessionDraft(f.gym.workouts.first.row['metadata']),
        describe: 'the draft to become a finished workout',
      );
      expect(f.gym.workouts.single.sets, hasLength(2));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('carries on one saved by an older app when it still fits',
        (tester) async {
      await open(tester, draft: snapshot);
      expect(find.text('Set 2 of 2 · 2 of 2 in session'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('another routine\'s session does not stop a fresh start',
        (tester) async {
      await open(tester, draft: withSteps, draftRoutine: 'r-2');
      expect(find.text('Set 1 of 2 · 1 of 2 in session'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('one the routine has moved on from is asked about, not resumed',
        (tester) async {
      final f = await open(tester, draft: snapshot, edited: true);
      expect(find.text('This routine changed since you started'), findsOneWidget);
      expect(find.textContaining('1 set logged'), findsOneWidget);
      expect(find.text('Complete set'), findsNothing);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(hasGymSessionDraft(f.gym.workouts.single.row['metadata']), isTrue);
      expect(find.text('Complete set'), findsNothing);

      await tester.tap(find.text('Start session'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save as is'));
      await pumpUntil(
        tester,
        () => !hasGymSessionDraft(f.gym.workouts.single.row['metadata']),
        describe: 'the draft to be kept as a workout',
      );
      await tester.pump();
      expect(f.gym.workouts.single.sets, hasLength(1));

      await tester.tap(find.text('Start session'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Complete set'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a missing routine renders the not-found state', (tester) async {
    final f = await _fixture('missing');
    try {
      await tester.pumpWidget(_app(f.store, f.gym, 'nope'));
      await tester.pump();
      expect(find.text('Routine not found.'), findsOneWidget);
      expect(find.text('Start session'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('clubs that could not be read are said where Publish would be, '
      'with Retry (decisions § 3452)', (tester) async {
    final f = await _fixture('publish_failed');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'me'))));
      final social = _FakeSocial([_club('c-1', 'Track Club', 'admin')])
        ..fails = true;
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', social: social, viewerId: 'me'));
      await tester.pump();
      await tester.pump();
      final error = find.byKey(const Key('routine-clubs-error'));
      expect(error, findsOneWidget);
      expect(find.text('Publish to a club'), findsNothing);

      social.fails = false;
      await tester
          .tap(find.descendant(of: error, matching: find.text('Retry')));
      await tester.pump();
      await tester.pump();
      expect(error, findsNothing);
      expect(find.text('Publish to a club'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets(
      'publish control shows for an author of a personal routine with an admin club',
      (tester) async {
    final f = await _fixture('publish_show');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1',
          social: _FakeSocial([_club('c-1', 'Track Club', 'admin')]),
          viewerId: 'me'));
      // initState fetches admin clubs asynchronously.
      await tester.pump();
      await tester.pump();
      expect(find.text('Publish to a club'), findsOneWidget);
      expect(find.text('Publish'), findsOneWidget);
      expect(find.text('Club template'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('publish control hides when the viewer has no admin club',
      (tester) async {
    final f = await _fixture('publish_hide_member');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1',
          social: _FakeSocial([_club('c-1', 'Track Club', 'member')]),
          viewerId: 'me'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Publish to a club'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('publish control hides when the viewer is not the author',
      (tester) async {
    final f = await _fixture('publish_hide_nonauthor');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'someone-else'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1',
          social: _FakeSocial([_club('c-1', 'Track Club', 'admin')]),
          viewerId: 'me'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Publish to a club'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the Club template badge shows when club_id is set',
      (tester) async {
    final f = await _fixture('badge');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(_seed(
          _row('r-1', 'Club push day', authorId: 'me', clubId: 'c-1'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1',
          social: _FakeSocial([_club('c-1', 'Track Club', 'admin')]),
          viewerId: 'me'));
      await tester.pump();
      await tester.pump();
      expect(find.text('Club template'), findsOneWidget);
      expect(find.text('Publish to a club'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('public publish row shows for the author of a personal routine',
      (tester) async {
    final f = await _fixture('public_show');
    try {
      await tester.runAsync(() =>
          f.store.replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me'));
      await tester.pump();
      expect(find.text('Publish to public library'), findsOneWidget);
      expect(find.text('In the public library'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('public badge + unpublish action show when already public',
      (tester) async {
    final f = await _fixture('public_badge');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'me', isPublic: true))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me'));
      await tester.pump();
      expect(find.text('In the public library'), findsOneWidget);
      expect(find.text('Remove from public library'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('public publish row hides for a non-author', (tester) async {
    final f = await _fixture('public_hide_nonauthor');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'someone-else'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me'));
      await tester.pump();
      expect(find.text('Publish to public library'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('public publish row hides on a club-owned routine',
      (tester) async {
    final f = await _fixture('public_hide_club');
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'me', clubId: 'c-1'))));
      await tester.pumpWidget(_app(f.store, f.gym, 'r-1', viewerId: 'me'));
      await tester.pump();
      expect(find.text('Publish to public library'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('past sessions render as the routine history panel',
      (tester) async {
    final f = await _fixture('history_render');
    final now = DateTime.now().toUtc();
    final api = _HistoryApi(
        aggregate: _aggregate([
      _session('w-1', now.subtract(const Duration(days: 2)).toIso8601String(),
          title: 'Push day A', metadata: {'gym_adherence': 'completed'}),
      _session('w-2', now.subtract(const Duration(days: 9)).toIso8601String(),
          metadata: {'gym_adherence': 'partial'}),
      _session('w-3', now.subtract(const Duration(days: 16)).toIso8601String(),
          metadata: {'routine_id': 'r-1'}),
    ]));
    try {
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await tester.pump();

      expect(find.text('Routine history'), findsOneWidget);
      expect(find.text('3 sessions'), findsOneWidget);
      // Only the two graded sessions reach the rate denominator.
      expect(find.text('Done 2 days ago  ·  1 of 2 completed'), findsOneWidget);
      expect(find.text('Recent sessions'), findsOneWidget);
      expect(find.text('Push day A'), findsOneWidget);
      expect(find.text('Untitled workout'), findsNWidgets(2));
      expect(find.text('Completed'), findsOneWidget);
      expect(find.text('Partly done'), findsOneWidget);
      expect(find.text('Not graded'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('an in-flight draft session is not counted as performed',
      (tester) async {
    final f = await _fixture('history_draft');
    final now = DateTime.now().toUtc();
    final api = _HistoryApi(
        aggregate: _aggregate([
      _session('draft', now.toIso8601String(), metadata: {
        'routine_id': 'r-1',
        'gym_session_draft': {'saved_at': now.toIso8601String(), 'results': []},
      }),
      _session('done', now.subtract(const Duration(days: 1)).toIso8601String(),
          title: 'Push day A', metadata: {'gym_adherence': 'completed'}),
    ]));
    try {
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await tester.pump();

      expect(find.text('1 session'), findsOneWidget);
      expect(find.text('Done yesterday  ·  1 of 1 completed'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the count is the aggregate while the list stays a bounded page',
      (tester) async {
    final f = await _fixture('history_paged');
    final now = DateTime.now().toUtc();
    final api = _HistoryApi(
        aggregate: _aggregate([
          for (var i = 0; i < 5; i++)
            _session('w-$i', now.subtract(Duration(days: i + 1)).toIso8601String(),
                metadata: {'gym_adherence': 'completed'}),
        ],
            sessionCount: 812,
            gradedCount: 800,
            completedCount: 600));
    try {
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await tester.pump();

      // The panel renders five rows but must claim the server's complete
      // total, not the length of the page it happens to hold.
      expect(find.text('812 sessions'), findsOneWidget);
      expect(find.text('Done yesterday  ·  600 of 800 completed'),
          findsOneWidget);
      expect(find.text('Untitled workout'), findsNWidgets(5));
      // The page it asked for is exactly the page it lists.
      expect(api.lastRecentLimit, 5);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a routine never run renders no history panel', (tester) async {
    final f = await _fixture('history_empty');
    final api = _HistoryApi();
    try {
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await tester.pump();

      expect(find.text('Routine history'), findsNothing);
      expect(find.text('Couldn’t load this routine’s history.'),
          findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('a failed history read shows a retry, and the retry recovers',
      (tester) async {
    final f = await _fixture('history_error');
    final now = DateTime.now().toUtc();
    final api = _HistoryApi(
        throwUntilCall: 1,
        aggregate: _aggregate([
          _session('w-1', now.toIso8601String(),
              title: 'Push day A', metadata: {'gym_adherence': 'completed'}),
        ]));
    try {
      await tester.runAsync(() => f.store
          .replaceFromServer(_seed(_row('r-1', 'Push day', authorId: 'me'))));
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await tester.pump();

      expect(find.text('Couldn’t load this routine’s history.'),
          findsOneWidget);
      expect(find.text('Routine history'), findsNothing);

      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();

      expect(api.calls, 2);
      expect(find.text('Couldn’t load this routine’s history.'),
          findsNothing);
      expect(find.text('Routine history'), findsOneWidget);
      expect(find.text('Done today  ·  1 of 1 completed'), findsOneWidget);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });

  testWidgets('the history panel is not read for a non-author', (tester) async {
    final f = await _fixture('history_nonauthor');
    final now = DateTime.now().toUtc();
    final api = _HistoryApi(
        aggregate: _aggregate([
      _session('w-1', now.toIso8601String(),
          metadata: {'gym_adherence': 'completed'}),
    ]));
    try {
      await tester.runAsync(() => f.store.replaceFromServer(
          _seed(_row('r-1', 'Push day', authorId: 'someone-else'))));
      await tester.pumpWidget(
          _app(f.store, f.gym, 'r-1', viewerId: 'me', api: api));
      await tester.pump();
      await tester.pump();

      expect(api.calls, 0);
      expect(find.text('Routine history'), findsNothing);
    } finally {
      f.dir.deleteSync(recursive: true);
    }
  });
}
