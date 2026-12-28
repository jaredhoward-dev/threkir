import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// The reads a total is computed from do not stop at PostgREST's `db.max-rows`,
/// which cuts a response with a 200 and no flag. The fake answers each request
/// with the next of [replies]; a null reply is a 400, which nothing retries.
class _FakePostgrest extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  final List<List<Map<String, dynamic>>?> replies = [];

  /// How long each answer takes.
  Duration delay = Duration.zero;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    requests.add(request);
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final reply = replies.isEmpty
        ? const <Map<String, dynamic>>[]
        : replies.removeAt(0);
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(reply ?? {'message': 'refused'}))),
      reply == null ? 400 : 200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

const _at = '2026-06-01T12:00:00+00:00';

String _id(String kind, int i) => '$kind-${i.toString().padLeft(5, '0')}';

List<List<Map<String, dynamic>>> _pages(List<Map<String, dynamic>> rows) => [
      rows.sublist(0, kPostgrestMaxRows),
      rows.sublist(kPostgrestMaxRows),
    ];

void main() {
  late _FakePostgrest fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakePostgrest();
    client = SupabaseClient(
      'http://127.0.0.1:24321',
      'test-anon-key',
      httpClient: fake,
    );
    await client.auth.setInitialSession(
      jsonEncode({
        'access_token': 'fake-token',
        'token_type': 'bearer',
        'user': {
          'id': 'user-1',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
    api = ApiClient.withClient(client);
  });

  tearDown(() => client.dispose());

  group('fetchGymWorkoutsWithSets', () {
    final workouts = [
      for (var w = 0; w < 50; w++) {'id': _id('w', w), 'started_at': _at},
    ];
    final sets = [
      for (var i = 0; i < 1250; i++)
        {
          'id': _id('s', i),
          'workout_id': _id('w', i ~/ 25),
          'set_index': i % 25,
        },
    ];

    test('every workout keeps every set past the cap, in order', () async {
      fake.replies.addAll([workouts, ..._pages(sets)]);
      final read = await api.fetchGymWorkoutsWithSets(limit: 100);
      expect(read, hasLength(50));
      for (final r in read) {
        expect([for (final s in r.sets) s['set_index']],
            [for (var i = 0; i < 25; i++) i]);
      }
      expect(fake.requests, hasLength(3));
      expect(fake.requests[2].url.queryParameters['or'],
          contains('id.gt."s-00999"'));
    });

    test('a failed page throws rather than caching part-lifted sessions', () {
      fake.replies.addAll([workouts, _pages(sets).first, null]);
      expect(api.fetchGymWorkoutsWithSets(limit: 100),
          throwsA(isA<PostgrestException>()));
    });
  });

  // An id left out of the answer is taken for a deleted workout.
  group('fetchGymWorkoutsWithSetsByIds', () {
    test('asks for the owner\'s own, a hundred ids at a time', () async {
      fake.replies.addAll([
        [
          {'id': _id('w', 0), 'started_at': _at},
        ],
        [
          {'id': _id('w', 120), 'started_at': _at},
        ],
        [
          {'id': 's', 'workout_id': _id('w', 120), 'set_index': 0},
        ],
      ]);
      final read = await api.fetchGymWorkoutsWithSetsByIds(
          [for (var i = 0; i < 150; i++) _id('w', i)]);
      expect([for (final r in read) r.workout['id']],
          [_id('w', 0), _id('w', 120)]);
      expect([for (final r in read) r.sets.length], [0, 1]);
      expect(fake.requests, hasLength(3));
      for (final r in fake.requests.take(2)) {
        final q = r.url.queryParameters;
        expect(q['user_id'], 'eq.user-1');
        expect(q['id'], startsWith('in.('));
        expect(q.containsKey('started_at'), isFalse);
      }
    });

    test('a refused read throws', () {
      fake.replies.add(null);
      expect(api.fetchGymWorkoutsWithSetsByIds(['w']),
          throwsA(isA<PostgrestException>()));
    });

    test('with nobody signed in it throws rather than answer "none"', () async {
      final nobody = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
          httpClient: fake);
      addTearDown(nobody.dispose);
      final signedOut = ApiClient.withClient(nobody);
      await expectLater(
          signedOut.fetchGymWorkoutsWithSetsByIds(['w']), throwsException);
      await expectLater(signedOut.fetchFoodLogByIds(['f']), throwsException);
      expect(fake.requests, isEmpty);
    });
  });

  group('fetchGymSetsUpTo', () {
    final sets = [
      for (var i = 0; i < 1250; i++)
        {
          'id': _id('s', i),
          'workout_id': _id('w', i ~/ 25),
          'set_index': i % 25,
          'exercise_name': 'Bench',
          'reps': 5,
          'weight_kg': i == 1200 ? 140 : 100,
          'gym_workouts': {'started_at': _at, 'user_id': 'user-1'},
        },
    ];

    test('reads the record past the cap, of this user, up to the date',
        () async {
      fake.replies.addAll(_pages(sets));
      final read = await api.fetchGymSetsUpTo(DateTime.utc(2026, 6, 2));
      expect(read, hasLength(1250));
      expect(read.where((s) => s['weight_kg'] == 140), hasLength(1));
      final query = fake.requests.first.url.queryParameters;
      expect(query['gym_workouts.user_id'], 'eq.user-1');
      expect(query['gym_workouts.started_at'], startsWith('lte.2026-06-02'));
      expect(query['select'], allOf(contains('rpe'), contains('set_type')));
    });

    test('a failed page throws rather than answering with part of it', () {
      fake.replies.addAll([_pages(sets).first, null]);
      expect(api.fetchGymSetsUpTo(DateTime.utc(2026, 6, 2)),
          throwsA(isA<PostgrestException>()));
    });

    test('each page has its own time limit, not the whole read', () async {
      final limit = ApiClient.gymSetsPageTimeout;
      addTearDown(() => ApiClient.gymSetsPageTimeout = limit);
      ApiClient.gymSetsPageTimeout = const Duration(milliseconds: 500);
      fake.replies.addAll(_pages(sets));
      fake.delay = const Duration(milliseconds: 300);
      expect(await api.fetchGymSetsUpTo(DateTime.utc(2026, 6, 2)),
          hasLength(1250));

      fake.delay = const Duration(seconds: 1);
      await expectLater(api.fetchGymSetsUpTo(DateTime.utc(2026, 6, 2)),
          throwsA(isA<TimeoutException>()));
    });
  });

  group('a diary range', () {
    final from = DateTime(2026, 6, 1);
    final to = DateTime(2026, 6, 8);

    test('fetchFoodLog reads every entry past the cap', () async {
      final food = [
        for (var i = 0; i < 1300; i++)
          {
            'id': _id('f', i),
            'user_id': 'user-1',
            'started_at': _at,
            'item_name': 'Oats',
            'calories': 100,
            'is_public': false,
            'is_estimate': false,
            'last_modified_at': _at,
            'logged_at': _at,
            'created_at': _at,
          },
      ];
      fake.replies.addAll(_pages(food));
      final rows = await api.fetchFoodLog(from: from, to: to);
      expect(rows, hasLength(1300));
      expect(rows.fold<double>(0, (sum, r) => sum + (r.calories ?? 0)), 130000);
      expect(fake.requests, hasLength(2));

      fake.replies.addAll([_pages(food).first, null]);
      await expectLater(api.fetchFoodLog(from: from, to: to),
          throwsA(isA<PostgrestException>()));
    });

    test('fetchActivitiesBetween reads every activity past the cap', () async {
      final activities = [
        for (var i = 0; i < 1300; i++)
          {'id': _id('a', i), 'kind': 'meal', 'started_at': _at, 'summary': {}},
      ];
      fake.replies.addAll(_pages(activities));
      expect(await api.fetchActivitiesBetween(from: from, to: to),
          hasLength(1300));

      fake.replies.addAll([_pages(activities).first, null]);
      await expectLater(api.fetchActivitiesBetween(from: from, to: to),
          throwsA(isA<PostgrestException>()));
    });

    test('an ordinary week is one request', () async {
      fake.replies.add([
        {'id': 'a1', 'kind': 'run', 'started_at': _at, 'summary': {}},
      ]);
      expect(await api.fetchActivitiesBetween(from: from, to: to), hasLength(1));
      expect(fake.requests, hasLength(1));
    });
  });
}
