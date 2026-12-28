import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/change_reads.dart';

void main() {
  late int reads;
  Completer<void>? hold;
  late ChangeReads changes;

  void start({Duration gap = const Duration(seconds: 5)}) {
    reads = 0;
    hold = null;
    changes = ChangeReads(
      gap: gap,
      read: () async {
        reads++;
        await hold?.future;
      },
    );
  }

  testWidgets('a steady stream is read at once, then once in each gap',
      (tester) async {
    start();
    for (var i = 0; i < 100; i++) {
      changes.changed();
      await tester.pump(const Duration(milliseconds: 100));
      if (i == 4) expect(reads, 1);
    }
    // At 0.25 s, 5.5 s, and the last one when its gap is up.
    expect(reads, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(reads, 3);
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 3);
    changes.dispose();
  });

  testWidgets('a change that lands during a read is read after it',
      (tester) async {
    start(gap: Duration.zero);
    hold = Completer();
    changes.changed();
    await tester.pump(kChangeSettle);
    expect(changes.waiting, isFalse);
    changes.changed();
    await tester.pump(const Duration(seconds: 30));
    expect(reads, 1);
    expect(changes.waiting, isTrue);
    hold!.complete();
    await tester.pump();
    await tester.pump(kChangeSettle);
    expect(reads, 2);
    changes.dispose();
  });

  testWidgets('nothing is read while covered or in the background, and one '
      'read catches up', (tester) async {
    start();
    void go(AppLifecycleState s) =>
        tester.binding.handleAppLifecycleStateChanged(s);
    changes.changed();
    changes.covered = true;
    for (var i = 0; i < 10; i++) {
      changes.changed();
      await tester.pump(const Duration(seconds: 10));
    }
    expect(reads, 0);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.hidden);
    changes.covered = false;
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 0);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 1);
    changes.covered = true;
    changes.covered = false;
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 1, reason: 'nothing changed meanwhile');
    changes.dispose();
  });

  testWidgets('a change waiting when the page closes is not read',
      (tester) async {
    start();
    changes.changed();
    changes.dispose();
    changes.changed();
    await tester.pump(const Duration(minutes: 1));
    expect(reads, 0);
  });
}
