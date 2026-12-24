import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/undo_queue.dart';
import '../lib/widgets/undo_bar.dart';
import 'worst_case_layout.dart';

/// Every semantics label in the compiled tree — what TalkBack / VoiceOver
/// can actually reach, as opposed to what is merely painted.
List<String> _semanticLabels(WidgetTester tester) {
  final labels = <String>[];
  void walk(SemanticsNode n) {
    if (n.label.isNotEmpty) labels.add(n.label);
    n.visitChildren((c) {
      walk(c);
      return true;
    });
  }

  walk(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
  return labels;
}

Widget _host({required void Function(BuildContext) onDelete}) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  home: Scaffold(
    appBar: AppBar(title: const Text('LIST')),
    body: Center(
      child: Builder(
        builder: (context) => TextButton(
          onPressed: () => onDelete(context),
          child: const Text('DELETE'),
        ),
      ),
    ),
  ),
);

/// An armed window owns a real `Timer`, and a test that ends while it is
/// pending fails on `!timersPending`. Draining past the window is also the
/// only honest way to assert the commit landed.
Future<void> _drain(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 9));

/// A screen that defers a delete from its own `State.context`, which sits
/// above the Scaffold it builds, as the route detail, race detail, profile,
/// message thread and nutrition screens do (issue #1374 IK-4).
class _PushedScreen extends StatefulWidget {
  const _PushedScreen();

  @override
  State<_PushedScreen> createState() => _PushedScreenState();
}

class _PushedScreenState extends State<_PushedScreen> {
  void _delete() => deferDestructive(
    context,
    DeferredDestruction(
      message: 'Review removed',
      commit: () async {},
      restore: () {},
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(key: const Key('pushed-app-bar'), title: const Text('RACE')),
    body: Center(
      child: TextButton(onPressed: _delete, child: const Text('DELETE')),
    ),
  );
}

void _withStatusBar(WidgetTester tester) {
  tester.view.padding = const FakeViewPadding(top: 24);
  tester.view.viewPadding = const FakeViewPadding(top: 24);
  addTearDown(tester.view.reset);
}

double _pillTop(WidgetTester tester) => tester
    .getTopLeft(find
        .ancestor(of: find.text('Undo'), matching: find.byType(Material))
        .first)
    .dy;

void main() {
  tearDown(debugResetUndo);

  testWidgets('the pill appears and the mutation is held', (tester) async {
    var committed = 0;
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Porridge removed',
            commit: () async => committed++,
            restore: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    expect(find.text('Porridge removed'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(committed, 0, reason: 'nothing is destroyed while undo is on offer');

    await _drain(tester);
    expect(committed, 1);
    expect(find.text('Porridge removed'), findsNothing);
  });

  testWidgets('tapping Undo cancels the mutation and restores', (tester) async {
    var committed = 0;
    var restored = 0;
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Porridge removed',
            commit: () async => committed++,
            restore: () => restored++,
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(committed, 0);
    expect(restored, 1);
    expect(find.text('Porridge removed'), findsNothing);
    expect(find.text('Restored'), findsOneWidget);
    await _drain(tester);
    expect(committed, 0, reason: 'the cancelled timer must not fire later');
  });

  testWidgets('undoing an add says what it did, not "Restored"',
      (tester) async {
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Porridge added',
            undoneMessage: 'Porridge removed',
            commit: () async {},
            restore: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await tester.tap(find.text('Undo'));
    await tester.pump();
    expect(find.text('Porridge removed'), findsOneWidget);
    expect(find.text('Restored'), findsNothing);
    await _drain(tester);
  });

  testWidgets('the dismiss button commits immediately', (tester) async {
    var committed = 0;
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Porridge removed',
            commit: () async => committed++,
            restore: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(committed, 1);
    expect(find.text('Porridge removed'), findsNothing);
  });

  testWidgets('a failed commit restores and reports', (tester) async {
    var restored = 0;
    Object? reported;
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Porridge removed',
            commit: () async => throw StateError('23503'),
            restore: () => restored++,
            onCommitError: (e) => reported = e,
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await _drain(tester);
    expect(restored, 1);
    expect(reported, isA<StateError>());
  });

  testWidgets('the offer survives a route pop and the commit still lands', (tester) async {
    var committed = 0;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (outer) => TextButton(
                onPressed: () => Navigator.push(
                  outer,
                  MaterialPageRoute(
                    builder: (inner) => Scaffold(
                      body: Center(
                        child: TextButton(
                          onPressed: () => deferDestructive(
                            inner,
                            DeferredDestruction(
                              message: 'Porridge removed',
                              commit: () async => committed++,
                              restore: () {},
                            ),
                          ),
                          child: const Text('DELETE'),
                        ),
                      ),
                    ),
                  ),
                ),
                child: const Text('GO'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('GO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    nav.currentState!.pop();
    // Not pumpAndSettle: its argument is the per-frame increment, so it would
    // run the countdown animation to completion and commit before we look.
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.text('Porridge removed'),
      findsOneWidget,
      reason: 'a pop must not discard the offer',
    );
    await _drain(tester);
    expect(committed, 1, reason: 'the row lands, it does not vanish');
  });

  // ---------------------------------------------------------------------------
  // Accessibility: the reason the host is a root Overlay entry and not a
  // SnackBar. A modal route's barrier carries BlockSemantics, which drops the
  // whole route beneath it — including that route's Scaffold, where a SnackBar
  // lives. Both halves are pinned so a later round cannot "simplify" the host
  // back into the dead end.
  // ---------------------------------------------------------------------------

  testWidgets('the pill stays in the semantics tree under a dialog barrier', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(
        onDelete: (context) {
          showDialog<void>(
            context: context,
            builder: (_) => const AlertDialog(content: Text('DIALOGCONTENT')),
          );
          deferDestructive(
            context,
            DeferredDestruction(
              message: 'Porridge removed',
              commit: () async {},
              restore: () {},
            ),
          );
        },
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final labels = _semanticLabels(tester);
    expect(labels, contains('DIALOGCONTENT'));
    expect(
      labels.any((l) => l.contains('Porridge removed')),
      isTrue,
      reason:
          'a screen reader must be able to reach the only undo affordance '
          'while a modal is up (WCAG 2.1.1)',
    );
    expect(labels, contains('Undo'));
    handle.dispose();
    await _drain(tester);
  });

  testWidgets('the pill stays in the semantics tree under a bottom sheet', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      _host(
        onDelete: (context) {
          showModalBottomSheet<void>(
            context: context,
            builder: (_) => const Text('SHEETCONTENT'),
          );
          deferDestructive(
            context,
            DeferredDestruction(
              message: 'Observation removed',
              commit: () async {},
              restore: () {},
            ),
          );
        },
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final labels = _semanticLabels(tester);
    expect(labels, contains('SHEETCONTENT'));
    expect(labels.any((l) => l.contains('Observation removed')), isTrue);
    expect(labels, contains('Undo'));
    handle.dispose();
    await _drain(tester);
  });

  testWidgets(
    'a SnackBar under the same barrier is NOT in the semantics tree',
    (tester) async {
      final handle = tester.ensureSemantics();
      final messenger = GlobalKey<ScaffoldMessengerState>();
      late BuildContext screenContext;
      await tester.pumpWidget(
        MaterialApp(
          scaffoldMessengerKey: messenger,
          home: Scaffold(
            body: Builder(
              builder: (c) {
                screenContext = c;
                return const Text('SCREENCONTENT');
              },
            ),
          ),
        ),
      );
      showDialog<void>(
        context: screenContext,
        builder: (_) => const AlertDialog(content: Text('DIALOGCONTENT')),
      );
      await tester.pumpAndSettle();
      messenger.currentState!.showSnackBar(
        const SnackBar(
          content: Text('SNACKCONTENT'),
          duration: Duration(days: 1),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('SNACKCONTENT'),
        findsOneWidget,
        reason: 'it is painted — that is exactly what makes this trap subtle',
      );
      final labels = _semanticLabels(tester);
      expect(labels, contains('DIALOGCONTENT'));
      expect(labels, isNot(contains('SNACKCONTENT')));
      expect(
        labels,
        isNot(contains('SCREENCONTENT')),
        reason: 'the barrier drops the whole route below it, Scaffold and all',
      );

      messenger.currentState!.removeCurrentSnackBar();
      await tester.pumpAndSettle();
      handle.dispose();
    },
  );

  // ---------------------------------------------------------------------------
  // WCAG 2.2.1 — the pref can turn the limit off entirely
  // ---------------------------------------------------------------------------

  testWidgets(
    'undo_window_s = 0 arms no timer — the offer waits for the user',
    (tester) async {
      setUndoWindowS(0);
      var committed = 0;
      await tester.pumpWidget(
        _host(
          onDelete: (context) => deferDestructive(
            context,
            DeferredDestruction(
              message: 'Porridge removed',
              commit: () async => committed++,
              restore: () {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('DELETE'));
      await tester.pump();
      await tester.pump(const Duration(minutes: 10));
      expect(committed, 0);
      expect(find.text('Porridge removed'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump();
      expect(committed, 1);
    },
  );

  testWidgets('a corrupt undo_window_s falls back to 8 s, never to no-limit', (tester) async {
    setUndoWindowS('forever');
    var committed = 0;
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Porridge removed',
            commit: () async => committed++,
            restore: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await _drain(tester);
    expect(committed, 1);
  });

  testWidgets('a second destruction commits the first and takes the slot', (tester) async {
    final committed = <String>[];
    var deferred = 0;
    await tester.pumpWidget(
      _host(
        onDelete: (context) => deferDestructive(
          context,
          DeferredDestruction(
            message: 'Row ${deferred++} removed',
            commit: () async => committed.add('c'),
            restore: () {},
          ),
        ),
      ),
    );
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    expect(committed, hasLength(1));
    expect(find.text('Row 1 removed'), findsOneWidget);
    await _drain(tester);
  });

  group('the pill never covers the header (issue #1374 IK-4)', () {
    testWidgets('deferred from a pushed screen\'s own State context',
        (tester) async {
      _withStatusBar(tester);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const _PushedScreen()),
              ),
              child: const Text('OPEN'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('OPEN'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DELETE'));
      await tester.pump();

      final appBarBottom =
          tester.getBottomLeft(find.byKey(const Key('pushed-app-bar'))).dy;
      expect(_pillTop(tester), greaterThanOrEqualTo(appBarBottom),
          reason: 'the pill sat at status bar + 12, over the screen title');
      await _drain(tester);
    });

    testWidgets('deferred from a hub tab, which finds the hub\'s Scaffold',
        (tester) async {
      _withStatusBar(tester);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const Scaffold(body: _PushedScreen()),
      ));
      await tester.tap(find.text('DELETE'));
      await tester.pump();

      final appBarBottom =
          tester.getBottomLeft(find.byKey(const Key('pushed-app-bar'))).dy;
      expect(_pillTop(tester), greaterThanOrEqualTo(appBarBottom),
          reason: 'the hub\'s Scaffold has no AppBar, so the pill covered '
              'the tab\'s own title and add button');
      await _drain(tester);
    });
  });

  group('a second way out', () {
    late int committed;
    late int restored;
    late bool chosen;
    late Completer<bool> answer;

    Future<void> offer(WidgetTester tester) async {
      committed = 0;
      restored = 0;
      chosen = false;
      answer = Completer<bool>();
      await tester.pumpWidget(
        _host(
          onDelete: (context) => deferDestructive(
            context,
            DeferredDestruction(
              message: 'Porridge removed',
              commit: () async => committed++,
              restore: () => restored++,
            ),
            alternative: UndoAlternative(
              label: 'Delete for good',
              confirm: (_) => answer.future,
              choose: () {
                expect(committed, 0, reason: 'the commit reads the choice');
                chosen = true;
              },
            ),
          ),
        ),
      );
      await tester.tap(find.text('DELETE'));
      await tester.pump();
    }

    testWidgets('waits for its answer, then commits at once', (tester) async {
      await offer(tester);
      await tester.tap(find.text('Delete for good'));
      await tester.pump();
      expect(find.text('Undo'), findsNothing,
          reason: 'the dialog has the screen to itself');
      await _drain(tester);
      expect(committed, 0, reason: 'the window does not run out under it');

      answer.complete(true);
      await tester.pump();
      expect(chosen, isTrue);
      expect(committed, 1);
      expect(find.text('Porridge removed'), findsNothing);
    });

    testWidgets('backing out leaves the undo offer as it was', (tester) async {
      await offer(tester);
      await tester.tap(find.text('Delete for good'));
      await tester.pump();
      answer.complete(false);
      await tester.pump();
      expect(chosen, isFalse);
      expect(committed, 0);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(restored, 1);
      await _drain(tester);
      expect(committed, 0);
    });

    testWidgets('returning to the app does not restart the window under it',
        (tester) async {
      await offer(tester);
      await tester.tap(find.text('Delete for good'));
      await tester.pump();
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
      await _drain(tester);
      expect(committed, 0);
      answer.complete(true);
      await tester.pump();
      expect(chosen, isTrue);
      expect(committed, 1);
    });

    testWidgets('the next delete does not inherit it', (tester) async {
      await offer(tester);
      await tester.pumpWidget(
        _host(
          onDelete: (context) => deferDestructive(
            context,
            DeferredDestruction(
              message: 'Water removed',
              commit: () async {},
              restore: () {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('DELETE'));
      await tester.pump();
      expect(find.text('Water removed'), findsOneWidget);
      expect(find.text('Delete for good'), findsNothing);
      await _drain(tester);
    });
  });

  worstCaseTestWidgets('the pill with a second way out',
      (tester, locale) async {
    final l10n = lookupAppLocalizations(locale);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => deferDestructive(
            context,
            DeferredDestruction(
              message: l10n.nutritionEntryRemoved('Porridge with banana'),
              commit: () async {},
              restore: () {},
            ),
            alternative: UndoAlternative(
              label: l10n.recentlyDeletedForGood,
              confirm: (_) async => false,
              choose: () {},
            ),
          ),
          child: const Text('DELETE'),
        ),
      ),
    ));
    await tester.tap(find.text('DELETE'));
    await tester.pump();
    expect(find.text(l10n.undoAction).hitTestable(), findsOneWidget);
    expect(find.text(l10n.recentlyDeletedForGood).hitTestable(), findsOneWidget);
    await _drain(tester);
  });
}
