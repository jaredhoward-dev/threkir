/// The organiser's side of calling off a club event from the phone: one
/// occurrence, a one-off event, or a whole recurring series (club_events.md
/// § Refunds & cancellation coupling, decisions § 1818 and § 1868). The
/// refunds themselves run in the `events-cancel` Edge Function; this file reads
/// what it answers.
library;

import 'package:core_models/core_models.dart' show parseIsoStrictValue;

/// The per-order summary `events-cancel` returns for a host cancel
/// (`summarizeOccurrenceRefunds` in `events-cancel/lib.ts`). Decoded with the
/// same rules as web's `parseOccurrenceRefundSummary`
/// (`apps/web/src/lib/social/paid_registration.ts`): a body that does not add
/// up is refused rather than read as a success.
class OccurrenceRefundSummary {
  /// `complete` only when no order is left holding money without a refund.
  final bool complete;
  final int initiated;
  final int alreadyRefunded;

  /// Money a person returned outside Stripe before the press, so none is on
  /// its way (decisions § 3491).
  final int returnedByHand;
  final int released;
  final int failed;

  /// Shorter than [failed] when a buyer has erased their account: counted, not
  /// named.
  final List<String> failedOrderIds;

  /// The date was put back part-way: the failed ones were left alone and are
  /// not owed.
  final bool dateBackOn;

  const OccurrenceRefundSummary({
    required this.complete,
    required this.initiated,
    required this.alreadyRefunded,
    this.returnedByHand = 0,
    required this.released,
    required this.failed,
    required this.failedOrderIds,
    this.dateBackOn = false,
  });

  /// Registrants whose money is on its way back.
  int get refunded => initiated + alreadyRefunded;
}

OccurrenceRefundSummary? parseOccurrenceRefundSummary(Object? raw) {
  if (raw is! Map) return null;
  final outcome = raw['outcome'];
  if (outcome != 'complete' && outcome != 'incomplete') return null;
  final counts = <String, int>{};
  for (final k in const ['initiated', 'already_refunded', 'released', 'failed']) {
    final v = raw[k];
    if (v is! int || v < 0) return null;
    counts[k] = v;
  }
  // Absent from a function deployed before the field.
  final byHand = raw['returned_by_hand'] ?? 0;
  if (byHand is! int || byHand < 0) return null;
  final ids = raw['failed_order_ids'];
  if (ids is! List || ids.any((id) => id is! String)) return null;
  if (ids.length > counts['failed']!) return null;
  if ((outcome == 'complete') != (counts['failed'] == 0)) return null;
  return OccurrenceRefundSummary(
    complete: outcome == 'complete',
    initiated: counts['initiated']!,
    alreadyRefunded: counts['already_refunded']!,
    returnedByHand: byHand,
    released: counts['released']!,
    failed: counts['failed']!,
    failedOrderIds: ids.cast<String>(),
    dateBackOn: raw['date_back_on'] == true,
  );
}

/// A host cancel the function refused, carrying its machine `error` code
/// (`stripe_not_configured`, `not_event_organiser`, `not_a_series`, …) so the
/// screen can say which, rather than a generic failure.
class EventCancelRefused implements Exception {
  final String code;

  /// The HTTP status it came with; null for an answer that could not be read.
  final int? status;
  const EventCancelRefused(this.code, {this.status});

  /// The 5xx codes `events-cancel` only sends before it changes anything.
  static const _nothingChanged = {
    'stripe_not_configured',
    'rate_limit_unavailable',
    'refund_failed',
  };

  /// Whether the date may be off, and refunds sent, all the same: the function
  /// failed part-way (`cancel_failed` covers reads before the first write and
  /// after it), or something in front of it answered instead (decisions
  /// § 3456). A 4xx is sent before anything changes.
  bool get mayHaveLanded {
    if (_nothingChanged.contains(code)) return false;
    final status = this.status;
    return status == null ? code == 'cancel_failed' : status >= 500;
  }

  @override
  String toString() => 'EventCancelRefused($code)';
}

/// The machine code out of a non-2xx function response's body, or
/// `cancel_failed` when the body names none.
String eventCancelErrorCode(Object? details) {
  if (details is Map) {
    final code = details['error'];
    if (code is String && code.isNotEmpty) return code;
  }
  return 'cancel_failed';
}

/// The message `guard_paid_occurrence_cancel` (20270723000003) raises when a
/// client calls off an occurrence that still holds money.
const paidOccurrenceRefusal = 'paid_occurrence_requires_refund';

/// The code `events-cancel`'s `refund` scope answers with (409) when the date is
/// on again, having refunded nothing.
const dateStillOnRefusal = 'date_still_on';

/// The `event_orders` statuses the organiser's Refunds list reads, as web's
/// `fetchOccurrenceRefunds`: `canceled` and `failed` never held money.
const refundOrderStatuses = [
  'pending',
  'paid',
  'partially_refunded',
  'refund_failed',
  'refunded',
];

/// The part of an `event_orders` row that says where its refund stands.
class RefundableOrder {
  final DateTime instanceStart;
  final String status;
  final bool refundOwed;
  final bool refundInitiated;
  final bool dateDropped;

  /// A person has dealt with this payment by hand (decisions § 3503).
  final bool settled;

  /// A second payment for a place already paid for, which Refund now does not
  /// reach (decisions § 3537).
  final bool second;

  const RefundableOrder({
    required this.instanceStart,
    required this.status,
    this.refundOwed = false,
    this.refundInitiated = false,
    this.dateDropped = false,
    this.settled = false,
    this.second = false,
  });

  /// Null for a row whose date cannot be read, as web skips it.
  static RefundableOrder? fromRow(Map<String, dynamic> row,
      {Set<Object?> settledIds = const {}, bool second = false}) {
    final at = parseIsoStrictValue(row['instance_start']);
    final status = row['status'];
    if (at == null || status is! String) return null;
    return RefundableOrder(
      instanceStart: at.toUtc(),
      status: status,
      refundOwed: row['refund_owed_at'] != null,
      refundInitiated: row['refund_initiated_at'] != null,
      dateDropped: row['date_dropped_at'] != null,
      settled: settledIds.contains(row['id']),
      second: second,
    );
  }
}

/// [orders] rows with `event_refund_marks` on them: which a person has settled,
/// and one order with nothing to tell it apart for each payment no order speaks
/// of: an erased buyer's, on a dropped date or owed back, a second one, and a
/// refund the bank sent back in whole or in part. Twin of web's `markedOrders`.
List<RefundableOrder> markedRefundOrders(
  Iterable<Map<String, dynamic>> orders,
  Iterable<Map<String, dynamic>> marks,
) {
  final settled = {
    for (final m in marks) ...(m['settled_order_ids'] as List).cast<Object?>()
  };
  Iterable<RefundableOrder> more(Map<String, dynamic> m, String count,
      {String status = 'paid', bool owed = false, bool second = false}) sync* {
    for (var i = 0; i < (m[count] as int); i++) {
      final order = RefundableOrder.fromRow({
        'instance_start': m['instance_start'],
        'status': status,
        'refund_owed_at': owed ? m['instance_start'] : null,
        'date_dropped_at': m['instance_start'],
      }, second: second);
      if (order != null) yield order;
    }
  }

  return [
    for (final row in orders)
      ?RefundableOrder.fromRow(row, settledIds: settled),
    for (final m in marks) ...[
      ...more(m, 'erased_dropped'),
      ...more(m, 'erased_owed', owed: true),
      ...more(m, 'second_owed', owed: true, second: true),
      ...more(m, 'other_returned', status: 'refund_failed'),
    ],
  ];
}

/// Where the refunds of one occurrence stand, for its organisers. Dart twin of
/// web's `OccurrenceRefundState` (`social/paid_registration.ts`), which says
/// what each count means.
typedef OccurrenceRefundState = ({
  int owed,
  int second,
  int inFlight,
  int returned,
  int dropped,
  int settled,
  int done,
});

OccurrenceRefundState occurrenceRefundState(
  Iterable<RefundableOrder> orders, {
  required bool cancelled,
}) {
  var owed = 0, second = 0, inFlight = 0, returned = 0;
  var dropped = 0, settled = 0, done = 0;
  for (final o in orders) {
    if (o.second) {
      second++;
      continue;
    }
    switch (o.status) {
      case 'refunded':
        done++;
      case 'refund_failed' || 'paid' || 'partially_refunded'
          when o.settled &&
              (o.status == 'refund_failed' ||
                  cancelled ||
                  o.refundInitiated ||
                  o.refundOwed ||
                  o.dateDropped):
        settled++;
      case 'refund_failed':
        returned++;
      case 'pending':
        if (cancelled) owed++;
      case 'paid' || 'partially_refunded':
        if (o.refundInitiated) {
          inFlight++;
        } else if (cancelled || o.refundOwed) {
          owed++;
        } else if (o.dateDropped) {
          dropped++;
        }
    }
  }
  return (
    owed: owed,
    second: second,
    inFlight: inFlight,
    returned: returned,
    dropped: dropped,
    settled: settled,
    done: done,
  );
}

typedef OccurrenceRefunds = ({
  DateTime instanceStart,
  bool cancelled,
  OccurrenceRefundState state,
});

/// One entry per occurrence with anything to say about its refunds, in date
/// order. [cancelled] holds UTC instants.
List<OccurrenceRefunds> occurrenceRefunds(
  Iterable<RefundableOrder> orders,
  Set<DateTime> cancelled,
) {
  final byInstant = <DateTime, List<RefundableOrder>>{};
  for (final o in orders) {
    (byInstant[o.instanceStart.toUtc()] ??= []).add(o);
  }
  return [
    for (final at in byInstant.keys.toList()..sort())
      if (occurrenceRefundState(byInstant[at]!,
              cancelled: cancelled.contains(at))
          case final state
          when state.owed +
                  state.second +
                  state.inFlight +
                  state.returned +
                  state.dropped +
                  state.settled +
                  state.done >
              0)
        (instanceStart: at, cancelled: cancelled.contains(at), state: state),
  ];
}
