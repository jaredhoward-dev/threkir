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
  final List<Map<String, dynamic>> sends = [];

  /// How far this server's clock is ahead of the phone's.
  Duration ahead = Duration.zero;
  bool clockRefused = false;
  int get clockUs => DateTime.now().add(ahead).microsecondsSinceEpoch;
  FutureOr<Object?> Function(int call, _Merge merge)? answer;

  /// When false the merge is answered without being applied.
  bool Function(int call)? applies;

  bool _tooFar(Map<dynamic, dynamic> sent) {
    sends.add(Map<String, dynamic>.from(sent));
    return ((sent['p_sent_us'] as int) - clockUs).abs() > 30000000;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    Object? body = <String, dynamic>{'prefs': universal};
    var status = 200;
    if (request.url.path.endsWith('/rpc/settings_clock_us')) {
      body = clockRefused ? _refused : clockUs;
      if (clockRefused) status = 403;
    } else if (request.url.path.contains('/rpc/merge_') &&
        _tooFar(jsonDecode((request as http.Request).body) as Map)) {
      body = {'clock_us': clockUs};
    } else if (request.url.path.contains('/rpc/merge_')) {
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
        body = {
          'clock_us': clockUs,
          'prefs': merge.isDevice ? device : universal,
        };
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

  /// Within two seconds of [time] on the server's clock.
  Matcher near(DateTime time) => closeTo(time.microsecondsSinceEpoch, 2000000);

  test('a change is sent with its id and the time it was made, on the '
      "server's clock", () async {
    for (final ahead in const [Duration(days: 3), Duration(days: -1)]) {
      final server = _Server()..ahead = ahead;
      final service = await _open(server, _StoredCache());
      await service.updateUniversal({'locale': 'de'});
      await service.updateDevice({'map_style': 'dark'});
      expect(server.sends, hasLength(2));
      for (final sent in server.sends) {
        expect(sent['p_made_us'], near(DateTime.now().add(ahead)));
        expect(sent['p_change_id'], isNotEmpty);
      }
      // The clocks are set apart while the app runs: the answer that applies
      // nothing corrects it, and the same change goes out again.
      server.ahead = ahead + const Duration(hours: 5);
      await service.updateUniversal({'locale': 'fr'});
      expect(server.sends, hasLength(4));
      expect(server.sends[2]['p_change_id'], server.sends[3]['p_change_id']);
      expect(server.sends[3]['p_made_us'],
          near(DateTime.now().add(server.ahead)));
      expect(server.merges, hasLength(3));
      expect(service.universal['locale'], 'fr');
    }
  });

  test('a change queued an hour ago is dated an hour ago, and one with no '
      'time as older than all', () async {
    final hourAgo = DateTime.now().subtract(const Duration(hours: 1));
    final cache = _StoredCache()
      ..pending = jsonEncode([
        {
          'isDevice': false,
          'changes': {'map_style': 'dark'},
        },
        {
          'id': '${hourAgo.microsecondsSinceEpoch.toRadixString(36)}-0-abc',
          'isDevice': false,
          'changes': {'locale': 'de'},
        },
      ]);
    final server = _Server();
    await (await _open(server, cache)).load();
    expect(server.sends[0]['p_made_us'], 0);
    expect(server.sends[1]['p_made_us'], near(hourAgo));
    expect(cache.queued, isEmpty);
  });

  test('changes made in one tick keep their order', () {
    final times = [
      for (var i = 0; i < 200; i++)
        PendingSettingsChange(isDevice: false, changes: {'n': i}).madeAtUs,
    ];
    expect(times, [...times.toSet()]..sort());
  });

  test('a change the server holds a newer value for shows the newer one',
      () async {
    final server = _Server()
      ..universal = {'privacy_default': 'private'}
      ..applies = (_) => false;
    final cache = _StoredCache();
    final service = await _open(server, cache);
    await service.updateUniversal({'privacy_default': 'public'});
    expect(service.universal['privacy_default'], 'private');
    expect(cache.queued, isEmpty);
  });

  test('a clock that cannot be read leaves the change queued', () async {
    final cache = _StoredCache();
    final server = _Server()..clockRefused = true;
    final service = await _open(server, cache);
    await service.updateUniversal({'locale': 'fr'});
    expect(server.merges, isEmpty);
    expect(cache.queued, [
      {'locale': 'fr'},
    ]);
    expect(service.universal['locale'], 'fr');
  });

  test('goals queued again behind a clear carry the time of the change that '
      'stored them', () {
    final kept = withoutSupersededSettings(
      [
        PendingSettingsChange(
            isDevice: false, changes: {SettingsKeys.runGoals: null}),
      ],
      isDevice: false,
      stored: {
        SettingsKeys.runGoals: {
          'g1': {'distance_m': 1},
        },
      },
      storedAtUs: 1700000000000000,
    );
    expect(kept.last.madeAtUs, 1700000000000000);
  });
}
