import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// The saved meals, recipes and routines a phone replaces its own copy with. A
/// row missing from the answer is dropped there as deleted, so every page is
/// read or the read throws (decisions § 3683). The fake holds [rows] and
/// answers a request as PostgREST would: those after the cursor, in the order
/// asked for, up to the limit.
class _FakePostgrest extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  List<Map<String, dynamic>> rows = [];

  /// Which request, from 1, is refused.
  int? refused;

  /// Runs after request [n], from 1, has its answer.
  FutureOr<void> Function(int n)? afterAnswer;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    final n = requests.length;
    final q = request.url.queryParameters;
    final by = q['order']!.split('.').first;
    final after = RegExp('$by\\.gt\\."([^"]*)"').firstMatch(q['or'] ?? '');
    final page = [
      for (final r in rows)
        if (after == null || (r[by] as String).compareTo(after[1]!) > 0) r,
    ]..sort((a, b) => (a[by] as String).compareTo(b[by] as String));
    final failed = n == refused;
    final body = jsonEncode(failed
        ? {'message': 'refused'}
        : page.take(int.parse(q['limit']!)).toList());
    await afterAnswer?.call(n);
    return http.StreamedResponse(
      Stream.value(utf8.encode(body)),
      failed ? 400 : 200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _at = '2026-06-01T12:00:00+00:00';

String _id(int i) => 'row-${i.toString().padLeft(4, '0')}';

Map<String, dynamic> _meal(int i) => {
      'id': _id(i),
      'user_id': 'user-1',
      'name': 'Meal $i',
      'item_count': 2,
      'last_modified_at': _at,
      'created_at': _at,
      'meal_template_items': [
        for (final p in [1, 0])
          {
            'id': '${_id(i)}-$p',
            'template_id': _id(i),
            'position': p,
            'item_name': 'Food $p',
          },
      ],
    };

Map<String, dynamic> _recipe(int i) => {
      'id': _id(i),
      'user_id': 'user-1',
      'name': 'Recipe $i',
      'servings': 2,
      'ingredient_count': 2,
      'last_modified_at': _at,
      'created_at': _at,
      'recipe_ingredients': [
        for (final p in [1, 0])
          {
            'id': '${_id(i)}-$p',
            'recipe_id': _id(i),
            'position': p,
            'item_name': 'Food $p',
            'quantity': 1,
          },
      ],
    };

Map<String, dynamic> _routine(int i) => {
      'id': _id(i),
      'author_id': 'user-1',
      'title': 'Routine $i',
      'periodisation': 'none',
      'exercise_count': 2,
      'is_public_template': false,
      'last_modified_at': _at,
      'created_at': _at,
      'gym_routine_exercises': [
        for (final p in [1, 0])
          {
            'id': '${_id(i)}-$p',
            'routine_id': _id(i),
            'exercise_name': 'Lift $p',
            'exercise_key': 'lift $p',
            'position': p,
            'modality': 'weight_reps',
            'progression': 'none',
            'progression_params': <String, dynamic>{},
            'gym_routine_sets': [
              for (final s in [1, 0])
                {
                  'id': '${_id(i)}-$p-$s',
                  'routine_exercise_id': '${_id(i)}-$p',
                  'set_index': s,
                  'set_type': 'working',
                },
            ],
          },
      ],
    };

typedef _Read = ({String id, List<Object> children});

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late ApiClient api;

  Future<void> signInAs(String userId) => client.auth.setInitialSession(
        jsonEncode({
          'access_token': 'fake-token',
          'token_type': 'bearer',
          'user': {
            'id': userId,
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2026-01-01T00:00:00Z',
          },
        }),
      );

  setUp(() async {
    fake = _FakePostgrest();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    await signInAs('user-1');
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  final kinds = <String,
      ({
    String owner,
    String childTable,
    String select,
    Map<String, dynamic> Function(int) row,
    Future<List<_Read>> Function(ApiClient) read,
    List<Object> whole,
  })>{
    'saved meals': (
      owner: 'user_id',
      childTable: 'meal_template_items',
      select: '*,meal_template_items(*)',
      row: _meal,
      read: (api) async => [
            for (final t in await api.fetchAllMealTemplates())
              (
                id: t.template.id,
                children: [for (final i in t.items) i.itemName],
              ),
          ],
      whole: ['Food 0', 'Food 1'],
    ),
    'recipes': (
      owner: 'user_id',
      childTable: 'recipe_ingredients',
      select: '*,recipe_ingredients(*)',
      row: _recipe,
      read: (api) async => [
            for (final r in await api.fetchAllRecipes())
              (
                id: r.recipe.id,
                children: [for (final i in r.ingredients) i.itemName],
              ),
          ],
      whole: ['Food 0', 'Food 1'],
    ),
    'routines': (
      owner: 'author_id',
      childTable: 'gym_routine_exercises',
      select: '*,gym_routine_exercises(*,gym_routine_sets(*))',
      row: _routine,
      read: (api) async => [
            for (final r in await api.fetchAllGymRoutines())
              (
                id: r.routine.id,
                children: [
                  for (final e in r.exercises) ...[
                    e.exercise.exerciseName,
                    for (final s in e.sets) s.setIndex,
                  ],
                ],
              ),
          ],
      whole: ['Lift 0', 0, 1, 'Lift 1', 0, 1],
    ),
  };

  for (final MapEntry(key: name, value: kind) in kinds.entries) {
    group(name, () {
      void hold(int count) =>
          fake.rows = [for (var i = 0; i < count; i++) kind.row(i)];

      test('past a page come whole, one request a page', () async {
        hold(250);
        final read = await kind.read(api);
        expect([for (final r in read) r.id],
            unorderedEquals([for (var i = 0; i < 250; i++) _id(i)]));
        for (final r in read) {
          expect(r.children, kind.whole);
        }
        expect(fake.requests, hasLength(3));
        for (final r in fake.requests) {
          expect(r.url.queryParameters[kind.owner], 'eq.user-1');
          expect(r.url.queryParameters['select'], kind.select);
        }
      });

      test('come newest-modified first', () async {
        hold(150);
        fake.rows[120]['last_modified_at'] = '2026-07-01T12:00:00+00:00';
        expect((await kind.read(api)).first.id, _id(120));
      });

      test('an exact number of pages is all of them', () async {
        hold(200);
        expect(await kind.read(api), hasLength(200));
      });

      test('none at all is an answer', () async {
        expect(await kind.read(api), isEmpty);
      });

      test('a refused second page throws rather than answer with the first',
          () async {
        hold(150);
        fake.refused = 2;
        await expectLater(
            kind.read(api), throwsA(isA<PostgrestException>()));
      });

      test('one edited between two pages is still read', () async {
        hold(150);
        fake.afterAnswer = (n) {
          if (n == 1) {
            fake.rows[120]['last_modified_at'] = '2026-07-01T12:00:00+00:00';
          }
        };
        expect([for (final r in await kind.read(api)) r.id],
            contains(_id(120)));
      });

      test('one deleted between two pages is left out, and one with nothing '
          'in it is not', () async {
        hold(150);
        fake.rows[130][kind.childTable] = <Map<String, dynamic>>[];
        fake.afterAnswer = (n) {
          if (n == 1) fake.rows.removeWhere((r) => r['id'] == _id(120));
        };
        final read = await kind.read(api);
        expect(read, hasLength(149));
        expect([for (final r in read) r.id], isNot(contains(_id(120))));
        expect([for (final r in read) if (r.children.isEmpty) r.id],
            [_id(130)]);
      });

      test('with another account signed in between two pages it throws rather '
          'than answer with the first one\'s', () async {
        hold(150);
        fake.afterAnswer = (n) async {
          if (n == 1) await signInAs('user-2');
        };
        await expectLater(kind.read(api), throwsStateError);
        expect(fake.requests, hasLength(2));
      });

      test('with nobody signed in it throws rather than answer "none"',
          () async {
        final nobody = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
            httpClient: fake);
        addTearDown(nobody.dispose);
        await expectLater(
            kind.read(ApiClient.withClient(nobody)), throwsException);
        expect(fake.requests, isEmpty);
      });
    });
  }

  group('a club\'s routine templates', () {
    setUp(() => fake.rows = [
          for (var i = 0; i < 1250; i++) {..._routine(i), 'club_id': 'c1'},
        ]);

    test('past the server\'s cap are all read, newest first', () async {
      fake.rows[1200]['last_modified_at'] = '2026-07-01T12:00:00+00:00';
      final read = await api.fetchClubGymRoutineTemplates('c1');
      expect(read, hasLength(1250));
      expect(read.first.id, _id(1200));
      expect(fake.requests, hasLength(2));
      for (final r in fake.requests) {
        expect(r.url.queryParameters['club_id'], 'eq.c1');
      }
    });

    test('a refused second page throws', () async {
      fake.refused = 2;
      await expectLater(api.fetchClubGymRoutineTemplates('c1'),
          throwsA(isA<PostgrestException>()));
    });
  });
}
