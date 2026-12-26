import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';
import '../lib/backend_timeout.dart' show kUnfinishedSessionWait;
import '../lib/gym_session_draft.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/screens/gym_detail_screen.dart';
import '../lib/screens/gym_screen.dart';
import '../lib/screens/gym_session_screen.dart';
import '../lib/screens/routine_detail_screen.dart';
import 'pump_until.dart';

/// Start session on a routine's page asks the server for an unfinished session
/// the phone has not fetched, without holding the start (decisions § 3390), and
/// so does Resume on the gym screen's card (decisions § 3396).

class _NoOpWakelock extends WakelockPlusPlatformInterface {
  @override
  Future<void> toggle({required bool enable}) async {}

  @override
  Future<bool> get enabled async => false;
}

typedef _Found = ({
  Map<String, dynamic> workout,
  List<Map<String, dynamic>> sets,
});

/// A server holding [rows]. [hold] keeps its answers back; [offline] fails
/// them.
class _Server extends ApiClient {
  final rows = <String, _Found>{};
  Completer<void>? hold;
  bool offline = false;
  String? uid = 'user-1';
  int asks = 0;

  @override
  String? get userId => uid;

  Future<void> _answer() async {
    asks++;
    await hold?.future;
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<_Found?> fetchGymSessionDraft(String routineId) async {
    await _answer();
    final open = [
      for (final r in rows.values)
        if ((r.workout['metadata'] as Map)['routine_id'] == routineId &&
            hasGymSessionDraft(r.workout['metadata']))
          r,
    ]..sort((a, b) => (b.workout['started_at'] as String)
        .compareTo(a.workout['started_at'] as String));
    return open.firstOrNull;
  }

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    await _answer();
    final r = rows[id];
    if (r == null) return null;
    return (
      workout: GymWorkoutRow.fromJson(r.workout),
      sets: [for (final s in r.sets) GymSetRow.fromJson(s)],
    );
  }
}

_Found _row(
  String id, {
  String routine = 'r-1',
  bool open = true,
  int done = 1,
  String startedAt = '2026-03-01T10:00:00.000Z',
  String modifiedAt = '2026-03-01T10:05:00.000Z',
}) =>
    (
      workout: {
        'id': id,
        'user_id': 'user-1',
        'title': 'Bench day',
        'started_at': startedAt,
        'duration_s': 300,
        'notes': null,
        'is_public': false,
        'external_id': null,
        'last_modified_at': modifiedAt,
        'created_at': startedAt,
        'set_count': done,
        'volume_kg': 400 * done,
        'metadata': <String, dynamic>{
          'routine_id': routine,
          if (open)
            'gym_session_draft': <String, dynamic>{
              'saved_at': modifiedAt,
              'results': [
                for (var i = 0; i < done; i++)
                  {'status': 'completed', 'reps': 5, 'weight_kg': 80.0},
              ],
              'steps': [
                for (var i = 0; i < 3; i++)
                  {
                    'exercise_name': 'Bench',
                    'exercise_key': 'bench',
                    'set_type': 'working',
                    'set_index': i,
                    'target_reps_min': 5,
                    'target_weight_kg': 80.0,
                    'rest_s': 0,
                  },
              ],
            },
        },
      },
      sets: [
        for (var i = 0; i < done; i++)
          {
            'id': '$id-s$i',
            'workout_id': id,
            'set_index': i,
            'exercise_name': 'Bench',
            'exercise_key': 'bench',
            'reps': 5,
            'weight_kg': 80.0,
            'rpe': null,
            'set_type': 'working',
            'duration_s': null,
            'exercise_id': null,
          },
      ],
    );

StoredGymWorkout _held(_Found r, {GymSyncState state = GymSyncState.synced}) =>
    StoredGymWorkout(
      row: r.workout,
      sets: r.sets,
      syncState: state,
      lastModifiedAt: DateTime.parse(r.workout['last_modified_at'] as String),
    );

void main() {
  setUp(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());

  Future<LocalGymStore> open(
    WidgetTester tester,
    _Server server, {
    List<StoredGymWorkout> held = const [],
  }) async {
    final dir = Directory.systemTemp.createTempSync('routine_start_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalRoutineStore();
    final gym = LocalGymStore();
    await tester.runAsync(() async {
      await store.init(overrideDirectory: Directory('${dir.path}/routines'));
      await gym.init(overrideDirectory: Directory('${dir.path}/gym'));
      await store.upsertFromServer(
        {
          'id': 'r-1',
          'title': 'Bench day',
          'exercise_count': 1,
          'last_modified_at': '2026-03-01T09:00:00.000Z',
        },
        [
          StoredRoutineExercise(
            exerciseName: 'Bench',
            exerciseKey: 'bench',
            sets: [
              for (var i = 0; i < 3; i++)
                StoredRoutineSet(targetRepsMin: 5, targetWeightKg: 80, restS: 0),
            ],
          ),
        ],
      );
      for (final w in held) {
        await gym.persist(w);
      }
    });
    settleWritesAfterTest(gym.debugWritesSettled);
    settleWritesAfterTest(store.debugWritesSettled);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: RoutineDetailScreen(
        api: server,
        store: store,
        gymStore: gym,
        routineId: 'r-1',
      ),
    ));
    await tester.pump();
    return gym;
  }

  Future<void> tapStart(WidgetTester tester) async {
    await tester.tap(find.text('Start session'));
    await tester.pump();
  }

  Future<void> sessionOpens(WidgetTester tester) async {
    await pumpUntil(tester, () => tester.any(find.byType(GymSessionScreen)),
        describe: 'the session to open');
    await tester.pump(const Duration(seconds: 1));
  }

  Finder onSet(int n) => find.text('Set $n of 3 · $n of 3 in session');

  storeWidgetTest('one started on web is carried on', (tester) async {
    final server = _Server()..rows['web'] = _row('web');
    final gym = await open(tester, server);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(onSet(2), findsOneWidget);
    expect(gym.workouts.single.id, 'web');
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('offline starts a fresh one', (tester) async {
    final server = _Server()..offline = true;
    final gym = await open(tester, server);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(server.asks, 1);
    expect(onSet(1), findsOneWidget);
    expect(gym.workouts, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('a slow answer does not hold the start, and is dropped',
      (tester) async {
    final server = _Server()
      ..rows['web'] = _row('web')
      ..hold = Completer<void>();
    final gym = await open(tester, server);
    await tapStart(tester);
    await tester.tap(find.text('Start session'));
    await tester
        .pump(kUnfinishedSessionWait - const Duration(milliseconds: 100));
    expect(find.byType(GymSessionScreen), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 100));
    await sessionOpens(tester);
    expect(server.asks, 1, reason: 'the second tap is dropped');
    expect(onSet(1), findsOneWidget);

    server.hold!.complete();
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
    expect(gym.workouts, isEmpty);
    expect(onSet(1), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('another page opened while it asks is not covered',
      (tester) async {
    final server = _Server()..hold = Completer<void>();
    await open(tester, server);
    await tapStart(tester);
    tester.state<NavigatorState>(find.byType(Navigator)).push(
          MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('edit form'))),
        );
    await tester.pump();
    await tester.pump(kUnfinishedSessionWait + const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(GymSessionScreen), findsNothing);
    expect(find.text('edit form'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('leaving the page while it asks opens nothing',
      (tester) async {
    final server = _Server()..hold = Completer<void>();
    await open(tester, server);
    await tapStart(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(kUnfinishedSessionWait);
    expect(tester.takeException(), isNull);
  });

  storeWidgetTest('another routine\'s session does not stop a fresh start',
      (tester) async {
    final server = _Server()..rows['web'] = _row('web', routine: 'r-2');
    final gym = await open(tester, server);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(onSet(1), findsOneWidget);
    expect(gym.workouts, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('one finished on web meanwhile is not resumed',
      (tester) async {
    final server = _Server()
      ..rows['a'] = _row('a',
          open: false, done: 3, modifiedAt: '2026-03-01T10:30:00.000Z');
    final gym = await open(tester, server, held: [_held(_row('a'))]);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(onSet(1), findsOneWidget);
    expect(hasGymSessionDraft(gym.byId('a')!.row['metadata']), isFalse);
    expect(gym.byId('a')!.sets, hasLength(3));
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('one deleted on web meanwhile is not resumed',
      (tester) async {
    final server = _Server();
    final gym = await open(tester, server, held: [_held(_row('a'))]);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(onSet(1), findsOneWidget);
    expect(gym.workouts, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('one carried on further on web resumes from there',
      (tester) async {
    final server = _Server()
      ..rows['a'] =
          _row('a', done: 2, modifiedAt: '2026-03-01T10:20:00.000Z');
    await open(tester, server, held: [_held(_row('a'))]);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(onSet(3), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('unsent work is resumed at once, without asking',
      (tester) async {
    final server = _Server()
      ..rows['a'] = _row('a')
      ..hold = Completer<void>();
    final gym = await open(tester, server, held: [
      _held(_row('a', done: 2, modifiedAt: '2026-03-01T10:20:00.000Z'),
          state: GymSyncState.pendingUpdate),
    ]);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(server.asks, 0);
    expect(onSet(3), findsOneWidget);
    expect(gym.workouts.single.sets, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  storeWidgetTest('signed out, nothing is asked and nothing dropped',
      (tester) async {
    final server = _Server()..uid = null;
    final gym = await open(tester, server, held: [_held(_row('a'))]);
    await tapStart(tester);
    await sessionOpens(tester);
    expect(server.asks, 0);
    expect(gym.workouts.single.id, 'a');
    await tester.pumpWidget(const SizedBox());
  });

  group('Resume on the gym screen', () {
    Future<LocalGymStore> openGym(
      WidgetTester tester,
      _Server server,
      StoredGymWorkout held,
    ) async {
      final dir = Directory.systemTemp.createTempSync('gym_resume_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final routines = LocalRoutineStore();
      final gym = LocalGymStore();
      await tester.runAsync(() async {
        await routines.init(
            overrideDirectory: Directory('${dir.path}/routines'));
        await gym.init(overrideDirectory: Directory('${dir.path}/gym'));
        await gym.persist(held);
      });
      settleWritesAfterTest(gym.debugWritesSettled);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GymScreen(api: server, store: gym, routineStore: routines),
      ));
      await tester.pump();
      return gym;
    }

    Future<void> tapResume(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(FilledButton, 'Resume'));
      await tester.pump();
    }

    storeWidgetTest('one finished on web is shown, not resumed',
        (tester) async {
      final server = _Server()
        ..rows['a'] = _row('a',
            open: false, done: 3, modifiedAt: '2026-03-01T10:30:00.000Z');
      final gym = await openGym(tester, server, _held(_row('a')));
      await tapResume(tester);
      await pumpUntil(tester, () => tester.any(find.byType(GymDetailScreen)),
          describe: 'the finished workout to open');
      expect(find.byType(GymSessionScreen), findsNothing);
      expect(gym.byId('a')!.sets, hasLength(3));
      await tester.pumpWidget(const SizedBox());
    });

    storeWidgetTest('one deleted on web is said to be gone', (tester) async {
      final gym = await openGym(tester, _Server(), _held(_row('a')));
      await tapResume(tester);
      await pumpUntil(tester, () => tester.any(find.text('Workout not found.')),
          describe: 'the notice');
      expect(find.byType(GymSessionScreen), findsNothing);
      expect(gym.workouts, isEmpty);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpWidget(const SizedBox());
    });

    storeWidgetTest('one carried on further on web resumes from there',
        (tester) async {
      final server = _Server()
        ..rows['a'] =
            _row('a', done: 2, modifiedAt: '2026-03-01T10:20:00.000Z');
      await openGym(tester, server, _held(_row('a')));
      await tapResume(tester);
      await sessionOpens(tester);
      expect(onSet(3), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    storeWidgetTest('a slow answer holds it two seconds, and is dropped',
        (tester) async {
      final server = _Server()
        ..rows['a'] = _row('a', open: false, done: 3)
        ..hold = Completer<void>();
      final gym = await openGym(tester, server, _held(_row('a')));
      await tapResume(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'Discard'))
              .onPressed,
          isNull);
      await tester
          .pump(kUnfinishedSessionWait - const Duration(milliseconds: 100));
      expect(find.byType(GymSessionScreen), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      await sessionOpens(tester);
      expect(server.asks, 1);
      server.hold!.complete();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      expect(hasGymSessionDraft(gym.byId('a')!.row['metadata']), isTrue);
      await tester.pumpWidget(const SizedBox());
    });

    storeWidgetTest('unsent work is resumed without asking', (tester) async {
      final server = _Server()..hold = Completer<void>();
      await openGym(tester, server,
          _held(_row('a', done: 2), state: GymSyncState.pendingUpdate));
      await tapResume(tester);
      await sessionOpens(tester);
      expect(server.asks, 0);
      expect(onSet(3), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('refreshOpenGymDraft', () {
    late Directory dir;
    late LocalGymStore gym;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync('refresh_draft_');
      gym = LocalGymStore();
      await gym.init(overrideDirectory: dir);
    });
    tearDown(() async {
      await gym.debugWritesSettled();
      dir.deleteSync(recursive: true);
    });

    Future<void> refresh(_Server server, {bool Function()? mayWrite}) =>
        refreshOpenGymDraft(
          server,
          gym,
          routineId: 'r-1',
          offer: () => gymDraftOffer(gym.workouts,
              routineById: (_) => null, routineId: 'r-1'),
          mayWrite: mayWrite ?? () => true,
        );

    test('an older server copy replaces neither unsent work nor a newer copy',
        () async {
      final server = _Server()..rows['a'] = _row('a');
      final newer = _row('a', done: 2, modifiedAt: '2026-03-01T10:20:00.000Z');
      for (final state in [
        GymSyncState.pendingCreate,
        GymSyncState.pendingUpdate,
        GymSyncState.synced,
      ]) {
        await gym.persist(_held(newer, state: state));
        await refresh(server);
        expect(gym.byId('a')!.sets, hasLength(2), reason: '$state');
        expect(gym.byId('a')!.syncState, state);
      }
    });

    test('one deleted here and not sent yet does not come back', () async {
      final server = _Server()..rows['a'] = _row('a');
      await gym.persist(_held(_row('a')));
      await gym.deleteLocal('a');
      await refresh(server);
      expect(gym.workouts, isEmpty);
    });

    test('nothing is written once another account has signed in', () async {
      final server = _Server()..rows['a'] = _row('a');
      await refresh(server, mayWrite: () => false);
      expect(gym.workouts, isEmpty);
    });

    test('a finished one in front of an open one does not hide it', () async {
      final server = _Server()
        ..rows['old'] = _row('old', startedAt: '2026-02-01T10:00:00.000Z')
        ..rows['new'] = _row('new', open: false);
      await gym.persist(_held(_row('new')));
      await refresh(server);
      final offer = gymDraftOffer(gym.workouts,
          routineById: (_) => null, routineId: 'r-1');
      expect(offer!.draft.id, 'old');
    });
  });
}
