import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show FunctionException;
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
        return AttestToken.playIntegrity('token-${requested.length}');
      },
      submit: (id, token) async => submitted[id] = token.token,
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
        return const AttestToken.playIntegrity('t');
      },
      submit: (_, __) async {},
      trackSha: (_) async => 'a' * 64,
    );
    await attestor.attest([_run(runId)]);
    expect(requested, 0);
  });

  test('imports, trackless runs and (unless the phone relays them) watch runs are skipped without reading the gate',
      () async {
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

  test('a phone that relays watch runs attests them as the paired phone (decisions § 2677)', () async {
    final submitted = <String, Map<String, dynamic>>{};
    final watchRun = _run('w', source: RunSource.watch);
    final requested = <String>[];
    final attestor = RunAttestor(
      gateOpen: () async => true,
      requestToken: (hash) async {
        requested.add(hash);
        return const AttestToken.appAttest(token: 'o', keyId: 'k', kind: 'assertion');
      },
      submit: (id, token) async => submitted[id] = token.body(id),
      trackSha: (track) async => ApiClient.localTrackSha256(track),
      attestsWatchRuns: true,
    );
    await attestor.attest([_run('p'), watchRun, _run('s', source: RunSource.strava)]);
    expect(requested, hasLength(2));
    expect(requested.last, attestRequestHash('w', ApiClient.localTrackSha256(watchRun.track)));
    expect(submitted.keys, ['p', 'w']);
    expect(submitted['p']!.containsKey('via'), isFalse);
    expect(submitted['w']!['via'], 'paired_phone');
  });

  test('a failure on one run never throws and does not stop the next', () async {
    final submitted = <String>[];
    final attestor = RunAttestor(
      gateOpen: () async => true,
      requestToken: (hash) async {
        if (submitted.isEmpty && hash == attestRequestHash('first', 'a' * 64)) {
          throw Exception('INTEGRITY_TOKEN_PROVIDER_INVALID');
        }
        return const AttestToken.playIntegrity('t');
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

  test('concurrent saves attest one after another', () async {
    final order = <String>[];
    final gate = Completer<void>();
    final attestor = RunAttestor(
      gateOpen: () async => true,
      requestToken: (hash) async {
        order.add('start $hash');
        if (order.length == 1) await gate.future;
        order.add('end $hash');
        return null;
      },
      submit: (_, __) async {},
      trackSha: (_) async => 'a' * 64,
    );
    final first = attestor.attest([_run('first')]);
    final second = attestor.attest([_run('second')]);
    await Future<void>.delayed(Duration.zero);
    gate.complete();
    await Future.wait([first, second]);
    final h1 = attestRequestHash('first', 'a' * 64);
    final h2 = attestRequestHash('second', 'a' * 64);
    expect(order, ['start $h1', 'end $h1', 'start $h2', 'end $h2']);
  });

  test('the run-attest bodies match the server contract per platform', () {
    expect(const AttestToken.playIntegrity('t').body(runId),
        {'run_id': runId, 'platform': 'play_integrity', 'token': 't'});
    expect(const AttestToken.appAttest(token: 'o', keyId: 'k', kind: 'assertion').body(runId),
        {'run_id': runId, 'platform': 'app_attest', 'token': 'o', 'key_id': 'k', 'kind': 'assertion'});
    expect(const AttestToken.playIntegrity('t').asRelayed().body(runId),
        {'run_id': runId, 'platform': 'play_integrity', 'token': 't', 'via': 'paired_phone'});
    expect(const AttestToken.appAttest(token: 'o', keyId: 'k', kind: 'assertion').asRelayed().body(runId),
        {'run_id': runId, 'platform': 'app_attest', 'token': 'o', 'key_id': 'k', 'kind': 'assertion', 'via': 'paired_phone'});
  });

  group('IosAppAttestSource', () {
    final hash = attestRequestHash(runId, 'a' * 64);

    ({IosAppAttestSource source, List<String> calls, List<AppAttestKeyState?> saved, List<Map<String, dynamic>> posted})
        harness({
      AppAttestKeyState? state,
      bool supported = true,
      Object? platformError,
      Object? generateError,
      Object? postError,
    }) {
      final calls = <String>[];
      final saved = <AppAttestKeyState?>[];
      final posted = <Map<String, dynamic>>[];
      var current = state;
      final source = IosAppAttestSource(
        invoke: (method, [args]) async {
          calls.add(method);
          switch (method) {
            case 'isSupported':
              return supported;
            case 'generateKey':
              if (generateError != null) throw generateError;
              return 'key-1';
            default:
              if (platformError != null) throw platformError;
              final cdh = args!['clientDataHash']! as Uint8List;
              expect(cdh, hasLength(32));
              expect(cdh.map((b) => b.toRadixString(16).padLeft(2, '0')).join(), hash);
              return Uint8List.fromList([1, 2, 3]);
          }
        },
        loadState: () async => current,
        saveState: (s) async {
          saved.add(s);
          current = s;
        },
        post: (body) async {
          if (postError != null) throw postError;
          posted.add(body);
        },
      );
      return (source: source, calls: calls, saved: saved, posted: posted);
    }

    test('first run: generates a key, attests over the hash bytes, marks it attested once delivered', () async {
      final h = harness();
      final token = (await h.source.requestToken(hash))!;
      expect(h.calls, ['isSupported', 'generateKey', 'attestKey']);
      expect(token.body(runId), {
        'run_id': runId,
        'platform': 'app_attest',
        'token': base64Encode([1, 2, 3]),
        'key_id': 'key-1',
        'kind': 'attestation',
      });
      await h.source.submit(runId, token);
      expect(h.posted, hasLength(1));
      expect(h.saved.last?.attested, isTrue);
      expect(h.saved.last?.keyId, 'key-1');
    });

    test('a relayed watch run attests with the same key and posts via paired_phone', () async {
      final h = harness();
      final token = (await h.source.requestToken(hash))!.asRelayed();
      await h.source.submit(runId, token);
      expect(h.posted.single['via'], 'paired_phone');
      expect(h.posted.single['kind'], 'attestation');
      expect(h.saved.last?.attested, isTrue);
    });

    test('later runs assert with the attested key', () async {
      final h = harness(state: const AppAttestKeyState('key-1', attested: true));
      final token = (await h.source.requestToken(hash))!;
      expect(h.calls, ['isSupported', 'generateAssertion']);
      expect(token.kind, 'assertion');
      await h.source.submit(runId, token);
      expect(h.saved, isEmpty);
    });

    test('an attestation that was not delivered drops the key', () async {
      final h = harness(postError: Exception('offline'));
      final token = (await h.source.requestToken(hash))!;
      await expectLater(h.source.submit(runId, token), throwsException);
      expect(h.saved.last, isNull);
    });

    test('the server not knowing the key drops it; another assertion failure keeps it', () async {
      final unknown = harness(
        state: const AppAttestKeyState('key-1', attested: true),
        postError: FunctionException(status: 409, details: {'error': 'unknown_key'}),
      );
      final t1 = (await unknown.source.requestToken(hash))!;
      await expectLater(unknown.source.submit(runId, t1), throwsA(isA<FunctionException>()));
      expect(unknown.saved, [null]);

      final stale = harness(
        state: const AppAttestKeyState('key-1', attested: true),
        postError: FunctionException(status: 409, details: {'error': 'stale'}),
      );
      final t2 = (await stale.source.requestToken(hash))!;
      await expectLater(stale.source.submit(runId, t2), throwsA(isA<FunctionException>()));
      expect(stale.saved, isEmpty);
    });

    test('an invalid key on the device drops it; a transient error keeps it', () async {
      final invalid = harness(
        state: const AppAttestKeyState('key-1', attested: true),
        platformError: PlatformException(code: 'invalid_key'),
      );
      await expectLater(invalid.source.requestToken(hash), throwsA(isA<PlatformException>()));
      expect(invalid.saved, [null]);

      final transient = harness(
        state: const AppAttestKeyState('key-1', attested: true),
        platformError: PlatformException(code: 'attest_failed'),
      );
      await expectLater(transient.source.requestToken(hash), throwsA(isA<PlatformException>()));
      expect(transient.saved, isEmpty);
    });

    test('a 409 stale or a gate-off answer to an attestation keeps the key, unattested', () async {
      for (final error in ['stale', 'attestation_disabled']) {
        final h = harness(postError: FunctionException(status: 409, details: {'error': error}));
        final token = (await h.source.requestToken(hash))!;
        await expectLater(h.source.submit(runId, token), throwsA(isA<FunctionException>()));
        expect(h.saved.map((s) => (s?.keyId, s?.attested)), [('key-1', false)], reason: error);
      }
    });

    test('server not configured: keeps the key and asks nothing more this session', () async {
      final h = harness(
        state: const AppAttestKeyState('key-1', attested: true),
        postError: FunctionException(status: 503, details: {'error': 'not_configured'}),
      );
      final token = (await h.source.requestToken(hash))!;
      await expectLater(h.source.submit(runId, token), throwsA(isA<FunctionException>()));
      expect(h.saved, isEmpty);
      h.calls.clear();
      expect(await h.source.requestToken(hash), isNull);
      expect(h.calls, isEmpty);
    });

    test('a build without the App Attest entitlement makes no key and stops asking', () async {
      final h = harness(generateError: PlatformException(code: 'unsupported'));
      expect(await h.source.requestToken(hash), isNull);
      expect(h.saved, isEmpty);
      expect(await h.source.requestToken(hash), isNull);
      expect(h.calls, ['isSupported', 'generateKey']);
    });

    test('unsupported while attesting an existing key keeps the key', () async {
      final h = harness(
        state: const AppAttestKeyState('key-1'),
        platformError: PlatformException(code: 'unsupported'),
      );
      expect(await h.source.requestToken(hash), isNull);
      expect(h.saved, isEmpty);
    });

    test('an unsupported device asks for nothing', () async {
      final h = harness(supported: false);
      expect(await h.source.requestToken(hash), isNull);
      expect(h.calls, ['isSupported']);
    });
  });
}
