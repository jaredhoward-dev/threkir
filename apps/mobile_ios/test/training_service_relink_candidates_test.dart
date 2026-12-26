/// `TrainingService.fetchRelinkCandidates` reads runs by the workout's date,
/// as web does. PostgREST cuts a response at `db.max-rows` with a 200 and no
/// flag, so the whole history in one request offered no run for an older
/// workout once a runner had more runs than that.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' show PlanWorkoutRow;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/training_service.dart';

void main() {
  late HttpServer server;
  late SupabaseClient client;
  late TrainingService training;
  final runReads = <Uri>[];
  var rows = <Map<String, Object?>>[];

  setUp(() async {
    runReads.clear();
    rows = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/rest/v1/runs') {
        runReads.add(req.uri);
        res.write(jsonEncode(rows));
      } else {
        res.write('[]');
      }
      await res.close();
    });
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'eyJ.local.test');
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
    training = TrainingService.withClient(client);
  });

  tearDown(() async {
    client.dispose();
    await server.close(force: true);
  });

  PlanWorkoutRow workout({String? completedRunId}) => PlanWorkoutRow.fromJson({
        'id': 'workout-1',
        'week_id': 'week-1',
        'scheduled_date': '2024-03-10',
        'kind': 'easy',
        'manually_completed': false,
        'completed_run_id': completedRunId,
      });

  test('an unlinked workout reads only the runs around its date', () async {
    rows = [
      {
        'id': 'run-near',
        'started_at': '2024-03-11T12:00:00Z',
        'distance_m': 5000,
        'duration_s': 1500,
      },
    ];
    final candidates = await training.fetchRelinkCandidates(workout());

    expect(candidates.map((r) => r.id), ['run-near']);
    final read = runReads.single;
    expect(read.queryParameters['user_id'], 'eq.user-1');
    expect(read.queryParametersAll['started_at'], [
      'gte.2024-03-01T00:00:00.000Z',
      'lte.2024-03-19T00:00:00.000Z',
    ]);
    expect(read.queryParameters.containsKey('or'), isFalse);
    expect(read.queryParameters['order'], startsWith('started_at.desc'));
  });

  test('a linked workout reads the same window or its current run', () async {
    rows = [
      {
        'id': 'run-current',
        'started_at': '2023-11-02T12:00:00Z',
        'distance_m': 8000,
        'duration_s': 2400,
      },
    ];
    final candidates = await training
        .fetchRelinkCandidates(workout(completedRunId: 'run-current'));

    expect(candidates.map((r) => r.id), ['run-current']);
    final read = runReads.single;
    expect(read.queryParameters['user_id'], 'eq.user-1');
    expect(
      read.queryParameters['or'],
      '(and(started_at.gte.2024-03-01T00:00:00.000Z,'
      'started_at.lte.2024-03-19T00:00:00.000Z),id.eq.run-current)',
    );
    expect(read.queryParameters.containsKey('started_at'), isFalse);
  });
}
