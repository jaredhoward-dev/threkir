import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/changed_items.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/preferences.dart';
import '../lib/settings_sync.dart';
import '../lib/water_days.dart';
import 'gym_account_fake.dart';

final _at = DateTime.utc(2027, 1, 5, 8);

GymWorkoutRow _row(String id, String title) => GymWorkoutRow(
      id: id,
      userId: 'u1',
      title: title,
      startedAt: _at,
      isPublic: false,
      setCount: 1,
      volumeKg: 500,
      lastModifiedAt: _at,
      createdAt: _at,
      metadata: const <String, dynamic>{},
    );

class _Server extends ApiClient {
  final Map<String, GymWorkoutRow> workouts = {};
  final List<String> updates = [];
  String? viewer = 'u1';
  Object? readError;
  Object? writeError;
  void Function()? duringRead;
  Object? listError;
  List<ChangeRequest> requests = const [];

  int water = 3500;
  Object? tapError;

  @override
  Future<int?> fetchWaterIntake(String day) async {
    final e = readError;
    if (e != null) throw e;
    return water;
  }

  @override
  Future<int> adjustWaterIntake(String day, int delta, String id) async {
    final e = tapError;
    if (e != null) throw e;
    return water += delta;
  }

  @override
  Future<List<MealTemplateRow>> fetchMealTemplates({int limit = 100}) async {
    final e = readError;
    if (e != null) throw e;
    duringRead?.call();
    return const [];
  }

  @override
  String? get userId => viewer;

  final Map<String, GymRoutineRow> routines = {};
  final Map<String, FoodLogRow> food = {};

  @override
  Future<
      ({
        GymRoutineRow routine,
        List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
            exercises,
      })?> fetchGymRoutineDetail(String id) async {
    final e = readError;
    if (e != null) throw e;
    duringRead?.call();
    final r = routines[id];
    if (r == null) return null;
    return (
      routine: r,
      exercises: [
        (
          exercise: GymRoutineExerciseRow(
            id: 'e1',
            routineId: id,
            exerciseName: 'Row',
            exerciseKey: 'row',
            position: 0,
            modality: 'weight_reps',
            progression: 'none',
            progressionParams: const <String, dynamic>{},
          ),
          sets: [
            GymRoutineSetRow(
              id: 'rs1',
              routineExerciseId: 'e1',
              setIndex: 0,
              setType: 'working',
              targetRepsMin: 8,
            ),
          ],
        ),
      ],
    );
  }

  @override
  Future<({GymRoutineSaveStatus status, String? lastModifiedAt})>
      saveGymRoutine({
    required String id,
    required String expectedLastModifiedAt,
    required String title,
    String? notes,
    required List<Map<String, dynamic>> exercises,
  }) async {
    final e = writeError;
    if (e != null) throw e;
    updates.add('$id $title');
    return (
      status: GymRoutineSaveStatus.saved,
      lastModifiedAt: _at.add(const Duration(days: 2)).toIso8601String(),
    );
  }

  @override
  Future<List<FoodLogRow>> fetchFoodLog({
    required DateTime from,
    required DateTime to,
  }) async {
    final e = readError;
    if (e != null) throw e;
    duringRead?.call();
    return [
      for (final f in food.values)
        if (!f.startedAt.isBefore(from) && f.startedAt.isBefore(to)) f,
    ];
  }

  @override
  Future<void> updateFoodLog(
    String id, {
    String? itemName,
    String? mealSlot,
    double? calories,
    bool clearCalories = false,
    double? proteinG,
    bool clearProteinG = false,
    double? carbsG,
    bool clearCarbsG = false,
    double? fatG,
    bool clearFatG = false,
    double? fiberG,
    double? sugarG,
    double? sodiumMg,
    double? saturatedFatG,
    double? cholesterolMg,
    bool? isPublic,
    DateTime? lastModifiedAt,
  }) async {
    final e = writeError;
    if (e != null) throw e;
    updates.add('$id $itemName');
  }

  @override
  Future<List<ChangeRequest>> fetchChangeRequests() async {
    final e = listError;
    if (e != null) throw e;
    return requests;
  }

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    final e = readError;
    if (e != null) throw e;
    duringRead?.call();
    final w = workouts[id];
    if (w == null) return null;
    return (
      workout: w,
      sets: [
        GymSetRow(
          id: 's1',
          workoutId: id,
          setIndex: 0,
          exerciseName: 'Squat',
          exerciseKey: 'squat',
          reps: 5,
          weightKg: 105,
          setType: 'working',
        ),
      ],
    );
  }

  @override
  Future<GymEditAnswer> saveGymWorkoutEdit(
    String id, {
    required GymWorkoutCopy? seen,
    Map<String, dynamic> patch = const {},
    List<Map<String, dynamic>>? sets,
    String? saveId,
    List<String> unanswered = const [],
  }) async {
    final e = writeError;
    if (e != null) throw e;
    if (seen != null) updates.add('$id ${patch['title']}');
    return (
      status: seen == null
          ? GymWorkoutSaveStatus.changed
          : GymWorkoutSaveStatus.saved,
      copy: GymWorkoutCopy(
        row: {...(workouts[id] ?? _row(id, 'Leg day')).toJson(), ...patch},
        sets: sets ?? const [],
        version: _at.toIso8601String(),
      ),
      landed: null,
    );
  }
}

GymRoutineRow _routine(String id, String title) => GymRoutineRow(
      id: id,
      authorId: 'u1',
      title: title,
      periodisation: 'none',
      exerciseCount: 1,
      lastModifiedAt: _at,
      createdAt: _at,
      isPublicTemplate: false,
    );

FoodLogRow _meal(String id, String name, {DateTime? at}) => FoodLogRow(
      id: id,
      userId: 'u1',
      itemName: name,
      isPublic: false,
      isEstimate: false,
      loggedByConnector: false,
      startedAt: at ?? _at,
      createdAt: _at,
      lastModifiedAt: _at,
    );

ChangeRequest _request({
  String id = 'r',
  String? item = 'w',
  String kind = 'gym_workout',
  String status = 'waiting',
  Map<String, dynamic> before = const {},
  Map<String, dynamic>? after,
  DateTime? date,
}) =>
    ChangeRequest(
      id: id,
      itemKind: kind,
      itemId: item,
      itemDate: date,
      action: 'edit',
      status: status,
      before: before,
      after: after,
    );

/// The account's settings as the server holds them, counting each read.
class _Settings implements SettingsService {
  _Settings(this.server);

  Map<String, dynamic> server;
  Object? loadError;
  int loads = 0;
  late Map<String, dynamic> _bag = Map.of(server);
  bool _hydrated = true;

  @override
  Map<String, dynamic>? get universalBeforeLoad => null;
  @override
  Map<String, dynamic> get universal => _bag;
  @override
  Map<String, dynamic> get device => const {};
  @override
  bool get isServerHydrated => _hydrated;
  @override
  T? effective<T>(String key, {T? fallback}) => (_bag[key] ?? fallback) as T?;

  @override
  Future<SettingsService> load() async {
    loads++;
    final e = loadError;
    _hydrated = e == null;
    if (e == null) _bag = Map.of(server);
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ChangeRequest _setting(String key, Object? from, Object? to,
        {String status = 'waiting'}) =>
    _request(
      kind: 'setting',
      item: null,
      status: status,
      before: {'setting': key, 'value': from},
      after: {'setting': key, 'value': to},
    );

const _day = '2027-01-05';
final _water = _request(
    kind: 'water_day', before: {'day': _day, 'water_ml': 3500});

void main() {
  late Directory tmp;
  late _Server server;
  late LocalGymStore gym;
  late ChangedItems items;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('changed_items_');
    server = _Server();
    gym = LocalGymStore();
    await gym.init(overrideDirectory: tmp);
    items = ChangedItems(api: server, gymStore: gym);
    await gym.persist(StoredGymWorkout(
      row: _row('w', 'Leg day').toJson(),
      sets: const [],
      syncState: SyncState.synced,
      // Ahead of the server's clock, as a phone's can be.
      lastModifiedAt: _at.add(const Duration(days: 1)),
    ));
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  test('a changed workout is on the phone at once, on disk too', () async {
    server.workouts['w'] = _row('w', 'Legs');
    var told = 0;
    gym.addListener(() => told++);
    expect(await items.show(_request()), isTrue);
    expect(gym.byId('w')!.workout.title, 'Legs');
    expect(gym.byId('w')!.sets.single['weight_kg'], 105);
    expect(told, greaterThan(0));
    final reopened = LocalGymStore();
    await reopened.init(overrideDirectory: tmp);
    expect(reopened.byId('w')!.workout.title, 'Legs');
  });

  test('a deleted workout leaves the phone, and an undo brings it back',
      () async {
    expect(await items.show(_request()), isTrue);
    expect(gym.byId('w'), isNull);
    final reopened = LocalGymStore();
    await reopened.init(overrideDirectory: tmp);
    expect(reopened.byId('w'), isNull);

    server.workouts['w'] = _row('w', 'Leg day');
    expect(await items.show(_request()), isTrue);
    expect(gym.byId('w')!.workout.title, 'Leg day');
  });

  test('an unsent edit survives a delete and a change made elsewhere',
      () async {
    await gym.updateLocal('w', title: 'Mine');
    await items.show(_request());
    expect(gym.byId('w')!.workout.title, 'Mine');
    server.workouts['w'] = _row('w', 'Theirs');
    await items.show(_request());
    expect(gym.byId('w')!.workout.title, 'Mine');
    expect(gym.byId('w')!.syncState, SyncState.pendingUpdate);
  });

  test('an unsent edit goes first, and holds the answer back if it cannot',
      () async {
    expect(await items.prepare(_request()), isTrue);
    expect(server.updates, isEmpty);

    await gym.updateLocal('w', title: 'Mine');
    server.writeError = const SocketException('no network');
    expect(await items.prepare(_request()), isFalse);
    server.writeError = null;
    expect(await items.prepare(_request()), isTrue);
    expect(server.updates, ['w Mine']);
  });

  test('a failed read keeps the copy and says so', () async {
    server.readError = const SocketException('no network');
    expect(await items.show(_request()), isFalse);
    expect(gym.byId('w'), isNotNull);
  });

  test('nothing read for one account is applied for the next', () async {
    server.duringRead = () => server.viewer = 'u2';
    expect(await items.show(_request()), isFalse);
    expect(gym.byId('w'), isNotNull);
    server.viewer = null;
    expect(await items.show(_request()), isFalse);
  });

  test('a new water total is what the diary shows, and a failed read is said',
      () async {
    final diary = WaterDays.of(server);
    await diary.load(_day);
    expect(diary.mlOf(_day), 3500);
    server.water = 300;
    expect(await items.show(_water), isTrue);
    expect(diary.mlOf(_day), 300);
    server.readError = const SocketException('no network');
    expect(await items.show(_water), isFalse);
    expect(diary.mlOf(_day), 300);
  });

  test('a tap still on the phone goes first, and holds the answer back if it '
      'cannot', () async {
    expect(await items.prepare(_water), isTrue);
    server.tapError = const SocketException('no network');
    await WaterDays.of(server).change(_day, 250);
    expect(await items.prepare(_water), isFalse);
    expect(
        await items.prepare(
            _request(kind: 'water_day', before: {'day': '2027-01-04'})),
        isTrue,
        reason: 'the tap is for another day');
    server.tapError = null;
    expect(await items.prepare(_water), isTrue);
    expect(server.water, 3750);
  });

  test('saved meals that could not be read, or were read for another account, '
      'are left as they are', () async {
    final meals = LocalMealTemplateStore();
    await meals.init(
        overrideDirectory: await Directory('${tmp.path}/meals').create());
    await meals.replaceFromServer([
      (
        template: {
          'id': 'm',
          'user_id': 'u1',
          'name': 'Oats',
          'item_count': 0,
          'created_at': _at.toIso8601String(),
          'last_modified_at': _at.toIso8601String(),
        },
        items: const [],
      ),
    ]);
    final changed = ChangedItems(api: server, mealStore: meals);
    final meal = _request(kind: 'saved_meal', item: 'm');
    server.readError = const SocketException('no network');
    expect(await changed.show(meal), isFalse);
    server
      ..readError = null
      ..duringRead = () => server.viewer = 'u2';
    expect(await changed.show(meal), isFalse);
    expect(meals.byId('m')!.name, 'Oats');
    server
      ..viewer = 'u1'
      ..duringRead = null;
    expect(await changed.show(meal), isTrue);
    expect(meals.byId('m'), isNull);
  });

  group('a routine', () {
    late LocalRoutineStore routines;
    late ChangedItems changed;
    final asked = _request(kind: 'gym_routine', item: 'p');

    setUp(() async {
      routines = LocalRoutineStore();
      await routines.init(
          overrideDirectory: await Directory('${tmp.path}/routines').create());
      changed = ChangedItems(api: server, routineStore: routines);
      final row = _routine('p', 'Push day').toJson();
      await routines.persist(StoredRoutine(
        row: row,
        exercises: const [],
        syncState: SyncState.synced,
        lastModifiedAt: _at,
      ));
    });

    Future<void> edit(String title) async {
      final opened = routines.byId('p')!;
      await routines.updateLocal(opened,
          mark: routines.accountMark(),
          title: title,
          exercises: [
            StoredRoutineExercise(
                exerciseName: 'Row', exerciseKey: 'row', sets: const []),
          ]);
    }

    test('changed by an approved request is on the phone at once', () async {
      server.routines['p'] = _routine('p', 'Push day, heavier');
      expect(await changed.show(asked), isTrue);
      expect(routines.byId('p')!.title, 'Push day, heavier');
      expect(routines.byId('p')!.exercises.single.exerciseName, 'Row');
      final reopened = LocalRoutineStore();
      await reopened.init(overrideDirectory: Directory('${tmp.path}/routines'));
      expect(reopened.byId('p')!.title, 'Push day, heavier');
    });

    test('deleted by an approved request leaves the phone', () async {
      expect(await changed.show(asked), isTrue);
      expect(routines.byId('p'), isNull);
    });

    test('an unsent edit goes first, and holds the answer back if it cannot',
        () async {
      server.routines['p'] = _routine('p', 'Push day');
      expect(await changed.prepare(asked), isTrue);
      expect(server.updates, isEmpty);
      await edit('Mine');
      server.writeError = const SocketException('no network');
      expect(await changed.prepare(asked), isFalse);
      server.writeError = null;
      expect(await changed.prepare(asked), isTrue);
      expect(server.updates, ['p Mine']);
    });

    // The routine screens each open a store of their own over these files.
    Future<ChangedItems> throughAnotherStore() async {
      final second = LocalRoutineStore();
      await second.init(overrideDirectory: Directory('${tmp.path}/routines'));
      return ChangedItems(api: server, routineStore: second);
    }

    test('an edit sent for an approved change is not sent again by the '
        'screen\'s own store, which shows the change with no conflict',
        () async {
      server.routines['p'] = _routine('p', 'Push day');
      await edit('Mine');
      final answer = await throughAnotherStore();
      expect(await answer.prepare(asked), isTrue);
      expect(server.updates, ['p Mine']);
      expect(routines.byId('p')!.syncState, SyncState.synced);

      server.routines['p'] = _routine('p', 'Approved');
      expect(await answer.show(asked), isTrue);
      expect(routines.byId('p')!.title, 'Approved');
      expect(routines.byId('p')!.conflict, isNull);
      await routines.syncWithServer(server);
      expect(server.updates, ['p Mine']);
      expect(routines.byId('p')!.title, 'Approved');
    });

    test('a routine an approved request deleted leaves the screen\'s own '
        'store and is not saved again', () async {
      server.routines['p'] = _routine('p', 'Push day');
      await edit('Mine');
      final answer = await throughAnotherStore();
      expect(await answer.prepare(asked), isTrue);
      server.routines.remove('p');
      expect(await answer.show(asked), isTrue);
      expect(routines.byId('p'), isNull);
      await routines.syncWithServer(server);
      expect(server.updates, ['p Mine']);
    });

    test('an edit that could not be sent stays unsent in the screen\'s own '
        'store', () async {
      server.routines['p'] = _routine('p', 'Push day');
      await edit('Mine');
      final answer = await throughAnotherStore();
      server.writeError = const SocketException('no network');
      expect(await answer.prepare(asked), isFalse);
      expect(routines.byId('p')!.syncState, SyncState.pendingUpdate);
      expect(routines.byId('p')!.title, 'Mine');
    });

    test('an unsent edit is not replaced, and a failed read is said', () async {
      await edit('Mine');
      server.routines['p'] = _routine('p', 'Theirs');
      await changed.show(asked);
      expect(routines.byId('p')!.title, 'Mine');
      server.readError = const SocketException('no network');
      expect(await changed.show(asked), isFalse);
    });
  });

  group('a food entry', () {
    late LocalFoodStore food;
    late ChangedItems changed;
    final asked = _request(kind: 'food', item: 'f', date: _at);

    setUp(() async {
      food = LocalFoodStore();
      await food.init(
          overrideDirectory: await Directory('${tmp.path}/food').create());
      changed = ChangedItems(api: server, foodStore: food);
      final row = _meal('f', 'Porridge').toJson();
      await food.persist(StoredFood(
        row: row,
        syncState: SyncState.synced,
        lastModifiedAt: _at,
      ));
    });

    String? name() => food.rowsById['f']?.row['item_name'] as String?;

    test('changed by an approved request is on the phone at once', () async {
      server.food['f'] = _meal('f', 'Porridge with banana');
      expect(await changed.show(asked), isTrue);
      expect(name(), 'Porridge with banana');
    });

    test('moved to another time is found there', () async {
      final later = _at.add(const Duration(hours: 4));
      server.food['f'] = _meal('f', 'Lunch porridge', at: later);
      expect(
          await changed.show(_request(
              kind: 'food',
              item: 'f',
              date: _at,
              after: {'started_at': later.toIso8601String()})),
          isTrue);
      expect(name(), 'Lunch porridge');
    });

    test('deleted by an approved request leaves the phone', () async {
      expect(await changed.show(asked), isTrue);
      expect(food.rowsById['f'], isNull);
    });

    test('with no time to read it by, the copy is said to be out of date',
        () async {
      expect(await changed.show(_request(kind: 'food', item: 'f')), isFalse);
      expect(name(), 'Porridge');
    });

    test('an unsent edit goes first, and holds the answer back if it cannot',
        () async {
      expect(await changed.prepare(asked), isTrue);
      expect(server.updates, isEmpty);
      await food.updateLocal('f', itemName: 'Mine');
      server.writeError = const SocketException('no network');
      expect(await changed.prepare(asked), isFalse);
      server.writeError = null;
      expect(await changed.prepare(asked), isTrue);
      expect(server.updates, ['f Mine']);
    });

    Future<ChangedItems> throughAnotherStore() async {
      final second = LocalFoodStore();
      await second.init(overrideDirectory: Directory('${tmp.path}/food'));
      return ChangedItems(api: server, foodStore: second);
    }

    test('an edit sent for an approved change is not sent again by the '
        'diary\'s own store, which shows the change', () async {
      await food.updateLocal('f', itemName: 'Mine');
      final answer = await throughAnotherStore();
      expect(await answer.prepare(asked), isTrue);
      expect(server.updates, ['f Mine']);
      expect(food.rowsById['f']!.syncState, SyncState.synced);

      server.food['f'] = _meal('f', 'Approved');
      expect(await answer.show(asked), isTrue);
      expect(name(), 'Approved');
      await food.syncWithServer(server);
      expect(server.updates, ['f Mine'], reason: 'nothing old is sent');
      expect(name(), 'Approved');
    });

    test('an entry an approved request deleted leaves the diary\'s own store '
        'and is not saved again', () async {
      await food.updateLocal('f', itemName: 'Mine');
      final answer = await throughAnotherStore();
      expect(await answer.prepare(asked), isTrue);
      expect(await answer.show(asked), isTrue);
      expect(food.rowsById['f'], isNull);
      await food.syncWithServer(server);
      expect(server.updates, ['f Mine']);
      final reopened = LocalFoodStore();
      await reopened.init(overrideDirectory: Directory('${tmp.path}/food'));
      expect(reopened.rowsById['f'], isNull);
    });

    test('with no store handed in, the app\'s own one is used', () async {
      LocalFoodStore.app = food;
      addTearDown(() => LocalFoodStore.app = null);
      await food.updateLocal('f', itemName: 'Mine');
      final answer = ChangedItems(api: server);
      expect(await answer.prepare(asked), isTrue);
      expect(server.updates, ['f Mine']);
      server.food['f'] = _meal('f', 'Approved');
      expect(await answer.show(asked), isTrue);
      expect(name(), 'Approved');
    });

    test('nothing read for one account is applied for the next', () async {
      server.food['f'] = _meal('f', 'Theirs');
      server.duringRead = () => server.viewer = 'u2';
      expect(await changed.show(asked), isFalse);
      expect(name(), 'Porridge');
    });
  });

  group('a setting', () {
    late Preferences prefs;
    late _Settings account;
    late SettingsSyncService sync;
    late ValueNotifier<bool> recording;
    late List<String> watch;
    late ChangedItems changed;

    setUp(() async {
      prefs = Preferences();
      await prefs.init();
      watch = [];
      prefs.appleWatchPrefsPush = ({
        required preferredUnit,
        required audioCues,
        defaultActivityType,
        privacyDefault,
        hrZoneCutoffs,
        voiceFeedbackVerbosity,
        workoutStepCues,
      }) async {
        watch.add('$preferredUnit $defaultActivityType');
        return true;
      };
      account = _Settings({'preferred_unit': 'km'});
      sync = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => account,
        timeZoneReader: () async => null,
      );
      await sync.onSignedIn();
      account.loads = 0;
      watch.clear();
      recording = ValueNotifier(false);
      changed = ChangedItems(
        api: server,
        gymStore: gym,
        settingsSync: sync,
        recording: recording,
      );
    });

    test('approved, it is read once and shows on the phone and the watch',
        () async {
      final asked = _setting('preferred_unit', 'km', 'mi');
      expect(await changed.prepare(asked), isTrue);
      expect(account.loads, 0);
      var told = 0;
      prefs.addListener(() => told++);
      account.server = {'preferred_unit': 'mi', 'weight_unit': 'lbs'};
      expect(await changed.show(asked), isTrue);
      expect(account.loads, 1);
      expect(prefs.useMiles, isTrue);
      expect(prefs.weightUnit, WeightUnit.lbs);
      expect(told, greaterThan(0));
      await pumpEventQueue();
      expect(watch.last, startsWith('mi '));
    });

    test('undone, it is read once and the old value is back', () async {
      account.server = {'preferred_unit': 'mi', 'default_activity_type': 'hike'};
      await sync.refresh();
      expect(prefs.defaultActivityType, 'hike');
      account.loads = 0;

      account.server = {'preferred_unit': 'km'};
      final undone = _setting('default_activity_type', null, 'hike',
          status: 'applied');
      expect(await changed.show(undone), isTrue);
      expect(account.loads, 1);
      expect(prefs.useMiles, isFalse);
      expect(prefs.defaultActivityType, 'run',
          reason: 'a key the undo took out goes back to the app default');
      await pumpEventQueue();
      expect(watch.last, 'km run');
    });

    test('a weight unit the undo took out goes back to the app default',
        () async {
      account.server = {'preferred_unit': 'km', 'weight_unit': 'lbs'};
      await sync.refresh();
      expect(prefs.weightUnit, WeightUnit.lbs);
      account.server = {'preferred_unit': 'km'};
      expect(await changed.show(_setting('weight_unit', null, 'lbs')), isTrue);
      expect(prefs.weightUnit, WeightUnit.kg);
    });

    test('no other kind reads the settings', () async {
      for (final r in [
        _request(),
        _water,
        _request(kind: 'run', item: 'run-1'),
        _request(kind: 'spaceship'),
      ]) {
        await changed.prepare(r);
        await changed.show(r);
      }
      expect(account.loads, 0);
    });

    test('a failed read leaves the old value and says so', () async {
      account
        ..server = {'preferred_unit': 'mi'}
        ..loadError = StateError('offline');
      expect(await changed.show(_setting('preferred_unit', 'km', 'mi')),
          isFalse);
      expect(account.loads, 1);
      expect(prefs.useMiles, isFalse);
      expect(watch, isEmpty);

      account.loadError = null;
      await sync.refresh();
      expect(prefs.useMiles, isTrue, reason: 'the next pull brings it');
    });

    test('a run being recorded keeps the units it started with', () async {
      recording.value = true;
      account.server = {'preferred_unit': 'mi'};
      expect(await changed.show(_setting('preferred_unit', 'km', 'mi')),
          isFalse);
      expect(prefs.useMiles, isFalse);
      recording.value = false;
      await sync.refresh();
      expect(prefs.useMiles, isTrue);
    });

    test('read for one account, it is not applied for the next', () async {
      account.server = {'preferred_unit': 'mi'};
      final asked = _setting('preferred_unit', 'km', 'mi');
      final shown = changed.show(asked);
      server.viewer = 'u2';
      expect(await shown, isFalse);
      expect(prefs.useMiles, isFalse);
    });
  });

  test('a kind with no copy on the phone needs nothing', () async {
    server.readError = StateError('not read');
    final other = _request(kind: 'spaceship');
    expect(await items.prepare(other), isTrue);
    expect(await items.show(other), isTrue);
  });

  test('the count is of what waits, and unknown is not none', () async {
    expect(await waitingChangeCount(null), isNull);
    expect(await waitingChangeCount(server), 0);
    server.requests = [
      _request(),
      _request(id: 'r2', status: 'applied'),
    ];
    expect(await waitingChangeCount(server), 1);
    for (final e in [const ChangeRequestsOff(), StateError('down')]) {
      server.listError = e;
      expect(await waitingChangeCount(server), isNull);
    }
    server
      ..listError = null
      ..viewer = null;
    expect(await waitingChangeCount(server), isNull);
  });
}
