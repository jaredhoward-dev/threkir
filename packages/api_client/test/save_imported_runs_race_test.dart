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

  /// Null when the account cannot say.
  bool? consent = true;
  bool refusesPatch = false;
  final List<Map<String, dynamic>> given = [];
  bool rowUnread = false;
  String? refuses;
  void Function()? afterSave;

  /// Runs once, when the account's runs are next read.
  Future<void> Function()? onRead;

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
    if (path.endsWith('/rpc/get_my_profile')) {
      return consent == null
          ? _json({'message': 'down'}, 403, request)
          : _json([
              {
                'id': 'user-1',
                'health_data_consent_at':
                    consent! ? '2026-01-01T00:00:00Z' : null,
              },
            ], 200, request);
    }
    if (!path.endsWith('/rest/v1/runs')) {
      return _json(const <Object>[], 200, request);
    }
    if (request.method == 'PATCH') {
      if (refusesPatch) return _json({'message': 'down'}, 403, request);
      final body = jsonDecode((request as http.Request).body) as Map;
      given.add(body['metadata'] as Map<String, dynamic>);
      return _json([
        {'id': 'strava'},
      ], 200, request);
    }
    if (request.method != 'GET') {
      plainWrites.add((request as http.Request).body);
      return _json(const <Object>[], 201, request);
    }
    if (onRead case final hook?) {
      onRead = null;
      await hook();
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
    if (query['id']?.single.startsWith('eq.') ?? false) {
      return _json([
        for (final r in stored.isEmpty ? listed : stored)
          if ('eq.${r['id']}' == query['id']!.single)
            {'updated_at': null, 'metadata': const {'title': 'Theirs'}},
      ], 200, request);
    }
    final externalIds = query['external_id']?.join();
    return _json([
      for (final r in asked.isEmpty ? listed : stored)
        if (externalIds == null ||
            (r['external_id'] != null &&
                externalIds.contains('${r['external_id']}')))
          r,
    ], 200, request);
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
  int? avgBpm,
}) =>
    Run(
      id: id,
      startedAt: _seven.add(later),
      duration: duration,
      distanceMetres: metres,
      track: track,
      source: source,
      externalId: '${source.name}:$id',
      metadata: avgBpm == null ? null : {MetadataKeys.avgBpm: avgBpm},
    );

Map<String, dynamic> _row(
  String id, {
  num metres = 5060,
  String startedAt = '2026-04-09T07:01:30+00:00',
  int seconds = 1790,
  String source = 'strava',
  String? externalId,
  String? trackUrl,
  Map<String, Object?> more = const {},
}) =>
    {
      'id': id,
      'external_id': externalId,
      'started_at': startedAt,
      'distance_m': metres,
      'duration_s': seconds,
      'source': source,
      'track_url': trackUrl,
      ...more,
    };

String _session(String user) => jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': user,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    });

void main() {
  late _Server server;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    server = _Server();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: server);
    await client.auth.setInitialSession(_session('user-1'));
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

      for (final early in [true, false]) {
        final when = early ? 'in the comparison' : 'in the save';
        void hold(List<Map<String, dynamic>> rows) {
          server.stored.addAll(rows);
          if (early) server.listed.addAll(rows);
        }

        Map<String, dynamic> lapRow(String id, String at, {String? map}) =>
            _row(id, metres: 400, seconds: 80, startedAt: at, trackUrl: map);

        test('of two near runs $when the one that started closest is it',
            () async {
          final rows = [
            lapRow('lap-1', '2026-04-09T06:58:00+00:00', map: 'x'),
            lapRow('lap-2', '2026-04-09T07:00:01+00:00'),
          ];
          for (final order in [rows, rows.reversed.toList()]) {
            server.stored.clear();
            server.listed.clear();
            server.asked.clear();
            hold(order);
            final outcome = await push([
              _run('here',
                  metres: 400,
                  duration: const Duration(seconds: 80),
                  source: RunSource.garmin,
                  track: _trace),
            ]);
            expect(outcome.alreadyStored, {'here': 'lap-2'});
            expect(outcome.holdsMore, {'here'});
          }
        });

        test('of two that started together $when the closest in length is it',
            () async {
          hold([
            _row('longer', metres: 5200),
            _row('it', metres: 5010),
            _row('shorter', metres: 4800),
          ]);
          final outcome = await push([_run('here')]);
          expect(outcome.alreadyStored, {'here': 'it'});
        });

        test('a repeat from the same source $when is a run of its own',
            () async {
          hold([lapRow('lap-1', '2026-04-09T06:58:00+00:00', map: 'x')]);
          final outcome = await push([
            _run('here',
                metres: 400,
                duration: const Duration(seconds: 80),
                source: RunSource.strava,
                track: _trace),
          ]);
          expect(outcome.alreadyStored, isEmpty);
          expect(server.stored, hasLength(2));
        });

        test('a route the account does not have $when is said', () async {
          final dropped = <String>[];
          ApiClient.onRunRouteLinkDropped = (run, route) => dropped.add(run);
          addTearDown(() => ApiClient.onRunRouteLinkDropped = null);
          hold([_row('strava')]);
          final run = Run(
            id: 'here',
            startedAt: _seven,
            duration: const Duration(minutes: 30),
            distanceMetres: 5000,
            track: const [],
            source: RunSource.healthconnect,
            routeId: '33333333-3333-4333-8333-333333333333',
            metadata: const {
              MetadataKeys.exportedRunId: '22222222-2222-4222-8222-222222222222',
            },
          );
          final outcome = await push([run]);
          expect(outcome.alreadyStored, {'here': 'strava'});
          expect(outcome.holdsMore, {'here'});
          expect(dropped, isEmpty);
        });

        test('a lap another source brought $when does not take the next lap',
            () async {
          hold([lapRow('lap-1', '2026-04-09T06:57:30+00:00', map: 'x')]);
          final outcome = await push([
            _run('here',
                metres: 400,
                duration: const Duration(seconds: 80),
                source: RunSource.garmin,
                track: _trace),
          ]);
          expect(outcome.alreadyStored, isEmpty);
          expect(server.stored, hasLength(2));
        });

        for (final seconds in [0, null]) {
          test('one $when stored as lasting $seconds goes by start and distance',
              () async {
            hold([
              lapRow('it', '2026-04-09T06:58:00+00:00', map: 'x')
                ..['duration_s'] = seconds,
            ]);
            final outcome = await push([
              _run('here',
                  metres: 400,
                  duration: const Duration(seconds: 80),
                  source: RunSource.strava),
            ]);
            expect(outcome.alreadyStored, {'here': 'it'});
          });
        }

        test('an import $when that does not say how long it lasted does too',
            () async {
          hold([lapRow('it', '2026-04-09T07:02:00+00:00', map: 'x')]);
          final outcome = await push([
            _run('here',
                metres: 400,
                duration: Duration.zero,
                source: RunSource.strava),
          ]);
          expect(outcome.alreadyStored, {'here': 'it'});
        });

        const beating = [
          Waypoint(lat: 1, lng: 2, bpm: 140),
          Waypoint(lat: 1.1, lng: 2.1, bpm: 150),
        ];
        const none = <String, Object?>{};
        for (final (what, run, more, adds, gives) in [
          ('a trace with heart rate, against none',
              _run('here', track: beating), none, true, false),
          ('a trace with heart rate, against an average only',
              _run('here', track: beating), const {'avg_bpm': '145'}, true,
              false),
          ('a trace with heart rate, against a series',
              _run('here', track: beating), const {'hr_series_url': 's'}, false,
              false),
          ('an average, against none', _run('here', avgBpm: 145), none, false,
              true),
          ('an average, against an average', _run('here', avgBpm: 145),
              const {'avg_bpm': '144'}, false, false),
        ]) {
          test('$what $when is handed over, not parked', () async {
            hold([_row('strava', trackUrl: 'x', more: more)]);
            final outcome = await push([run]);
            expect(outcome.alreadyStored, {'here': 'strava'});
            expect(outcome.holdsMore, isEmpty);
            expect(outcome.addsHeartRate, adds ? {'here'} : isEmpty);
            expect(server.given, [
              if (gives) {'title': 'Theirs', 'avg_bpm': 145},
            ]);
          });

          test('$what $when, with a no to health data, counts for nothing',
              () async {
            server.consent = false;
            hold([_row('strava', trackUrl: 'x', more: more)]);
            final outcome = await push([run]);
            expect(outcome.alreadyStored, {'here': 'strava'});
            expect(outcome.holdsMore, isEmpty);
            expect(outcome.addsHeartRate, isEmpty);
            expect(server.given, isEmpty);
          });
        }

        test('heart rate $when is not a no when the answer cannot be read',
            () async {
          await api.fetchHealthDataConsented();
          server.consent = null;
          hold([_row('strava', trackUrl: 'x')]);
          final outcome = await push([_run('here', track: beating)]);
          expect(outcome.holdsMore, isEmpty);
          expect(outcome.addsHeartRate, {'here'});
        });

        test('an average $when that could not be given keeps the copy',
            () async {
          server.refusesPatch = true;
          hold([_row('strava', trackUrl: 'x')]);
          final outcome = await push([_run('here', avgBpm: 145)]);
          expect(outcome.holdsMore, {'here'});
        });
      }

      test('an account switched to during the comparison gets nothing',
          () async {
        server.onRead = () => client.auth.setInitialSession(_session('user-2'));
        await expectLater(
            push([_run('here', track: _trace)]), throwsStateError);
        expect(server.asked, isEmpty);
        expect(server.plainWrites, isEmpty);
        expect(server.files, isEmpty);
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
