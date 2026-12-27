import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A run Strava delivers after an import was compared with the account and
/// before it is saved is not kept twice (decisions § 3448). The reads see
/// [listed]; `save_imported_runs` sees [stored], as the database would.
class _Server extends http.BaseClient {
  final List<Map<String, dynamic>> stored = [];

  /// What the comparison before the save is answered with.
  final List<Map<String, dynamic>> listed = [];
  final List<List<dynamic>> asked = [];
  final List<String> plainWrites = [];
  final Set<String> files = {};
  final Set<String> keepsNone = {};
  final Set<String> trash = {};
  bool rowUnread = false;
  String? refuses;
  void Function()? afterSave;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (path.contains('/storage/')) {
      if (request.method == 'DELETE') {
        files.removeAll(
            jsonDecode((request as http.Request).body)['prefixes'] as List);
        return _json(const <Object>[], 200, request);
      }
      files.add(path.split('/object/runs/').last);
      return _json(const {'Key': 'k', 'Id': '1'}, 200, request);
    }
    if (path.endsWith('/rpc/list_deleted_items')) {
      return _json([
        for (final id in trash)
          {'item_kind': 'run', 'item_id': id, 'deleted_at': '2026-12-20T00:00:00Z'},
      ], 200, request);
    }
    if (path.endsWith('/rpc/save_imported_runs')) return _save(request);
    if (!path.endsWith('/rest/v1/runs')) {
      return _json(const <Object>[], 200, request);
    }
    if (request.method != 'GET') {
      plainWrites.add((request as http.Request).body);
      return _json(const <Object>[], 201, request);
    }
    final query = request.url.queryParametersAll;
    if (query['id']?.any((f) => f.startsWith('in.')) ?? false) {
      if (rowUnread && asked.isNotEmpty) {
        return _json({'message': 'down'}, 403, request);
      }
      final ids = query['id']!.join();
      return _json([
        for (final r in asked.isEmpty ? listed : stored)
          if (ids.contains('${r['id']}')) r,
      ], 200, request);
    }
    return _json(asked.isEmpty ? listed : stored, 200, request);
  }

  Future<http.StreamedResponse> _save(http.BaseRequest request) async {
    final body = jsonDecode((request as http.Request).body) as Map;
    expect(body['p_tolerance_s'], 180);
    final runs = body['p_runs'] as List;
    asked.add(runs);
    final out = <Map<String, dynamic>>[];
    final saved = <Map<String, dynamic>>[];
    for (final (i, item) in runs.indexed) {
      final run = item['run'] as Map<String, dynamic>;
      if (run['id'] == refuses) {
        return _json({
          'code': '23514',
          'message': 'violates check constraint "runs_distance_m_check"',
        }, 400, request);
      }
      Map<String, dynamic> about(Map<String, dynamic> r, String outcome) => {
            for (final k in ['id', 'started_at', 'distance_m', 'duration_s', 'source'])
              k: r[k],
            'run_index': i,
            'outcome': outcome,
          };
      final held = stored.where((r) =>
          r['id'] == run['id'] ||
          (r['external_id'] != null && r['external_id'] == run['external_id']));
      if (held.isNotEmpty) {
        out.add(about(held.first, 'held'));
        continue;
      }
      final at = DateTime.parse(run['started_at'] as String);
      final near = stored.where((r) =>
          !(item['seen'] as List).contains(r['id']) &&
          at.difference(DateTime.parse(r['started_at'] as String)).abs() <=
              const Duration(seconds: 180));
      if (near.isNotEmpty) {
        out.addAll(near.map((r) => about(r, 'near')));
        continue;
      }
      if (keepsNone.contains(run['id'])) continue;
      saved.add(run);
      out.add(about(run, 'saved'));
    }
    stored.addAll(saved);
    if (saved.isNotEmpty) afterSave?.call();
    return _json(out, 200, request);
  }

  static http.StreamedResponse _json(
          Object body, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(body))), status,
          headers: {'content-type': 'application/json'}, request: request);
}

final _seven = DateTime.utc(2026, 4, 9, 7);
const _trace = [Waypoint(lat: 1, lng: 2), Waypoint(lat: 1.1, lng: 2.1)];

Run _run(
  String id, {
  Duration later = Duration.zero,
  double metres = 5000,
  Duration duration = const Duration(minutes: 30),
  RunSource source = RunSource.healthconnect,
  List<Waypoint> track = const [],
}) =>
    Run(
      id: id,
      startedAt: _seven.add(later),
      duration: duration,
      distanceMetres: metres,
      track: track,
      source: source,
      externalId: '${source.name}:$id',
    );

Map<String, dynamic> _row(
  String id, {
  num metres = 5060,
  String startedAt = '2026-04-09T07:01:30+00:00',
  int seconds = 1790,
  String source = 'strava',
  String? externalId,
  String? trackUrl,
}) =>
    {
      'id': id,
      'external_id': externalId,
      'started_at': startedAt,
      'distance_m': metres,
      'duration_s': seconds,
      'source': source,
      'track_url': trackUrl,
    };

void main() {
  late _Server server;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    server = _Server();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: server);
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

  final pushes = <String, Future<RunPushOutcome> Function(List<Run>)>{
    'import': (runs) => api.saveImportedRuns(runs),
    'batch': (runs) => api.saveRunsBatch(runs),
  };

  for (final MapEntry(key: how, value: push) in pushes.entries) {
    group(how, () {
      test('a run Strava delivered after the comparison is not added again',
          () async {
        server.stored.add(_row('strava', trackUrl: 'user-1/strava.json.gz'));
        final outcome = await push([_run('here', track: _trace)]);
        expect(outcome.alreadyStored, {'here': 'strava'});
        expect(outcome.holdsMore, isEmpty);
        expect(outcome.inTrash, isEmpty);
        expect(outcome.failedIds, isEmpty);
        expect(server.stored, hasLength(1));
        expect(server.plainWrites, isEmpty);
        expect(server.files, isEmpty);
      });

      test('a map Strava\'s row does not have yet is said, so the copy stays',
          () async {
        server.stored.add(_row('strava'));
        final outcome = await push([_run('here', track: _trace)]);
        expect(outcome.alreadyStored, {'here': 'strava'});
        expect(outcome.holdsMore, {'here'});
      });

      test('a row that cannot be read leaves the run waiting', () async {
        server
          ..stored.add(_row('strava'))
          ..rowUnread = true;
        final outcome = await push([_run('here')]);
        expect(outcome.alreadyStored, isEmpty);
        expect(outcome.retryable, {'here'});
        expect(outcome.uncompared, {'here'});
      });

      test('a near run that is another run is compared once', () async {
        server.stored.add(_row('warm-up', metres: 900));
        final outcome = await push([_run('here'), _run('far', later: const Duration(hours: 5))]);
        expect(outcome.failedIds, isEmpty);
        expect(outcome.alreadyStored, isEmpty);
        expect([for (final r in server.stored) r['id']],
            unorderedEquals(['warm-up', 'here', 'far']));
        expect(server.asked, hasLength(2));
        expect(server.asked.last.single['seen'], ['warm-up']);
      });

      test('repeats from one source are all kept', () async {
        Run lap(String id, int minutes) => _run(id,
            later: Duration(minutes: minutes),
            metres: 400,
            duration: const Duration(seconds: 80),
            source: RunSource.strava);
        server.stored.add(_row('first',
            metres: 400, seconds: 80, startedAt: '2026-04-09T06:58:00+00:00'));
        final outcome = await push([lap('second', 0), lap('third', 2)]);
        expect(outcome.alreadyStored, isEmpty);
        expect(outcome.failedIds, isEmpty);
        expect(server.stored, hasLength(3));
      });

      test('one refused run does not hold back or repeat the others', () async {
        server
          ..stored.add(_row('warm-up', metres: 900))
          ..refuses = 'bad';
        final outcome = await push([
          _run('here'),
          _run('bad', later: const Duration(hours: 3)),
          _run('far', later: const Duration(hours: 5)),
        ]);
        expect(outcome.refused.keys, ['bad']);
        expect(outcome.retryable, {'bad'});
        expect([for (final r in server.stored) r['id']],
            unorderedEquals(['warm-up', 'here', 'far']));
      });

      test('a run the account kept nowhere is not counted as saved', () async {
        server.keepsNone.add('here');
        final outcome = await push([_run('here')]);
        expect(outcome.retryable, {'here'});
        expect(outcome.unconfirmed, {'here'});
      });

      test('one it kept nowhere because it is deleted is given up as before',
          () async {
        server.keepsNone.add('here');
        server.trash.add('other-id');
        final outcome = await push([_run('here')]);
        expect(outcome.inTrash, {'here'});
        expect(outcome.failedIds, isEmpty);
        expect(outcome.unconfirmed, isEmpty);
      });

      test('its own row, saved by a push whose answer was lost, takes the '
          'ordinary write', () async {
        server.stored.add(_row('here', metres: 5000));
        final outcome = await push([_run('here')]);
        expect(outcome.alreadyStored, isEmpty);
        expect(outcome.failedIds, isEmpty);
        expect(server.plainWrites.single, contains('here'));
      });
    });
  }

  test('a recorded run is never asked about', () async {
    server.stored.add(_row('strava'));
    await api.saveRunsBatch([_run('phone', source: RunSource.app)]);
    expect(server.asked, isEmpty);
    expect(server.plainWrites, hasLength(1));
  });
}
