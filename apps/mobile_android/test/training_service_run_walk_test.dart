/// `TrainingService` reads a plan's runs whole. PostgREST cuts a response at
/// `db.max-rows` with a 200 and no flag, so a year of commutes and doubles
/// reached the plan wizard and the end-of-plan recap short, and unordered:
/// which runs were missing was the server's choice.
///
/// The fixture is a loopback PostgREST stand-in answering each read of `runs`
/// with the next queued page; a null page is a refusal.
@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:core_models/core_models.dart' show PlanWorkoutRow, kPostgrestMaxRows;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/training_service.dart';

void main() {
  late HttpServer server;
  late SupabaseClient client;
  late TrainingService training;
  final runReads = <Uri>[];
  final pages = <List<Map<String, Object?>>?>[];

  var weeksFail = false;

  setUp(() async {
    weeksFail = false;
    runReads.clear();
    pages.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path == '/rest/v1/runs') {
        runReads.add(req.uri);
        final page = pages.isEmpty ? const [] : pages.removeAt(0);
        if (page == null) res.statusCode = HttpStatus.badRequest;
        res.write(jsonEncode(page ?? {'code': '57014', 'message': 'refused'}));
      } else if (weeksFail && req.uri.path == '/rest/v1/plan_weeks') {
        res.statusCode = HttpStatus.badRequest;
        res.write(jsonEncode({'code': '57014', 'message': 'refused'}));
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

  final now = DateTime.now().toUtc();
  List<Map<String, Object?>> runs(int from, int to) => [
        for (var i = from; i < to; i++)
          {
            'id': 'run-${i.toString().padLeft(5, '0')}',
            'started_at':
                now.subtract(Duration(hours: 1 + i * 6)).toIso8601String(),
            'distance_m': 5000,
            'duration_s': 1500,
            'activity_type': 'run',
            'source': 'app',
            'is_dnf': false,
            'metadata': null,
          },
      ];

  test('the plan wizard sees every run in its window', () async {
    pages.addAll([runs(0, kPostgrestMaxRows), runs(kPostgrestMaxRows, 1500)]);
    final history = await training.fetchPlanRunHistory();
    expect(history!.runs, hasLength(1500));
    expect(runReads, hasLength(2));
    expect(runReads.first.queryParameters['order'],
        startsWith('started_at.desc'));
    expect(runReads.last.queryParameters['or'], contains('id.lt."run-00999"'));
  });

  test('a page that fails throws, never a shorter history or none', () async {
    pages.addAll([runs(0, kPostgrestMaxRows), null]);
    await expectLater(training.fetchPlanRunHistory(),
        throwsA(isA<PostgrestException>()));
  });

  test('the plan behind a workout throws a failed read, and answers null only '
      'when it is gone (decisions § 3452)', () async {
    final wo = PlanWorkoutRow(
      id: 'wo-1',
      weekId: 'wk-1',
      scheduledDate: DateTime(2026, 10, 18),
      kind: 'easy',
      manuallyCompleted: false,
    );
    expect(await training.fetchPlanForWorkout(wo), isNull);
    weeksFail = true;
    await expectLater(training.fetchPlanForWorkout(wo),
        throwsA(isA<PostgrestException>()));
  });

  test('the plan recap adds up every run, or throws', () async {
    pages.addAll([runs(0, kPostgrestMaxRows), runs(kPostgrestMaxRows, 1500)]);
    final sources =
        await training.fetchPlanRecapSources('2026-01-01', '2026-12-31');
    expect(sources.runs, hasLength(1500));

    pages.addAll([runs(0, kPostgrestMaxRows), null]);
    await expectLater(training.fetchPlanRecapSources('2026-01-01', '2026-12-31'),
        throwsA(isA<PostgrestException>()));
  });

  test('an ordinary window is one request', () async {
    pages.add(runs(0, 40));
    expect((await training.fetchPlanRunHistory())!.runs, hasLength(40));
    expect(runReads, hasLength(1));
  });
}
