// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/server_refresh.dart';

void main() {
  late DateTime now;
  late int told;
  late Map<String, int> reads;
  late Map<String, Future<bool> Function()> answers;
  late ValueNotifier<bool> busy;
  late bool signedIn;

  ServerRefresh make() => ServerRefresh(
    reads: {
      for (final name in ['settings', 'runs'])
        name: () {
          reads[name] = (reads[name] ?? 0) + 1;
          return answers[name]!();
        },
    },
    onServerReached: () => told++,
    signedIn: () => signedIn,
    busy: busy,
    readTimeout: const Duration(milliseconds: 50),
    now: () => now,
  );

  setUp(() {
    now = DateTime(2026, 12, 20, 9);
    told = 0;
    reads = {};
    answers = {'settings': () async => true, 'runs': () async => true};
    busy = ValueNotifier(false);
    signedIn = true;
  });

  test('reads everything and tells the plan readers once', () async {
    await make().refresh();
    expect(reads, {'settings': 1, 'runs': 1});
    expect(told, 1);
  });

  test('a read that throws or hangs never stops the others', () async {
    answers['settings'] = () => Completer<bool>().future;
    await make().refresh();
    expect(told, 1);
    answers['settings'] = () => throw StateError('x');
    answers['runs'] = () async => throw Exception('offline');
    final r = make();
    await r.refresh();
    expect(told, 1, reason: 'nobody answered, so nothing is worth re-reading');
  });

  test('coming back often reads once a minute, a pull always reads', () async {
    final r = make();
    await r.refresh();
    now = now.add(const Duration(seconds: 59));
    await r.refresh();
    expect(reads['runs'], 1);
    await r.refresh(force: true);
    expect(reads['runs'], 2);
    now = now.add(const Duration(seconds: 61));
    await r.refresh();
    expect(reads['runs'], 3);
  });

  test('an unanswered refresh is tried again at the next resume', () async {
    answers = {'settings': () async => false, 'runs': () async => false};
    final r = make();
    await r.refresh();
    await r.refresh();
    expect(reads['runs'], 2);
    expect(told, 0);
  });

  test('a clock set back does not hold refreshes off', () async {
    final r = make();
    await r.refresh();
    now = now.subtract(const Duration(hours: 5));
    await r.refresh();
    expect(reads['runs'], 2);
  });

  test('two triggers at once share one refresh', () async {
    final r = make();
    await Future.wait([r.refresh(), r.refresh(force: true)]);
    expect(reads['runs'], 1);
  });

  test('only the named reads run', () async {
    await make().refresh(force: true, only: {'runs'});
    expect(reads, {'runs': 1});
  });

  test('a limited refresh neither holds off nor stands in for a whole one',
      () async {
    final gate = Completer<bool>();
    answers['runs'] = () => gate.future;
    final r = make();
    final launch = r.refresh(force: true, only: {'runs'});
    answers['runs'] = () async => true;
    await r.refresh();
    expect(reads['settings'], 1, reason: 'a resume during it reads settings');
    gate.complete(true);
    await launch;
    await r.refresh(force: true);
    expect(reads['settings'], 2);
    final r2 = make();
    await r2.refresh(only: {'runs'});
    await r2.refresh();
    expect(reads['settings'], 3,
        reason: 'a limited refresh does not count as the last whole one');
  });

  testWidgets('a run started while a read was out: nobody is told, and the '
      'refresh is made again when it ends', (tester) async {
    final gate = Completer<bool>();
    answers['runs'] = () => gate.future;
    answers['settings'] = () => gate.future;
    final r = make()..start();
    addTearDown(r.dispose);
    final first = r.refresh();
    busy.value = true;
    gate.complete(true);
    await first;
    expect(told, 0);
    answers = {'settings': () async => true, 'runs': () async => true};
    busy.value = false;
    await tester.pump();
    await tester.pump();
    expect(told, 1);
  });

  test('signed out reads nothing', () async {
    signedIn = false;
    await make().refresh(force: true);
    expect(reads, isEmpty);
  });

  testWidgets('a resume refreshes; one during a run waits for its end', (
    tester,
  ) async {
    final r = make()..start();
    addTearDown(r.dispose);
    void cycle() {
      for (final s in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    busy.value = true;
    cycle();
    await tester.pump();
    expect(reads, isEmpty);
    busy.value = false;
    await tester.pump();
    expect(reads['runs'], 1);
    expect(told, 1);

    now = now.add(const Duration(minutes: 5));
    cycle();
    await tester.pump(const Duration(milliseconds: 100));
    expect(reads['runs'], 2);
  });

  test('a change made from this phone reads again at once', () async {
    final refresh = make();
    await refresh.refresh();
    registerActiveServerRefresh(refresh);
    addTearDown(() => registerActiveServerRefresh(null));
    await refreshAfterServerChange();
    expect(reads, {'settings': 2, 'runs': 2});
    expect(told, 2);
  });

  test('with no refresh registered it does nothing', () async {
    registerActiveServerRefresh(null);
    await refreshAfterServerChange();
    expect(reads, isEmpty);
  });

  test('a change made during a refresh reads again once it ends', () async {
    final gate = Completer<bool>();
    answers['runs'] = () => gate.future;
    final refresh = make();
    final first = refresh.refresh();
    registerActiveServerRefresh(refresh);
    addTearDown(() => registerActiveServerRefresh(null));
    final again = refreshAfterServerChange();
    final twice = refreshAfterServerChange();
    expect(reads, {'settings': 1, 'runs': 1});
    answers['runs'] = () async => true;
    gate.complete(true);
    await first;
    await again;
    await twice;
    expect(reads, {'settings': 2, 'runs': 2},
        reason: 'one more whole read after the one in flight, however many asked');
    expect(told, 2);
  });

  test('a forced re-run still waits out a run being recorded', () async {
    final gate = Completer<bool>();
    answers['runs'] = () => gate.future;
    final refresh = make();
    final first = refresh.refresh();
    final again = refresh.refresh(force: true, afterChange: true);
    busy.value = true;
    answers['runs'] = () async => true;
    gate.complete(true);
    await first;
    await again;
    expect(reads, {'settings': 1, 'runs': 1});
    busy.value = false;
    await refresh.refresh();
    expect(reads['runs'], 2, reason: 'the run ended and nothing was answered');
  });
}
