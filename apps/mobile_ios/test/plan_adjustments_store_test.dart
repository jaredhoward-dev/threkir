import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../lib/plan_adjustment_view.dart';
import '../lib/plan_adjustments_store.dart';
import '../lib/plan_auto_adjust.dart';

/// The controller behind the plan screen's adjustment card: what it tells
/// the rest of the app when the screen has gone or the server was slow, and
/// where it takes Pro from.

const _result = AutoAdjustResult(
  trigger: AutoAdjustTrigger.missedSession,
  weekIndex: 1,
  occurrenceKey: 'missed_session:p:w1',
  changes: [
    AutoAdjustChange(
      workoutId: 'a',
      reason: AutoAdjustReason.moveKeySession,
      before: AutoAdjustWorkoutState(
          scheduledDate: '2026-03-12', kind: 'easy', targetDistanceM: 5000),
      after: AutoAdjustWorkoutState(
          scheduledDate: '2026-03-12', kind: 'tempo', targetDistanceM: 5000),
    ),
  ],
);

final _now = DateTime(2026, 3, 11, 9);

PlanAdjustmentRecord _row() => PlanAdjustmentRecord(
      id: 'adj-1',
      trigger: _result.trigger.wire,
      weekIndex: 1,
      occurrenceKey: _result.occurrenceKey,
      createdAt: _now,
      revertedAt: null,
      lines: planAdjustmentLinesFromResult(_result),
    );

class _Api implements PlanAdjustmentsApi {
  final rows = <PlanAdjustmentRecord>[];
  Completer<void>? applyGate;
  Completer<void>? revertGate;
  Object? applyError;
  Object? revertError;
  int applies = 0;

  @override
  Future<List<PlanAdjustmentRecord>> recent(
          String planId, DateTime? since) async =>
      List.of(rows);

  @override
  Future<PlanReturnState> returnState(String planId) async =>
      const PlanReturnState(spent: false, easedIds: {});

  @override
  Future<String?> apply(String planId, AutoAdjustResult result) async {
    applies++;
    await applyGate?.future;
    if (applyError != null) throw applyError!;
    rows.add(_row());
    return 'adj-1';
  }

  @override
  Future<int> revert(String adjustmentId) async {
    await revertGate?.future;
    if (revertError != null) throw revertError!;
    return 1;
  }
}

void main() {
  PlanAdjustmentsController controller(_Api api, void Function() onChanged,
          {List<Object>? failures}) =>
      PlanAdjustmentsController(
        api: api,
        loadPro: () async => true,
        onChanged: onChanged,
        onApplyFailed: (e) => failures?.add(e),
      );

  test('an apply that lands after the screen has gone still tells the app',
      () async {
    final api = _Api()..applyGate = Completer<void>();
    var changed = 0;
    final c = controller(api, () => changed++);
    final syncing =
        c.sync(planId: 'p', now: _now, propose: (_) => _result);
    await pumpEventQueue();
    expect(api.applies, 1);
    c.dispose();
    api.applyGate!.complete();
    await syncing;
    expect(changed, 1);
  });

  test('a revert that lands after the screen has gone still tells the app',
      () async {
    final api = _Api()
      ..rows.add(_row())
      ..revertGate = Completer<void>();
    var changed = 0;
    final c = controller(api, () => changed++);
    await c.sync(planId: 'p', now: _now, propose: null);
    expect(c.shown?.id, 'adj-1');
    final keeping = c.keepOriginalWeek();
    await pumpEventQueue();
    c.dispose();
    api.revertGate!.complete();
    expect((await keeping)?.outcome, PlanAdjustmentRevertOutcome.all);
    expect(changed, 1);
  });

  test('after Keep the original week an older adjustment is not the card',
      () async {
    final older = PlanAdjustmentRecord(
      id: 'adj-0',
      trigger: 'missed_days',
      weekIndex: 0,
      occurrenceKey: 'missed_days:p:w0',
      createdAt: _now.subtract(const Duration(hours: 48)),
      revertedAt: null,
      lines: planAdjustmentLinesFromResult(_result),
    );
    final api = _Api()..rows.addAll([older, _row()]);
    final c = controller(api, () {});
    await c.sync(planId: 'p', now: _now, propose: null);
    expect(c.shown?.id, 'adj-1');
    final reverted = await c.keepOriginalWeek();
    expect(reverted?.restored, 1);
    api.rows[1] = PlanAdjustmentRecord(
      id: 'adj-1',
      trigger: _result.trigger.wire,
      weekIndex: 1,
      occurrenceKey: _result.occurrenceKey,
      createdAt: _now,
      revertedAt: _now,
      lines: planAdjustmentLinesFromResult(_result),
    );
    await c.sync(planId: 'p', now: _now, propose: null);
    expect(c.shown, isNull);
    c.dispose();
  });

  test('an apply that timed out may have been written: the plan is read again',
      () async {
    final api = _Api()..applyError = TimeoutException('slow');
    var changed = 0;
    final failures = <Object>[];
    final c = controller(api, () => changed++, failures: failures);
    await c.sync(planId: 'p', now: _now, propose: (_) => _result);
    expect(changed, 1);
    expect(failures, isEmpty);
    await c.sync(planId: 'p', now: _now, propose: (_) => _result);
    await c.sync(planId: 'p', now: _now, propose: (_) => _result);
    expect(api.applies, 2, reason: 'bounded: two sends per occurrence');
    c.dispose();
  });

  test('a revert that timed out reloads and still reports the failure',
      () async {
    final api = _Api()
      ..rows.add(_row())
      ..revertError = TimeoutException('slow');
    var changed = 0;
    final c = controller(api, () => changed++);
    await c.sync(planId: 'p', now: _now, propose: null);
    await expectLater(c.keepOriginalWeek(), throwsA(isA<TimeoutException>()));
    expect(changed, 1);
    expect(c.busy, isFalse);
    c.dispose();
  });

  test('checking: until the first check answers, and never after for a '
      'runner known to be free', () async {
    final api = _Api();
    final c = PlanAdjustmentsController(
      api: api,
      loadPro: () async => false,
      onChanged: () {},
      onApplyFailed: (_) {},
    );
    expect(c.checking, isTrue);
    await c.sync(planId: 'p', now: _now, propose: (_) => _result);
    expect(c.checking, isFalse);
    expect(c.proWould, isNotNull);
    final again = c.sync(planId: 'p', now: _now, propose: (_) => _result);
    expect(c.checking, isFalse);
    await again;
    c.dispose();
  });

  test('the engine is given every key the plan holds', () async {
    final api = _Api()..rows.add(_row());
    Set<String>? given;
    final c = controller(api, () {});
    await c.sync(
        planId: 'p',
        now: _now,
        propose: (handled) {
          given = handled;
          return null;
        });
    expect(given, {'missed_session:p:w1'});
    c.dispose();
  });

  group('proFromEitherSource', () {
    Future<bool> yes() async => true;
    Future<bool> no() async => false;
    Future<bool> fails() async => throw Exception('x');

    test('either source makes the runner Pro', () async {
      expect(await proFromEitherSource(server: no, store: yes), isTrue);
      expect(await proFromEitherSource(server: yes, store: no), isTrue);
      expect(await proFromEitherSource(server: fails, store: yes), isTrue);
      expect(await proFromEitherSource(server: yes, store: fails), isTrue);
      expect(await proFromEitherSource(server: yes, store: null), isTrue);
    });

    test('the server saying no is free, whatever the store could say',
        () async {
      expect(await proFromEitherSource(server: no, store: no), isFalse);
      expect(await proFromEitherSource(server: no, store: fails), isFalse);
      expect(await proFromEitherSource(server: no, store: null), isFalse);
    });

    test('unknown when only the store said no, or nobody answered', () async {
      expect(proFromEitherSource(server: fails, store: no), throwsStateError);
      expect(proFromEitherSource(server: null, store: null), throwsStateError);
      expect(
          proFromEitherSource(server: fails, store: fails), throwsStateError);
    });
  });

  test('the engine is asked knowing every long run made longer, the re-plan only those not put back', () async {
    PlanAdjustmentRecord longer(String id, DateTime? revertedAt) => PlanAdjustmentRecord(
          id: 'adj-$id',
          trigger: AutoAdjustTrigger.missedLongRun.wire,
          weekIndex: 1,
          occurrenceKey: 'k-$id',
          createdAt: _now,
          revertedAt: revertedAt,
          lines: planAdjustmentLinesFromJson([
            {
              'workout_id': id,
              'reason': 'make_up_long',
              'before': {'scheduled_date': '2026-03-15', 'kind': 'long', 'target_distance_m': 15000},
              'after': {'scheduled_date': '2026-03-15', 'kind': 'long', 'target_distance_m': 17000},
            },
          ]),
        );
    final api = _Api()..rows.addAll([longer('standing', null), longer('put-back', _now)]);
    final c = PlanAdjustmentsController(
      api: api,
      loadPro: () async => true,
      onChanged: () {},
      onApplyFailed: (_) {},
    );
    Set<String>? asked;
    await c.sync(
        planId: 'p',
        now: _now,
        propose: (_) {
          asked = c.stretchedIds;
          return null;
        });
    expect(asked, {'standing', 'put-back'});
    expect(c.standingStretchedIds, {'standing'});
    c.dispose();
  });
}
