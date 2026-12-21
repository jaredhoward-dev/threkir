import 'dart:async';
import 'dart:convert';

import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/water_days.dart';

const mon = '2026-12-21';
const tue = '2026-12-22';

class _Server extends ApiClient {
  String? uid = 'u1';
  Map<String, int> ml = {mon: 500, tue: 1000};
  final List<String> calls = [];
  final List<String> ids = [];
  final Set<String> counted = {};
  final Map<String, Completer<void>> gates = {};
  Object? readError;
  Object? adjustError;
  Object? importError;

  @override
  String? get userId => uid;

  @override
  Future<int?> fetchWaterIntake(String day) async {
    calls.add('read $day');
    await gates['read $day']?.future;
    if (readError != null) throw readError!;
    return ml[day];
  }

  @override
  Future<int> adjustWaterIntake(String day, int delta, String id) async {
    calls.add('adjust $day $delta');
    ids.add(id);
    final prefs = await SharedPreferences.getInstance();
    storedWhenSent = prefs.getString('water_queue_$uid');
    await gates['adjust $day']?.future;
    if (adjustError != null) throw adjustError!;
    if (counted.add(id)) ml[day] = (ml[day] ?? 0) + delta;
    return ml[day]!;
  }

  String? storedWhenSent;

  @override
  Future<int> importDeviceWater(Map<String, int> days) async {
    calls.add('import');
    if (importError != null) throw importError!;
    days.forEach((day, v) {
      if (v > (ml[day] ?? 0)) ml[day] = v;
    });
    return days.length;
  }
}

void main() {
  late _Server server;
  late WaterDays water;

  Future<List<Object?>> stored(String uid) async {
    await pumpEventQueue();
    final raw = (await SharedPreferences.getInstance())
        .getString('water_queue_$uid');
    return raw == null ? [] : jsonDecode(raw) as List;
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    server = _Server();
    water = WaterDays(server);
  });

  test('one instance per client', () {
    expect(identical(WaterDays.of(server), WaterDays.of(server)), isTrue);
  });

  test('a late reply changes only the day it was sent for', () async {
    await water.load(mon);
    await water.load(tue);
    final gate = server.gates['adjust $mon'] = Completer<void>();
    final tap = water.change(mon, 250);
    expect(water.mlOf(mon), 750);
    expect(water.mlOf(tue), 1000);
    gate.complete();
    await tap;
    expect(water.mlOf(mon), 750);
    expect(water.mlOf(tue), 1000);
  });

  test('taps and reads run in turn, and a tap made while one is out is sent',
      () async {
    await water.load(mon);
    server.calls.clear();
    final gate = server.gates['adjust $mon'] = Completer<void>();
    final first = water.change(mon, 250);
    await pumpEventQueue();
    final rest = [water.change(tue, -250), water.load(mon), water.send()];
    await pumpEventQueue();
    expect(server.calls, ['adjust $mon 250']);
    expect(await stored('u1'), hasLength(2));
    gate.complete();
    await Future.wait([first, ...rest]);
    expect(server.calls,
        ['adjust $mon 250', 'adjust $tue -250', 'read $mon']);
    expect(await stored('u1'), isEmpty);
    expect(water.mlOf(mon), 750);
    expect(water.mlOf(tue), 750);
  });

  test('a tap is on the phone before it is sent', () async {
    await water.change(mon, 250);
    expect(jsonDecode(server.storedWhenSent!), [
      allOf(containsPair('id', server.ids.single), containsPair('day', mon),
          containsPair('delta_ml', 250))
    ]);
  });

  test('a tap made during the first read is kept', () async {
    final gate = server.gates['read $mon'] = Completer<void>();
    final read = water.load(mon);
    await pumpEventQueue();
    final tap = water.change(mon, 250);
    expect(water.mlOf(mon), isNull);
    gate.complete();
    await Future.wait([read, tap]);
    expect(water.mlOf(mon), 750);
  });

  test('a refused tap is taken back once and the others stay', () async {
    await water.load(mon);
    server.adjustError = StateError('offline');
    await water.change(mon, 250);
    expect(water.waitingOf(mon), isTrue);
    server.adjustError =
        const PostgrestException(message: 'no', code: '22023');
    await water.send();
    expect(water.mlOf(mon), 500);
    expect(water.waitingOf(mon), isFalse);
    expect(water.takeRefused(), isTrue);
    expect(water.takeRefused(), isFalse);
    expect(await stored('u1'), isEmpty);
  });

  test('sending stops at the first tap that gets no answer', () async {
    server.adjustError = StateError('offline');
    await water.change(mon, 250);
    await water.change(tue, 250);
    expect(server.calls, ['adjust $mon 250', 'adjust $mon 250']);
    expect(server.ids.toSet(), hasLength(1));
    expect(await stored('u1'), hasLength(2));
    expect(water.takeRefused(), isFalse);
  });

  test('a tap that landed without a reply is not shown twice by a read',
      () async {
    await water.load(mon);
    server.gates['adjust $mon'] = Completer<void>()
      ..future.ignore()
      ..completeError(TimeoutException('no reply'));
    await water.change(mon, 250);
    server.ml[mon] = 750;
    server.counted.add(server.ids.single);
    await water.load(mon);
    expect(water.mlOf(mon), 750);
    server.gates.clear();
    await water.load(mon);
    expect(water.mlOf(mon), 750);
    expect(server.ml[mon], 750);
  });

  test('a failed read is unknown, never 0, and keeps a count known before',
      () async {
    server.readError = StateError('offline');
    await water.load(mon);
    expect(water.mlOf(mon), isNull);
    expect(water.failedOf(mon), isTrue);
    server.readError = null;
    await water.load(mon);
    expect(water.failedOf(mon), isFalse);
    server.readError = StateError('offline');
    await water.load(mon);
    expect(water.mlOf(mon), 500);
    expect(water.failedOf(mon), isFalse);
  });

  test('the last seven days are remembered for a start with no signal',
      () async {
    for (var d = 10; d < 18; d++) {
      server.ml['2026-12-$d'] = d * 100;
      await water.load('2026-12-$d');
    }
    server.readError = StateError('offline');
    final next = WaterDays(server);
    await next.load('2026-12-17');
    await next.load('2026-12-10');
    expect(next.mlOf('2026-12-17'), 1700);
    expect(next.mlOf('2026-12-10'), isNull);
  });

  test('this phone\'s own counts reach the account before a waiting tap',
      () async {
    server.ml.remove(mon);
    SharedPreferences.setMockInitialValues({'water_ml_u1_2026-12-21': 750});
    server.importError = StateError('offline');
    server.readError = StateError('offline');
    await water.load(mon);
    expect(water.mlOf(mon), 750);
    await water.change(mon, 250);
    expect(water.mlOf(mon), 1000);
    expect(server.ids, isEmpty);
    server.importError = server.readError = null;
    await water.send();
    expect(server.ml[mon], 1000);
    expect(water.mlOf(mon), 1000);
  });

  test('signing out drops the taps and counts, and a reply still out writes '
      'nothing back', () async {
    await water.load(mon);
    final gate = server.gates['adjust $mon'] = Completer<void>();
    final tap = water.change(mon, 250);
    await pumpEventQueue();
    server.uid = null;
    await water.clear();
    gate.complete();
    await tap;
    await pumpEventQueue();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((k) => k.startsWith('water_')), isEmpty);
    expect(water.mlOf(mon), isNull);

    server
      ..uid = 'u2'
      ..ids.clear();
    await water.send();
    expect(server.ids, isEmpty);
    expect(water.mlOf(mon), isNull);
  });

  test('signed out, the count stays on the phone', () async {
    server.uid = null;
    await water.load(mon);
    await water.change(mon, 250);
    await water.change(mon, -500);
    expect(water.mlOf(mon), 0);
    await water.change(mon, 250);
    expect(water.mlOf(mon), 250);
    expect(server.calls, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('water_ml_anon_2026-12-21'), 250);
  });
}
