import 'dart:async';
import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/deleted_items.dart';
import '../lib/local_food_store.dart';
import '../lib/local_gym_store.dart';
import '../lib/local_meal_template_store.dart';
import '../lib/local_recipe_store.dart';
import '../lib/local_routine_store.dart';
import '../lib/local_run_store.dart';
import '../lib/offline_sync_store.dart';
import '../lib/restored_items.dart';

final _at = DateTime.utc(2027, 1, 5, 8, 0, 0, 0, 42);

/// The server's live tables, by id. A DELETE removes the row for good, as the
/// app's own deletes do.
class _Server extends ApiClient {
  final Map<String, GymWorkoutRow> workouts = {};
  final Map<String, FoodLogRow> food = {};
  final Map<String, GymRoutineRow> routines = {};
  final List<String> deletes = [];
  String? viewer = 'u1';
  Object? readError;

  /// Runs while a read is out.
  void Function()? duringRead;

  /// Held open until completed, when set.
  Completer<void>? deleteGate;
  final Completer<void> deleteArrived = Completer<void>();

  @override
  String? get userId => viewer;

  void _read() {
    final e = readError;
    if (e != null) throw e;
    duringRead?.call();
  }

  Future<void> _delete(String id, Map<String, Object> table) async {
    if (!deleteArrived.isCompleted) deleteArrived.complete();
    await deleteGate?.future;
    deletes.add(id);
    table.remove(id);
  }

  @override
  Future<({GymWorkoutRow workout, List<GymSetRow> sets})?>
      fetchGymWorkoutWithSets(String id) async {
    _read();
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
          weightKg: 100,
          setType: 'working',
        ),
      ],
    );
  }

  final runs = <String>{};

  @override
  Future<List<Run>> getRunsByIds(Iterable<String> ids) async => [
        for (final id in ids)
          if (runs.contains(id))
            Run(
              id: id,
              startedAt: DateTime.utc(2026, 12, 1, 7),
              duration: const Duration(minutes: 30),
              distanceMetres: 5000,
              source: RunSource.app,
            ),
      ];

  @override
  Future<TrashMove> moveToTrash(String kind, String id) async => TrashMove.off;

  @override
  Future<void> deleteGymWorkout(String id) => _delete(id, workouts);

  @override
  Future<List<FoodLogRow>> fetchFoodLogByIds(List<String> ids) async {
    _read();
    return [for (final id in ids) ?food[id]];
  }

  @override
  Future<void> deleteFoodLog(String id) => _delete(id, food);

  @override
  Future<
      ({
        GymRoutineRow routine,
        List<({GymRoutineExerciseRow exercise, List<GymRoutineSetRow> sets})>
            exercises,
      })?> fetchGymRoutineDetail(String id) async {
    _read();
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
  Future<void> deleteGymRoutine(String id) => _delete(id, routines);

  final Map<String, MealTemplateRow> meals = {};
  final Map<String, RecipeRow> recipes = {};

  @override
  Future<({MealTemplateRow template, List<MealTemplateItemRow> items})?>
      fetchMealTemplateDetail(String id) async {
    _read();
    final t = meals[id];
    if (t == null) return null;
    return (
      template: t,
      items: [
        MealTemplateItemRow(
          id: 'i1',
          templateId: id,
          position: 0,
          itemName: 'Porridge',
        ),
      ],
    );
  }

  @override
  Future<void> deleteMealTemplate(String id) => _delete(id, meals);

  @override
  Future<({RecipeRow recipe, List<RecipeIngredientRow> ingredients})?>
      fetchRecipeDetail(String id) async {
    _read();
    final r = recipes[id];
    if (r == null) return null;
    return (
      recipe: r,
      ingredients: [
        RecipeIngredientRow(
          id: 'n1',
          recipeId: id,
          position: 0,
          itemName: 'Rice',
          quantity: 1,
        ),
      ],
    );
  }

  @override
  Future<void> deleteRecipe(String id) => _delete(id, recipes);
}

MealTemplateRow _savedMeal(String id) => MealTemplateRow(
      id: id,
      userId: 'u1',
      name: 'Race breakfast',
      itemCount: 1,
      lastModifiedAt: _at,
      createdAt: _at,
    );

RecipeRow _recipe(String id) => RecipeRow(
      id: id,
      userId: 'u1',
      name: 'Rice bowl',
      servings: 2,
      ingredientCount: 1,
      lastModifiedAt: _at,
      createdAt: _at,
    );

GymWorkoutRow _workout(String id, {DateTime? at}) => GymWorkoutRow(
      id: id,
      userId: 'u1',
      title: 'Leg day',
      startedAt: at ?? _at,
      isPublic: false,
      setCount: 1,
      volumeKg: 500,
      lastModifiedAt: _at,
      createdAt: _at,
      metadata: const <String, dynamic>{},
    );

FoodLogRow _meal(String id, {DateTime? at}) => FoodLogRow(
      id: id,
      userId: 'u1',
      itemName: 'Porridge',
      isPublic: false,
      isEstimate: false,
      loggedByConnector: false,
      startedAt: at ?? _at,
      createdAt: _at,
      lastModifiedAt: _at,
    );

GymRoutineRow _routine(String id) => GymRoutineRow(
      id: id,
      authorId: 'u1',
      title: 'Push day',
      periodisation: 'none',
      exerciseCount: 1,
      lastModifiedAt: _at,
      createdAt: _at,
      isPublicTemplate: false,
    );

DeletedItem _deleted(DeletedItemKind kind, String id) => DeletedItem(
      kind: kind,
      id: id,
      name: 'x',
      itemDate: _at,
      deletedAt: DateTime.utc(2027, 1, 10),
      expiresAt: DateTime.utc(2027, 2, 7),
    );

void main() {
  late Directory tmp;
  late _Server server;
  late LocalGymStore gym;
  late LocalFoodStore food;
  late LocalRoutineStore routines;
  late LocalMealTemplateStore meals;
  late LocalRecipeStore recipes;
  late RestoredItems restored;

  Directory sub(String name) => Directory('${tmp.path}/$name');

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('restored_items_');
    server = _Server();
    gym = LocalGymStore();
    food = LocalFoodStore();
    routines = LocalRoutineStore();
    await gym.init(overrideDirectory: sub('gym'));
    await food.init(overrideDirectory: sub('food'));
    await routines.init(overrideDirectory: sub('routines'));
    meals = LocalMealTemplateStore();
    recipes = LocalRecipeStore();
    await meals.init(overrideDirectory: sub('meals'));
    await recipes.init(overrideDirectory: sub('recipes'));
    restored = RestoredItems(
      api: server,
      gymStore: gym,
      foodStore: food,
      routineStore: routines,
      mealStore: meals,
      recipeStore: recipes,
    );
  });

  tearDown(() async {
    if (tmp.existsSync()) await tmp.delete(recursive: true);
  });

  /// One kind's store, a synced copy in it, and the row as the server has it.
  final kinds = <DeletedItemKind,
      ({
        OfflineSyncStore Function() store,
        Future<void> Function() hold,
        void Function() putBack,
        Future<void> Function(OfflineSyncStore store) deleteHere,
        OfflineSyncStore Function() another,
      })>{
    DeletedItemKind.gymWorkout: (
      store: () => gym,
      hold: () => gym.replaceFromServer([
            (workout: _workout('a').toJson(), sets: const []),
          ]),
      putBack: () => server.workouts['a'] = _workout('a'),
      deleteHere: (s) => (s as LocalGymStore).deleteLocal('a'),
      another: LocalGymStore.new,
    ),
    DeletedItemKind.food: (
      store: () => food,
      hold: () => food.replaceFromServer([_meal('a').toJson()]),
      putBack: () => server.food['a'] = _meal('a'),
      deleteHere: (s) => (s as LocalFoodStore).deleteLocal('a'),
      another: LocalFoodStore.new,
    ),
    DeletedItemKind.gymRoutine: (
      store: () => routines,
      hold: () => routines.replaceFromServer([
            (routine: _routine('a').toJson(), exercises: const []),
          ]),
      putBack: () => server.routines['a'] = _routine('a'),
      deleteHere: (s) => (s as LocalRoutineStore).deleteLocal('a'),
      another: LocalRoutineStore.new,
    ),
    DeletedItemKind.savedMeal: (
      store: () => meals,
      hold: () => meals.replaceFromServer([
            (template: _savedMeal('a').toJson(), items: const []),
          ]),
      putBack: () => server.meals['a'] = _savedMeal('a'),
      deleteHere: (s) => (s as LocalMealTemplateStore).deleteLocal('a'),
      another: LocalMealTemplateStore.new,
    ),
    DeletedItemKind.recipe: (
      store: () => recipes,
      hold: () => recipes.replaceFromServer([
            (recipe: _recipe('a').toJson(), ingredients: const []),
          ]),
      putBack: () => server.recipes['a'] = _recipe('a'),
      deleteHere: (s) => (s as LocalRecipeStore).deleteLocal('a'),
      another: LocalRecipeStore.new,
    ),
  };

  bool live(OfflineSyncStore store) =>
      store.rowsById['a']?.syncState == SyncState.synced;

  for (final MapEntry(key: kind, value: k) in kinds.entries) {
    group(kind.wire, () {
      final item = _deleted(kind, 'a');

      test('shows again, now and after a relaunch', () async {
        k.putBack();
        await restored.prepare(item);
        expect(await restored.show(item), isTrue);
        expect(live(k.store()), isTrue);

        final relaunched = k.another();
        await relaunched.init(overrideDirectory: k.store().dir);
        expect(live(relaunched), isTrue);
      });

      test('a page with its own open store shows it without a refresh',
          () async {
        final page = k.another();
        await page.init(overrideDirectory: k.store().dir);
        addTearDown(page.dispose);
        expect(page.rowsById, isEmpty);
        var told = 0;
        page.addListener(() => told++);

        k.putBack();
        await restored.prepare(item);
        expect(await restored.show(item), isTrue);

        expect(live(page), isTrue);
        expect(told, greaterThan(0));
      });

      test('a delete still waiting here never reaches the restored row',
          () async {
        await k.hold();
        await k.deleteHere(k.store());
        expect(k.store().hasPending, isTrue);

        await restored.prepare(item);
        k.putBack();
        // A drain may run before the item is read back.
        await k.store().syncWithServer(server);
        expect(await restored.show(item), isTrue);
        await k.store().syncWithServer(server);

        expect(server.deletes, isEmpty);
        expect(live(k.store()), isTrue);
      });

      test('nor from another open store over the same files', () async {
        await k.hold();
        await k.deleteHere(k.store());
        final other = k.another();
        await other.init(overrideDirectory: k.store().dir);
        expect(other.hasPending, isTrue);

        await restored.prepare(item);
        k.putBack();
        await restored.show(item);
        await other.syncWithServer(server);

        expect(server.deletes, isEmpty);
        expect(live(other), isTrue, reason: 'a page already open shows it too');
      });

      test('a delete already on its way is waited for', () async {
        await k.hold();
        await k.deleteHere(k.store());
        server.deleteGate = Completer<void>();
        final drain = k.store().syncWithServer(server);
        await server.deleteArrived.future;

        var ready = false;
        final prepared = restored.prepare(item).then((_) => ready = true);
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(ready, isFalse);

        server.deleteGate!.complete();
        await prepared;
        await drain;
        k.putBack();
        expect(await restored.show(item), isTrue);
        await k.store().syncWithServer(server);
        expect(live(k.store()), isTrue);
        expect(server.deletes, ['a']);
      });

      test('a delete that never answers stops the restore', () async {
        await k.hold();
        await k.deleteHere(k.store());
        server.deleteGate = Completer<void>();
        final drain = k.store().syncWithServer(server);
        await server.deleteArrived.future;
        final impatient = RestoredItems(
          api: server,
          gymStore: gym,
          foodStore: food,
          routineStore: routines,
          mealStore: meals,
          recipeStore: recipes,
          timeout: const Duration(milliseconds: 50),
        );
        await expectLater(
            impatient.prepare(item), throwsA(isA<TimeoutException>()));
        server.deleteGate!.complete();
        await drain;
      });
    });
  }

  test('a restored workout older than a full page of newer ones shows, and '
      'survives the next refresh', () async {
    final page = [
      for (var i = 0; i < 3; i++)
        (
          workout: _workout('n$i', at: DateTime.utc(2027, 6, 1 + i)).toJson(),
          sets: const <Map<String, dynamic>>[],
        ),
    ];
    await gym.replaceFromServer(page, fetchLimit: 3);
    server.workouts['a'] = _workout('a');
    final item = _deleted(DeletedItemKind.gymWorkout, 'a');
    await restored.prepare(item);
    await restored.show(item);
    await gym.replaceFromServer(page, fetchLimit: 3);
    expect(gym.byId('a')?.sets.single['exercise_name'], 'Squat');
  });

  test('a restored routine comes with its exercises and sets', () async {
    server.routines['a'] = _routine('a');
    await restored.show(_deleted(DeletedItemKind.gymRoutine, 'a'));
    final e = routines.byId('a')!.exercises.single;
    expect(e.exerciseName, 'Row');
    expect(e.sets.single.targetRepsMin, 8);
  });

  test('a restored food entry on another day than the one listed shows',
      () async {
    final moved = _at.subtract(const Duration(days: 3));
    server.food['a'] = _meal('a', at: moved);
    final item = _deleted(DeletedItemKind.food, 'a');
    expect(await restored.show(item), isTrue);
    expect(DateTime.parse(food.rows.single['started_at'] as String), moved);
  });

  test('an edit waiting here is kept over the restored copy', () async {
    await gym.replaceFromServer(
        [(workout: _workout('a').toJson(), sets: const [])]);
    await gym.updateLocal('a', title: 'My edit');
    server.workouts['a'] = _workout('a');
    final item = _deleted(DeletedItemKind.gymWorkout, 'a');
    await restored.prepare(item);
    await restored.show(item);
    expect(gym.byId('a')!.workout.title, 'My edit');
    expect(gym.hasPending, isTrue);
  });

  test('a read that fails or finds nothing says it is not shown', () async {
    final item = _deleted(DeletedItemKind.food, 'a');
    expect(await restored.show(item), isFalse);
    server.readError = StateError('down');
    expect(await restored.show(item), isFalse);
    expect(food.rows, isEmpty);
  });

  test('nothing is written for an account that signed out during the read',
      () async {
    server.food['a'] = _meal('a');
    server.duringRead = () => server.viewer = 'u2';
    expect(await restored.show(_deleted(DeletedItemKind.food, 'a')), isFalse);
    expect(food.rows, isEmpty);
  });

  test('a session plan tells the open list to read again', () async {
    final before = restoredSessionPlans.value;
    final item = _deleted(DeletedItemKind.sessionPlan, 'a');
    await restored.prepare(item);
    expect(await restored.show(item), isTrue);
    expect(restoredSessionPlans.value, before + 1);
  });

  test('a run whose delete still waits here is not deleted after its restore',
      () async {
    final runs = LocalRunStore();
    await runs.init(overrideDirectory: sub('runs'));
    await runs.markPendingRemoteDelete('a', ownerUserId: 'u1');
    final withRuns = RestoredItems(api: server, runStore: runs);
    final item = _deleted(DeletedItemKind.run, 'a');
    await withRuns.prepare(item);
    expect(runs.pendingRemoteDeleteIds, isEmpty);
    server.runs.add('a');
    var landed = 0;
    runs.landed.addListener(() => landed++);
    expect(await withRuns.show(item), isTrue);
    expect(runs.hasRun('a'), isTrue, reason: 'without a relaunch');
    expect(runs.isSynced('a'), isTrue);
    expect(landed, 1, reason: 'the plan and the widget read it again');
  });

  test('a restored run comes back over this phone\'s own record of its delete',
      () async {
    final runs = LocalRunStore();
    await runs.init(overrideDirectory: sub('runs'));
    server.runs.add('a');
    final back = (await server.getRunsByIds(['a'])).single;
    await runs.saveManyFromRemote([back]);
    await runs.markPendingRemoteDelete('a', ownerUserId: 'u1');
    await runs.sendDelete('a', (_) async {}, user: 'u1', answered: (_) => true);
    expect(runs.hasRun('a'), isFalse, reason: 'precondition');
    final withRuns = RestoredItems(api: server, runStore: runs);
    final item = _deleted(DeletedItemKind.run, 'a');
    await withRuns.prepare(item);
    expect(await withRuns.show(item), isTrue);
    await runs.syncDeletes();
    expect(runs.hasRun('a'), isTrue);
  });

  test('a restored run that could not be read is said to be missing here',
      () async {
    final runs = LocalRunStore();
    await runs.init(overrideDirectory: sub('runs'));
    final item = _deleted(DeletedItemKind.run, 'a');
    expect(await RestoredItems(api: server, runStore: runs).show(item), isFalse);
  });

  test('a run is not restored when its waiting delete cannot be looked for',
      () async {
    await expectLater(restored.prepare(_deleted(DeletedItemKind.run, 'a')),
        throwsStateError);
  });
}
