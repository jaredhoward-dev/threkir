import 'package:flutter_test/flutter_test.dart';

import '../lib/event_host_cancel.dart';

Map<String, Object?> _summary({
  String outcome = 'complete',
  Object? initiated = 2,
  Object? failed = 0,
  Object? ids = const <String>[],
  Object? byHand = 0,
}) =>
    {
      'outcome': outcome,
      'initiated': initiated,
      'already_refunded': 1,
      'returned_by_hand': byHand,
      'released': 0,
      'failed': failed,
      'failed_order_ids': ids,
    };

void main() {
  test('a complete summary decodes with its counts', () {
    final s = parseOccurrenceRefundSummary(_summary())!;
    expect(s.complete, isTrue);
    expect(s.refunded, 3);
    expect(s.failedOrderIds, isEmpty);
  });

  test('an incomplete summary names the orders still owed', () {
    final s = parseOccurrenceRefundSummary(
        _summary(outcome: 'incomplete', failed: 1, ids: ['o1']))!;
    expect(s.complete, isFalse);
    expect(s.failed, 1);
    expect(s.failedOrderIds, ['o1']);
    expect(s.dateBackOn, isFalse);
    expect(
        parseOccurrenceRefundSummary({
          ..._summary(outcome: 'incomplete', failed: 1, ids: ['o1']),
          'date_back_on': true,
        })!
            .dateBackOn,
        isTrue);
  });

  test('money returned by hand is counted apart from refunds under way', () {
    final s = parseOccurrenceRefundSummary(_summary(byHand: 2))!;
    expect([s.refunded, s.returnedByHand], [3, 2]);
    final older = _summary()..remove('returned_by_hand');
    expect(parseOccurrenceRefundSummary(older)!.returnedByHand, 0);
  });

  test('a failure with no name is an erased buyer, and is still a failure', () {
    final s = parseOccurrenceRefundSummary(
        _summary(outcome: 'incomplete', failed: 2, ids: ['o1']))!;
    expect([s.complete, s.failed, s.failedOrderIds], [
      false,
      2,
      ['o1']
    ]);
  });

  test('a body that does not add up is refused, not read as success', () {
    for (final bad in <Object?>[
      null,
      'ok',
      _summary(outcome: 'done'),
      _summary(initiated: -1),
      _summary(initiated: 1.5),
      _summary(failed: 1, ids: const <String>[]),
      _summary(outcome: 'incomplete', failed: 0),
      _summary(outcome: 'complete', failed: 1, ids: ['o1']),
      _summary(ids: [1]),
      _summary(ids: ['o1']),
      _summary(outcome: 'incomplete', failed: 1, ids: ['o1', 'o2']),
      _summary(byHand: -1),
      _summary(byHand: '1'),
    ]) {
      expect(parseOccurrenceRefundSummary(bad), isNull, reason: '$bad');
    }
  });

  test('the error code comes off the body, with a generic fallback', () {
    expect(eventCancelErrorCode({'error': 'stripe_not_configured'}),
        'stripe_not_configured');
    expect(eventCancelErrorCode({'error': ''}), 'cancel_failed');
    expect(eventCancelErrorCode('boom'), 'cancel_failed');
    expect(eventCancelErrorCode(null), 'cancel_failed');
  });

  final at = DateTime.utc(2026, 7, 8, 18);
  RefundableOrder order(String status,
          {bool owed = false,
          bool sent = false,
          bool dropped = false,
          bool settled = false,
          DateTime? on}) =>
      RefundableOrder(
          instanceStart: on ?? at,
          status: status,
          refundOwed: owed,
          refundInitiated: sent,
          dateDropped: dropped,
          settled: settled);
  const none = (owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0);
  const owed = (owed: 1, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 0);
  const inFlight = (owed: 0, second: 0, inFlight: 1, returned: 0, dropped: 0, settled: 0, done: 0);
  const returned = (owed: 0, second: 0, inFlight: 0, returned: 1, dropped: 0, settled: 0, done: 0);
  const dropped = (owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 1, settled: 0, done: 0);
  const done = (owed: 0, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 1);

  test('occurrenceRefundState: every status lands in one bucket or none', () {
    for (final (o, cancelled, on) in [
      (order('pending'), owed, none),
      (order('paid'), owed, none),
      (order('partially_refunded'), owed, none),
      (order('paid', owed: true), owed, owed),
      (order('paid', owed: true, sent: true), inFlight, inFlight),
      (order('partially_refunded', owed: true, sent: true), inFlight, inFlight),
      (order('refund_failed', owed: true, sent: true), returned, returned),
      (order('refunded', owed: true, sent: true), done, done),
      (order('refunded'), done, done),
      (order('paid', dropped: true), owed, dropped),
      (order('partially_refunded', dropped: true), owed, dropped),
      (order('paid', owed: true, dropped: true), owed, owed),
      (order('paid', owed: true, sent: true, dropped: true), inFlight, inFlight),
      (order('refunded', dropped: true), done, done),
      (order('canceled'), none, none),
      (order('failed'), none, none),
    ]) {
      expect(occurrenceRefundState([o], cancelled: true), cancelled,
          reason: '${o.status} on a cancelled date');
      expect(occurrenceRefundState([o], cancelled: false), on,
          reason: '${o.status} on a date still on');
    }
    expect(
        occurrenceRefundState(
            [order('paid'), order('paid', owed: true), order('refunded')],
            cancelled: true),
        (owed: 2, second: 0, inFlight: 0, returned: 0, dropped: 0, settled: 0, done: 1));
  });

  test('a payment a person settled is counted apart from what is owed '
      '(decisions § 3503)', () {
    const settled = (
      owed: 0,
      second: 0,
      inFlight: 0,
      returned: 0,
      dropped: 0,
      settled: 1,
      done: 0
    );
    for (final (o, cancelled) in [
      (order('paid', settled: true), true),
      (order('paid', owed: true, settled: true), false),
      (order('paid', owed: true, sent: true, settled: true), true),
      (order('refund_failed', settled: true), false),
      (order('partially_refunded', dropped: true, settled: true), false),
    ]) {
      expect(occurrenceRefundState([o], cancelled: cancelled), settled,
          reason: o.status);
    }
    expect(
        occurrenceRefundState([order('refunded', settled: true)],
            cancelled: true),
        done);
    expect(
        occurrenceRefundState([order('paid', settled: true)], cancelled: false),
        none);
  });

  test('marks settle the orders they name and count an erased buyer', () {
    Map<String, dynamic> row(String id) => {
          'id': id,
          'instance_start': '2026-07-08T18:00:00+00:00',
          'status': 'paid',
          'date_dropped_at': '2026-07-01T00:00:00+00:00',
        };
    final orders = markedRefundOrders([
      row('a'),
      row('b')
    ], [
      {
        'instance_start': '2026-07-08T18:00:00+00:00',
        'settled_order_ids': ['a'],
        'erased_dropped': 2,
        'erased_owed': 0,
        'second_owed': 0,
        'other_returned': 0,
      },
    ]);
    final state = occurrenceRefunds(orders, {}).single.state;
    expect((state.settled, state.dropped), (1, 3));
    expect(markedRefundOrders([row('a')], []).single.settled, isFalse);
  });

  test('a refund owed to an erased buyer is counted until the money is back, '
      'and one the bank sent back is said to be that', () {
    final orders = markedRefundOrders([], [
      {
        'instance_start': '2026-07-08T18:00:00+00:00',
        'settled_order_ids': <String>[],
        'erased_dropped': 0,
        'erased_owed': 2,
        'second_owed': 0,
        'other_returned': 1,
      },
    ]);
    for (final cancelled in [
      <DateTime>{},
      {at}
    ]) {
      final state = occurrenceRefunds(orders, cancelled).single.state;
      expect((state.owed, state.returned, state.dropped, state.settled),
          (2, 1, 0, 0));
    }
  });

  test('a second payment is counted apart from what Refund now would refund, '
      'and a part sent back is a refund sent back (decisions § 3537)', () {
    final marks = [
      {
        'instance_start': '2026-07-08T18:00:00+00:00',
        'settled_order_ids': <String>[],
        'erased_dropped': 0,
        'erased_owed': 0,
        'second_owed': 2,
        'other_returned': 1,
      },
    ];
    final place = {
      'id': 'a',
      'instance_start': '2026-07-08T18:00:00+00:00',
      'status': 'partially_refunded',
    };
    for (final (orders, cancelled) in [
      (<Map<String, dynamic>>[], {at}),
      (<Map<String, dynamic>>[], <DateTime>{}),
      ([place], <DateTime>{}),
    ]) {
      expect(
          occurrenceRefunds(markedRefundOrders(orders, marks), cancelled)
              .single
              .state,
          (
            owed: 0,
            second: 2,
            inFlight: 0,
            returned: 1,
            dropped: 0,
            settled: 0,
            done: 0
          ));
    }
  });

  test('occurrenceRefunds: one entry per date with a refund, in date order, '
      'matched on the instant', () {
    final next = DateTime.utc(2026, 7, 15, 18);
    final quiet = DateTime.utc(2026, 7, 22, 18);
    expect(
        occurrenceRefunds([
          order('paid', owed: true, on: next),
          order('paid', on: next.toLocal()),
          order('paid'),
          order('paid', on: quiet),
        ], {
          at,
          DateTime.utc(2026, 7, 29, 18),
        }),
        [
          (instanceStart: at, cancelled: true, state: owed),
          (instanceStart: next, cancelled: false, state: owed),
        ]);
    expect(occurrenceRefunds([order('paid', dropped: true)], {}),
        [(instanceStart: at, cancelled: false, state: dropped)]);
    expect(occurrenceRefunds([], {}), isEmpty);
  });

  test('an order row is read by its instant, and one with no date is skipped',
      () {
    final o = RefundableOrder.fromRow({
      'instance_start': '2026-07-08T20:00:00+02:00',
      'status': 'paid',
      'refund_owed_at': '2026-07-09T00:00:00+00:00',
      'refund_initiated_at': null,
      'date_dropped_at': null,
    })!;
    expect((o.instanceStart, o.refundOwed, o.refundInitiated, o.dateDropped),
        (at, true, false, false));
    expect(
        RefundableOrder.fromRow(
            {'instance_start': 'not a date', 'status': 'refunded'}),
        isNull);
  });
}
