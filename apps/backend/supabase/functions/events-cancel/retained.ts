/// Refund what buyers who have since erased their account paid for a date that is
/// called off (decisions § 3477). Their order went with the account; the payment
/// is in `unmatched_payments`, with the date and nothing about the person.
///
/// The organiser may learn how many there were, so every result is `retained`:
/// the summary counts it and never names it.

import type { DbClient } from '../_shared/database.ts';
import { refundUnmatchedPayment } from '../stripe-events-webhook/unmatched.ts';
import type { OrderRefundResult } from './lib.ts';
import { handSettlement, type StripeRefunds } from './refund.ts';

export interface RetainedPayment {
  id: string;
  state: string;
  state_changed_at: string;
  stripe_payment_intent_id: string;
  instance_start: string | null;
}

/// The payments of erased buyers for one date, or for every date from one on, that
/// have not gone back. A payment that did names no date any more. Null when they
/// could not be read.
export async function readRetainedPayments(
  service: DbClient,
  eventId: string,
  dates: { on: string } | { from: string },
): Promise<RetainedPayment[] | null> {
  const query = service
    .from('unmatched_payments')
    .select('id, state, state_changed_at, stripe_payment_intent_id, instance_start')
    .eq('event_id', eventId)
    .in('state', ['refund_due', 'needs_person', 'refunded']);
  const { data, error } = await ('on' in dates
    ? query.eq('instance_start', dates.on)
    : query.gte('instance_start', dates.from));
  if (error) {
    console.error('retained payments read failed (code):', error?.code ?? 'unknown');
    return null;
  }
  return data ?? [];
}

/// Call it only once the date is called off, or for a dropped date the organiser
/// refunds. Marks the payment owed first, as `refundOrder` does, so the sweep
/// finishes what fails here.
export async function refundRetainedPayment(
  stripe: StripeRefunds,
  service: DbClient,
  payment: RetainedPayment,
): Promise<OrderRefundResult> {
  const result = (outcome: OrderRefundResult['outcome'], code?: string): OrderRefundResult => ({
    orderId: payment.id,
    outcome,
    retained: true,
    ...(code ? { code } : {}),
  });

  const settled = await handSettlement(service, payment.id);
  if (settled === 'returned') return { ...result('already_refunded'), byHand: true };
  if (settled === 'failed') return result('failed', 'settlement_read_failed');

  if (payment.state !== 'refund_due') {
    const { data: marked, error } = await service
      .from('unmatched_payments')
      .update({ state: 'refund_due', state_changed_at: new Date().toISOString() })
      .eq('id', payment.id)
      .eq('state', payment.state)
      // A refund heard of since the read moves this, whatever the state says.
      .eq('state_changed_at', payment.state_changed_at)
      .select('id')
      .maybeSingle();
    if (error || !marked) {
      console.error('retained payment mark failed (code):', error?.code ?? 'moved');
      return result('failed', 'owed_mark_failed');
    }
  }
  if (settled !== 'none') return result('failed', 'settled_by_hand');

  const { outcome, code } = await refundUnmatchedPayment(stripe, service, payment.id, payment.stripe_payment_intent_id);
  return result(outcome, code);
}
