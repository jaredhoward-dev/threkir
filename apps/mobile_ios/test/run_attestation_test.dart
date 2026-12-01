import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/run_attestation.dart';

Waypoint _wp(int i) => Waypoint(
      lat: 37.5 + i * 0.0001,
      lng: -77.5,
      timestamp: DateTime.utc(2026, 11, 30, 9, 0, i),
    );

Run _run(String id, {RunSource source = RunSource.app, int points = 3}) => Run(
      id: id,
      startedAt: DateTime.utc(2026, 11, 30, 9),
      duration: const Duration(minutes: 20),
      distanceMetres: 5000,
      track: [for (var i = 0; i < points; i++) _wp(i)],
      source: source,
    );

void main() {
  const runId = '5b000000-0000-4000-8000-000000000001';

  test('attestRequestHash is the documented derivation, shared with run-attest', () {
    final track = sha256.convert(utf8.encode('[]')).toString();
    final h = attestRequestHash(runId, track);
    expect(h, sha256.convert(utf8.encode('threkir-run-attest-v1:$runId:$track')).toString());
    expect(h, hasLength(64));
    expect(attestRequestHash(runId.toUpperCase(), track), h);
  });

  test('binds each app run to the sha of the blob the upload stored', () async {
    final requested = <String>[];
    final submitted = <String, String>{};
    final run = _run(runId);
    final attestor = RunAttestor(
      gateOpen: () async => true,
      requestToken: (hash) async {
        requested.add(hash);
        return 'token-${requested.length}';
      },
      submit: (id, token) async => submitted[id] = token,
      trackSha: (track) async => ApiClient.localTrackSha256(track),
    );
    await attestor.attest([run]);
    expect(requested, [attestRequestHash(runId, ApiClient.localTrackSha256(run.track))]);
    expect(submitted, {runId: 'token-1'});
  });

  test('gate closed: no token is requested', () async {
    var requested = 0;
    final attestor = RunAttestor(
      gateOpen: () async => false,
      requestToken: (_) async {
        requested++;
        return 't';
      },
      submit: (_, __) async {},
      trackSha: (_) async => 'a' * 64,
    );
    await attestor.attest([_run(runId)]);
    expect(requested, 0);
  });

  test('imports, watch runs and trackless runs are skipped without reading the gate', () async {
    var gateReads = 0;
    final attestor = RunAttestor(
      gateOpen: () async {
        gateReads++;
        return true;
      },
      requestToken: (_) async => fail('no token for a skipped run'),
      submit: (_, __) async {},
      trackSha: (_) async => 'a' * 64,
    );
    await attestor.attest([
      _run('a', source: RunSource.strava),
      _run('b', source: RunSource.watch),
      _run('c', points: 0),
    ]);
    expect(gateReads, 0);
  });

  test('a failure on one run never throws and does not stop the next', () async {
    final submitted = <String>[];
    final attestor = RunAttestor(
      gateOpen: () async => true,
      requestToken: (hash) async {
        if (submitted.isEmpty && hash == attestRequestHash('first', 'a' * 64)) {
          throw Exception('INTEGRITY_TOKEN_PROVIDER_INVALID');
        }
        return 't';
      },
      submit: (id, _) async => submitted.add(id),
      trackSha: (_) async => 'a' * 64,
    );
    await attestor.attest([_run('first'), _run('second')]);
    expect(submitted, ['second']);
  });

  test('a failed gate read counts as closed and is cached for the ttl', () async {
    var reads = 0;
    var now = DateTime.utc(2026, 11, 30, 12);
    final attestor = RunAttestor(
      gateOpen: () async {
        reads++;
        throw Exception('offline');
      },
      requestToken: (_) async => fail('gate is closed'),
      submit: (_, __) async {},
      trackSha: (_) async => 'a' * 64,
      now: () => now,
    );
    await attestor.attest([_run(runId)]);
    await attestor.attest([_run(runId)]);
    expect(reads, 1);
    now = now.add(const Duration(hours: 2));
    await attestor.attest([_run(runId)]);
    expect(reads, 2);
  });

  test('a null token submits nothing', () async {
    var submits = 0;
    final attestor = RunAttestor(
      gateOpen: () async => true,
      requestToken: (_) async => null,
      submit: (_, __) async => submits++,
      trackSha: (_) async => 'a' * 64,
    );
    await attestor.attest([_run(runId)]);
    expect(submits, 0);
  });
}
