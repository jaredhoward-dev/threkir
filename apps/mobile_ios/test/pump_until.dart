import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/local_run_store.dart';

/// Pump frames until [condition] holds, giving the REAL event loop a slice
/// between them.
///
/// Widget tests run on a fake clock, so an async chain that only resolves on
/// the real event loop — a stream cancel, a file write, a platform-channel
/// reply — makes no progress under `pump` alone; `tester.runAsync` is what
/// turns that loop. [timeout] is a FAILURE bound, not the wait itself: when it
/// expires the test fails naming what never happened, so a regression is loud
/// instead of being slept through. A fixed delay in this position is the flake
/// this replaces — see docs/architecture/decisions.md § 715.
///
/// It moves real-zone and microtask work only. Work parked on a FAKE timer —
/// anything started outside `runAsync` that awaits a `Future.delayed` — needs
/// the clock advanced, which this deliberately never does: pumping a duration
/// here would also fire whatever unrelated timer the screen has armed.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  required String describe,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (!DateTime.now().isBefore(deadline)) {
      fail('timed out after ${timeout.inMilliseconds} ms waiting for '
          '$describe');
    }
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump();
  }
}

/// Pump until [store]'s in-progress recording path is quiet.
///
/// A `RunScreen` unmounted mid-recording checkpoints the run from `dispose`
/// (decisions § 2352), and that write starts on the fake zone, so only
/// pumping delivers its completion. A `tearDown` that awaits
/// `debugInProgressSettled` cannot pump, and waits on it forever instead of
/// failing. Call this after the unmount, while the tester can still pump.
Future<void> pumpUntilInProgressSettles(
  WidgetTester tester,
  LocalRunStore store,
) async {
  var settled = false;
  unawaited(store.debugInProgressSettled().whenComplete(() => settled = true));
  await pumpUntil(
    tester,
    () => settled,
    describe: 'the in-progress recording write to finish',
  );
}

final _storesToSettle = <LocalRunStore>[];

/// Have the running [recordingWidgetTest] wait on [store]'s in-progress
/// recording path once its body returns. Call it wherever the case builds a
/// store that writes into a directory the suite's `tearDown` deletes.
void settleInProgressAfterTest(LocalRunStore store) =>
    _storesToSettle.add(store);

/// A [testWidgets] that unmounts the tree, and waits for every store handed to
/// [settleInProgressAfterTest], before the suite's `tearDown` runs.
///
/// The framework unmounts only after the body returns, and a `RunScreen`
/// unmounted mid-run checkpoints the run from `dispose` (decisions § 2352)
/// through a `compute` isolate. That append runs on its own thread, so it lands
/// whenever it lands, and a `tearDown` cannot pump to see it finish: left to
/// the framework, a `deleteSync` of the store's directory races it and fails
/// with "Directory not empty" when the file appears mid-delete. So the unmount
/// happens here, inside the test, while the tester can still pump.
void recordingWidgetTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    _storesToSettle.clear();
    await body(tester);
    await tester.pumpWidget(const SizedBox());
    for (final store in List.of(_storesToSettle)) {
      await pumpUntilInProgressSettles(tester, store);
    }
    _storesToSettle.clear();
  });
}

/// Complete a Finish hold on a mounted `RunScreen`, then wait for the stop
/// path it starts.
///
/// `HoldToStopButton` only fires `onHoldComplete` after an 800 ms
/// `Ticker`-driven hold, and driving that Ticker to the threshold under the
/// fake test clock is unreliable — so this asserts the button is present and
/// hit-testable (a real user can reach it) and invokes its wired callback,
/// the exact action a completed hold performs. That routes through the real
/// `_stop()`.
///
/// `onHoldComplete` is declared `VoidCallback` but wired straight to the async
/// `_stop`, so invoking it dynamically hands back that future — the one exact
/// completion signal, rather than a proxy for it. Everything `_stop` does is
/// ordered behind it: the local save lands before the screen leaves its
/// recording state, and the cloud push and live wind-down after. Pass [until]
/// for the cases where `_stop` deliberately does NOT finish — it parks on the
/// post-live visibility dialog until that dialog is answered. The returned
/// predicate reports whether the stop path has finished, so those callers can
/// answer the dialog and then wait for the rest of it.
Future<bool Function()> holdFinish(
  WidgetTester tester, {
  bool Function()? until,
  String describe = "the Finish hold's stop path to finish",
}) async {
  final btnFinder = find
      .byWidgetPredicate((w) => w.runtimeType.toString() == 'HoldToStopButton');
  expect(btnFinder.hitTestable(), findsOneWidget,
      reason: 'a hit-testable Finish button must be present while recording');
  final hitButton = btnFinder.hitTestable().evaluate().single.widget;

  var stopped = false;
  Object? stopFailure;
  await tester.runAsync(() async {
    // ignore: avoid_dynamic_calls
    final stopping = (hitButton as dynamic).onHoldComplete() as Future<void>;
    unawaited(stopping.then<void>(
      (_) => stopped = true,
      onError: (Object e) {
        stopFailure = e;
        stopped = true;
      },
    ));
  });
  await pumpUntil(tester, until ?? () => stopped, describe: describe);
  if (stopFailure != null) fail('the Finish hold threw: $stopFailure');
  return () => stopped;
}

final _writesToSettle = <Future<void> Function()>[];

/// Have the running [storeWidgetTest] wait for [settled] (a store's
/// `debugWritesSettled`) once its body returns.
void settleWritesAfterTest(Future<void> Function() settled) =>
    _writesToSettle.add(settled);

/// A [testWidgets] that waits for every store handed to
/// [settleWritesAfterTest] before the case ends. A store answers from memory
/// while its files are still being written, so a case that ends on the answer
/// races its directory's delete on a busy machine (decisions § 1093).
void storeWidgetTest(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    _writesToSettle.clear();
    await body(tester);
    for (final writes in _writesToSettle) {
      var settled = false;
      unawaited(writes().whenComplete(() => settled = true));
      await pumpUntil(tester, () => settled, describe: 'the disk to settle');
    }
  });
}
