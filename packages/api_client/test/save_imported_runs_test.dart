import 'dart:convert';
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
  Map<String, dynamic>? seriesRow = {'hr_series_url': null};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    await during?.call(request);
    if (path.contains('/storage/') && request.method == 'DELETE') {
      removals.add((request as http.Request).body);
      return _json(const <Object>[], 200, request);
    }
    if (path.contains('/storage/')) {
      uploads.add(path);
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
        request.url.queryParameters['select'] == 'hr_series_url') {
      return _json([?seriesRow], 200, request);
    }
    if (path.endsWith('/rest/v1/runs') && request.method == 'GET') {
      if (request.url.queryParameters['select']!.contains('distance_m')) {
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

Run _run(String id, String externalId) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 4, 9, 7),
      duration: const Duration(minutes: 30),
      distanceMetres: 5000,
      track: [
        Waypoint(lat: 1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 7)),
        Waypoint(lat: 1.1, lng: 1, timestamp: DateTime.utc(2026, 4, 9, 8)),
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
        if (request.url.queryParameters['select'] != 'hr_series_url') return;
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
      'external_id': 'strava:1',
    });
    final got = (await api.fetchOwnedRunIdentities()).single;
    expect(got.externalId, 'strava:1');
    expect(got.startedAt, DateTime.utc(2026, 4, 9, 7));
    expect(got.distanceMetres, 5000);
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
