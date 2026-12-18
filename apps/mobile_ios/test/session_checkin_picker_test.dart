import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/local_gym_store.dart';
import '../lib/widgets/session_checkin_picker.dart';

StoredGymWorkout _workout(String id, Map<String, dynamic> metadata) =>
    StoredGymWorkout(
      row: {
        'id': id,
        'started_at': DateTime.utc(2026, 1, 1).toIso8601String(),
        'is_public': false,
        'metadata': metadata,
      },
      sets: const [],
      syncState: GymSyncState.synced,
    );

void main() {
  group('lastSessionCheckinScore', () {
    test('takes the newest workout of this plan that carries a score', () {
      final workouts = [
        _workout('a', {
          'session_plan_id': 'other',
          'session_checkin': {'label': 'x', 'score': 9},
        }),
        _workout('b', {'session_plan_id': 'p1'}),
        _workout('c', {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'x', 'score': 4},
        }),
        _workout('d', {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'x', 'score': 2},
        }),
      ];
      expect(lastSessionCheckinScore(workouts, 'p1'), 4);
    });

    test('ignores a score outside 0-10 and answers null with none', () {
      final workouts = [
        _workout('a', {
          'session_plan_id': 'p1',
          'session_checkin': {'label': 'x', 'score': 11},
        }),
        _workout('b', {'session_plan_id': 'p1', 'session_checkin': 'bad'}),
      ];
      expect(lastSessionCheckinScore(workouts, 'p1'), isNull);
    });
  });

  test('sessionCheckinJson is the {label, score} wire shape', () {
    expect(sessionCheckinJson('How?', 3), {'label': 'How?', 'score': 3});
  });

  group('SessionCheckinPage', () {
    Future<List<SessionCheckinChoice?>> pumpPage(
      WidgetTester tester, {
      int? lastScore,
    }) async {
      final popped = <SessionCheckinChoice?>[];
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                popped.add(
                  await Navigator.of(context).push<SessionCheckinChoice>(
                    MaterialPageRoute(
                      builder: (_) => SessionCheckinPage(
                        label: 'How does your back feel?',
                        lastScore: lastScore,
                      ),
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return popped;
    }

    testWidgets('shows the label and eleven choices; Start waits for a pick', (
      tester,
    ) async {
      await pumpPage(tester);
      expect(find.text('How does your back feel?'), findsOneWidget);
      for (var i = 0; i <= 10; i++) {
        expect(find.byKey(Key('session-checkin-score-$i')), findsOneWidget);
      }
      expect(find.bySemanticsLabel('7 out of 10'), findsOneWidget);
      final start = tester.widget<FilledButton>(
        find.byKey(const Key('session-checkin-start')),
      );
      expect(start.onPressed, isNull);
      expect(find.byKey(const Key('session-checkin-last')), findsNothing);
    });

    testWidgets('picking 7 then Start pops the score', (tester) async {
      final popped = await pumpPage(tester);
      await tester.tap(find.byKey(const Key('session-checkin-score-7')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('session-checkin-start')));
      await tester.pumpAndSettle();
      expect(popped.single?.score, 7);
    });

    testWidgets('Skip pops a choice with no score', (tester) async {
      final popped = await pumpPage(tester);
      await tester.tap(find.byKey(const Key('session-checkin-skip')));
      await tester.pumpAndSettle();
      expect(popped.single, isNotNull);
      expect(popped.single!.score, isNull);
    });

    testWidgets('shows last time\'s score', (tester) async {
      await pumpPage(tester, lastScore: 3);
      expect(find.text('Last time: 3'), findsOneWidget);
    });
  });
}
