import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:test/test.dart';

/// Decisions § 2542: the database refuses a settings-bag weight without
/// health-data consent (42501). A change queued offline can replay after
/// consent was withdrawn on another device; it must land without the gated
/// value, and a refused entry must never block the queue behind it. Online, a
/// refused write is undone and surfaced rather than queued to be dropped
/// later, while a transient failure (offline, a 5xx) stays queued.
/// Mirrors `apps/web/src/lib/settings/settings_write.test.ts`.
const _consentRefused = PostgrestException(
  message: 'user_settings: body_weight_kg needs health-data consent',
  code: '42501',
);
const _checkViolation = PostgrestException(message: 'check', code: '23514');
final _offline = Exception('SocketException: Failed host lookup');

/// The http boundary: answers `merge_my_settings` with [status] and [body]
/// (a raw string is sent as-is, anything else JSON-encoded), or throws
/// [transportError] as an offline request would.
class _FakeHttp extends http.BaseClient {
  int status = 200;
  Object? body = <String, dynamic>{};
  Object? transportError;
  int calls = 0;

  /// When set, answers each `merge_*` call in turn instead of [status] and
  /// [body]; a null answer throws as an offline request would.
  Future<Object?> Function(int call, Map<String, dynamic> changes)? onMerge;
  final List<Map<String, dynamic>> merges = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/rpc/settings_clock_us') &&
        transportError == null) {
      return http.StreamedResponse(
        Stream.value(
            utf8.encode('${DateTime.now().microsecondsSinceEpoch}')),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    calls++;
    final script = onMerge;
    if (script != null) {
      Object? answer = <String, dynamic>{'prefs': <String, dynamic>{}};
      if (request.url.path.contains('/rpc/merge_')) {
        final sent = jsonDecode((request as http.Request).body) as Map;
        final changes = Map<String, dynamic>.from(sent['p_changes'] as Map);
        merges.add(changes);
        answer = await script(merges.length, changes);
        if (answer == null) throw http.ClientException('Failed host lookup');
        answer = {
          'clock_us': DateTime.now().microsecondsSinceEpoch,
          'prefs': answer,
        };
      }
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(answer))),
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    final err = transportError;
    if (err != null) throw err;
    final merged = status == 200 && request.url.path.contains('/rpc/merge_');
    final raw = body is String
        ? body as String
        : jsonEncode(merged ? {'clock_us': null, 'prefs': body} : body);
    return http.StreamedResponse(
      Stream.value(utf8.encode(raw)),
      status,
      headers: {
        'content-type': body is String ? 'text/html' : 'application/json',
      },
      request: request,
    );
  }
}

class _MemoryCache implements SettingsCache {
  Map<String, dynamic>? universal;
  Map<String, dynamic>? device;
  final List<PendingSettingsChange> pending = [];

  @override
  Map<String, dynamic>? readUniversal(String userId) => universal;
  @override
  Map<String, dynamic>? readDevice(String userId, String deviceId) => device;
  @override
  Future<void> writeUniversal(String userId, Map<String, dynamic> p) async {
    final wait = slowSaves.isEmpty ? null : slowSaves.removeAt(0);
    if (wait != null) await wait;
    universal = Map.of(p);
  }

  /// Each universal save waits for the next of these, to stand in for a
  /// slow disk.
  final List<Future<void>> slowSaves = [];
  @override
  Future<void> writeDevice(
          String userId, String deviceId, Map<String, dynamic> p) async =>
      device = Map.of(p);
  @override
  List<PendingSettingsChange> readPending(String userId, String deviceId) =>
      List.of(pending);
  @override
  Future<void> appendPending(String userId, String deviceId,
          PendingSettingsChange change) async =>
      pending.add(change);
  @override
  Future<void> clearPending(String userId, String deviceId) async {
    clears++;
    pending.clear();
  }

  int clears = 0;

  @override
  Future<void> replacePending(String userId, String deviceId,
      List<PendingSettingsChange> queue) async {
    final next = List.of(queue);
    pending
      ..clear()
      ..addAll(next);
  }
  @override
  Future<void> dropUser(String userId) async {}
}

Future<(SettingsService, _FakeHttp, _MemoryCache)> _service() async {
  final fake = _FakeHttp();
  final cache = _MemoryCache();
  final client = SupabaseClient(
    'http://127.0.0.1:24321',
    'test-anon-key',
    httpClient: fake,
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
  final service = SettingsService.withClient(
    client,
    deviceId: 'device-1',
    platform: 'android',
    cache: cache,
  );
  return (service, fake, cache);
}

void main() {
  group('an online universal write', () {
    test('a refusal is undone, rethrown for the caller to show, and not '
        'queued', () async {
      final (service, fake, cache) = await _service();
      fake
        ..status = 403
        ..body = {'code': '42501', 'message': 'needs health-data consent'};
      await expectLater(
        service.updateUniversal({'body_weight_kg': 81.5}),
        throwsA(isA<PostgrestException>()
            .having((e) => e.code, 'code', '42501')),
      );
      expect(service.universal.containsKey('body_weight_kg'), isFalse);
      expect(cache.universal, isNull);
      expect(cache.pending, isEmpty);
      expect(fake.calls, 1, reason: 'the online write is not retried stripped');
    });

    test('a CHECK refusal is surfaced the same way', () async {
      final (service, fake, cache) = await _service();
      fake
        ..status = 400
        ..body = {'code': '23514', 'message': 'check violation'};
      await expectLater(
        service.updateUniversal({'privacy_default': 'nobody'}),
        throwsA(isA<PostgrestException>()),
      );
      expect(service.universal, isEmpty);
      expect(cache.pending, isEmpty);
    });

    test('offline, the change stays local and is queued', () async {
      final (service, fake, cache) = await _service();
      fake.transportError = http.ClientException('Failed host lookup');
      await service.updateUniversal({'locale': 'de'});
      expect(service.universal['locale'], 'de');
      expect(cache.pending.single.changes, {'locale': 'de'});
    });

    test('a queued key is reported as on this device only, until a later '
        'write of it lands, which also stops the older one replaying',
        () async {
      final (service, fake, cache) = await _service();
      expect(service.isUniversalQueued('privacy_zones'), isFalse);
      fake.transportError = http.ClientException('Failed host lookup');
      await service.updateUniversal({
        'privacy_zones': ['old'],
        'locale': 'de',
      });
      expect(service.isUniversalQueued('privacy_zones'), isTrue);
      expect(service.isUniversalQueued('preferred_unit'), isFalse);

      fake.transportError = null;
      await service.updateUniversal({
        'privacy_zones': ['new'],
      });
      expect(service.isUniversalQueued('privacy_zones'), isFalse);
      expect(cache.pending.single.changes, {'locale': 'de'});
      expect(cache.pending.single.isDevice, isFalse);
    });

    test('a queued device key is not reported for the account, nor the other '
        'way round', () async {
      final (service, fake, _) = await _service();
      fake.transportError = http.ClientException('Failed host lookup');
      await service.updateDevice({'auto_live_share': null});
      await service.updateUniversal({'locale': 'de'});
      expect(service.isDeviceQueued('auto_live_share'), isTrue);
      expect(service.isUniversalQueued('auto_live_share'), isFalse);
      expect(service.isDeviceQueued('locale'), isFalse);
    });

    test('a stored key supersedes only its own bag, and never a goal change',
        () {
      final queue = [
        PendingSettingsChange(isDevice: true, changes: {'locale': 'fr'}),
        PendingSettingsChange(isDevice: false, changes: {'locale': 'de'}),
        PendingSettingsChange(isDevice: false, changes: {
          SettingsKeys.runGoals: {'g1': null},
        }),
      ];
      final kept = withoutSupersededSettings(queue, isDevice: false, stored: {
        'locale': 'en',
        SettingsKeys.runGoals: {
          'g2': {'distance_m': 1},
        },
      });
      expect(kept, hasLength(2));
      expect(kept[0].isDevice, isTrue);
      expect(kept[1], same(queue[2]));
      expect(
        withoutSupersededSettings(queue, isDevice: false, stored: {'x': 1}),
        same(queue),
      );
    });

    test('a stored goal replaces the same goal id in an older queued change '
        'and leaves the other goals and the weekly claim', () {
      final claim = {
        'id': 'g9',
        'distance_m': 5000,
        'entry': {'distance_m': 5000},
      };
      final queue = [
        PendingSettingsChange(isDevice: false, changes: {
          SettingsKeys.runGoals: {
            'g1': {'distance_m': 1000},
            'g2': {'distance_m': 2000},
          },
          SettingsKeys.newWeeklyGoal: claim,
        }),
        PendingSettingsChange(isDevice: false, changes: {
          SettingsKeys.runGoals: {'g1': null},
        }),
      ];
      final kept = withoutSupersededSettings(queue, isDevice: false, stored: {
        SettingsKeys.runGoals: {
          'g1': {'distance_m': 9000},
        },
        SettingsKeys.newWeeklyGoal: claim,
      });
      expect(kept.single.changes, {
        SettingsKeys.runGoals: {
          'g2': {'distance_m': 2000},
        },
        SettingsKeys.newWeeklyGoal: claim,
      });
      final cleared = withoutSupersededSettings(queue,
          isDevice: false, stored: {SettingsKeys.runGoals: null});
      expect(cleared.single.changes.keys, [SettingsKeys.newWeeklyGoal]);
    });

    test('a newer change that fails while an older one is still being sent '
        'stays queued and stays on screen', () async {
      final (service, fake, cache) = await _service();
      final older = Completer<void>();
      fake.onMerge = (call, changes) async {
        if (call != 1) return null;
        await older.future;
        return {'locale': 'de'};
      };
      final first = service.updateUniversal({'locale': 'de'});
      final second = service.updateUniversal({'locale': 'fr'});
      await pumpEventQueue();
      older.complete();
      await Future.wait([first, second]);
      expect(fake.merges, [
        {'locale': 'de'},
        {'locale': 'fr'},
      ]);
      expect(cache.pending.single.changes, {'locale': 'fr'});
      expect(service.universal['locale'], 'fr');
      expect(cache.universal?['locale'], 'fr');
    });

    test('changes are sent in the order they were made, whichever local '
        'save finishes first', () async {
      final (service, fake, cache) = await _service();
      final slow = Completer<void>();
      cache.slowSaves.add(slow.future);
      fake.onMerge = (call, changes) async => changes;
      final first = service.updateUniversal({'locale': 'de'});
      final second = service.updateUniversal({'locale': 'fr'});
      await pumpEventQueue();
      slow.complete();
      await Future.wait([first, second]);
      expect(fake.merges, [
        {'locale': 'de'},
        {'locale': 'fr'},
      ]);
      expect(service.universal['locale'], 'fr');
    });

    test('a change made while the queue is draining is sent after it, so '
        'the older queued value cannot land last or be queued again',
        () async {
      final (service, fake, cache) = await _service();
      cache.pending.addAll([
        PendingSettingsChange(isDevice: false, changes: {'week_start_day': 1}),
        PendingSettingsChange(isDevice: false, changes: {'locale': 'de'}),
        PendingSettingsChange(isDevice: false, changes: {'map_style': 'dark'}),
      ]);
      final draining = Completer<void>();
      final held = Completer<void>();
      fake.onMerge = (call, changes) async {
        if (call == 1) {
          draining.complete();
          await held.future;
        }
        if (changes.containsKey('map_style')) return null;
        return {'locale': changes['locale'] ?? 'de'};
      };
      final load = service.load();
      await draining.future;
      final write = service.updateUniversal({'locale': 'fr'});
      await pumpEventQueue();
      held.complete();
      await Future.wait([load, write]);
      expect(fake.merges, [
        {'week_start_day': 1},
        {'locale': 'de'},
        {'map_style': 'dark'},
        {'locale': 'fr'},
      ]);
      expect(cache.pending.single.changes, {'map_style': 'dark'});
      expect(service.universal['locale'], 'fr');
      expect(service.universal['map_style'], 'dark');
      expect(cache.clears, 0, reason: 'the queue is replaced in one write');
    });

    test('an older queued clear of every goal is kept, with the goals stored '
        'after it queued again behind it', () {
      final queue = [
        PendingSettingsChange(
            isDevice: false,
            changes: {SettingsKeys.runGoals: null, 'locale': 'de'}),
        PendingSettingsChange(isDevice: false, changes: {
          SettingsKeys.runGoals: {
            'g2': {'distance_m': 2000},
          },
        }),
      ];
      final kept = withoutSupersededSettings(queue, isDevice: false, stored: {
        SettingsKeys.runGoals: {
          'g1': {'distance_m': 9000},
          'g3': null,
        },
      });
      expect([for (final c in kept) c.changes], [
        {SettingsKeys.runGoals: null, 'locale': 'de'},
        {
          SettingsKeys.runGoals: {
            'g2': {'distance_m': 2000},
          },
        },
        {
          SettingsKeys.runGoals: {
            'g1': {'distance_m': 9000},
          },
        },
      ]);
      expect(kept[0].id, queue[0].id);
      final onlyRemovals = withoutSupersededSettings(queue,
          isDevice: false,
          stored: {
            SettingsKeys.runGoals: {'g3': null},
          });
      expect(onlyRemovals, same(queue));
      expect(
        withoutSupersededSettings(queue,
            isDevice: true,
            stored: {
              SettingsKeys.runGoals: {
                'g1': {'distance_m': 1},
              },
            }),
        same(queue),
      );
    });

    test('a write that lands keeps the queued changes of other keys on '
        'screen, and replaces an older queued edit of the same goal',
        () async {
      final (service, fake, cache) = await _service();
      fake.onMerge = (call, changes) async => call == 1
          ? null
          : {
              'preferred_unit': 'mi',
              SettingsKeys.runGoals: {
                'g1': {'distance_m': 9000},
              },
            };
      await service.updateUniversal({
        'locale': 'de',
        SettingsKeys.runGoals: {
          'g1': {'distance_m': 1000},
          'g2': {'distance_m': 2000},
        },
      });
      await service.updateUniversal({
        'preferred_unit': 'mi',
        SettingsKeys.runGoals: {
          'g1': {'distance_m': 9000},
        },
      });
      expect(cache.pending.single.changes, {
        'locale': 'de',
        SettingsKeys.runGoals: {
          'g2': {'distance_m': 2000},
        },
      });
      expect(service.universal['locale'], 'de');
      expect(service.universal[SettingsKeys.runGoals], {
        'g1': {'distance_m': 9000},
        'g2': {'distance_m': 2000},
      });
      expect(cache.clears, 0);
    });

    test('a 5xx with an unreadable body stays queued', () async {
      final (service, fake, cache) = await _service();
      fake
        ..status = 503
        ..body = '<html>Service Unavailable</html>';
      await service.updateUniversal({'locale': 'de'});
      expect(service.universal['locale'], 'de');
      expect(cache.pending.single.changes, {'locale': 'de'});
    });

    test('a device write that is refused is undone and surfaced too',
        () async {
      final (service, fake, cache) = await _service();
      fake
        ..status = 403
        ..body = {'code': '42501', 'message': 'denied'};
      await expectLater(
        service.updateDevice({'keep_screen_on': true}),
        throwsA(isA<PostgrestException>()),
      );
      expect(service.device, isEmpty);
      expect(cache.pending, isEmpty);
    });
  });

  test('transient codes are not refusals; constraint and permission codes '
      'are', () {
    for (final code in ['503', '502', 'PGRST000', 'PGRST003', '08006',
        '40001', '40P01', '53300', '57014', '55P03']) {
      expect(
          settingsWriteRejected(PostgrestException(message: 'x', code: code)),
          isFalse,
          reason: code);
    }
    for (final code in ['42501', '23514', '23502', '22023', 'PGRST204', '400',
        '401']) {
      expect(
          settingsWriteRejected(PostgrestException(message: 'x', code: code)),
          isTrue,
          reason: code);
    }
    expect(settingsWriteRejected(http.ClientException('offline')), isFalse);
  });

  test('a change refused for want of consent lands again without its gated '
      'values', () async {
    final pushed = <Map<String, dynamic>>[];
    await pushWithoutRefusedHealthPrefs(
      {'body_weight_kg': 81.5, 'weight_unit': 'kg'},
      (c) async {
        pushed.add(c);
        if (c.containsKey('body_weight_kg')) throw _consentRefused;
      },
    );
    expect(pushed, [
      {'body_weight_kg': 81.5, 'weight_unit': 'kg'},
      {'weight_unit': 'kg'},
    ]);
  });

  test('the consent retry drains through, so the change behind it is not '
      'blocked', () async {
    final sent = <Map<String, dynamic>>[];
    Future<void> push(Map<String, dynamic> c) async {
      if (c['body_weight_kg'] != null) throw _consentRefused;
      sent.add(c);
    }

    final unsent = await drainSettingsQueue<Map<String, dynamic>>(
      [
        {'body_weight_kg': 81.5},
        {'locale': 'de'},
      ],
      (c) => pushWithoutRefusedHealthPrefs(c, push),
    );
    expect(sent, [
      <String, dynamic>{},
      {'locale': 'de'},
    ]);
    expect(unsent, isEmpty);
  });

  test('a 42501 with no gated value to remove is rethrown, not retried',
      () async {
    var calls = 0;
    await expectLater(
      pushWithoutRefusedHealthPrefs({'privacy_default': 'public'}, (_) async {
        calls++;
        throw _consentRefused;
      }),
      throwsA(isA<PostgrestException>()),
    );
    expect(calls, 1);
  });

  test('another refusal, or a transport failure, is not retried', () async {
    for (final failure in <Object>[_checkViolation, _offline]) {
      var calls = 0;
      await expectLater(
        pushWithoutRefusedHealthPrefs({'body_weight_kg': 81.5}, (_) async {
          calls++;
          throw failure;
        }),
        throwsA(anything),
      );
      expect(calls, 1);
    }
  });

  test('a refused entry is dropped so it cannot block the queue', () async {
    final sent = <String>[];
    final unsent = await drainSettingsQueue<String>(['a', 'b', 'c'],
        (c) async {
      if (c == 'b') throw _checkViolation;
      sent.add(c);
    });
    expect(sent, ['a', 'c']);
    expect(unsent, isEmpty);
  });

  test('a transport failure keeps that entry and the rest, in order',
      () async {
    final sent = <String>[];
    final unsent = await drainSettingsQueue<String>(['a', 'b', 'c'],
        (c) async {
      if (c == 'b') throw _offline;
      sent.add(c);
    });
    expect(sent, ['a']);
    expect(unsent, ['b', 'c']);
  });

  test('a gated key set to null is kept: removing a value is never refused',
      () {
    expect(withoutHealthConsentPrefs({'body_weight_kg': null, 'locale': 'de'}),
        isNull);
    expect(
      withoutHealthConsentPrefs(
          {'body_weight_kg': 70, 'hr_medication_affected': null}),
      {'hr_medication_affected': null},
    );
  });
}
