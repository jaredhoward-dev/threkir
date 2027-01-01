import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show
        ExerciseRow,
        GymRoutineExerciseRow,
        GymRoutineRow,
        GymRoutineSetRow,
        GymWorkoutCopy,
        GymWorkoutRow;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show EmptyState, PageHeading;
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/backend_timeout.dart';
import '../lib/deleted_items.dart';
import '../lib/gym_discards_owed.dart';
import '../lib/gym_prs.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart' show OfflineSyncStore;
import '../lib/screens/gym_records_screen.dart';
import '../lib/screens/gym_screen.dart';
import '../lib/training_load_inputs.dart' show liftsForLoad;
import '../lib/screens/routine_library_screen.dart';
import '../lib/screens/sessions_screen.dart';
import '../lib/widgets/pending_sync_banner.dart';
import 'gym_account_fake.dart';
import 'pump_until.dart';
import 'store_write_watch.dart';
import 'worst_case_layout.dart';

/// No-op so a resumed session screen's `WakelockPlus.enable()` / `.disable()`
/// don't hit the real pigeon channel (which throws under flutter_test).
class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async {
    _on = enable;
  }

  @override
  Future<bool> get enabled async => _on;
}

/// Build a synced [StoredGymWorkout] inline (no disk) for the pure-helper
/// tests. `sets` are `gym_sets`-shaped maps as the store stores them.
StoredGymWorkout _w(
  String id, {
  String? title,
  DateTime? startedAt,
  List<Map<String, dynamic>> sets = const [],
}) =>
    StoredGymWorkout(
      row: {
        'id': id,
        'title': title,
        'started_at': (startedAt ?? DateTime.utc(2026, 1, 1)).toIso8601String(),
        'is_public': false,
      },
      sets: sets,
      syncState: GymSyncState.synced,
    );

Map<String, dynamic> _s(String name, {num? reps, num? weight, num? rpe}) => {
      'exercise_name': name,
      'reps': reps,
      'weight_kg': weight,
      'rpe': rpe,
    };

/// The pre-tracker derivation `gymPrWorkoutIds` used to run: re-derive the
/// whole prior-PR map for every workout. Kept here as the reference the
/// single-pass [RunningPrTracker] version must reproduce exactly.
Set<String> _referencePrWorkoutIds(List<StoredGymWorkout> workouts) {
  final ids = <String>{};
  final ordered = [...workouts]
    ..sort((a, b) => a.startedAt!.compareTo(b.startedAt!));
  final prior = <GymSetLike>[];
  for (final w in ordered) {
    final mine = [
      for (final s in w.sets)
        GymSetLike(
          exerciseName: (s['exercise_name'] as String?) ?? '',
          reps: s['reps'] as num?,
          weightKg: s['weight_kg'] as num?,
        ),
    ];
    if (workoutPrs(prior, mine).isNotEmpty) ids.add(w.id);
    prior.addAll(mine);
  }
  return ids;
}

class _OfflineFakeApi extends ApiClient {
  @override
  String? get userId => null;
}

/// Signed in but unreachable: the mount's refresh throws, so no store write
/// fires in the fake-async zone, while `userId` is non-null so the
/// server-backed peers (session plans) are offered.
class _SignedInOfflineApi extends ApiClient {
  @override
  String? get userId => 'user-1';

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async =>
          throw Exception('offline');
}

/// Signed in and believed online, but the mount's fetch never resolves — the
/// state that keeps the failed-sync banner (message + Retry) on screen while a
/// pending row is still queued.
class _HangingApi extends ApiClient {
  @override
  String? get userId => 'user-1';

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) => Completer<
          List<
              ({
                Map<String, dynamic> workout,
                List<Map<String, dynamic>> sets
              })>>().future;
}

typedef _RoutineDetail = ({
  GymRoutineRow routine,
  List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
      exercises,
});

/// [_SignedInOfflineApi] that answers for one routine by id: null when it is
/// gone, a throw when [routineFails].
class _RoutineApi extends _SignedInOfflineApi {
  _RoutineApi({this.answer, this.routineFails = false, this.gate});

  _RoutineDetail? answer;
  bool routineFails;
  Completer<void>? gate;
  int asked = 0;

  @override
  Future<_RoutineDetail?> fetchGymRoutineDetail(String id) async {
    asked++;
    await gate?.future;
    if (routineFails) throw Exception('offline');
    return answer;
  }
}

/// The routine [_seedDraft] seeds, as the server holds it.
final _RoutineDetail _benchOnServer = (
  routine: GymRoutineRow.fromJson(const {
    'id': 'routine-1',
    'author_id': 'user-1',
    'title': 'Bench routine',
    'periodisation': 'none',
    'exercise_count': 1,
    'last_modified_at': '2026-03-01T09:00:00.000Z',
    'created_at': '2026-03-01T09:00:00.000Z',
    'is_public_template': false,
  }),
  exercises: [
    (
      exercise: GymRoutineExerciseRow.fromJson(const {
        'id': 'e-1',
        'routine_id': 'routine-1',
        'author_id': 'user-1',
        'exercise_name': 'Bench',
        'exercise_key': 'bench',
        'position': 0,
        'modality': 'weight_reps',
        'progression': 'none',
        'progression_params': <String, dynamic>{},
        'created_at': '2026-03-01T09:00:00.000Z',
      }),
      sets: [
        for (var i = 0; i < 2; i++)
          GymRoutineSetRow.fromJson({
            'id': 's-$i',
            'routine_exercise_id': 'e-1',
            'author_id': 'user-1',
            'set_index': i,
            'set_type': 'working',
            'target_reps_min': 5,
            'target_weight_kg': 80,
            'rest_s': 0,
            'created_at': '2026-03-01T09:00:00.000Z',
          }),
      ],
    ),
  ],
);

/// Online api whose fetches succeed but whose workout push is rejected —
/// the RLS-denial / 500 / expired-token class of failure issue #666 U2 is
/// about: the row stays pending while the screen believes it's online.
class _RejectingSyncApi extends ApiClient {
  @override
  String? get userId => 'user-1';

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async => const [];

  @override
  Future<List<ExerciseRow>> fetchExerciseCatalogue() async => const [];

  @override
  Future<GymWorkoutRow> createGymWorkout({
    String? id,
    String? title,
    required DateTime startedAt,
    int? durationS,
    String? notes,
    bool isPublic = false,
    String? externalId,
    DateTime? lastModifiedAt,
    Map<String, dynamic>? metadata,
    List<GymSetInput> sets = const [],
    String? saveId,
  }) async {
    throw Exception('server rejected');
  }
}

/// Online api whose workout fetch succeeds and whose CATALOGUE read fails —
/// the state the screen has to tell apart from an empty catalogue.
class _CatalogueDownApi extends ApiClient {
  @override
  String? get userId => 'user-1';

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async => const [];

  @override
  Future<List<ExerciseRow>> fetchExerciseCatalogue() async =>
      throw Exception('catalogue read failed');
}

/// The same api with a catalogue read that ANSWERS, and answers empty.
class _EmptyCatalogueApi extends ApiClient {
  @override
  String? get userId => 'user-1';

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async => const [];

  @override
  Future<List<ExerciseRow>> fetchExerciseCatalogue() async => const [];
}

/// The account of whoever is signed in, holding [rows]. It has no trash.
class _AccountApi extends _EmptyCatalogueApi {
  @override
  String? userId = 'user-1';

  final rows = <String,
      ({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>{};
  final asked = <String>[];

  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async =>
          userId == null ? const [] : [...rows.values];

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
    String? saveId,
    List<String> unanswered = const [],
  }) async =>
      answerGymEdit(rows[id]?.workout, rows[id]?.sets ?? const [],
          seen: seen, patch: patch, newSets: sets);

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async {
    asked.add(id);
    return TrashMove.off;
  }

  @override
  Future<void> discardGymSession(String id) async => rows.remove(id);

  @override
  Future<void> deleteGymWorkout(String id) async => rows.remove(id);
}

/// A workout as `mcp_log_gym_workout()` stores it: no title, no external id,
/// empty metadata, and a weight converted from pounds.
class _LoggedByAppApi extends _EmptyCatalogueApi {
  @override
  Future<List<({Map<String, dynamic> workout, List<Map<String, dynamic>> sets})>>
      fetchGymWorkoutsWithSets({int limit = 50}) async {
    final at = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: 2))
        .toIso8601String();
    Map<String, dynamic> set(int i, String name,
            {String type = 'working', num? reps, num? kg, num? rpe, int? s}) =>
        {
          'id': 'set-$i',
          'workout_id': 'logged-1',
          'set_index': i,
          'exercise_name': name,
          'exercise_id': null,
          'set_type': type,
          'reps': reps,
          'weight_kg': kg,
          'rpe': rpe,
          'duration_s': s,
        };
    return [
      (
        workout: {
          'id': 'logged-1',
          'user_id': 'user-1',
          'title': null,
          'started_at': at,
          'duration_s': 3000,
          'notes': null,
          'is_public': false,
          'external_id': null,
          'last_modified_at': at,
          'created_at': at,
          'set_count': 3,
          'volume_kg': 524.7,
          'metadata': <String, dynamic>{},
        },
        sets: [
          set(0, 'Back squat', type: 'warmup', reps: 10, kg: 20.41),
          set(1, 'Back squat', reps: 5, kg: 84.14, rpe: 9.5),
          set(2, 'Plank', s: 60),
        ],
      ),
    ];
  }
}

/// Real file I/O driven from mount has no completion hook to await, so poll
/// the observable end-state rather than sleeping a fixed duration (same
/// pattern as nutrition_screen_test).
///
/// [describe] is required for the reason § 723 gives: a deadline that expires
/// has to name the condition that never held, and one generic string shared
/// across every call site in a file has given that away.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  required String describe,
  Duration timeout = const Duration(seconds: 10),
}) =>
    pumpUntil(tester, done, describe: describe, timeout: timeout);

/// Sentinel for "leave the draft marker at its well-formed shape" — null is a
/// value a caller wants to seed, so it cannot double as the default.
const Object _defaultMarker = Object();

const Map<String, Object?> _draftSnapshot = {
  'saved_at': '2026-03-01T10:05:00Z',
  'results': [
    {
      'step_index': 0,
      'status': 'completed',
      'reps': 5,
      'weight_kg': 80.0,
      'rpe': null,
      'duration_s': null,
      'distance_m': null,
    },
  ],
};

/// [_draftSnapshot] as this app version writes it, with the session's steps.
final Map<String, Object?> _draftWithSteps = {
  ..._draftSnapshot,
  'steps': [
    for (var i = 0; i < 2; i++)
      {
        'exercise_name': 'Bench',
        'exercise_key': 'bench',
        'set_index': i,
        'set_type': 'working',
        'target_reps_min': 5,
        'target_weight_kg': 80.0,
        'rest_s': 0,
      },
  ],
};

/// A store pair seeded with an in-flight guided-session draft (one logged
/// bench set of a two-set routine) plus the routine it came from — the state
/// a mid-session process kill leaves behind.
Future<({LocalGymStore store, LocalRoutineStore routines, Directory dir})>
    _seedDraft(WidgetTester tester,
        {bool withRoutine = true,
        Object? draftMarker = _defaultMarker,
        bool edited = false}) async {
  late LocalGymStore store;
  late LocalRoutineStore routines;
  late Directory dir;
  await tester.runAsync(() async {
    dir = Directory.systemTemp.createTempSync('gym_screen_draft_');
    store = LocalGymStore();
    await store.init(overrideDirectory: Directory('${dir.path}/gym'));
    routines = LocalRoutineStore();
    await routines.init(overrideDirectory: Directory('${dir.path}/routines'));
    await store.createLocal(
      mark: store.accountMark(),
      title: 'Bench routine',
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
        'routine_id': 'routine-1',
        'gym_session_draft':
            identical(draftMarker, _defaultMarker) ? _draftSnapshot : draftMarker,
      },
    );
    if (withRoutine) {
      await routines.upsertFromServer(
        {
          'id': 'routine-1',
          'title': 'Bench routine',
          'exercise_count': 1,
          'last_modified_at':
              edited ? '2026-03-01T11:00:00.000Z' : '2026-03-01T09:00:00.000Z',
        },
        [
          if (edited)
            StoredRoutineExercise(
              exerciseName: 'Row',
              exerciseKey: 'row',
              sets: [
                StoredRoutineSet(targetRepsMin: 8, targetWeightKg: 40, restS: 0),
              ],
            ),
          StoredRoutineExercise(
            exerciseName: 'Bench',
            exerciseKey: 'bench',
            sets: [
              StoredRoutineSet(targetRepsMin: 5, targetWeightKg: 80, restS: 0),
              StoredRoutineSet(targetRepsMin: 5, targetWeightKg: 80, restS: 0),
            ],
          ),
        ],
      );
    }
  });
  return (store: store, routines: routines, dir: dir);
}

Widget _gymScreen(LocalGymStore store, LocalRoutineStore routines,
        {ApiClient? api}) =>
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: GymScreen(
        api: api ?? _OfflineFakeApi(),
        store: store,
        routineStore: routines,
      ),
    );

final _viewBar = find.byKey(const ValueKey('gym-view-bar')).hitTestable();

void main() {
  // The list rows render a localised date via formatDateMed → intl DateFormat,
  // which needs the locale symbol data loaded once.
  setUpAll(() {
    initializeDateFormatting();
    WakelockPlusPlatformInterface.instance = _NoOpWakelock();
  });

  group('gym list pure helpers', () {
    test('gymWorkoutVolume sums reps*weight, ignores incomplete sets', () {
      final w = _w('a', sets: [
        _s('Bench', reps: 5, weight: 100), // 500
        _s('Bench', reps: 3, weight: 100), // 300
        _s('Bench', reps: 5), // no weight → 0
        _s('Squat', weight: 140), // no reps → 0
      ]);
      expect(gymWorkoutVolume(w), 800);
    });

    test('gymExerciseCount counts distinct names case-insensitively', () {
      final w = _w('a', sets: [
        _s('Bench', reps: 5, weight: 100),
        _s('bench', reps: 5, weight: 100),
        _s('Squat', reps: 5, weight: 140),
        _s('  ', reps: 1), // blank ignored
      ]);
      expect(gymExerciseCount(w), 2);
    });

    test('gymExerciseCount buckets on the canonical key, not trim+toLowerCase',
        () {
      // The row stat has to answer what every keyed surface answers. An
      // internal whitespace run and a non-breaking space both survive
      // `trim().toLowerCase()`, so this workout used to read as four
      // exercises where `gym_workout_summaries` reports one (§ 1248).
      final w = _w('a', sets: [
        _s('Bench Press', reps: 5, weight: 100),
        _s('Bench  Press', reps: 5, weight: 100),
        _s('bench\u00a0press', reps: 5, weight: 100),
        _s(' BENCH PRESS ', reps: 5, weight: 100),
      ]);
      expect(gymExerciseCount(w), 1);
    });

    test('gymPrWorkoutIds: first workout + any later workout that beats it', () {
      final a = _w('a',
          startedAt: DateTime.utc(2026, 1, 1),
          sets: [_s('Bench', reps: 1, weight: 100)]);
      final b = _w('b',
          startedAt: DateTime.utc(2026, 1, 8),
          sets: [_s('Bench', reps: 1, weight: 110)]);
      final c = _w('c',
          startedAt: DateTime.utc(2026, 1, 15),
          sets: [_s('Bench', reps: 1, weight: 90)]); // beats nothing
      // Pass newest-first (as the store yields) — helper sorts internally.
      final ids = gymPrWorkoutIds([c, b, a]);
      expect(ids, containsAll(['a', 'b']));
      expect(ids.contains('c'), isFalse);
    });

    test('gymPrWorkoutIds ignores empty workouts', () {
      final ids = gymPrWorkoutIds([_w('empty')]);
      expect(ids, isEmpty);
    });

    test(
        'gymPrWorkoutIds matches the pre-tracker per-workout derivation over a '
        'non-trivial history', () {
      final history = [
        // First workout — everything in it is a PR.
        _w('w1', startedAt: DateTime.utc(2026, 1, 1), sets: [
          _s('Bench', reps: 5, weight: 100),
          _s('Squat', reps: 5, weight: 140),
        ]),
        // Ties on every metric, beats nothing.
        _w('w2', startedAt: DateTime.utc(2026, 1, 2), sets: [
          _s('Bench', reps: 5, weight: 100),
          _s('Squat', reps: 3, weight: 140),
        ]),
        // Lower-cased spelling normalises onto 'bench'; volume PR only.
        _w('w3', startedAt: DateTime.utc(2026, 1, 3), sets: [
          _s('bench', reps: 8, weight: 90),
        ]),
        // Incomplete sets: no weight, blank name, no reps.
        _w('w4', startedAt: DateTime.utc(2026, 1, 4), sets: [
          _s('Deadlift', reps: 5),
          _s('  ', reps: 5, weight: 200),
          _s('Deadlift', weight: 180),
        ]),
        // Same weight as w4 but now with reps → volume + e1rm PRs.
        _w('w5', startedAt: DateTime.utc(2026, 1, 5), sets: [
          _s('Deadlift', reps: 5, weight: 180),
        ]),
        _w('w6', startedAt: DateTime.utc(2026, 1, 6)),
        _w('w7', startedAt: DateTime.utc(2026, 1, 7), sets: [
          _s('Squat', reps: 1, weight: 150),
        ]),
        // Heaviest is beaten, volume + e1rm exactly tie w1's — no PR.
        _w('w8', startedAt: DateTime.utc(2026, 1, 8), sets: [
          _s('Squat', reps: 5, weight: 140),
        ]),
      ];
      final ids = gymPrWorkoutIds(history);
      expect(ids, _referencePrWorkoutIds(history));
      expect(ids, {'w1', 'w3', 'w4', 'w5', 'w7'});
    });

    test('gymPrWorkoutIds sorts a dateless workout last, deterministically',
        () {
      final dated = _w('a',
          startedAt: DateTime.utc(2026, 1, 1),
          sets: [_s('Bench', reps: 1, weight: 100)]);
      final dateless = StoredGymWorkout(
        row: {
          'id': 'z',
          'title': null,
          'started_at': 'not-a-date',
          'is_public': false,
        },
        sets: [_s('Bench', reps: 1, weight: 90)],
        syncState: GymSyncState.synced,
      );
      // Judged after 'a', so its 90 kg beats nothing. Were it sorted first it
      // would take the bench PR for itself.
      expect(gymPrWorkoutIds([dated, dateless]), {'a'});
      expect(gymPrWorkoutIds([dateless, dated]), {'a'});
    });

    test('gymExerciseSuggestions: most-used first, original spelling kept', () {
      final a = _w('a', sets: [
        _s('Bench Press', reps: 5, weight: 100),
        _s('bench press', reps: 5, weight: 100),
        _s('Squat', reps: 5, weight: 140),
      ]);
      final b = _w('b', sets: [_s('Deadlift', reps: 5, weight: 180)]);
      final out = gymExerciseSuggestions([a, b]);
      // Bench Press used twice → first; original spelling of first occurrence.
      expect(out.first, 'Bench Press');
      expect(out, containsAll(['Bench Press', 'Squat', 'Deadlift']));
    });

    test('gymExerciseSuggestions merges spellings the canonical fold merges',
        () {
      // The composer's autocomplete is a local re-derivation of what the
      // server's `gym_exercise_names` answers, so it has to bucket the way
      // `exercise_key` does. Keyed on `trim().toLowerCase()` the double space
      // survived, so one lift appeared twice in the list and its use count —
      // which decides the order — was split between the two entries (§ 1248).
      final a = _w('a', sets: [
        _s('Bench  Press', reps: 5, weight: 100),
        _s('Bench Press', reps: 5, weight: 100),
        _s('Squat', reps: 5, weight: 140),
        _s('Squat', reps: 5, weight: 140),
      ]);
      final out = gymExerciseSuggestions([a]);
      expect(out, ['Bench  Press', 'Squat']);
    });
  });

  group('GymScreen widget — the catalogue third state', () {
    /// Mount the screen against [api], open the composer, and report whether
    /// the browse affordance is offered.
    ///
    /// The affordance is the observable half of the flag: the catalogue is
    /// empty in both cases, and only the screen knows whether that is a fact
    /// about the catalogue or about the read.
    Future<bool> browseOffered(WidgetTester tester, ApiClient api) async {
      final dir = Directory.systemTemp.createTempSync('gym_screen_cat_');
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      try {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GymScreen(api: api, store: store),
        ));
        await _pumpUntil(
          tester,
          () => find.byIcon(Icons.add).evaluate().isNotEmpty,
          describe: 'the gym screen to finish its mount refresh',
        );
        // The mount refresh writes the (empty) server list through the store
        // from the fake zone, so the real file I/O has to land before the temp
        // dir is deleted — and `debugWritesSettled` cannot drain a fake-zone
        // chain link (§ 1093).
        await pumpUntilStoreWritesSettle(tester);
        await tester.tap(find.byIcon(Icons.add).first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        return find.byIcon(Icons.menu_book_outlined).evaluate().isNotEmpty;
      } finally {
        dir.deleteSync(recursive: true);
      }
    }

    testWidgets('a failed catalogue read leaves the composer able to browse',
        (tester) async {
      // The screen used to catch the fetch, debugPrint, and leave `_catalogue`
      // at `const []` — the one state in which every typed name looks free.
      expect(await browseOffered(tester, _CatalogueDownApi()), isTrue);
    });

    testWidgets('a catalogue that answered empty hides the browse affordance',
        (tester) async {
      // The other half of the pair: an empty catalogue is a FACT here, so
      // there is nothing to browse and the affordance is honestly absent.
      expect(await browseOffered(tester, _EmptyCatalogueApi()), isFalse);
    });
  });

  testWidgets('a workout a connected app logged loads into the list and the load',
      (tester) async {
    final dir = Directory.systemTemp.createTempSync('gym_screen_logged_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = LocalGymStore();
    await store.init(overrideDirectory: dir);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: GymScreen(api: _LoggedByAppApi(), store: store),
    ));
    final l10n = AppLocalizations.of(tester.element(find.byType(GymScreen)));
    await _pumpUntil(
      tester,
      () => find.text(l10n.gymUntitled).evaluate().isNotEmpty,
      describe: 'the logged workout in the list',
    );
    await pumpUntilStoreWritesSettle(tester);
    expect(find.textContaining('2 exercises'), findsOneWidget);
    final lift = liftsForLoad(store).single;
    expect(lift.sets, hasLength(3));
    expect(store.hasPending, isFalse, reason: 'it is not sent back');
  });

  group('GymScreen widget — the add control', () {
    // The arrival refresh is three sequential round trips, and the one add
    // control on the screen used to be disabled for the whole of it — an
    // offline-first write gated behind a read that may never answer.
    testWidgets('stays usable while the arrival refresh never answers',
        (tester) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      final dir = Directory.systemTemp.createTempSync('gym_screen_add_');
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      try {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GymScreen(api: _HangingApi(), store: store),
        ));
        await tester.pump();
        final add = find.descendant(
            of: find.byType(EmptyState), matching: find.text(l10n.gymLog));
        expect(add, findsOneWidget);
        await tester.tap(add);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.widgetWithText(PageHeading, l10n.gymEditorNewTitle), findsOneWidget);
        // And the read is bounded: its client timeout expires instead of
        // leaving the screen waiting on a request that never answers.
        await tester.pump(kBackendLoadTimeout + const Duration(seconds: 1));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('GymScreen widget — offline / no api', () {
    testWidgets('renders empty state when the store is empty', (tester) async {
      final dir = Directory.systemTemp.createTempSync('gym_screen_empty_');
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      try {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GymScreen(api: _OfflineFakeApi(), store: store),
        ));
        await tester.pump();
        expect(find.text('No gym workouts yet'), findsOneWidget);
        expect(find.byIcon(Icons.add), findsAtLeastNWidgets(1));
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    testWidgets('renders a seeded workout row with its stats', (tester) async {
      final dir = Directory.systemTemp.createTempSync('gym_screen_list_');
      final store = LocalGymStore();
      await store.init(overrideDirectory: dir);
      // createLocal awaits a real file write, which never completes inside the
      // testWidgets fake-async zone — run it on the real event loop.
      await tester.runAsync(() => store.createLocal(
            mark: store.accountMark(),
            title: 'Push day',
            startedAt: DateTime.utc(2026, 2, 1),
            sets: const [
              (exerciseName: 'Bench', reps: 5, weightKg: 100.0, rpe: null, setType: null, durationS: null, exerciseId: null),
            ],
          ));
      try {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GymScreen(api: _OfflineFakeApi(), store: store),
        ));
        await tester.pump();
        expect(find.text('Push day'), findsOneWidget);
        expect(find.text('1 exercise'), findsOneWidget);
        // First-ever workout sets a PR → badge shows.
        expect(find.text('PR'), findsOneWidget);
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('GymScreen peer strip (issue #666 T1)', () {
    Future<
        ({
          LocalGymStore store,
          LocalRoutineStore routines,
          Directory dir
        })> seed(WidgetTester tester, {bool withRecord = false}) async {
      late LocalGymStore store;
      late LocalRoutineStore routines;
      late Directory dir;
      await tester.runAsync(() async {
        dir = Directory.systemTemp.createTempSync('gym_screen_peers_');
        store = LocalGymStore();
        await store.init(overrideDirectory: Directory('${dir.path}/gym'));
        routines = LocalRoutineStore();
        await routines.init(overrideDirectory: Directory('${dir.path}/routines'));
        if (withRecord) {
          await store.createLocal(
            mark: store.accountMark(),
            title: 'Push day',
            startedAt: DateTime.utc(2026, 2, 1),
            sets: const [
              (
                exerciseName: 'Bench',
                reps: 5,
                weightKg: 100.0,
                rpe: null,
                setType: null,
                durationS: null,
                exerciseId: null
              ),
            ],
          );
        }
      });
      addTearDown(() => dir.deleteSync(recursive: true));
      return (store: store, routines: routines, dir: dir);
    }

    worstCaseTestWidgets('the workout cards', (tester, locale) async {
      final s = await seed(tester, withRecord: true);
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: GymScreen(
          api: _OfflineFakeApi(),
          store: s.store,
          routineStore: s.routines,
        ),
      ));
      await tester.pump();
      await tester.pump();
      // Built, if below the fold under the page's heading at 2x; the walk
      // lays it out on screen.
      expect(find.text('Push day', skipOffstage: false), findsOneWidget);
      await walkScrollable(tester, primaryScrollable(), 'Gym');
    });

    testWidgets('names Log + Gym routines; Records only once a record exists',
        (tester) async {
      final s = await seed(tester);
      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pumpAndSettle();

      final strip = _viewBar;
      expect(strip, findsOneWidget);
      expect(
          find.descendant(of: strip, matching: find.text('Log')), findsOneWidget);
      expect(find.descendant(of: strip, matching: find.text('Gym routines')),
          findsOneWidget);
      expect(find.descendant(of: strip, matching: find.text('Routines')),
          findsNothing);
      expect(find.descendant(of: strip, matching: find.text('Records')),
          findsNothing);
      // Signed out, so the server-backed session plans are not offered.
      expect(find.descendant(of: strip, matching: find.text('Session plans')),
          findsNothing);
    });

    testWidgets('Records appears once a weighted set is logged, and opens',
        (tester) async {
      final s = await seed(tester, withRecord: true);
      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pumpAndSettle();

      final records = find.descendant(
          of: _viewBar, matching: find.text('Records'));
      expect(records, findsOneWidget);
      await tester.tap(records);
      await tester.pumpAndSettle();
      expect(find.byType(GymRecordsScreen), findsOneWidget);
    });

    testWidgets('an un-init()ed routine store hides the Gym routines view',
        (tester) async {
      // A routine store whose init() threw is resident but directoryless, and
      // every write to it then refuses (decisions § 660). Offering the peer
      // over one advertises a surface that cannot save a routine.
      final s = await seed(tester);
      await tester.pumpWidget(_gymScreen(s.store, LocalRoutineStore()));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: _viewBar,
              matching: find.text('Gym routines')),
          findsNothing);
      expect(
          find.descendant(
              of: _viewBar, matching: find.text('Log')),
          findsNothing,
          reason: 'a switch between one view is no switch');
    });

    testWidgets('Gym routines switches in place, and its actions replace Log workout', (tester) async {
      final s = await seed(tester);
      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: _viewBar,
          matching: find.text('Gym routines')));
      await tester.pumpAndSettle();
      expect(find.byType(RoutineLibraryScreen), findsOneWidget);
      expect(
          tester.state<NavigatorState>(find.byType(Navigator).first).canPop(),
          isFalse,
          reason: 'a chip switches the view and never pushes a page');
      expect(_viewBar,
          findsOneWidget,
          reason: 'the chips stay on every view');
      final log = find.byKey(const Key('gymMenuLog'));
      final newRoutine = find.byKey(const Key('routinesMenuNew'));
      final library = find.byKey(const Key('routinesMenuLibrary'));
      Future<void> openMenu() async {
        await tester.tap(find.byKey(const Key('hub-menu')).hitTestable());
        await tester.pumpAndSettle();
      }

      await openMenu();
      expect(newRoutine, findsOneWidget);
      expect(library, findsOneWidget);
      expect(log, findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('tab-view-log')).hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(RoutineLibraryScreen), findsNothing);
      await openMenu();
      expect(log, findsOneWidget);
      expect(newRoutine, findsNothing);
      expect(library, findsNothing);
    });

    testWidgets('Records falls back to Log when its last record is deleted',
        (tester) async {
      final s = await seed(tester, withRecord: true);
      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pumpAndSettle();
      final records =
          find.descendant(of: _viewBar, matching: find.text('Records'));
      await tester.tap(records);
      await tester.pumpAndSettle();
      expect(find.byType(GymRecordsScreen), findsOneWidget);

      await tester.runAsync(
          () => s.store.deleteLocal(s.store.workouts.single.id));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(GymRecordsScreen), findsNothing);
      expect(records, findsNothing);
      expect(find.byKey(const Key('hub-menu')).hitTestable(), findsOneWidget,
          reason: 'the Log view, with its ⋮');

      await tester.runAsync(() => s.store.createLocal(
            mark: s.store.accountMark(),
            title: 'Pull day',
            startedAt: DateTime.utc(2026, 2, 2),
            sets: const [
              (
                exerciseName: 'Row',
                reps: 5,
                weightKg: 60.0,
                rpe: null,
                setType: null,
                durationS: null,
                exerciseId: null
              ),
            ],
          ));
      await tester.pumpAndSettle();
      expect(records, findsOneWidget);
      expect(find.byType(GymRecordsScreen), findsNothing,
          reason: 'a new record does not pull the runner off the log');
    });

    testWidgets('a signed-in gym reaches its own session plans',
        (tester) async {
      final s = await seed(tester);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GymScreen(
          api: _SignedInOfflineApi(),
          store: s.store,
          routineStore: s.routines,
        ),
      ));
      await tester.pumpAndSettle();

      final strip = _viewBar;
      final sessions =
          find.descendant(of: strip, matching: find.text('Session plans'));
      expect(sessions, findsOneWidget);
      expect(find.descendant(of: strip, matching: find.text('Sessions')),
          findsNothing);
      await tester.tap(sessions);
      await tester.pumpAndSettle();
      expect(find.byType(SessionsScreen), findsOneWidget);
    });

    testWidgets('the strip and the sync banner survive 320dp in German',
        (tester) async {
      // The narrowest phone the app targets, in the longest locale, with the
      // whole chrome stack up at once: peer strip + the online failed-sync
      // banner over the workout list. The banner's Retry used to take its
      // intrinsic width first and starve the message to a few pixels, growing
      // the banner past the viewport as soon as the strip claimed its 64dp.
      await tester.binding.setSurfaceSize(const Size(320, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final s = await seed(tester, withRecord: true);
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: GymScreen(
          api: _HangingApi(),
          store: s.store,
          routineStore: s.routines,
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(_viewBar, findsOneWidget);
      expect(find.byType(PendingSyncBanner), findsOneWidget);
      // The arrival read is bounded now, so let its client timeout expire
      // rather than leaving the timer pending at teardown.
      await tester.pump(kBackendLoadTimeout + const Duration(seconds: 1));
    });
  });

  group('GymScreen pending-sync banner (issue #666 U2)', () {
    testWidgets(
        'a pending row surfaces the failed-sync banner with Retry when the '
        'server rejects the push while online', (tester) async {
      final dir = Directory.systemTemp.createTempSync('gym_screen_pend_on_');
      final store = LocalGymStore();
      await tester.runAsync(() async {
        await store.init(overrideDirectory: dir);
        await store.createLocal(
            mark: store.accountMark(),
            title: 'Push day', startedAt: DateTime.utc(2026, 2, 1));
      });
      try {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GymScreen(api: _RejectingSyncApi(), store: store),
        ));
        await _pumpUntil(
            tester, () => tester.any(find.text("1 change hasn't synced")),
            describe: 'the rejected sync to surface the unsynced-count banner');
        expect(find.byTooltip('Retry'), findsOneWidget);
        expect(store.hasPending, isTrue);
        // Let the in-flight refresh drain before tearing the temp dir down.
        await pumpUntilStoreWritesSettle(tester);
      } finally {
        dir.deleteSync(recursive: true);
      }
    });

    testWidgets('a pending row surfaces the saved-on-device banner offline',
        (tester) async {
      final dir = Directory.systemTemp.createTempSync('gym_screen_pend_off_');
      final store = LocalGymStore();
      await tester.runAsync(() async {
        await store.init(overrideDirectory: dir);
        await store.createLocal(
            mark: store.accountMark(),
            title: 'Push day', startedAt: DateTime.utc(2026, 2, 1));
      });
      try {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: GymScreen(api: _OfflineFakeApi(), store: store),
        ));
        await tester.pump();
        expect(
          find.text('1 change saved on this device — will sync when online'),
          findsOneWidget,
        );
        expect(find.text('Retry'), findsNothing);
      } finally {
        dir.deleteSync(recursive: true);
      }
    });
  });

  group('GymScreen guided-session resume card (issue #666 U5)', () {
    testWidgets('a draft with a live routine surfaces the resume card',
        (tester) async {
      final s = await _seedDraft(tester);
      addTearDown(() => s.dir.deleteSync(recursive: true));

      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pump();

      expect(find.text('Workout in progress'), findsOneWidget);
      expect(find.text('Bench routine · 1 set logged'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Resume'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Save as is'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Discard'), findsOneWidget);
    });

    testWidgets('no card without a draft marker', (tester) async {
      final dir = Directory.systemTemp.createTempSync('gym_screen_nodraft_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = LocalGymStore();
      final routines = LocalRoutineStore();
      await tester.runAsync(() async {
        await store.init(overrideDirectory: Directory('${dir.path}/gym'));
        await routines.init(
            overrideDirectory: Directory('${dir.path}/routines'));
        await store.createLocal(
            mark: store.accountMark(),
            title: 'Push day', startedAt: DateTime.utc(2026, 2, 1));
      });

      await tester.pumpWidget(_gymScreen(store, routines));
      await tester.pump();

      expect(find.text('Workout in progress'), findsNothing);
    });

    // decisions.md § 662: the marker is a draft only when it is a JSON
    // object. A bare presence check offered a resume the runner's own routine
    // history — and the RPC behind it — both count as a session performed.
    testWidgets('a non-object under the draft key surfaces no resume card',
        (tester) async {
      for (final marker in <Object?>[<dynamic>[], 'draft', 7, null]) {
        final s = await _seedDraft(tester, draftMarker: marker);
        addTearDown(() => s.dir.deleteSync(recursive: true));

        await tester.pumpWidget(_gymScreen(s.store, s.routines));
        await tester.pump();

        expect(find.text('Workout in progress'), findsNothing,
            reason: 'marker $marker is not a JSON object, so not a draft');
        expect(find.text('Bench routine'), findsOneWidget,
            reason: 'the row still lists as a plain performed workout');
      }
    });

    group('an old session whose routine is not on this phone '
        '(decisions § 3483)', () {
      final gone =
          find.textContaining('The routine for this session is no longer');
      final unread =
          find.textContaining("The routine for this session isn't on this");
      final resume = find.widgetWithText(FilledButton, 'Resume');

      Future<({LocalGymStore store, LocalRoutineStore routines, Directory dir})>
          open(WidgetTester tester, ApiClient? api) async {
        final s = await _seedDraft(tester, withRoutine: false);
        addTearDown(() => s.dir.deleteSync(recursive: true));
        await tester.pumpWidget(_gymScreen(s.store, s.routines, api: api));
        await tester.pump();
        await tester.pump();
        return s;
      }

      testWidgets('gone: the card says so, and Save as is keeps the sets',
          (tester) async {
        final s = await open(tester, _RoutineApi());
        expect(gone, findsOneWidget);
        expect(resume, findsNothing);
        expect(find.widgetWithText(TextButton, 'Discard'), findsOneWidget);
        await tester.tap(gone);
        await tester.pump();
        expect(find.text('Complete set'), findsNothing);

        await tester.tap(find.widgetWithText(FilledButton, 'Save as is'));
        await _pumpUntil(tester, () => !tester.any(gone),
            describe: 'the card to clear after "Save as is"');
        final w = s.store.workouts.single;
        expect(w.sets.single['weight_kg'], 80.0);
        expect((w.row['metadata'] as Map).containsKey('gym_session_draft'),
            isFalse);
      });

      testWidgets('not synced here yet: it resumes on the server copy',
          (tester) async {
        await open(tester, _RoutineApi(answer: _benchOnServer));
        expect(gone, findsNothing);
        expect(resume, findsOneWidget);
      });

      testWidgets('nothing is said while the server is being asked',
          (tester) async {
        final gate = Completer<void>();
        await open(tester, _RoutineApi(gate: gate));
        expect(find.text('Workout in progress'), findsNothing);
        gate.complete();
        await tester.pump();
        await tester.pump();
        expect(gone, findsOneWidget);
      });

      testWidgets('a failed read is not "gone", and a pull asks again',
          (tester) async {
        final api = _RoutineApi(routineFails: true);
        await open(tester, api);
        expect(unread, findsOneWidget);
        expect(gone, findsNothing);
        expect(resume, findsNothing);
        expect(find.widgetWithText(FilledButton, 'Save as is'), findsOneWidget);

        api
          ..routineFails = false
          ..answer = _benchOnServer;
        await tester
            .widget<RefreshIndicator>(find.byType(RefreshIndicator).first)
            .onRefresh();
        await tester.pump();
        await tester.pump();
        expect(unread, findsNothing);
        expect(resume, findsOneWidget);
      });

      testWidgets('signed out, nobody can be asked', (tester) async {
        await open(tester, null);
        expect(unread, findsOneWidget);
        expect(gone, findsNothing);
      });

      testWidgets('a routine deleted here and not sent yet is gone',
          (tester) async {
        final s = await _seedDraft(tester);
        addTearDown(() => s.dir.deleteSync(recursive: true));
        await tester.runAsync(() => s.routines.deleteLocal('routine-1'));
        await tester.pumpWidget(_gymScreen(s.store, s.routines,
            api: _RoutineApi(answer: _benchOnServer)));
        await tester.pump();
        await tester.pump();
        expect(gone, findsOneWidget);
        expect(resume, findsNothing);
      });
    });

    testWidgets(
        'Resume restores the runner mid-routine and finishing completes '
        'the same draft row', (tester) async {
      final s = await _seedDraft(tester);
      addTearDown(() => s.dir.deleteSync(recursive: true));

      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pump();

      await tester.tap(find.widgetWithText(FilledButton, 'Resume'));
      await tester.pumpAndSettle();

      // The replayed draft lands on set 2 of 2, not back at set 1.
      expect(find.text('Set 2 of 2 · 2 of 2 in session'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Complete set'));
      await tester.pump();

      await tester.tap(find.text('Finish'));
      // The save banner is the last thing _finishAndSave does, so waiting for
      // it proves the store write it awaited first has landed. The api here
      // is offline, so since #1374 FS-15 the banner says the workout is saved
      // on the phone rather than claiming a sync that did not happen.
      await _pumpUntil(
          tester,
          () => tester.any(find.text(
              "Saved on this phone. It will sync when you're back online.")),
          describe: 'the saved banner _finishAndSave shows after its write');

      final w = s.store.workouts.single;
      expect(w.sets.length, 2,
          reason: 'the replayed draft set and the freshly logged one must '
              'both persist onto the one draft row');
      final meta = w.row['metadata'] as Map;
      expect(meta.containsKey('gym_session_draft'), isFalse,
          reason: 'finishing must clear the draft marker');
      expect(meta['gym_adherence'], 'completed');

    });

    // decisions § 3161: the replay is by step position, so a routine edited on
    // web in the meantime must not decide which exercise a logged set is.
    for (final (name, withRoutine) in [('edited', true), ('deleted', false)]) {
      testWidgets(
          'offline, a session whose routine was $name resumes on its own steps',
          (tester) async {
        final s = await _seedDraft(tester,
            withRoutine: withRoutine,
            edited: withRoutine,
            draftMarker: _draftWithSteps);
        addTearDown(() => s.dir.deleteSync(recursive: true));

        await tester.pumpWidget(_gymScreen(s.store, s.routines));
        await tester.pump();
        expect(find.text('Bench routine · 1 set logged'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Resume'));
        await tester.pumpAndSettle();
        expect(find.text('Set 2 of 2 · 2 of 2 in session'), findsOneWidget);

        await tester.tap(find.widgetWithText(FilledButton, 'Complete set'));
        await tester.pump();
        await tester.tap(find.text('Finish'));
        await _pumpUntil(
            tester,
            () => tester.any(find.text(
                "Saved on this phone. It will sync when you're back online.")),
            describe: 'the saved banner after Finish');

        final w = s.store.workouts.single;
        expect([for (final set in w.sets) set['exercise_name']],
            ['Bench', 'Bench']);
        final results =
            (w.row['metadata'] as Map)['gym_step_results'] as List;
        expect({for (final r in results) (r as Map)['exercise_key']}, {'bench'});
      });
    }

    testWidgets('a session with its own steps is offered though routines failed to load',
        (tester) async {
      final s = await _seedDraft(tester,
          withRoutine: false, draftMarker: _draftWithSteps);
      addTearDown(() => s.dir.deleteSync(recursive: true));

      // Never initialised, which is what a failed init leaves behind.
      await tester.pumpWidget(_gymScreen(s.store, LocalRoutineStore()));
      await tester.pump();
      expect(find.widgetWithText(FilledButton, 'Resume'), findsOneWidget);
    });

    testWidgets(
        'a session saved by an older app is not resumed onto an edited routine',
        (tester) async {
      final s = await _seedDraft(tester, edited: true);
      addTearDown(() => s.dir.deleteSync(recursive: true));

      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pump();

      expect(
          find.text('This routine changed since you started'), findsOneWidget);
      expect(
          find.textContaining(
              'Resuming would put those sets under the wrong exercises.'),
          findsOneWidget);
      expect(find.text('Resume'), findsNothing);
      await tester.tap(find.text('This routine changed since you started'));
      await tester.pumpAndSettle();
      expect(find.text('Complete set'), findsNothing,
          reason: 'the card itself must not resume either');

      await tester.tap(find.widgetWithText(FilledButton, 'Save as is'));
      await _pumpUntil(
          tester,
          () => !tester.any(find.text('This routine changed since you started')),
          describe: 'the card to clear after "Save as is"');
      final w = s.store.workouts.single;
      expect(w.sets.single['exercise_name'], 'Bench');
      expect(w.sets.single['weight_kg'], 80.0);
      expect((w.row['metadata'] as Map).containsKey('gym_session_draft'), isFalse);
    });

    testWidgets('Save as is keeps the sets and clears the draft marker',
        (tester) async {
      final s = await _seedDraft(tester);
      addTearDown(() => s.dir.deleteSync(recursive: true));

      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pump();

      await tester.tap(find.widgetWithText(TextButton, 'Save as is'));
      await _pumpUntil(
          tester, () => !tester.any(find.text('Workout in progress')),
          describe: 'the in-progress card to clear after "Save as is"');

      final w = s.store.workouts.single;
      expect(w.sets.length, 1);
      final meta = w.row['metadata'] as Map;
      expect(meta.containsKey('gym_session_draft'), isFalse);
      expect(meta['routine_id'], 'routine-1');

    });

    testWidgets('Discard confirms, then deletes the draft row',
        (tester) async {
      final s = await _seedDraft(tester);
      addTearDown(() => s.dir.deleteSync(recursive: true));

      await tester.pumpWidget(_gymScreen(s.store, s.routines));
      await tester.pump();

      await tester.tap(find.widgetWithText(TextButton, 'Discard'));
      await tester.pumpAndSettle();
      expect(find.text('Discard session?'), findsOneWidget);

      // Cancel keeps the draft.
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Cancel')));
      await tester.pumpAndSettle();
      expect(find.text('Workout in progress'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Discard'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Discard')));
      await _pumpUntil(
          tester, () => !tester.any(find.text('Workout in progress')),
          describe: 'the in-progress card to clear after the discard');

      expect(s.store.workouts, isEmpty);
    });

    testWidgets('a session discarded as restorable while signed out is not '
        'deleted for good', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _AccountApi();
      OfflineSyncStore.currentUserIdProvider = () => api.userId;
      recentlyDeletedSwitch.debugSet('user-1', true);
      addTearDown(() {
        OfflineSyncStore.currentUserIdProvider = null;
        recentlyDeletedSwitch.debugSet(null, null);
      });
      final s = await _seedDraft(tester);
      addTearDown(() => s.dir.deleteSync(recursive: true));
      final draft = s.store.workouts.single;
      final held = (
        workout: {
          ...draft.row,
          'user_id': 'user-1',
          'last_modified_at': '2026-03-01T10:05:00.000Z',
        },
        sets: draft.sets,
      );
      api.rows[draft.id] = held;
      await tester.runAsync(() async {
        await s.store.clear();
        await s.store.replaceFromServer([held]);
      });

      await tester.pumpWidget(_gymScreen(s.store, s.routines, api: api));
      await pumpUntilStoreWritesSettle(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Discard'));
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        api.userId = null;
        await s.store.clearForSignOut('user-1');
      });
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Discard')));
      var owed = const <String, GymDeleteOwed>{};
      await tester.pumpAndSettle();
      await tester.runAsync(
          () async => owed = await GymDiscardsOwed.load('user-1'));
      expect(owed[draft.id]?.promise, DeletePromise.restorable);

      api.userId = 'user-1';
      await tester.runAsync(() async {
        expect(await s.store.carryOutDiscards(api), isTrue);
        await s.store.syncWithServer(api);
      });
      expect(api.asked, [draft.id]);
      expect(api.rows, contains(draft.id));
      expect(s.store.byId(draft.id), isNotNull);
      await pumpUntilStoreWritesSettle(tester);
    });
  });
}
