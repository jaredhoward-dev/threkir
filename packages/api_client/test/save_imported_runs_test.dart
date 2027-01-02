import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A bulk import adds runs and never writes over one the server holds
/// (decisions § 3019). The fake answers the external-id lookup from [stored]
/// and records every write.
class _FakeServer extends http.BaseClient {
  final Map<String, String> stored = {};
  final List<http.Request> runWrites = [];
  final List<String> uploads = [];
  final List<Map<String, dynamic>> identityRows = [];
  String? identitySelect;

  /// What `get_my_profile` answers for health-data consent.
  String? consentAt = '2026-01-01T00:00:00Z';
  bool profileFails = false;
  bool noProfile = false;

  /// Runs while a request is being answered.
  Future<void> Function(http.BaseRequest request)? during;

  /// What the write that names the series returns.
  List<Map<String, dynamic>> linked = [
    {'hr_series_url': 'user-1/phone-2.hr.json.gz'},
  ];
  final List<String> removals = [];

  /// The run row a heart-rate series is attached to; null when there is none.
  Map<String, dynamic>? seriesRow = {'hr_series_url': null, 'track_url': null};

  /// The map a download answers with, or null when Storage refuses it.
  List<Waypoint>? storedMap;

  /// What a refused download says instead of a plain refusal, with the HTTP
  /// status it comes with, and the files the folder's list has.
  ({int status, Map<String, String> body})? mapAnswer;
  List<String> files = ['web-2.json.gz'];

  /// The map the run names by the time it is asked again.
  String? namedMap = 'user-1/phone-2.json.gz';

  /// The run row whose owed photos are recorded, and the runs owed some.
  Map<String, dynamic>? metadataRow;
  List<Map<String, dynamic>> owedRows = [];
  http.BaseRequest? owedRead;
  final List<Map<String, dynamic>> photoRows = [];
  bool photoStored = false;

  /// When the track already at the run's path was last written, if one is.
  String? trackStoredAt;
  final List<Uint8List> uploadBodies = [];

  /// The bytes a download answers with, and the size the folder's list states.
  List<int>? mapBytes;
  int? listedSize;

  /// The runs that name a map and may have lost it.
  List<Map<String, dynamic>> mapped = [];

  /// The status Storage refuses a photo with, if it does.
  String? photoRefusal;

  /// The status Storage refuses a track with, if it does.
  String? trackRefusal;

  /// The run row a track is attached to, and the runs that have none.
  Map<String, dynamic>? trackRow = {'track_url': null};
  List<Map<String, dynamic>> trackless = [];
  http.BaseRequest? tracklessRead;

  /// What `strava_map_completion` answers; null for a server without it.
  String? completion = 'allowed';
  bool writesFail = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    await during?.call(request);
    if (path.endsWith('/rpc/strava_map_completion')) {
      return completion == null
          ? _json(const {'code': 'PGRST202', 'message': 'no such function'},
              404, request)
          : _json(completion!, 200, request);
    }
    if (writesFail && request.method == 'PATCH') {
      return _json(const {'message': 'down'}, 403, request);
    }
    if (path.endsWith('/rpc/save_imported_runs')) {
      return _json(const {'code': 'PGRST202', 'message': 'no such function'}, 404, request);
    }
    final select = request.url.queryParameters['select'];
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        select == 'metadata,updated_at') {
      return _json([?metadataRow], 200, request);
    }
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        select == 'track_url') {
      return _json([
        {'track_url': namedMap},
      ], 200, request);
    }
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        select!.contains('metadata->import_pending_photos')) {
      owedRead ??= request;
      return _json(
          request.url.queryParameters.containsKey('or')
              ? const <Object>[]
              : owedRows,
          200,
          request);
    }
    if (path.endsWith('/rest/v1/run_photos') && request.method == 'GET') {
      return _json([
        {'position_idx': 4},
      ], 200, request);
    }
    if (path.endsWith('/rest/v1/run_photos')) {
      if (photoStored) {
        return _json({'code': '23505', 'message': 'duplicate'}, 409, request);
      }
      photoRows.add(jsonDecode((request as http.Request).body)
          as Map<String, dynamic>);
      return _json(const <Object>[], 201, request);
    }
    if (path.contains('/storage/') &&
        path.contains(StorageBuckets.runPhotos) &&
        request.method != 'DELETE') {
      uploads.add(path);
      if (photoRefusal case final status?) {
        return _json({'statusCode': status, 'error': 'x', 'message': 'x'}, 400,
            request);
      }
      if (photoStored) {
        return _json({'statusCode': '409', 'error': 'Duplicate', 'message': 'exists'},
            400, request);
      }
      return _json({'Key': path, 'Id': 'x'}, 200, request);
    }
    if (path.contains('/storage/') && request.method == 'DELETE') {
      removals.add((request as http.Request).body);
      return _json(const <Object>[], 200, request);
    }
    if (path.contains('/storage/') && request.method == 'GET') {
      if (mapAnswer case final answer?) {
        return _json(answer.body, answer.status, request);
      }
      if (mapBytes case final bytes?) {
        return http.StreamedResponse(Stream.value(bytes), 200,
            headers: {'content-type': 'application/gzip'}, request: request);
      }
      final map = storedMap;
      if (map == null) {
        return _json({'statusCode': '403', 'error': 'x', 'message': 'x'}, 400,
            request);
      }
      return http.StreamedResponse(
          Stream.value(ApiClient.encodeTrackBlob(map)), 200,
          headers: {'content-type': 'application/gzip'}, request: request);
    }
    if (path.contains('/object/list/')) {
      return _json([
        for (final name in files)
          {
            'name': name,
            'updated_at': trackStoredAt,
            'metadata': {'size': listedSize},
          },
      ], 200, request);
    }
    if (path.contains('/storage/')) {
      uploads.add(path);
      if (trackRefusal case final status?) {
        return _json({'statusCode': status, 'error': 'x', 'message': 'x'}, 400,
            request);
      }
      if (trackStoredAt != null && request.headers['x-upsert'] != 'true') {
        return _json({'statusCode': '409', 'error': 'Duplicate', 'message': 'exists'},
            400, request);
      }
      uploadBodies.add(await request.finalize().toBytes());
      return _json({'Key': path, 'Id': 'x'}, 200, request);
    }
    if (path.endsWith('/rpc/get_my_profile')) {
      return profileFails
          ? _json({'message': 'down'}, 403, request)
          : _json(
              [
                if (!noProfile)
                  {'id': 'user-1', 'health_data_consent_at': consentAt},
              ],
              200,
              request);
    }
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        request.url.queryParameters['select'] == 'hr_series_url,track_url') {
      return _json([?seriesRow], 200, request);
    }
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        select!.startsWith('track_url,source,')) {
      return _json([?trackRow], 200, request);
    }
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        request.url.queryParameters['track_url'] == 'not.is.null') {
      return _json(
          request.url.queryParameters.containsKey('or')
              ? const <Object>[]
              : mapped,
          200,
          request);
    }
    if (path.endsWith('/rest/v1/runs') &&
        request.method == 'GET' &&
        request.url.queryParameters['track_url'] == 'is.null') {
      tracklessRead ??= request;
      return _json(
          request.url.queryParameters.containsKey('or')
              ? const <Object>[]
              : trackless,
          200,
          request);
    }
    if (path.endsWith('/rest/v1/runs') && request.method == 'GET') {
      if (request.url.queryParameters['select']!.contains('distance_m')) {
        identitySelect = request.url.queryParameters['select'];
        return _json(
            request.url.queryParameters.containsKey('or')
                ? const <Object>[]
                : identityRows,
            200,
            request);
      }
      return _json([
        for (final e in stored.entries)
          if (request.url.query.contains(Uri.encodeQueryComponent(e.key)))
            {'id': e.value, 'external_id': e.key},
      ], 200, request);
    }
    if (path.endsWith('/rest/v1/runs')) {
      runWrites.add(request as http.Request);
      if (request.method == 'PATCH') return _json(linked, 200, request);
      return _json(const <Object>[], 201, request);
    }
    return _json(const <Object>[], 200, request);
  }

  static http.StreamedResponse _json(
          Object payload, int status, http.BaseRequest request) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(payload))),
          status,
          headers: {'content-type': 'application/json'}, request: request);
}

/// The gzipped file inside a multipart upload, as text.
String _gunzipPart(Uint8List body) {
  final text = latin1.decode(body);
  final start = text.indexOf('\x1f\x8b\x08');
  final end = text.lastIndexOf('\r\n--', text.length - 5);
  return utf8.decode(gzip.decode(body.sublist(start, end)));
}

Run _run(String id, String externalId, {DateTime? startedAt}) => Run(
      id: id,
      startedAt: startedAt ?? DateTime.utc(2026, 4, 9, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: [
        Waypoint(lat: 1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 7)),
        Waypoint(lat: 1.1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 7, 30)),
      ],
      source: RunSource.strava,
      externalId: externalId,
      metadata: const {'title': 'From the archive'},
    );

String _session(String userId) => jsonEncode({
      'access_token': 'fake-token',
      'token_type': 'bearer',
      'user': {
        'id': userId,
        'aud': 'authenticated',
        'app_metadata': <String, dynamic>{},
        'user_metadata': <String, dynamic>{},
        'created_at': '2026-01-01T00:00:00Z',
      },
    });

void main() {
  late _FakeServer fake;
  late SupabaseClient client;
  late ApiClient api;

  setUp(() async {
    fake = _FakeServer();
    client = SupabaseClient('http://127.0.0.1:24321', 'test-anon-key',
        httpClient: fake);
    await client.auth.setInitialSession(_session('user-1'));
    api = ApiClient.withClient(client);
  });
  tearDown(() => client.dispose());

  test('a run the server holds under another id is left alone', () async {
    fake.stored['strava:1'] = 'web-id';
    final outcome = await api
        .saveImportedRuns([_run('phone-1', 'strava:1'), _run('phone-2', 'strava:2')]);
    expect(outcome.alreadyStored, {'phone-1': 'web-id'});
    expect(outcome.failedIds, isEmpty);
    final sent = fake.runWrites.map((r) => jsonDecode(r.body)).toList();
    expect(sent.toString(), isNot(contains('phone-1')));
    expect(sent.toString(), contains('phone-2'));
    expect(fake.uploads.where((p) => p.contains('phone-1')), isEmpty);
  });

  test('what is sent adds a row and cannot replace one', () async {
    await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    final write = fake.runWrites.single;
    expect(write.headers['Prefer'], contains('resolution=ignore-duplicates'));
    expect(write.url.queryParameters['on_conflict'], 'user_id,external_id');
  });

  test('the row says nothing about who may see it, so it is born private',
      () async {
    await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    final body = jsonDecode(fake.runWrites.single.body);
    final row = (body is List ? body.single : body) as Map<String, dynamic>;
    expect(row.keys, isNot(contains('is_public')));
    expect(row.keys, isNot(contains('followers_only')));
  });

  for (final (name, push) in [
    ('an import', (ApiClient a, List<Run> r) => a.saveImportedRuns(r)),
    ('an import sent later', (ApiClient a, List<Run> r) => a.saveRunsBatch(r)),
  ]) {
    test('$name of more than one write sends its oldest runs first', () async {
      await push(api, [
        for (var i = 0; i < 120; i++)
          _run('phone-$i', 'strava:$i',
              startedAt: DateTime.utc(2026, 4, 9, 7).subtract(Duration(days: i))),
      ]);
      final sent = [
        for (final w in fake.runWrites)
          for (final row in jsonDecode(w.body) as List)
            row['started_at'] as String,
      ];
      expect(fake.runWrites, hasLength(greaterThan(1)));
      expect(sent, hasLength(120));
      expect(sent, [...sent]..sort());
    });
  }

  test('one that landed before its answer was lost is not sent again',
      () async {
    fake.stored['strava:2'] = 'phone-2';
    final outcome = await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    expect(outcome.alreadyStored, isEmpty);
    expect(outcome.failedIds, isEmpty);
    expect(fake.runWrites, isEmpty);
  });

  test('reports progress as the rows land, for the import screen', () async {
    final seen = <int>[];
    await api.saveImportedRuns(
        [_run('phone-2', 'strava:2'), _run('phone-3', 'strava:3')],
        onProgress: seen.add);
    expect(seen.last, 2);
  });

  test('an ordinary save still updates the row it matches', () async {
    await api.saveRunsBatch([_run('phone-2', 'strava:2')]);
    expect(fake.runWrites.single.headers['Prefer'],
        contains('resolution=merge-duplicates'));
  });

  test('a track Storage says is too large parks its run, and only that answer '
      'does', () async {
    fake.trackRefusal = '413';
    final tooLarge = await api.saveImportedRuns([_run('phone-2', 'strava:2')]);
    expect(tooLarge.blocked, {'phone-2': RunPushBlockReason.trackTooLarge});
    expect(tooLarge.retryable, isEmpty);
    expect(fake.runWrites, isEmpty);

    fake.trackRefusal = '500';
    final down = await api.saveImportedRuns([_run('phone-3', 'strava:3')]);
    expect(down.blocked, isEmpty);
    expect(down.retryable, {'phone-3'});
    expect(down.trackFailed, {'phone-3'});
  });

  test('a track the phone holds back is not sent with its run '
      '(decisions § 3657)', () async {
    final run = _run('phone-1', 'strava:1');
    final held = Run(
      id: run.id,
      startedAt: run.startedAt,
      duration: run.duration,
      distanceMetres: run.distanceMetres,
      track: run.track,
      source: run.source,
      externalId: run.externalId,
      metadata: {...?run.metadata, MetadataKeys.trackHeldBack: true},
    );
    for (final (sent, files) in [(held, 0), (run, 1)]) {
      for (final push in [
        () => api.saveRun(sent),
        () => api.saveRunsBatch([sent]),
      ]) {
        fake
          ..uploads.clear()
          ..runWrites.clear();
        await push();
        expect(fake.uploads, hasLength(files));
        expect(fake.runWrites, isNotEmpty);
        for (final write in fake.runWrites) {
          expect(write.body, isNot(contains('track_held_back')));
          expect(write.body.contains('user-1/phone-1.json.gz'), files == 1);
        }
      }
    }
  });

  group('attachImportedTrack', () {
    final from = Run(
      id: 'archive-id',
      startedAt: DateTime.utc(2026, 4, 9, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: _run('archive-id', 'strava:2').track,
      source: RunSource.strava,
      externalId: 'strava:2',
      metadata: const {'title': 'From the archive', 'fastest_5k_s': 1500},
    );
    Future<TrackAttach> attach() =>
        api.attachImportedTrack(runId: 'web-2', from: from);

    test('writes the track and its bests and nothing else on the row',
        () async {
      fake.linked = [
        {'id': 'web-2'},
      ];
      expect(await attach(), TrackAttach.stored);
      expect(fake.uploads.single, endsWith('/runs/user-1/web-2.json.gz'));
      final write = fake.runWrites.single;
      expect(write.method, 'PATCH');
      expect(write.url.queryParameters['id'], 'eq.web-2');
      expect(write.url.queryParameters['user_id'], 'eq.user-1');
      expect(write.url.queryParameters['track_url'], 'is.null');
      expect(jsonDecode(write.body),
          {'track_url': 'user-1/web-2.json.gz', 'fastest_5k_s': 1500});
    });

    test('keeps the bests the run has and gives it only the ones it lacks',
        () async {
      fake.linked = [
        {'id': 'web-2'},
      ];
      fake.trackRow = {
        'track_url': null,
        'fastest_5k_s': 1400,
        'fastest_10k_s': null,
      };
      final both = Run(
        id: from.id,
        startedAt: from.startedAt,
        duration: from.duration,
        distanceMetres: from.distanceMetres,
        track: from.track,
        source: from.source,
        externalId: from.externalId,
        metadata: const {'fastest_5k_s': 1500, 'fastest_10k_s': 3100},
      );
      expect(await api.attachImportedTrack(runId: 'web-2', from: both),
          TrackAttach.stored);
      expect(jsonDecode(fake.runWrites.single.body),
          {'track_url': 'user-1/web-2.json.gz', 'fastest_10k_s': 3100});
    });

    test('says when other people can see the run it gave a map to', () async {
      for (final (public, followers, expected) in [
        (false, false, TrackAttach.stored),
        (true, false, TrackAttach.storedAndShown),
        (false, true, TrackAttach.storedAndShown),
      ]) {
        fake.linked = [
          {'is_public': public, 'followers_only': followers},
        ];
        expect(await attach(), expected);
      }
    });

    test('leaves a run that has a map, or that is not there, alone', () async {
      fake
        ..storedMap = from.track
        ..trackRow = {'track_url': 'user-1/web-2.json.gz'};
      expect(await attach(), TrackAttach.alreadyThere);
      fake.trackRow = null;
      expect(await attach(), TrackAttach.noRun);
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    const missing = (
      status: 400,
      body: {
        'statusCode': '404',
        'error': 'not_found',
        'message': 'Object not found',
      }
    );
    Map<String, dynamic> lost([Map<String, dynamic> over = const {}]) => {
          'track_url': 'user-1/web-2.json.gz',
          'source': 'strava',
          'started_at': '2026-04-09T07:00:00+00:00',
          'duration_s': 1800,
          'distance_m': 5000,
          'fastest_5k_s': null,
          ...over,
        };

    test('puts back a map that is gone or corrupt (decisions § 3657)',
        () async {
      final broken = List.filled(30, 7);
      final notTrack = gzip.encode(utf8.encode('{"not":"a track"}'));
      final cut = ApiClient.encodeTrackBlob(from.track).sublist(0, 30);
      for (final (bytes, public) in [
        (null, false),
        (broken, false),
        (notTrack, true),
        (cut, false),
      ]) {
        fake
          ..uploadBodies.clear()
          ..runWrites.clear()
          ..namedMap = 'user-1/web-2.json.gz'
          ..trackRow = lost({'is_public': public})
          ..mapAnswer = bytes == null ? missing : null
          ..files = [if (bytes != null) 'web-2.json.gz']
          ..trackStoredAt = bytes == null ? null : '2026-04-09T08:00:00Z'
          ..mapBytes = bytes
          ..listedSize = bytes?.length;
        expect(await attach(),
            public ? TrackAttach.storedAndShown : TrackAttach.stored);
        expect(fake.uploadBodies, hasLength(1));
        expect(jsonDecode(fake.runWrites.single.body), {'fastest_5k_s': 1500});
      }
      expect(fake.removals, isEmpty);
    });

    test('leaves a map it cannot be sure is lost, and a run that was cropped',
        () async {
      final good = ApiClient.encodeTrackBlob([const Waypoint(lat: 1, lng: 1)]);
      final broken = List.filled(30, 7);
      ({int status, Map<String, String> body}) refused(String code) =>
          (status: 400, body: {'statusCode': code, 'error': 'x', 'message': 'x'});
      Future<void> untouched(String what,
          [TrackAttach answer = TrackAttach.alreadyThere]) async {
        fake.namedMap = 'user-1/web-2.json.gz';
        try {
          expect(await attach(), answer, reason: what);
        } on TestFailure {
          rethrow;
        } catch (_) {}
        expect(fake.uploadBodies, isEmpty, reason: what);
        expect(fake.runWrites, isEmpty, reason: what);
      }

      fake
        ..trackRow = lost()
        ..mapBytes = good
        ..listedSize = good.length;
      await untouched('a good map');
      fake
        ..mapBytes = broken
        ..listedSize = 31;
      await untouched('a download cut short');
      fake
        ..mapBytes = null
        ..files = [];
      for (final code in ['403', '500']) {
        fake.mapAnswer = refused(code);
        await untouched('a $code');
      }
      fake.mapAnswer = missing;
      for (final cropped in <Map<String, dynamic>>[
        {'duration_s': 1700},
        {'distance_m': 4900},
        {'started_at': '2026-04-09T07:01:00+00:00'},
        {'track_url': 'user-2/web-2.json.gz'},
      ]) {
        fake.trackRow = lost(cropped);
        if (cropped.containsKey('track_url')) {
          await untouched('$cropped');
          continue;
        }
        await untouched('$cropped', TrackAttach.unfit);
        fake.trackRow = lost({...cropped, 'track_url': null});
        await untouched('$cropped, with no map at all', TrackAttach.unfit);
      }
      fake
        ..trackRow = lost({'duration_s': 1700})
        ..mapAnswer = refused('500');
      expect(await attach(), TrackAttach.alreadyThere,
          reason: 'nothing says its map is lost');
      fake
        ..mapAnswer = null
        ..mapBytes = good
        ..listedSize = good.length;
      await untouched('a cropped run with a good map');
    });

    test('a track longer than the figures beside it is not given to a run '
        'from Strava', () async {
      final whole = Run(
        id: from.id,
        startedAt: from.startedAt,
        duration: from.duration,
        distanceMetres: from.distanceMetres,
        track: [
          Waypoint(
              lat: 1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 6, 59)),
          ...from.track,
        ],
        source: from.source,
        externalId: from.externalId,
      );
      fake
        ..mapAnswer = missing
        ..linked = [
          {'id': 'web-2'},
        ];
      for (final url in ['user-1/web-2.json.gz', null]) {
        fake
          ..files = []
          ..namedMap = url
          ..trackRow = lost({'track_url': url});
        expect(await api.attachImportedTrack(runId: 'web-2', from: whole),
            TrackAttach.unfit);
        expect(fake.uploadBodies, isEmpty);
        expect(await attach(), TrackAttach.stored);
        fake.uploadBodies.clear();
      }
    });

    test('a map too large to unpack is not a corrupt one, and is left as it is',
        () async {
      final huge = gzip.encode(Uint8List(kMaxUnpackedBytes + 1));
      fake
        ..trackRow = lost()
        ..mapBytes = huge
        ..listedSize = huge.length;
      await expectLater(attach(), throwsA(isA<UnpackedTooLarge>()));
      expect(fake.uploadBodies, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    test('the longest race, recorded every second, is well inside the limit',
        () {
      final point = Waypoint(
        lat: 38.573315123456,
        lng: -109.549840123456,
        elevationMetres: 1227.123456789,
        timestamp: DateTime.utc(2026, 10, 9, 12, 30, 15, 123, 456),
        bpm: 141,
        accuracyMetres: 12.123456789,
        speedMps: 2.123456789012,
        speedAccuracyMps: 0.123456789012,
        bearingDeg: 181.123456789,
        smoothedLat: 38.573315123456,
        smoothedLng: -109.549840123456,
        baroElevationMetres: 1227.123456789,
        cumulativeDistanceMetres: 386123.123456789,
      );
      final points = ApiClient.debugTrackBlobJson(List.filled(1000, point));
      expect(points.length / 1000 * 112 * 3600, lessThan(kMaxUnpackedBytes / 1.5));
      printOnFailure('${points.length / 1000} bytes a point');
    });

    test('a corrupt file another client replaced meanwhile is kept', () async {
      fake
        ..trackRow = lost()
        ..mapBytes = List.filled(30, 7)
        ..listedSize = 30
        ..trackStoredAt = '2026-04-09T08:00:00Z';
      var lists = 0;
      fake.during = (request) async {
        if (request.url.path.contains('/object/list/') && ++lists == 2) {
          fake.trackStoredAt = '2026-04-09T09:00:00Z';
        }
      };
      expect(await attach(), TrackAttach.alreadyThere);
      expect(lists, 2);
      expect(fake.uploadBodies, isEmpty);
    });

    test('replaces a map that is only the first track of its file, and no '
        'other (decisions § 3764)', () async {
      Waypoint at(int minute) => Waypoint(
          lat: 1 + minute / 1000,
          lng: 2,
          timestamp: DateTime.utc(2026, 4, 9, 7, minute));
      final firstTrack = [at(0), at(5), at(10)];
      Run file({int seconds = 1800, double metres = 5000}) => Run(
            id: from.id,
            startedAt: from.startedAt,
            duration: Duration(seconds: seconds),
            distanceMetres: metres,
            track: [...firstTrack, at(12), at(30)],
            source: RunSource.strava,
            externalId: from.externalId,
            metadata: const {'fastest_5k_s': 1500, 'fastest_10k_s': 3600},
          );
      void hold(List<Waypoint> points, [Map<String, dynamic> over = const {}]) {
        final blob = ApiClient.encodeTrackBlob(points);
        fake
          ..uploadBodies.clear()
          ..runWrites.clear()
          ..namedMap = 'user-1/web-2.json.gz'
          ..files = ['web-2.json.gz']
          ..trackStoredAt = '2026-04-09T08:00:00Z'
          ..mapBytes = blob
          ..listedSize = blob.length
          ..trackRow = lost({'fastest_10k_s': null, ...over});
      }

      Future<TrackAttach> give([Run? run]) => api.attachImportedTrack(
          runId: 'web-2', from: run ?? file(), firstTrack: firstTrack);

      hold(firstTrack, {'fastest_5k_s': 1600, 'fastest_10k_s': 3500});
      fake.writesFail = true;
      await expectLater(give(), throwsA(anything));
      expect(fake.uploadBodies, isEmpty,
          reason: 'the map stays short, so the next import tries again');
      fake
        ..writesFail = false
        ..runWrites.clear();
      expect(await give(), TrackAttach.stored);
      expect(fake.uploadBodies, hasLength(1));
      expect(jsonDecode(fake.runWrites.single.body), {'fastest_5k_s': 1500},
          reason: 'the quicker of the two');

      for (final (what, points, over, run) in [
        ('the whole map', file().track, <String, dynamic>{}, file()),
        (
          'cropped inside the first track',
          firstTrack.sublist(0, 2),
          <String, dynamic>{},
          file(),
        ),
        (
          'cropped inside the second',
          file().track.sublist(0, 4),
          <String, dynamic>{},
          file(),
        ),
        (
          'brought over the Strava link',
          firstTrack,
          {'import_provenance': 'recorded'},
          file(),
        ),
        (
          'given Strava\'s own track by a sync',
          firstTrack,
          {'strava_track': 'stored'},
          file(),
        ),
        ('cropped, its figures with it', firstTrack, {'duration_s': 600}, file()),
        (
          'an archive that states the crop',
          firstTrack,
          {'duration_s': 600, 'distance_m': 1100},
          file(seconds: 600, metres: 1100),
        ),
      ]) {
        hold(points, over);
        expect(await give(run), TrackAttach.alreadyThere, reason: what);
        expect(fake.uploadBodies, isEmpty, reason: what);
        expect(fake.runWrites, isEmpty, reason: what);
      }

      for (final (answer, found) in [
        ('shared', TrackAttach.shared),
        ('unclear', TrackAttach.alreadyThere),
      ]) {
        hold(firstTrack, {'fastest_5k_s': 1600});
        fake.completion = answer;
        expect(await give(), found);
        expect(fake.uploadBodies, isEmpty, reason: answer);
        expect(fake.runWrites, isEmpty, reason: answer);
      }
      for (final (later, found) in [
        ('shared', TrackAttach.shared),
        ('unclear', TrackAttach.alreadyThere),
      ]) {
        hold(firstTrack, {'fastest_5k_s': 1600});
        fake.completion = 'allowed';
        var asked = 0;
        fake.during = (request) async {
          if (request.url.path.endsWith('/rpc/strava_map_completion') &&
              ++asked == 2) {
            fake.completion = later;
          }
        };
        expect(await give(), found,
            reason: '$later by the time the map would go up');
        expect(asked, 2);
        expect(fake.uploadBodies, isEmpty, reason: later);
      }
      fake.during = null;
      fake.completion = null;
      await expectLater(give(), throwsA(isA<PostgrestException>()),
          reason: 'a server that cannot say');
      expect(fake.uploadBodies, isEmpty);
      fake.completion = 'allowed';

      hold(firstTrack, {'strava_track': 'stored'});
      fake
        ..mapBytes = null
        ..files = []
        ..mapAnswer = (
          status: 400,
          body: {
            'statusCode': '404',
            'error': 'not_found',
            'message': 'Object not found',
          },
        );
      expect(await give(), TrackAttach.unfit,
          reason: 'a lost map that was Strava\'s own is not put back');
      expect(fake.uploadBodies, isEmpty);
      fake.mapAnswer = null;

      hold(firstTrack);
      var lists = 0;
      fake.during = (request) async {
        if (request.url.path.contains('/object/list/') && ++lists == 2) {
          fake.trackStoredAt = '2026-04-09T09:00:00Z';
        }
      };
      expect(await give(), TrackAttach.alreadyThere,
          reason: 'another client wrote one meanwhile');
      expect(fake.uploadBodies, isEmpty);
    });

    test('lists the runs whose map may be lost', () async {
      Map<String, dynamic> row(String id,
              {int? bpm,
              String? series,
              String source = 'strava',
              String? provenance = 'recorded',
              String? stravaTrack}) =>
          {
            'id': id,
            'started_at': '2026-04-09T07:00:00Z',
            'external_id': 'strava:$id',
            'hr_series_url': series,
            'avg_bpm': bpm,
            'source': source,
            'import_provenance': provenance,
            'strava_track': stravaTrack,
          };
      fake
        ..mapped = [
          row('gone', bpm: 150),
          row('here', bpm: 150),
          row('silent'),
          row('indoor', series: 'x'),
          row('archive', bpm: 150, provenance: null),
          row('synced', bpm: 150, provenance: null, stravaTrack: 'stored'),
          row('app', bpm: 150, source: 'app', provenance: null),
        ]
        ..files = [
          for (final id in [
            'here', 'silent', 'indoor', 'archive', 'synced', 'app', //
          ])
            '$id.json.gz',
        ]
        ..listedSize = 400;
      expect(await api.fetchDoubtfulMaps('strava:'), {
        'strava:gone': (
          id: 'gone',
          missing: true,
          noHeartRate: false,
          mayBeShort: false,
        ),
        'strava:silent': (
          id: 'silent',
          missing: false,
          noHeartRate: true,
          mayBeShort: false,
        ),
        'strava:archive': (
          id: 'archive',
          missing: false,
          noHeartRate: false,
          mayBeShort: true,
        ),
      });
      fake.listedSize = 20;
      expect((await api.fetchDoubtfulMaps('strava:'))['strava:here']!.missing,
          isTrue,
          reason: 'too small to be a track');
    });

    test('a track Storage says is too large is told apart from one to try '
        'again', () async {
      fake.trackRefusal = '413';
      await expectLater(attach(), throwsA(isA<TrackTooLargeException>()));
      fake.trackRefusal = '500';
      await expectLater(attach(), throwsA(isA<StorageException>()));
      expect(fake.runWrites, isEmpty);
    });

    test('a run deleted while the track went up leaves no file behind',
        () async {
      fake.linked = [];
      fake.during = (request) async {
        if (request.method == 'PATCH') fake.trackRow = null;
      };
      expect(await attach(), TrackAttach.noRun);
      expect(fake.removals.single, contains('user-1/web-2.json.gz'));
    });

    String ago(Duration age) =>
        DateTime.now().toUtc().subtract(age).toIso8601String();

    test('a map attached while this one went up keeps its file', () async {
      fake.trackStoredAt = ago(Duration.zero);
      fake.during = (request) async {
        if (request.url.path.contains('/object/')) {
          fake.trackRow = {'track_url': 'user-1/web-2.json.gz'};
        }
      };
      expect(await attach(), TrackAttach.alreadyThere);
      expect(fake.uploadBodies, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    test('a file no row names is left while it may still be linked, and '
        'replaced once it is old', () async {
      fake.trackStoredAt = ago(const Duration(minutes: 1));
      await expectLater(attach(), throwsStateError);
      expect(fake.uploadBodies, isEmpty);

      fake.trackStoredAt = ago(const Duration(hours: 1));
      expect(await attach(), TrackAttach.stored);
      expect(fake.uploadBodies, hasLength(1));
      expect(fake.runWrites, hasLength(1));
    });

    test('the file holds heart rate only with consent', () async {
      final withHeartRate = Run(
        id: 'archive-id',
        startedAt: from.startedAt,
        duration: from.duration,
        distanceMetres: from.distanceMetres,
        track: [
          for (final w in from.track)
            Waypoint(lat: w.lat, lng: w.lng, timestamp: w.timestamp, bpm: 151),
        ],
        source: RunSource.strava,
        externalId: 'strava:2',
      );
      for (final (consentAt, matcher) in [
        ('2026-01-01T00:00:00Z', contains('"bpm":151')),
        (null, isNot(anyOf(contains('bpm'), contains('151')))),
      ]) {
        fake
          ..consentAt = consentAt
          ..uploadBodies.clear();
        await ApiClient.withClient(client)
            .attachImportedTrack(runId: 'web-2', from: withHeartRate);
        final text = _gunzipPart(fake.uploadBodies.single);
        expect(text, contains('"lat"'));
        expect(text, matcher);
      }
    });

    test('lists the runs of a source that have no map', () async {
      fake.trackless = [
        {
          'id': 'web-2',
          'started_at': '2026-04-09T07:00:00Z',
          'external_id': 'strava:2',
        },
      ];
      expect(await api.fetchRunIdsWithoutTrack('strava:'),
          {'strava:2': 'web-2'});
      final query = fake.tracklessRead!.url.queryParameters;
      expect(query['external_id'], 'match.^strava:');
      expect(query['user_id'], 'eq.user-1');
    });
  });

  group('photos a run is owed', () {
    test('lists the runs of a source and what each is owed', () async {
      fake.owedRows = [
        {
          'id': 'web-2',
          'started_at': '2026-04-09T07:00:00Z',
          'external_id': 'strava:2',
          'import_pending_photos': ['media/a.jpg', 7],
        },
      ];
      final owed = await api.fetchRunsOwedPhotos('strava:');
      expect(owed.keys, ['strava:2']);
      expect(owed['strava:2']!.id, 'web-2');
      expect(owed['strava:2']!.photos, ['media/a.jpg']);
      final query = fake.owedRead!.url.queryParameters;
      expect(query['metadata->import_pending_photos'], 'not.is.null');
      expect(query['external_id'], 'match.^strava:');
      expect(query['user_id'], 'eq.user-1');
    });

    test('what is left is recorded beside the rest of the metadata, only on '
        'the row that was read', () async {
      fake.metadataRow = {
        'metadata': {
          'title': 'My title',
          'import_pending_photos': ['media/a.jpg', 'media/b.jpg'],
        },
        'updated_at': '2026-04-10T07:00:00+00:00',
      };
      await api.setImportPendingPhotos('web-2', ['media/b.jpg']);
      await api.setImportPendingPhotos('web-2', []);
      expect(fake.runWrites.map((w) => jsonDecode(w.body)), [
        {
          'metadata': {
            'title': 'My title',
            'import_pending_photos': ['media/b.jpg'],
          },
        },
        {
          'metadata': {'title': 'My title'},
        },
      ]);
      expect(fake.runWrites.first.url.queryParameters['updated_at'],
          'eq.2026-04-10T07:00:00+00:00');
    });

    test('a row that keeps changing is not written over', () async {
      fake
        ..metadataRow = {'metadata': null, 'updated_at': null}
        ..linked = [];
      await expectLater(
          api.setImportPendingPhotos('web-2', ['a']), throwsStateError);
      expect(fake.runWrites, hasLength(3));
    });

    Future<PhotoAdd> add() => api.addImportedRunPhoto(
          runId: 'web-2',
          photoId: 'photo-1',
          bytes: Uint8List.fromList([1]),
          contentType: 'image/jpeg',
          extension: 'jpg',
        );

    test('a photo goes in after the ones the run has', () async {
      expect(await add(), PhotoAdd.added);
      expect(fake.photoRows.single, {
        'id': 'photo-1',
        'run_id': 'web-2',
        'owner_id': 'user-1',
        'storage_path': 'user-1/photo-1.jpg',
        'position_idx': 5,
      });
    });

    test('one already added is left as it is, its file too', () async {
      fake.photoStored = true;
      expect(await add(), PhotoAdd.alreadyThere);
      expect(fake.photoRows, isEmpty);
      expect(fake.removals, isEmpty);
    });

    test('one Storage will never take is told apart from a failed upload',
        () async {
      fake.photoRefusal = '413';
      expect(await add(), PhotoAdd.unusable);
      fake.photoRefusal = '500';
      await expectLater(add(), throwsA(isA<StorageException>()));
      expect(fake.photoRows, isEmpty);
    });
  });

  group('attachImportedHrSeries', () {
    Future<HrSeriesAttach> attach() => api.attachImportedHrSeries(
        runId: 'phone-2', gzippedBytes: Uint8List.fromList([1, 2, 3]));

    test('uploads the series and names it on the row', () async {
      expect(await attach(), HrSeriesAttach.stored);
      expect(fake.uploads.single, endsWith('/runs/user-1/phone-2.hr.json.gz'));
      final write = fake.runWrites.single;
      expect(write.method, 'PATCH');
      expect(write.url.queryParameters['id'], 'eq.phone-2');
      expect(write.url.queryParameters['user_id'], 'eq.user-1');
      expect(jsonDecode(write.body),
          {'hr_series_url': 'user-1/phone-2.hr.json.gz'});
    });

    test('writes nothing for a run that has one, or that is not there',
        () async {
      fake.seriesRow = {'hr_series_url': 'user-1/phone-2.hr.json.gz'};
      expect(await attach(), HrSeriesAttach.alreadyThere);
      fake.seriesRow = null;
      expect(await attach(), HrSeriesAttach.noRun);
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    test('opens the map of a run that has one before adding a series to it',
        () async {
      Waypoint at(double lat, [int? bpm]) => Waypoint(lat: lat, lng: 1, bpm: bpm);
      fake.seriesRow = {
        'hr_series_url': null,
        'track_url': 'user-1/phone-2.json.gz',
      };
      fake.storedMap = [at(1), at(1.1, 140)];
      expect(await attach(), HrSeriesAttach.alreadyThere);
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);

      fake.storedMap = [at(1), at(1.1)];
      expect(await attach(), HrSeriesAttach.stored);
      expect(fake.uploads.single, endsWith('/runs/user-1/phone-2.hr.json.gz'));
    });

    test('a map that cannot be read sends nothing and is not a refusal',
        () async {
      fake.seriesRow = {
        'hr_series_url': null,
        'track_url': 'user-1/phone-2.json.gz',
      };
      Object? thrown;
      try {
        await attach();
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isStateError);
      expect(ApiClient.hrSeriesRefusal(thrown!), isNull);
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    test('a map whose file is gone holds nothing back, and is not written over '
        '(decisions § 3523)', () async {
      const missing = {
        'statusCode': '404',
        'error': 'not_found',
        'message': 'Object not found',
      };
      const own = 'user-1/phone-2.json.gz';
      fake
        ..seriesRow = {'hr_series_url': null, 'track_url': own}
        ..mapAnswer = (status: 400, body: missing);
      expect(await attach(), HrSeriesAttach.stored);
      expect(fake.uploads.single, endsWith('/runs/user-1/phone-2.hr.json.gz'));
      expect(jsonDecode(fake.runWrites.single.body),
          {'hr_series_url': 'user-1/phone-2.hr.json.gz'});

      fake
        ..uploads.clear()
        ..runWrites.clear();
      for (final (status, body, named, url, files) in [
        (400, {...missing, 'message': 'Bucket not found'}, own, own, ['x']),
        (500, {'message': 'Object not found'}, own, own, ['x']),
        (400, missing, own, own, ['phone-2.json.gz']),
        (400, missing, null, own, ['x']),
        (400, missing, 'user-2/x.json.gz', 'user-2/x.json.gz', ['x']),
      ]) {
        fake
          ..mapAnswer = (status: status, body: body)
          ..files = files
          ..namedMap = named
          ..seriesRow = {'hr_series_url': null, 'track_url': url};
        await expectLater(attach(), throwsStateError, reason: '$body $files');
      }
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    test('a corrupt map holds nothing back, and one that did not load whole '
        'does (decisions § 3657)', () async {
      fake
        ..seriesRow = {
          'hr_series_url': null,
          'track_url': 'user-1/phone-2.json.gz',
        }
        ..files = ['phone-2.json.gz']
        ..mapBytes = List.filled(30, 7)
        ..listedSize = 31;
      await expectLater(attach(), throwsStateError);
      expect(fake.uploads, isEmpty);

      fake.listedSize = 30;
      expect(await attach(), HrSeriesAttach.stored);
      expect(fake.uploads.single, endsWith('/runs/user-1/phone-2.hr.json.gz'));
    });

    test('sends nothing without consent', () async {
      fake.consentAt = null;
      expect(await attach(), HrSeriesAttach.noConsent);
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);
    });

    test('removes the object when the run or the consent went meanwhile',
        () async {
      fake.linked = [];
      expect(await attach(), HrSeriesAttach.noRun);
      fake.linked = [
        {'hr_series_url': null},
      ];
      expect(await attach(), HrSeriesAttach.noConsent);
      expect(fake.removals, hasLength(2));
      expect(fake.removals.first, contains('user-1/phone-2.hr.json.gz'));
    });

    test('an account that changes during the consent read gets no answer',
        () async {
      // The profile is the next account's, which has no consent.
      fake.consentAt = null;
      fake.during = (request) async {
        if (!request.url.path.endsWith('/rpc/get_my_profile')) return;
        fake.during = null;
        await client.auth.setInitialSession(_session('user-2'));
      };
      await expectLater(attach(), throwsStateError);
      expect(fake.uploads, isEmpty);

      // Nor is it remembered as the first account's.
      await client.auth.setInitialSession(_session('user-1'));
      fake.consentAt = '2026-01-01T00:00:00Z';
      expect(await api.fetchHealthDataConsented(), isTrue);
    });

    test('an account that changes later is not taken for a missing run',
        () async {
      fake.seriesRow = null;
      fake.during = (request) async {
        if (request.url.queryParameters['select'] != 'hr_series_url,track_url') {
          return;
        }
        fake.during = null;
        await client.auth.setInitialSession(_session('user-2'));
      };
      await expectLater(attach(), throwsStateError);
      expect(fake.uploads, isEmpty);
    });

    test('sends nothing and throws when consent cannot be read', () async {
      fake.profileFails = true;
      await expectLater(attach(), throwsA(anything));
      expect(fake.uploads, isEmpty);
      expect(fake.runWrites, isEmpty);
    });
  });

  test('hrSeriesRefusal names only an answer about the series itself', () {
    String? of(String? status) => ApiClient.hrSeriesRefusal(
        StorageException('said in words', statusCode: status));
    for (final s in ['400', '403', '413', '415', '422']) {
      expect(of(s), 'storage $s');
    }
    for (final s in ['401', '404', '408', '409', '429', '500', '503', '544',
        'SocketException', null]) {
      expect(of(s), isNull, reason: '$s');
    }
    String? row(String code, [String message = '']) =>
        ApiClient.hrSeriesRefusal(
            PostgrestException(message: message, code: code));
    expect(row('23514', 'violates check constraint "runs_path"'),
        '23514 runs_path');
    expect(row('42501', 'violates row-level security policy'), '42501');
    for (final code in ['PGRST301', '57014', '08006', '500']) {
      expect(row(code), isNull, reason: code);
    }
    expect(ApiClient.hrSeriesRefusal(StateError('the account changed')), isNull);
  });

  group('confirmNoHealthDataConsent', () {
    test('asks the server past a remembered no, which others still get',
        () async {
      fake.consentAt = null;
      expect(await api.fetchHealthDataConsented(), isFalse);
      fake.consentAt = '2026-01-01T00:00:00Z';
      expect(await api.fetchHealthDataConsented(), isFalse);
      expect(await api.confirmNoHealthDataConsent(), isFalse);
      expect(await api.fetchHealthDataConsented(), isTrue);
    });

    test('is true only for a profile that records none', () async {
      fake.consentAt = null;
      expect(await api.confirmNoHealthDataConsent(), isTrue);
      fake.noProfile = true;
      expect(await api.confirmNoHealthDataConsent(), isFalse);
    });

    test('is not a failed read, remembered no or not', () async {
      fake.consentAt = null;
      expect(await api.fetchHealthDataConsented(), isFalse);
      fake.profileFails = true;
      expect(await api.confirmNoHealthDataConsent(), isFalse);
    });

    test('a fresh yes leaves the answer kept on the phone standing', () async {
      final kept = <bool?>[];
      ApiClient.onHealthDataConsentAnswer = (_, c) => kept.add(c);
      addTearDown(() => ApiClient.onHealthDataConsentAnswer = null);
      expect(await api.healthDataConsentNow(), isTrue);
      fake.profileFails = true;
      expect(await api.healthDataConsentNow(), isNull);
      expect(kept, isNot(contains(null)));
    });

    test('is not an answer that consent given during the read overtook',
        () async {
      fake.consentAt = null;
      fake.during = (request) async {
        fake.during = null;
        api.forgetHealthDataConsent();
      };
      expect(await api.confirmNoHealthDataConsent(), isFalse);
    });

    test('is not an answer that came back to another account', () async {
      fake.consentAt = null;
      fake.during = (request) async {
        fake.during = null;
        await client.auth.setInitialSession(_session('user-2'));
      };
      expect(await api.confirmNoHealthDataConsent(), isFalse);
    });
  });

  test('the identities of the runs already there', () async {
    fake.identityRows.add({
      'id': 'a',
      'started_at': '2026-04-09T07:00:00+00:00',
      'distance_m': 5000,
      'duration_s': 1800,
      'source': 'strava',
      'external_id': 'strava:1',
    });
    final got = (await api.fetchOwnedRunIdentities()).single;
    expect(got.externalId, 'strava:1');
    expect(got.source, RunSource.strava);
    expect(got.startedAt, DateTime.utc(2026, 4, 9, 7));
    expect(got.distanceMetres, 5000);
    expect(got.duration, const Duration(minutes: 30));
    expect(fake.identitySelect, contains('duration_s'));
  });

  test('an impossible start time is refused, not rolled over to a real day',
      () async {
    fake.identityRows.add({
      'id': 'a',
      'started_at': '2026-06-31T07:00:00+00:00',
      'distance_m': 5000,
      'external_id': 'strava:1',
    });
    await expectLater(api.fetchOwnedRunIdentities(), throwsFormatException);
  });
}
