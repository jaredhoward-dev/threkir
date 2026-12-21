import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../lib/water_days.dart';

void main() {
  late Map<String, int> server;
  late List<String> calls;
  late Map<String, Completer<void>> gates;
  late bool readFails;
  late bool adjustFails;

  WaterDays make() => WaterDays(
        onChange: () {},
        read: (day) async {
          calls.add('read $day');
          await gates['read $day']?.future;
          if (readFails) throw StateError('offline');
          return server[day] ?? 0;
        },
        adjust: (day, delta) async {
          calls.add('adjust $day $delta');
          await gates['adjust $day']?.future;
          if (adjustFails) throw StateError('offline');
          return server[day] = (server[day] ?? 0) + delta;
        },
      );

  setUp(() {
    server = {'mon': 500, 'tue': 1000};
    calls = [];
    gates = {};
    readFails = adjustFails = false;
  });

  test('a late reply changes only the day it was sent for', () async {
    final w = make();
    await w.load('mon');
    await w.load('tue');
    final gate = gates['adjust mon'] = Completer<void>();
    final tap = w.change('mon', 250);
    expect(w.mlOf('mon'), 750);
    expect(w.mlOf('tue'), 1000);
    gate.complete();
    await tap;
    expect(w.mlOf('mon'), 750);
    expect(w.mlOf('tue'), 1000);
  });

  test('taps and reads of one day run in turn', () async {
    final w = make();
    await w.load('mon');
    calls.clear();
    final gate = gates['adjust mon'] = Completer<void>();
    final all = [w.change('mon', 250), w.change('mon', 250), w.load('mon')];
    expect(w.mlOf('mon'), 1000);
    await pumpEventQueue();
    expect(calls, ['adjust mon 250']);
    gate.complete();
    await Future.wait(all);
    expect(calls, ['adjust mon 250', 'adjust mon 250', 'read mon']);
    expect(w.mlOf('mon'), 1000);
  });

  test('a tap made during the first read is kept', () async {
    final w = make();
    final gate = gates['read mon'] = Completer<void>();
    final read = w.load('mon');
    final tap = w.change('mon', 250);
    expect(w.mlOf('mon'), isNull);
    gate.complete();
    await Future.wait([read, tap]);
    expect(w.mlOf('mon'), 750);
  });

  test('a refused tap is taken back and the others stay', () async {
    final w = make();
    await w.load('mon');
    adjustFails = true;
    await expectLater(w.change('mon', 250), throwsStateError);
    expect(w.mlOf('mon'), 500);
    adjustFails = false;
    await w.change('mon', -250);
    expect(w.mlOf('mon'), 250);
  });

  test('a failed read is unknown, never 0, and keeps a count known before',
      () async {
    final w = make();
    readFails = true;
    await expectLater(w.load('mon'), throwsStateError);
    expect(w.mlOf('mon'), isNull);
    expect(w.failedOf('mon'), isTrue);
    readFails = false;
    await w.load('mon');
    expect(w.failedOf('mon'), isFalse);
    readFails = true;
    await expectLater(w.load('mon'), throwsStateError);
    expect(w.mlOf('mon'), 500);
    expect(w.failedOf('mon'), isFalse);
  });
}
