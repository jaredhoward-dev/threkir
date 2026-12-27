import 'dart:io';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus_platform_interface/wakelock_plus_platform_interface.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/screens/session_detail_screen.dart';

/// The real channel throws under flutter_test once a test runs real async work.
class _NoOpWakelock extends WakelockPlusPlatformInterface {
  bool _on = false;

  @override
  bool get isMock => true;

  @override
  Future<void> toggle({required bool enable}) async {
    _on = enable;
  }

  @override
  Future<bool> get enabled async => _on;
}

/// One hold of 4 s, twice each side, every left before every right, with 5 s
/// between the two on a side, on a plan that waits between movements.
class _RepeatingFakeApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<({
    SessionPlanRow plan,
    List<SessionPlanBlockRow> blocks,
    List<SessionPlanItemRow> items,
    bool isOfficial,
  })?> fetchSessionPlan(String id) async => (
        plan: SessionPlanRow(
          id: id,
          authorId: 'me',
          title: 'Core',
          isPublic: false,
          waitBetweenSteps: true,
          fromClubTemplate: false,
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
        blocks: const <SessionPlanBlockRow>[],
        items: [
          SessionPlanItemRow(
            id: 'i0',
            planId: id,
            position: 0,
            movementName: 'Side plank',
            kind: 'hold',
            durationS: 4,
            perSide: true,
            repeats: 2,
            restS: 5,
            sideOrder: 'halfway',
          ),
        ],
        isOfficial: false,
      );
}

void main() {
  setUpAll(() => WakelockPlusPlatformInterface.instance = _NoOpWakelock());

  testWidgets('a repeating movement counts its repeats, rests and switch',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory.systemTemp.createTempSync('session_repeats');
    addTearDown(() => dir.deleteSync(recursive: true));
    final gym = LocalGymStore();
    await tester.runAsync(() => gym.init(overrideDirectory: dir));
    var now = 1000000;
    final realClock = sessionRunnerClock;
    sessionRunnerClock = () => now;
    addTearDown(() => sessionRunnerClock = realClock);
    Future<void> seconds(int n) async {
      now += n * 1000;
      await tester.pump(const Duration(milliseconds: 300));
    }

    String textOf(String key) =>
        tester.widget<Text>(find.byKey(Key(key))).data!;

    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SessionDetailScreen(
          api: _RepeatingFakeApi(), gymStore: gym, planId: 'p1'),
    ));
    await tester.pumpAndSettle();
    expect(find.text('2 times, resting 5 s in between'), findsOneWidget);
    expect(find.text('One side first, then the other'), findsOneWidget);
    final amount = tester.getRect(find.text('4 s each side'));
    expect(tester.getRect(find.text('Side plank')).top, lessThan(amount.bottom));
    expect(
        tester.getRect(find.text('2 times, resting 5 s in between')).top,
        greaterThanOrEqualTo(amount.bottom),
        reason: 'the repeats line is under the amount, not squeezed beside it');
    await tester.tap(find.text('Start session'));
    await tester.pumpAndSettle();

    final start = find.byKey(const Key('session-start-step'));
    expect(textOf('session-repeat-count'), 'Repeat 1 of 2');
    expect(find.text('Movement 1 of 1'), findsOneWidget);
    await tester.tap(start);
    await tester.pump();
    await seconds(3);
    expect(textOf('session-remaining'), '4');

    await seconds(4);
    expect(textOf('session-step-name'), 'Rest');
    expect(find.text('Then Side plank'), findsOneWidget);
    expect(textOf('session-repeat-count'), 'Then Repeat 2 of 2');
    expect(textOf('session-remaining'), '5');

    await seconds(5);
    expect(textOf('session-step-name'), 'Side plank');
    expect(textOf('session-repeat-count'), 'Repeat 2 of 2');
    expect(find.text('Left side'), findsOneWidget);
    expect(start, findsNothing);

    await seconds(4);
    expect(find.text('Switch sides'), findsOneWidget);
    expect(textOf('session-lead-in-count'), '3');
    expect(find.text('Right side'), findsOneWidget);
    expect(textOf('session-repeat-count'), 'Repeat 1 of 2');

    await seconds(3 + 4);
    expect(textOf('session-step-name'), 'Rest');
    await seconds(5 + 4);
    await tester.pumpAndSettle();
    expect(find.text('Session complete'), findsOneWidget);
    expect(find.text('16 / 16 s'), findsOneWidget);

    await tester.tap(find.text('Side plank'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Repeat 2 of 2 · Right side'), findsOneWidget);
  });
}
