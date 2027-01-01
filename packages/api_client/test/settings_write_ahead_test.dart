import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// A settings change is written to the pending queue before it is sent and
/// removed when it lands, so one that is waiting its turn, or in flight, when
/// the app is killed is replayed by the next load. "Killed" here is a second
/// [SettingsService] over the same stored cache while the first one's request
/// never answers.

typedef _Merge = ({bool isDevice, Map<String, dynamic> changes});

/// The server: holds both bags, applies each merge, and answers through
/// [answer] (null = the merged bag). An answer of `false` is an offline
/// request, a [Map] with a `code` is a refusal, and a [Future] delays it.
class _Server extends http.BaseClient {
  Map<String, dynamic> universal = {};
  Map<String, dynamic> device = {};
  final List<_Merge> merges = [];
  FutureOr<Object?> Function(int call, _Merge merge)? answer;

  /// When false the merge is answered without being applied.
  bool Function(int call)? applies;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    Object? body = <String, dynamic>{'prefs': universal};
    var status = 200;
    if (request.url.path.contains('/rpc/merge_')) {
      final sent = jsonDecode((request as http.Request).body) as Map;
      final merge = (
        isDevice: request.url.path.contains('merge_my_device_settings'),
        changes: Map<String, dynamic>.from(sent['p_changes'] as Map),
      );
      merges.add(merge);
      final call = merges.length;
      final said = await answer?.call(call, merge);
      if (said == false) throw http.ClientException('Failed host lookup');
      if (said is Map && said.containsKey('code')) {
        status = 403;
        body = said;
      } else {
        if (applies?.call(call) ?? true) {
          if (merge.isDevice) {
            device = SettingsService.applyPrefsChanges(device, merge.changes);
          } else {
            universal =
                SettingsService.applyPrefsChanges(universal, merge.changes);
          }
        }
        body = merge.isDevice ? device : universal;
      }
    } else if (request.url.path.contains('user_device_settings')) {
      body = <String, dynamic>{'prefs': device};
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode(body))),
      status,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

/// Answers no read and takes no write. The reads are refused rather than
/// unreachable because the client retries an unreachable one for seconds.
class _DeadServer extends _Server {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.contains('/rpc/')) {
      throw http.ClientException('Failed host lookup');
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode('{"code":"42501","message":"refused"}')),
      403,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

/// Refuses every read, and answers writes.
class _UnreadableServer extends _Server {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      request.url.path.contains('/rpc/')
          ? super.send(request)
          : _DeadServer().send(request);
}

/// Takes writes without handing back the merged bag.
class _SilentServer extends _Server {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final answer = await super.send(request);
    if (!request.url.path.contains('/rpc/')) return answer;
    return http.StreamedResponse(
      Stream.value(utf8.encode('null')),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

/// Storage as the phone has it: everything is JSON text, so what is read back
/// is never the object that was written.
class _StoredCache implements SettingsCache {
  String? universal;
  String? device;
  String pending = '[]';

  static Map<String, dynamic>? _bag(String? raw) => raw == null
      ? null
      : Map<String, dynamic>.from(jsonDecode(raw) as Map);

  @override
  Map<String, dynamic>? readUniversal(String userId) => _bag(universal);
  @override
  Map<String, dynamic>? readDevice(String userId, String deviceId) =>
      _bag(device);
  @override
  Future<void> writeUniversal(String userId, Map<String, dynamic> p) async =>
      universal = jsonEncode(p);
  @override
  Future<void> writeDevice(
          String userId, String deviceId, Map<String, dynamic> p) async =>
      device = jsonEncode(p);
  @override
  List<PendingSettingsChange> readPending(String userId, String deviceId) => [
        for (final e in jsonDecode(pending) as List)
          PendingSettingsChange.fromJson(Map<String, dynamic>.from(e as Map)),
      ];
  @override
  Future<void> appendPending(String userId, String deviceId,
          PendingSettingsChange change) =>
      replacePending(
          userId, deviceId, [...readPending(userId, deviceId), change]);
  @override
  Future<void> clearPending(String userId, String deviceId) async =>
      pending = '[]';
  @override
  Future<void> replacePending(String userId, String deviceId,
          List<PendingSettingsChange> queue) async =>
      pending = jsonEncode([for (final c in queue) c.toJson()]);
  @override
  Future<void> dropUser(String userId) async {}

  List<Map<String, dynamic>> get queued => [
        for (final c in readPending('user-1', 'device-1')) c.changes,
      ];
}

Future<SettingsService> _open(_Server server, _StoredCache cache) async {
  final client = SupabaseClient(
    'http://127.0.0.1:24321',
    'test-anon-key',
    httpClient: server,
  );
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
  return SettingsService.withClient(
    client,
    deviceId: 'device-1',
    platform: 'android',
    cache: cache,
  );
}

const _refused = {'code': '23514', 'message': 'check'};

void main() {
  test('a change waiting its turn when the app is killed is sent by the next '
      'load, after the one ahead of it', () async {
    final cache = _StoredCache();
    final dead = _Server()..answer = (_, __) => Completer<Object?>().future;
    final first = await _open(dead, cache);
    unawaited(first.updateUniversal({'locale': 'de'}));
    unawaited(first.updateUniversal({
      'privacy_zones': ['home'],
    }));
    await pumpEventQueue();
    expect(dead.merges, hasLength(1), reason: 'the second waits its turn');
    expect(cache.queued, [
      {'locale': 'de'},
      {
        'privacy_zones': ['home'],
      },
    ]);

    final server = _Server();
    final next = await _open(server, cache);
    await next.load();
    expect([for (final m in server.merges) m.changes], [
      {'locale': 'de'},
      {
        'privacy_zones': ['home'],
      },
    ]);
    expect(next.universal['privacy_zones'], ['home']);
    expect(cache.queued, isEmpty);
    expect(next.isUniversalQueued('privacy_zones'), isFalse);
  });

  test('a change the server stored but never answered is replayed once and '
      'changes nothing', () async {
    final cache = _StoredCache();
    final server = _Server();
    final unanswered = Completer<Object?>();
    server.answer = (call, _) => call == 1 ? unanswered.future : null;
    final first = await _open(server, cache);
    unawaited(first.updateUniversal({
      'locale': 'de',
      SettingsKeys.runGoals: {
        'g1': {'distance_m': 1000},
      },
    }));
    await pumpEventQueue();
    server.universal = SettingsService.applyPrefsChanges(
        server.universal, server.merges.single.changes);
    final held = Map<String, dynamic>.of(server.universal);

    final next = await _open(server, cache);
    expect(next.isUniversalQueued('locale'), isTrue,
        reason: 'after a restart an unanswered change is not known to be '
            'on the server');
    await next.load();
    expect(server.merges, hasLength(2));
    expect(server.universal, held);
    expect(cache.queued, isEmpty);
    await next.load();
    expect(server.merges, hasLength(2), reason: 'not replayed again');
  });

  test('a refused change leaves the queue, so it is not replayed', () async {
    final cache = _StoredCache();
    final server = _Server()..answer = (_, __) => _refused;
    final service = await _open(server, cache);
    await expectLater(
      service.updateUniversal({'preferred_unit': 'furlongs'}),
      throwsA(isA<PostgrestException>()),
    );
    expect(cache.queued, isEmpty);
    expect(service.universal.containsKey('preferred_unit'), isFalse);

    server.answer = null;
    final next = await _open(server, cache);
    await next.load();
    expect(server.merges, hasLength(1));
  });

  test('a refused change does not take the changes waiting behind it out of '
      'the queue', () async {
    final cache = _StoredCache();
    final server = _Server();
    final gate = Completer<void>();
    server.answer = (call, _) async {
      if (call == 1) {
        await gate.future;
        return _refused;
      }
      return false;
    };
    final service = await _open(server, cache);
    final bad = service.updateUniversal({'preferred_unit': 'furlongs'});
    final good = service.updateUniversal({'locale': 'fr'});
    await pumpEventQueue();
    gate.complete();
    await expectLater(bad, throwsA(isA<PostgrestException>()));
    await good;
    expect(cache.queued, [
      {'locale': 'fr'},
    ]);
    expect(service.universal, {'locale': 'fr'});
  });

  test('changes to the two bags are replayed in the order they were made',
      () async {
    final cache = _StoredCache();
    final dead = _Server()..answer = (_, __) => Completer<Object?>().future;
    final first = await _open(dead, cache);
    unawaited(first.updateUniversal({'locale': 'de'}));
    unawaited(first.updateDevice({'keep_screen_on': true}));
    unawaited(first.updateUniversal({'locale': 'fr'}));
    await pumpEventQueue();

    final server = _Server();
    final next = await _open(server, cache);
    await next.load();
    expect([for (final m in server.merges) (m.isDevice, m.changes.toString())], [
      (false, '{locale: de}'),
      (true, '{keep_screen_on: true}'),
      (false, '{locale: fr}'),
    ]);
    expect(server.universal['locale'], 'fr');
    expect(next.device['keep_screen_on'], isTrue);
    expect(cache.queued, isEmpty);
  });

  test('a save that is being sent, or waiting to be, is not reported as on '
      'this phone only; one that failed is', () async {
    final cache = _StoredCache();
    final server = _Server();
    final gate = Completer<void>();
    server.answer = (call, _) async {
      if (call == 1) await gate.future;
      return call == 3 ? false : null;
    };
    final service = await _open(server, cache);
    final ahead = service.updateUniversal({'locale': 'de'});
    final zones = service.updateUniversal({
      'privacy_zones': ['home'],
    });
    await pumpEventQueue();
    expect(cache.queued, hasLength(2));
    expect(service.isUniversalQueued('locale'), isFalse);
    expect(service.isUniversalQueued('privacy_zones'), isFalse);
    gate.complete();
    await Future.wait([ahead, zones]);
    expect(service.isUniversalQueued('privacy_zones'), isFalse);
    expect(cache.queued, isEmpty);

    await service.updateUniversal({
      'privacy_zones': ['work'],
    });
    expect(service.isUniversalQueued('privacy_zones'), isTrue);
    expect(service.universal['privacy_zones'], ['work']);
  });

  test('a landed write replaces only what was queued before it', () async {
    final cache = _StoredCache();
    final server = _Server();
    final gate = Completer<void>();
    server.answer = (call, _) async {
      if (call == 1) return false;
      if (call == 2) await gate.future;
      return call == 3 ? false : null;
    };
    final service = await _open(server, cache);
    await service.updateUniversal({'locale': 'de', 'map_style': 'dark'});
    final lands = service.updateUniversal({'locale': 'fr'});
    final later = service.updateUniversal({'locale': 'es'});
    await pumpEventQueue();
    gate.complete();
    await Future.wait([lands, later]);
    expect(cache.queued, [
      {'map_style': 'dark'},
      {'locale': 'es'},
    ]);
    expect(service.universal['locale'], 'es');
    expect(service.universal['map_style'], 'dark');
  });

  test('a queue stored before entries had ids is drained entry by entry',
      () async {
    final cache = _StoredCache()
      ..pending = jsonEncode([
        {
          'isDevice': false,
          'changes': {'locale': 'de'},
        },
        {
          'isDevice': false,
          'changes': {'map_style': 'dark'},
        },
        {
          'isDevice': true,
          'changes': {'keep_screen_on': true},
        },
      ]);
    final server = _Server()..answer = (call, _) => call == 1 ? null : false;
    final service = await _open(server, cache);
    await service.load();
    expect(cache.queued, [
      {'map_style': 'dark'},
      {'keep_screen_on': true},
    ]);
    final stored = jsonDecode(cache.pending) as List;
    expect(stored.every((e) => ((e as Map)['id'] as String).isNotEmpty),
        isTrue);
    expect(service.universal['map_style'], 'dark');

    server.answer = null;
    await service.load();
    expect([for (final m in server.merges.skip(2)) m.changes], [
      {'map_style': 'dark'},
      {'keep_screen_on': true},
    ]);
    expect(cache.queued, isEmpty);
  });

  test('a key is known to be unset only from a bag the server gave', () async {
    final dead = _DeadServer();
    final cache = _StoredCache();
    final first = await _open(dead, cache);
    await first.load();
    expect(first.isUniversalKnown('privacy_zones'), isFalse);
    await first.updateUniversal({'preferred_unit': 'mi'});

    // The saved copy now holds the unit alone, which the server never gave.
    final restarted = await _open(dead, cache);
    await restarted.load();
    expect(restarted.isServerHydrated, isFalse);
    expect(restarted.isUniversalKnown('preferred_unit'), isTrue);
    expect(restarted.isUniversalKnown('privacy_zones'), isFalse);
    expect(restarted.isDeviceKnown('auto_live_share'), isFalse);

    final online = await _open(_Server(), cache);
    await online.load();
    expect(online.isUniversalKnown('privacy_zones'), isTrue);

    final later = await _open(dead, cache);
    await later.load();
    expect(later.isServerHydrated, isFalse);
    expect(later.isUniversalKnown('privacy_zones'), isTrue);
    expect(later.isDeviceKnown('auto_live_share'), isTrue);

    // A change queued on top of a copy the server gave takes nothing from it.
    await later.updateUniversal({'default_activity': 'run'});
    final edited = await _open(dead, cache);
    await edited.load();
    expect(edited.isServerHydrated, isFalse);
    expect(edited.isUniversalKnown('privacy_zones'), isTrue);
  });

  test('a change that fails while the first read is out does not hide what the '
      'server answered', () async {
    final zones = [
      {'lat': 1.0, 'lng': 2.0, 'radius_m': 250},
    ];
    final server = _Server()
      ..universal = {'privacy_zones': zones, 'preferred_unit': 'km'}
      ..device = {'auto_live_share': true}
      ..answer = (_, _) => false;
    final cache = _StoredCache();
    final service = await _open(server, cache);
    final read = service.load();
    await service.updateUniversal({'preferred_unit': 'mi'});
    await read;
    expect(service.universal, {'privacy_zones': zones, 'preferred_unit': 'mi'});
    expect(service.device, {'auto_live_share': true});

    final restarted = await _open(_DeadServer(), cache);
    await restarted.load();
    expect(
        restarted.universal, {'privacy_zones': zones, 'preferred_unit': 'mi'});
  });

  test('a read set aside for a newer write leaves the rest unknown', () async {
    final server = _SilentServer()
      ..universal = {
        'privacy_zones': [
          {'lat': 1.0, 'lng': 2.0, 'radius_m': 250},
        ],
      };
    final service = await _open(server, _StoredCache());
    final read = service.load();
    await service.updateUniversal({'preferred_unit': 'mi'});
    await read;
    expect(service.isServerHydrated, isTrue);
    expect(service.universal['privacy_zones'], isNull);
    expect(service.isUniversalKnown('privacy_zones'), isFalse);

    await service.load();
    expect(service.universal['privacy_zones'], isNotNull);
  });

  test('a bag made of this phone\'s changes alone is never read back as the '
      'account\'s', () async {
    final cache = _StoredCache();
    final server = _UnreadableServer()
      ..answer = (call, _) =>
          call == 1 ? false : {'code': '42501', 'message': 'refused'};
    final service = await _open(server, cache);
    await service.load();
    await service.updateUniversal({'preferred_unit': 'mi'});
    await expectLater(
        service.updateUniversal({'body_weight_kg': 70}), throwsA(anything));
    await expectLater(
        service.updateDevice({'auto_live_share': true}), throwsA(anything));

    final restarted = await _open(_DeadServer(), cache);
    await restarted.load();
    expect(restarted.universal, {'preferred_unit': 'mi'});
    expect(restarted.isUniversalKnown('privacy_zones'), isFalse);
    expect(restarted.isDeviceKnown('auto_live_share'), isFalse);
  });

  test('an id survives storage, and an entry stored without one says so', () {
    final made = PendingSettingsChange(isDevice: false, changes: {'a': 1});
    final back = PendingSettingsChange.fromJson(
        jsonDecode(jsonEncode(made.toJson())) as Map<String, dynamic>);
    expect(back.id, made.id);
    expect(back.storedWithoutId, isFalse);
    expect(
        PendingSettingsChange(isDevice: false, changes: {'a': 1}).id,
        isNot(made.id));
    final legacy = PendingSettingsChange.fromJson({
      'isDevice': true,
      'changes': {'b': 2},
    });
    expect(legacy.storedWithoutId, isTrue);
    expect(legacy.id, isNotEmpty);
  });

  test('an older queued "clear every goal" is replayed with the goals written '
      'after it put back', () async {
    final cache = _StoredCache();
    final server = _Server()
      ..universal = {
        SettingsKeys.runGoals: {
          'old': {'distance_m': 1},
        },
      }
      ..answer = (call, _) => call == 1 ? false : null;
    final service = await _open(server, cache);
    await service.updateUniversal({SettingsKeys.runGoals: null});
    await service.updateUniversal({
      SettingsKeys.runGoals: {
        'g1': {'distance_m': 5000},
      },
    });
    expect(cache.queued, [
      {SettingsKeys.runGoals: null},
      {
        SettingsKeys.runGoals: {
          'g1': {'distance_m': 5000},
        },
      },
    ]);
    await service.load();
    expect(server.universal[SettingsKeys.runGoals], {
      'g1': {'distance_m': 5000},
    });
    expect(service.universal[SettingsKeys.runGoals], {
      'g1': {'distance_m': 5000},
    });
    expect(cache.queued, isEmpty);
  });
}
