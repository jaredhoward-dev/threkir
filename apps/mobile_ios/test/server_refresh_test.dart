// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/server_refresh.dart';

void main() {
  late DateTime now;
  late int told;
  late List<bool> forcedTells;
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
    onServerReached: ({required forced}) {
      told++;
      forcedTells.add(forced);
    },
    signedIn: () => signedIn,
    busy: busy,
    readTimeout: const Duration(milliseconds: 50),
    now: () => now,
  );

  setUp(() {
    now = DateTime(2026, 12, 20, 9);
    told = 0;
    forcedTells = [];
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
    await Future.wait([r.refresh(), r.refresh()]);
    expect(reads['runs'], 1);
  });

  test('one asked for while another is out reads again after it, once', () async {
    final gate = Completer<bool>();
    answers['runs'] = () => gate.future;
    answers['settings'] = () => gate.future;
    final r = make();
    final first = r.refresh();
    final afterUndo = r.refresh(force: true);
    final afterStart = r.refresh(force: true);
    expect(reads['runs'], 1);
    answers = {'settings': () async => true, 'runs': () async => true};
    gate.complete(true);
    await Future.wait([first, afterUndo, afterStart]);
    expect(reads['runs'], 2);
    expect(forcedTells, [false, true]);
    await pumpEventQueue();
    expect(reads['runs'], 2, reason: 'the second read asks for no third');
  });

  testWidgets('one asked for while another is out waits for a run started '
      'since', (tester) async {
    final gate = Completer<bool>();
    answers['runs'] = () => gate.future;
    answers['settings'] = () => gate.future;
    final r = make()..start();
    addTearDown(r.dispose);
    unawaited(r.refresh());
    final forced = r.refresh(force: true);
    busy.value = true;
    answers = {'settings': () async => true, 'runs': () async => true};
    gate.complete(true);
    await forced;
    expect(reads['runs'], 1);
    expect(told, 0);
    busy.value = false;
    await tester.pump();
    await tester.pump();
    expect(reads['runs'], 2);
    expect(told, 1);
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

  group('whether a named read was answered', () {
    test('one whole refresh, and its answer for that read', () async {
      final refresh = make();
      expect(await refresh.refreshAnswering('settings'), isTrue);
      await refresh.refresh();
      expect(reads, {'settings': 1, 'runs': 1});
      expect(told, 1);
      expect(forcedTells, [true]);
    });

    test('unanswered is false, whatever the other reads did', () async {
      answers['settings'] = () async => false;
      final refresh = make();
      expect(await refresh.refreshAnswering('settings'), isFalse);
      answers['settings'] = () => throw StateError('offline');
      expect(await refresh.refreshAnswering('settings'), isFalse);
      expect(reads, {'settings': 2, 'runs': 2});
      expect(told, 2, reason: 'the runs were answered');
    });

    test('it does not wait for the other reads', () async {
      final runs = Completer<bool>();
      answers['runs'] = () => runs.future;
      final refresh = make();
      expect(await refresh.refreshAnswering('settings'), isTrue);
      runs.complete(true);
      await refresh.refresh();
      expect(reads, {'settings': 1, 'runs': 1});
    });

    test('asked while another is out, it is the read made after that one',
        () async {
      final first = Completer<bool>();
      answers['settings'] = () => first.future;
      final refresh = make();
      final resume = refresh.refresh();
      final asked = refresh.refreshAnswering('settings');
      answers['settings'] = () async => false;
      first.complete(true);
      await resume;
      expect(await asked, isFalse);
      expect(reads['settings'], 2);
    });

    test('nothing is read signed out or during a run, and that is false',
        () async {
      final refresh = make()..start();
      addTearDown(refresh.dispose);
      signedIn = false;
      expect(await refresh.refreshAnswering('settings'), isFalse);
      signedIn = true;
      busy.value = true;
      expect(await refresh.refreshAnswering('settings'), isFalse);
      expect(reads, isEmpty);
      busy.value = false;
      await Future<void>.delayed(Duration.zero);
      expect(reads['settings'], 1, reason: 'owed once the run ends');
    });

    test('a name nothing reads by is null, and reads nothing', () async {
      final refresh = make();
      expect(await refresh.refreshAnswering('plans'), isNull);
      expect(reads, isEmpty);
      registerActiveServerRefresh(refresh);
      addTearDown(() => registerActiveServerRefresh(null));
      expect(await refreshAnsweringAfterServerChange('plans'), isNull);
      expect(await refreshAnsweringAfterServerChange('settings'), isTrue);
      registerActiveServerRefresh(null);
      expect(await refreshAnsweringAfterServerChange('settings'), isNull);
    });
  });

  test('with no refresh registered it does nothing', () async {
    registerActiveServerRefresh(null);
    await refreshAfterServerChange();
    expect(reads, isEmpty);
  });
}
