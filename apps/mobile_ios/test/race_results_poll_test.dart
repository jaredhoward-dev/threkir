import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/race_results_poll.dart';

class _NoJitter implements Random {
  @override
  double nextDouble() => 0;
  @override
  bool nextBool() => false;
  @override
  int nextInt(int max) => 0;
}

void main() {
  late int asks;
  late int told;
  late bool answers;
  Completer<void>? hold;
  late RaceResultsPoll poll;

  void start(WidgetTester tester) {
    RaceResultsPoll.clock = tester.binding.clock.now;
    addTearDown(() => RaceResultsPoll.clock = DateTime.now);
    asks = told = 0;
    answers = true;
    hold = null;
    poll = RaceResultsPoll(
      ask: () async {
        asks++;
        await hold?.future;
        return answers;
      },
      onNote: () => told++,
      random: _NoJitter(),
    );
  }

  testWidgets('it asks every two minutes, one question at a time',
      (tester) async {
    start(tester);
    poll.follow('a', finished: true);
    await tester.pump(const Duration(seconds: 119));
    expect(asks, 0);
    hold = Completer();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(minutes: 10));
    expect(asks, 1);
    hold!.complete();
    await tester.pump();
    await tester.pump(kRaceResultsPoll);
    expect(asks, 2);
    poll.follow(null, finished: false);
    await tester.pump(const Duration(hours: 1));
    expect(asks, 2);
    poll.dispose();
  });

  testWidgets('a failure is told, waited out for longer, and taken back',
      (tester) async {
    start(tester);
    poll.follow('a', finished: true);
    answers = false;
    await tester.pump(kRaceResultsPoll);
    expect(poll.note, RaceResultsNote.failed);
    expect(told, 1);
    await tester.pump(const Duration(seconds: 239));
    expect(asks, 1);
    answers = true;
    await tester.pump(const Duration(seconds: 1));
    expect(asks, 2);
    expect(poll.note, isNull);
    expect(told, 2);
    poll.dispose();
  });

  testWidgets('a finished race is read for two hours, then says it stopped',
      (tester) async {
    start(tester);
    poll.follow('a', finished: true);
    for (var i = 0; i < 90; i++) {
      await tester.pump(kRaceResultsPoll);
      poll.follow('a', finished: true);
    }
    expect(asks, 60);
    expect(poll.note, RaceResultsNote.ended);
    expect(told, 1);
    poll.restart();
    expect(poll.note, isNull);
    await tester.pump(kRaceResultsPoll);
    expect(asks, 61);
    poll.dispose();
  });

  testWidgets('a running race is read for as long as it runs', (tester) async {
    start(tester);
    poll.follow('a', finished: false);
    for (var i = 0; i < 90; i++) {
      await tester.pump(kRaceResultsPoll);
    }
    expect(asks, 90);
    expect(poll.note, isNull);
    poll.dispose();
  });

  testWidgets('nothing is asked in the background, and it catches up in front',
      (tester) async {
    start(tester);
    poll.follow('a', finished: true);
    void go(AppLifecycleState s) =>
        tester.binding.handleAppLifecycleStateChanged(s);
    addTearDown(() => go(AppLifecycleState.resumed));
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.paused);
    await tester.pump(const Duration(hours: 3));
    expect(asks, 0);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.resumed);
    await tester.pump(const Duration(milliseconds: 1));
    expect(asks, 1);
    expect(poll.note, RaceResultsNote.ended);
    poll.dispose();
  });

  testWidgets('a last check that fails is said with the end of the checks',
      (tester) async {
    start(tester);
    poll.follow('a', finished: true);
    for (var i = 0; i < 59; i++) {
      await tester.pump(kRaceResultsPoll);
    }
    answers = false;
    await tester.pump(kRaceResultsPoll);
    expect(asks, 60);
    expect(poll.note, RaceResultsNote.endedFailed);
    expect(told, 1);
    poll.readElsewhere();
    expect(poll.note, RaceResultsNote.ended);
    poll.dispose();
  });

  testWidgets('nothing is asked while covered, and one read catches up',
      (tester) async {
    start(tester);
    poll.follow('a', finished: false);
    poll.covered = true;
    await tester.pump(const Duration(minutes: 30));
    expect(asks, 0);
    poll.covered = false;
    await tester.pump(const Duration(milliseconds: 1));
    expect(asks, 1);
    await tester.pump(const Duration(seconds: 119));
    expect(asks, 1);

    // Covered and back before a read fell due: the schedule stands.
    poll.covered = true;
    await tester.pump(const Duration(milliseconds: 1));
    poll.covered = false;
    await tester.pump(const Duration(milliseconds: 1));
    expect(asks, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(asks, 2);
    poll.dispose();
  });

  testWidgets('a race that has not begun is asked for only around its start',
      (tester) async {
    start(tester);
    final now = tester.binding.clock.now();
    final window = (
      from: now.add(const Duration(hours: 1)),
      until: now.add(const Duration(hours: 5)),
    );
    void follow() =>
        poll.follow('a', finished: false, startWindow: window);
    follow();
    await tester.pump(const Duration(minutes: 59));
    expect(asks, 0);
    await tester.pump(const Duration(minutes: 1));
    expect(asks, 1);
    await tester.pump(kRaceRowPoll);
    follow();
    expect(asks, 2);

    answers = false;
    await tester.pump(kRaceRowPoll);
    expect(asks, 3);
    expect(poll.note, isNull);
    await tester.pump(kRaceRowPoll);
    expect(asks, 3, reason: 'a failure is waited out for longer');
    answers = true;

    for (var i = 0; i < 1000; i++) {
      await tester.pump(kRaceRowPoll);
    }
    final atEnd = asks;
    await tester.pump(const Duration(hours: 5));
    expect(asks, atEnd);
    expect(atEnd, lessThan(485));
    expect(poll.note, isNull);
    expect(told, 0);
    poll.dispose();
  });
}
