import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show FoodLogRow;
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A create sent again after its answer was lost must not write over what the
/// row became in between, and must finish one that was cut short (decisions
/// § 3391 and § 3396). The fake holds the tables these calls reach.
class _FakeRest extends http.BaseClient {
  final tables = <String, List<Map<String, dynamic>>>{};
  final writes = <String>[];
  Map<String, dynamic>? saved;
  String saveStatus = 'saved';

  /// What is in Recently deleted: an insert of one of these is skipped.
  final trash = <String>{};

  /// A table whose next insert is lost on the way.
  String? failOn;
  int _id = 0;

  /// A database from before `discard_gym_session`.
  bool older = false;

  List<Map<String, dynamic>> rows(String table) => tables[table] ??= [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = (request as http.Request).body;
    final name = request.url.pathSegments.last;
    final prefer = request.headers['Prefer'] ?? request.headers['prefer'] ?? '';
    if (request.method != 'GET') writes.add('${request.method} $name');
    if (name == failOn) {
      failOn = null;
      throw http.ClientException('lost');
    }
    if (name == 'restore_gym_workout_row') {
      final row = (jsonDecode(body) as Map)['p_row'] as Map<String, dynamic>;
      final stored = !trash.contains(row['id']);
      if (stored) rows('gym_workouts').add(row);
      return http.StreamedResponse(Stream.value(utf8.encode('$stored')), 200,
          headers: {'content-type': 'application/json'}, request: request);
    }
    if (name == 'create_gym_workout') {
      final sent = jsonDecode(body) as Map<String, dynamic>;
      final row = sent['p_workout'] as Map<String, dynamic>;
      Map<String, dynamic>? held() => rows('gym_workouts')
          .where((r) => r['id'] == row['id'] && r['user_id'] == 'user-1')
          .firstOrNull;
      final free = !trash.contains(row['id']) &&
          !rows('gym_workouts').any((r) => r['id'] == row['id']);
      if (free) {
        rows('gym_workouts').add({
          'created_at': '2026-05-01T00:00:00Z',
          'set_count': 0,
          'volume_kg': 0,
          'metadata': <String, dynamic>{},
          ...row,
          'user_id': 'user-1',
        });
        rows('gym_sets').addAll([
          for (final s in sent['p_sets'] as List)
            {...s as Map<String, dynamic>, 'workout_id': row['id']},
        ]);
      }
      return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode({
            'status': free ? 'saved' : held() == null ? 'gone' : 'changed',
            'workout': ?held(),
          }))),
          200,
          headers: {'content-type': 'application/json'},
          request: request);
    }
    if (name == 'discard_gym_session') {
      if (older) {
        return http.StreamedResponse(
            Stream.value(utf8.encode(
                jsonEncode({'code': 'PGRST202', 'message': 'no function'}))),
            404,
            headers: {'content-type': 'application/json'},
            request: request);
      }
      final id = (jsonDecode(body) as Map)['p_id'];
      rows('gym_workouts').removeWhere((r) => r['id'] == id);
      return http.StreamedResponse(Stream.value(utf8.encode('"deleted"')), 200,
          headers: {'content-type': 'application/json'}, request: request);
    }
    if (name == 'list_deleted_items') {
      return _reply(request, [
        for (final id in trash)
          {'item_kind': 'gym_workout', 'item_id': id, 'deleted_at': _editedAt},
      ]);
    }
    if (name == 'save_gym_routine') {
      saved = jsonDecode(body) as Map<String, dynamic>;
      const at = '2026-08-01T00:00:00.000001+00:00';
      if (saveStatus == 'saved') {
        rows('gym_routines').single['last_modified_at'] = at;
      }
      return _reply(request, [
        {'status': saveStatus, 'last_modified_at': at},
      ]);
    }
    bool matches(Map<String, dynamic> row) =>
        request.url.queryParameters.entries.every((q) =>
            !q.value.startsWith('eq.') || '${row[q.key]}' == q.value.substring(3));
    switch (request.method) {
      case 'POST':
        final decoded = jsonDecode(body);
        final written = <Map<String, dynamic>>[];
        for (final sent in decoded is List ? decoded : [decoded]) {
          final row = {
            'id': 'srv-${++_id}',
            'created_at': '2026-05-01T00:00:00Z',
            'last_modified_at': '2026-05-01T00:00:00Z',
            'periodisation': 'none',
            'is_public_template': false,
            'is_public': false,
            'is_estimate': false,
            'logged_by_connector': false,
            'set_count': 0,
            'volume_kg': 0,
            'metadata': <String, dynamic>{},
            ...sent as Map<String, dynamic>,
          };
          if (trash.contains(row['id'])) continue;
          final at = rows(name).indexWhere((r) => r['id'] == row['id']);
          if (at < 0) {
            rows(name).add(row);
          } else if (prefer.contains('ignore-duplicates')) {
            continue;
          } else {
            rows(name)[at] = {...rows(name)[at], ...row};
          }
          written.add(row);
        }
        return _reply(request, written, status: 201);
      case 'DELETE':
        rows(name).removeWhere(matches);
        return _reply(request, const []);
      default:
        final found = [
          for (final row in rows(name).where(matches))
            {
              ...row,
              if (name == 'gym_routine_exercises')
                'gym_routine_sets': [
                  for (final s in rows('gym_routine_sets'))
                    if (s['routine_exercise_id'] == row['id']) {'id': s['id']},
                ],
            },
        ];
        return _reply(request, found);
    }
  }

  http.StreamedResponse _reply(http.BaseRequest request, List<dynamic> found,
      {int status = 200}) {
    final accept = request.headers['Accept'] ?? request.headers['accept'] ?? '';
    final one = accept.contains('pgrst.object');
    final missing = one && found.length != 1;
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(missing
          ? {'code': 'PGRST116', 'message': 'no rows', 'details': '0 rows'}
          : one
              ? found.single
              : found))),
      missing ? 406 : status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _id = '11111111-1111-4111-8111-111111111111';
final _sentAt = DateTime.utc(2026, 5, 1, 10, 0, 0, 123, 456);
const _editedAt = '2026-05-02T00:00:00.000001+00:00';

MealTemplateItemInput _item(String name) => (
      itemName: name,
      mealSlot: null,
      calories: 100,
      proteinG: null,
      carbsG: null,
      fatG: null,
      externalId: null,
    );

RecipeIngredientInput _ingredient(String name) => (
      itemName: name,
      quantity: 1,
      calories: 100,
      proteinG: null,
      carbsG: null,
      fatG: null,
      externalId: null,
    );

GymRoutineExerciseInput _exercise(String name, {int sets = 2}) => (
      exerciseName: name,
      exerciseKey: name.toLowerCase(),
      supersetGroup: null,
      supersetOrder: null,
      modality: null,
      progression: null,
      progressionParams: null,
      sets: [
        for (var i = 0; i < sets; i++)
          (
            setType: null,
            targetRepsMin: 5 + i,
            targetRepsMax: null,
            targetWeightKg: 100,
            targetPercent1rm: null,
            targetRpe: null,
            restS: null,
            targetDurationS: null,
            targetDistanceM: null,
          ),
      ],
    );

void main() {
  late _FakeRest rest;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    rest = _FakeRest();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: rest);
    await client.auth.setInitialSession(jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': 'user-1',
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    }));
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  for (final kind in [
    (
      parent: 'meal_templates',
      child: 'meal_template_items',
      create: ({String name = 'Chilli', bool replace = false}) async =>
          (await api.createMealTemplate(
            id: _id,
            name: name,
            lastModifiedAt: _sentAt,
            items: [_item('Beans'), _item('Mince')],
            replace: replace,
          ))
              .lastModifiedAt,
    ),
    (
      parent: 'recipes',
      child: 'recipe_ingredients',
      create: ({String name = 'Chilli', bool replace = false}) async =>
          (await api.createRecipe(
            id: _id,
            name: name,
            lastModifiedAt: _sentAt,
            ingredients: [_ingredient('Beans'), _ingredient('Mince')],
            replace: replace,
          ))
              .lastModifiedAt,
    ),
  ]) {
    group(kind.parent, () {
      List<Object?> foods() =>
          [for (final r in rest.rows(kind.child)) r['item_name']];

      test('a second create of the same row writes nothing', () async {
        expect(await kind.create(), _sentAt);
        rest.writes.clear();
        expect(await kind.create(), _sentAt);
        expect(foods(), ['Beans', 'Mince']);
        expect(rest.writes, ['POST ${kind.parent}']);
      });

      test('an edit made since stays, and the answer carries its version',
          () async {
        await kind.create();
        rest.rows(kind.parent).single
          ..['name'] = 'Edited'
          ..['last_modified_at'] = _editedAt;
        rest.rows(kind.child).removeLast();
        expect(await kind.create(), DateTime.parse(_editedAt));
        expect(rest.rows(kind.parent).single['name'], 'Edited');
        expect(foods(), ['Beans']);
      });

      test('one cut short before its foods gets them, and keeps a rename',
          () async {
        rest.failOn = kind.child;
        await expectLater(kind.create(), throwsA(anything));
        expect(foods(), isEmpty);
        rest.rows(kind.parent).single
          ..['name'] = 'Renamed'
          ..['last_modified_at'] = _editedAt;
        await kind.create();
        expect(foods(), ['Beans', 'Mince']);
        expect(rest.rows(kind.parent).single['name'], 'Renamed');
      });

      test('replace writes over the row', () async {
        await kind.create();
        await kind.create(name: 'Mine', replace: true);
        expect(rest.rows(kind.parent).single['name'], 'Mine');
        expect(foods(), ['Beans', 'Mince']);
      });

      test('a row of someone else\'s is not taken for this one', () async {
        rest.rows(kind.parent).add({'id': _id, 'user_id': 'someone-else'});
        await expectLater(kind.create(), throwsA(anything));
        expect(foods(), isEmpty);
      });
    });
  }

  group('gym_workouts', () {
    GymSetInput set(String name) => (
          exerciseName: name,
          reps: 5,
          weightKg: 80,
          rpe: null,
          setType: null,
          durationS: null,
          exerciseId: null,
        );
    Future<DateTime> create({bool draft = false, String? saveId}) async =>
        (await api.createGymWorkout(
          id: _id,
          title: 'Leg day',
          startedAt: _sentAt,
          lastModifiedAt: _sentAt,
          metadata: {
            'routine_id': 'r',
            if (draft) 'gym_session_draft': {'results': <dynamic>[]},
          },
          sets: [set('Squat'), set('Lunge')],
          saveId: saveId,
        ))
            .lastModifiedAt;
    List<Object?> names() =>
        [for (final r in rest.rows('gym_sets')) r['exercise_name']];

    test('a second create of the same workout writes nothing', () async {
      expect(await create(), _sentAt);
      expect(rest.writes, ['POST gym_workouts', 'POST gym_sets']);
      rest.writes.clear();
      expect(await create(), _sentAt);
      expect(names(), ['Squat', 'Lunge']);
      expect(rest.writes, ['POST gym_workouts']);
    });

    test('with an id of its own the workout and its sets go in one call, once',
        () async {
      expect(await create(saveId: 's1'), _sentAt);
      expect(names(), ['Squat', 'Lunge']);
      rest.rows('gym_workouts').single['last_modified_at'] = _editedAt;
      expect(await create(saveId: 's2'), DateTime.parse(_editedAt));
      expect(names(), ['Squat', 'Lunge']);
      expect(rest.writes, ['POST create_gym_workout', 'POST create_gym_workout']);
    });

    test('a save with an id never gives a stored workout sets it lacks',
        () async {
      await create(saveId: 's1');
      rest.rows('gym_sets').clear();
      for (final at in [_sentAt.toIso8601String(), _editedAt]) {
        rest.rows('gym_workouts').single['last_modified_at'] = at;
        rest.writes.clear();
        expect(await create(saveId: 's1'), DateTime.parse(at));
        expect(names(), isEmpty);
        expect(rest.writes, ['POST create_gym_workout']);
      }
    });

    test('a discarded session goes by the call that holds its id, and by a '
        'delete on an older database', () async {
      for (final older in [false, true]) {
        rest.older = older;
        await create(saveId: 's1');
        rest.writes.clear();
        await api.discardGymSession(_id);
        expect(rest.rows('gym_workouts'), isEmpty);
        expect(rest.writes, [
          'POST discard_gym_session',
          if (older) 'DELETE gym_workouts',
        ]);
      }
    });

    test('a save with an id is refused for a deleted workout, and for one of '
        'someone else', () async {
      rest.trash.add(_id);
      await expectLater(
          create(saveId: 's1'), throwsA(isA<GymWorkoutInTrashException>()));
      rest.trash.clear();
      rest.rows('gym_workouts').add({'id': _id, 'user_id': 'someone-else'});
      await expectLater(
          create(saveId: 's1'), throwsA(isA<GymWorkoutNotSavedException>()));
      expect(names(), isEmpty);
    });

    test('an edit made since stays, and the answer carries its version',
        () async {
      await create();
      rest.rows('gym_workouts').single
        ..['title'] = 'Edited'
        ..['last_modified_at'] = _editedAt;
      rest.rows('gym_sets').removeLast();
      expect(await create(), DateTime.parse(_editedAt));
      expect(rest.rows('gym_workouts').single['title'], 'Edited');
      expect(names(), ['Squat']);
    });

    for (final draft in [false, true]) {
      test('one cut short before its sets gets them (draft: $draft)', () async {
        rest.failOn = 'gym_sets';
        await expectLater(create(draft: draft), throwsA(anything));
        expect(names(), isEmpty);
        expect(await create(draft: draft), _sentAt);
        expect(names(), ['Squat', 'Lunge']);
      });
    }

    test('one cut short and then finished elsewhere without its sets gets them',
        () async {
      rest.failOn = 'gym_sets';
      await expectLater(create(draft: true), throwsA(anything));
      rest.rows('gym_workouts').single
        ..['metadata'] = {'routine_id': 'r'}
        ..['last_modified_at'] = _editedAt;
      await create(draft: true);
      expect(names(), ['Squat', 'Lunge']);
      expect(rest.rows('gym_workouts').single['metadata'], {'routine_id': 'r'});
    });

    test('a session carried on elsewhere with no sets left is not given any',
        () async {
      await create(draft: true);
      rest.rows('gym_workouts').single['last_modified_at'] = _editedAt;
      rest.rows('gym_sets').clear();
      await create(draft: true);
      expect(names(), isEmpty);
    });

    test('one in Recently deleted is said to be there, and gets no sets',
        () async {
      rest.trash.add(_id);
      await expectLater(create(), throwsA(isA<GymWorkoutInTrashException>()));
      expect(rest.rows('gym_workouts'), isEmpty);
      expect(names(), isEmpty);
    });

    test('a backup does not count one in Recently deleted as put back',
        () async {
      final row = {'id': _id, 'user_id': 'user-1', 'title': 'Leg day'};
      await api.upsertGymWorkoutRowRaw(row);
      expect(rest.rows('gym_workouts').single['title'], 'Leg day');
      rest.rows('gym_workouts').clear();
      rest.trash.add(_id);
      await expectLater(api.upsertGymWorkoutRowRaw(row), throwsStateError);
    });

    test('a row of someone else\'s is not taken for this one', () async {
      rest.rows('gym_workouts').add({'id': _id, 'user_id': 'someone-else'});
      await expectLater(create(), throwsA(anything));
      expect(names(), isEmpty);
    });
  });

  group('food_log', () {
    Future<FoodLogRow> create() => api.logFood(
          id: _id,
          startedAt: _sentAt,
          itemName: 'Oats',
          calories: 300,
          lastModifiedAt: _sentAt,
        );

    test('a second create leaves an edited entry alone and answers with it',
        () async {
      expect((await create()).lastModifiedAt, _sentAt);
      rest.rows('food_log').single
        ..['calories'] = 250
        ..['last_modified_at'] = _editedAt;
      final again = await create();
      expect(again.calories, 250);
      expect(again.lastModifiedAt, DateTime.parse(_editedAt));
      expect(rest.rows('food_log').single['calories'], 250);
    });

    test('a row of someone else\'s is not taken for this one', () async {
      rest.rows('food_log').add({'id': _id, 'user_id': 'someone-else'});
      await expectLater(create(), throwsA(anything));
    });
  });

  group('gym_routines', () {
    Future<DateTime> create() async => (await api.createGymRoutine(
          id: _id,
          title: 'Pull day',
          lastModifiedAt: _sentAt,
          exercises: [_exercise('Row'), _exercise('Curl', sets: 1)],
        ))
            .lastModifiedAt;

    test('writes each set under its own exercise', () async {
      expect(await create(), _sentAt);
      final ids = {
        for (final e in rest.rows('gym_routine_exercises'))
          e['id']: e['exercise_name'],
      };
      expect([
        for (final s in rest.rows('gym_routine_sets'))
          (ids[s['routine_exercise_id']], s['set_index'], s['target_reps_min']),
      ], [('Row', 0, 5), ('Row', 1, 6), ('Curl', 0, 5)]);
      expect(rest.writes, [
        'POST gym_routines',
        'POST gym_routine_exercises',
        'POST gym_routine_sets',
      ]);
    });

    test('a second create of the same routine writes nothing', () async {
      await create();
      rest.writes.clear();
      expect(await create(), _sentAt);
      expect(rest.writes, ['POST gym_routines']);
    });

    test('an edit made since stays, even one that took an exercise out',
        () async {
      await create();
      rest.rows('gym_routines').single
        ..['title'] = 'Edited'
        ..['last_modified_at'] = _editedAt;
      rest.rows('gym_routine_exercises').removeLast();
      rest.writes.clear();
      expect(await create(), DateTime.parse(_editedAt));
      expect(rest.rows('gym_routines').single['title'], 'Edited');
      expect(rest.writes, ['POST gym_routines']);
    });

    test('an edit that swapped the exercises and left no sets stays',
        () async {
      await create();
      rest.rows('gym_routines').single['last_modified_at'] = _editedAt;
      rest.rows('gym_routine_exercises').first['exercise_name'] = 'Deadlift';
      rest.rows('gym_routine_sets').clear();
      expect(await create(), DateTime.parse(_editedAt));
      expect(rest.saved, isNull);
    });

    for (final table in ['gym_routine_exercises', 'gym_routine_sets']) {
      test('one cut short at $table is finished over the version stored',
          () async {
        rest.failOn = table;
        await expectLater(create(), throwsA(anything));
        rest.rows('gym_routines').single
          ..['title'] = 'Renamed'
          ..['last_modified_at'] = _editedAt;
        expect(await create(),
            DateTime.parse('2026-08-01T00:00:00.000001+00:00'));
        expect(rest.saved!['p_expected_last_modified_at'], _editedAt);
        final payload = rest.saved!['payload'] as Map<String, dynamic>;
        expect(payload['title'], 'Renamed');
        final exercises = (payload['exercises'] as List).cast<Map>();
        expect(exercises.map((e) => e['exercise_name']), ['Row', 'Curl']);
        expect(exercises.map((e) => (e['sets'] as List).length), [2, 1]);
        expect(exercises.first['modality'], 'weight_reps');
      });
    }

    test('one an older app left half written is finished', () async {
      await create();
      rest.rows('gym_routine_exercises').removeLast();
      await create();
      expect(rest.saved, isNotNull);
    });

    test('one edited while it is being finished is left for the next try',
        () async {
      rest.failOn = 'gym_routine_exercises';
      await expectLater(create(), throwsA(anything));
      rest.saveStatus = 'changed';
      await expectLater(create(), throwsStateError);
    });
  });
}
