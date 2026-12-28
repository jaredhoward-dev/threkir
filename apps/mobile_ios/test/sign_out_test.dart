import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../lib/sign_out.dart';
import '../lib/undo_queue.dart';
import '../lib/widgets/undo_bar.dart';

/// Mirror of web `stores/sign_out.test.ts`'s settle cases: a delete still
/// inside its undo window commits before the session ends, and settling
/// never holds the sign-out hostage.
void main() {
  tearDown(debugResetUndo);
  tearDown(liveShareEnders.clear);

  test('the cap is five seconds, matching web', () {
    expect(kSignOutSettleTimeout, const Duration(seconds: 5));
  });

  test('a pending delete commits before the session ends', () async {
    final order = <String>[];
    await signOutAfterSettling(
      settlePending: () async => order.add('settle'),
      signOut: () async => order.add('signOut'),
    );
    expect(order, ['settle', 'signOut']);
  });

  test('the real undo queue is settled: its held commit runs first',
      () async {
    setUndoWindowS(0);
    final order = <String>[];
    var restored = 0;
    undoQueue.defer(DeferredDestruction(
      message: 'Removed',
      commit: () async => order.add('commit'),
      restore: () => restored++,
    ));
    await signOutAfterSettling(
      settlePending: undoQueue.flush,
      signOut: () async => order.add('signOut'),
    );
    expect(order, ['commit', 'signOut']);
    expect(restored, 0);
    expect(undoQueue.hasPending(), isFalse);
  });

  test('a live share is ended while the session still works', () async {
    final order = <String>[];
    liveShareEnders.add(() async => order.add('share'));
    await signOutAfterSettling(
      settlePending: () async {},
      signOut: () async => order.add('signOut'),
    );
    expect(order, ['share', 'signOut']);
  });

  test('a live share that cannot be ended does not stop the sign-out',
      () async {
    var signedOut = false;
    liveShareEnders.add(() => throw StateError('offline'));
    await signOutAfterSettling(
      settlePending: () async {},
      signOut: () async => signedOut = true,
    );
    expect(signedOut, isTrue);
  });

  testWidgets('a stalled live share holds the sign-out for at most three '
      'seconds', (tester) async {
    expect(kSignOutShareTimeout, const Duration(seconds: 3));
    final stalled = Completer<void>();
    var signedOut = false;
    liveShareEnders.addAll([() => stalled.future, () => Completer<void>().future]);
    unawaited(signOutAfterSettling(
      settlePending: () async {},
      signOut: () async => signedOut = true,
    ));
    await tester.pump(kSignOutShareTimeout - const Duration(milliseconds: 1));
    expect(signedOut, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(signedOut, isTrue);
    stalled.complete();
    await tester.pump(kSignOutShareTimeout);
  });

  test('a settle that throws is logged and the sign-out still runs',
      () async {
    var signedOut = false;
    await signOutAfterSettling(
      settlePending: () async => throw StateError('offline'),
      signOut: () async => signedOut = true,
    );
    expect(signedOut, isTrue);
  });

  testWidgets('a stalled settle holds the sign-out for at most the cap',
      (tester) async {
    final stalled = Completer<void>();
    var signedOut = false;
    unawaited(signOutAfterSettling(
      settlePending: () => stalled.future,
      signOut: () async => signedOut = true,
    ));
    await tester.pump(kSignOutSettleTimeout - const Duration(milliseconds: 1));
    expect(signedOut, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(signedOut, isTrue);
  });

  // Reason: the undo queue's flush returned at once when its window timer had
  // already started the commit, so Sign out went ahead while the delete was
  // on the wire and its failure reached nobody.
  testWidgets('sign-out waits for a commit already in flight, and its failure '
      'reports before the session ends', (tester) async {
    setUndoWindowS(8);
    final order = <String>[];
    final commit = Completer<void>();
    undoQueue.defer(DeferredDestruction(
      message: 'Removed',
      commit: () => commit.future,
      restore: () => order.add('restore'),
      onCommitError: (_) => order.add('report'),
    ));
    await tester.pump(const Duration(seconds: 8));
    expect(undoQueue.hasPending(), isFalse,
        reason: 'the window closed and the commit is on the wire');
    final done = signOutAfterSettling(
      settlePending: undoQueue.flush,
      signOut: () async => order.add('signOut'),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(order, isEmpty, reason: 'sign-out is held by the in-flight commit');
    commit.completeError(StateError('500'));
    await tester.pump();
    await done;
    expect(order, ['restore', 'report', 'signOut']);
  });

  testWidgets('a commit in flight slower than the cap stops holding the '
      'sign-out at 5 s', (tester) async {
    setUndoWindowS(8);
    undoQueue.defer(DeferredDestruction(
      message: 'Removed',
      commit: () => Completer<void>().future,
      restore: () {},
    ));
    await tester.pump(const Duration(seconds: 8));
    var signedOut = false;
    unawaited(signOutAfterSettling(
      settlePending: undoQueue.flush,
      signOut: () async => signedOut = true,
    ));
    await tester.pump(kSignOutSettleTimeout - const Duration(milliseconds: 1));
    expect(signedOut, isFalse);
    await tester.pump(const Duration(milliseconds: 1));
    expect(signedOut, isTrue);
  });

  test('the sign-out itself failing still reaches the caller', () async {
    await expectLater(
      signOutAfterSettling(
        settlePending: () async {},
        signOut: () async => throw StateError('refused'),
      ),
      throwsStateError,
    );
  });

  // Reason: Settings → Sign out and delete-account ended the session with a
  // delete still held, so its timer fired later with no session or as the
  // next account. Every path that ends the session settles first.
  test('every sign-out in lib/ settles the undo queue first', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.endsWith('sign_out.dart')) continue;
      // Runs only once the server has deleted the account, too late to
      // settle; the test below holds its one caller to doing it first.
      if (f.path.endsWith('account_erasure.dart')) continue;
      final src = f.readAsStringSync();
      if (!RegExp(r'\.signOut\b').hasMatch(src)) continue;
      if (!src.contains('undoQueue.flush')) offenders.add(f.path);
    }
    expect(offenders, isEmpty);
  });

  test('deleting an account settles the undo queue before the server call', () {
    final callers = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.readAsStringSync().contains('.eraseConfirmed('))
          f,
    ];
    expect(callers.map((f) => f.uri.pathSegments.last),
        ['settings_account_screen.dart']);
    final src = callers.single.readAsStringSync();
    final settle = src.indexOf('settleBeforeSessionEnds(undoQueue.flush)');
    final delete = src.indexOf('.deleteAccount();');
    expect(settle, isNonNegative);
    expect(delete, greaterThan(settle));
  });
}
