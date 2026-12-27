/// Payments no order or donation of ours describes (decisions § 3422): a second
/// payment on one order, or one whose row went with an erased account.
///
/// Each gets a row in `unmatched_payments` before anything else happens, so it
/// is known even if the refund fails, Stripe stops retrying, or nobody can say
/// whose it is. Only a payment this deployment took is refunded by itself: two
/// deployments on one Stripe account both hear about every payment, and "I do
/// not have that order" is true of all the other one's.
///
/// Free of a value import of Stripe, like completed.ts.

import type { DbClient } from '../_shared/database.ts';
import { isValidUuid } from '../_shared/input_validation.ts';
import { paymentOrigin } from '../_shared/stripe_environment.ts';
import { handSettlement, refundUnrecordedPayment, type StripeRefunds } from '../events-cancel/refund.ts';
import type { Charge, CheckoutSession, Refund } from './lib.ts';

/// What the refund arms need from outside: the Stripe key (null when unset,
/// which leaves the refund owed), the transport built from it, and this
/// deployment's mark.
export interface RefundDeps {
  stripeSecretKey: string | null;
  transport: (stripeSecretKey: string) => StripeRefunds;
  environment: string;
}

export type UnmatchedReason = 'second_payment' | 'unknown_order' | 'unknown_donation';

/// Another deployment took this payment and answers for it. Checked before any
/// read, because a database restored from another deployment holds its orders.
export function takenElsewhere(
  metadata: Readonly<Record<string, string | undefined>>,
  environment: string,
): Response | null {
  return paymentOrigin(metadata, environment) === 'other'
    ? Response.json({ ok: true, skipped: 'other_environment' })
    : null;
}

export async function returnUnmatchedPayment(
  service: DbClient,
  session: CheckoutSession,
  ids: { paymentIntent: string; subject: string },
  deps: RefundDeps,
  reason: UnmatchedReason,
): Promise<Response> {
  const { paymentIntent, subject } = ids;
  const ours = paymentOrigin(session.metadata, deps.environment) === 'ours';
  console.error(`UNMATCHED PAYMENT (${reason}); ${ours ? 'refunding it' : 'listed for a person'}. for:`, subject);

  const { error } = await service.from('unmatched_payments').upsert({
    stripe_payment_intent_id: paymentIntent,
    reason,
    state: ours ? 'refund_due' : 'needs_person',
    record_id: isValidUuid(subject) ? subject : null,
    amount_cents: session.amountCents,
    currency: session.currency,
  }, { onConflict: 'stripe_payment_intent_id', ignoreDuplicates: true });
  if (error) {
    console.error('unmatched payment record failed (code):', error?.code ?? 'unknown');
    return Response.json({ ok: false, error: 'unmatched_record_failed' }, { status: 500 });
  }
  if (!ours) {
    return Response.json({ ok: true, [reason]: true, refund: 'needs_person', record_id: subject });
  }

  // The payment can have been on the list already, and further along than this
  // delivery knows: sent back by the bank, or settled by a person.
  const due = await unmatchedRefundDue(service, paymentIntent);
  if (due === 'failed') {
    return Response.json({ ok: false, error: 'unmatched_read_failed' }, { status: 500 });
  }
  if (due === 'not_due') {
    return Response.json({ ok: true, [reason]: true, refund: 'not_due', record_id: subject });
  }

  const result = deps.stripeSecretKey
    ? await refundUnrecordedPayment(deps.transport(deps.stripeSecretKey), subject, paymentIntent)
    : null;
  if (result === null || result.outcome === 'failed') {
    return Response.json({ ok: false, error: `${reason}_refund_failed` }, { status: 500 });
  }
  await markUnmatchedRefunded(service, paymentIntent);
  return Response.json({ ok: true, [reason]: true, refund: result.outcome, record_id: subject });
}

/// Whether this payment may still be refunded by itself. Asked right before the
/// refund, because a sweep's list can be minutes old by the time it gets here.
export async function unmatchedRefundDue(
  service: DbClient,
  paymentIntent: string,
): Promise<'due' | 'not_due' | 'failed'> {
  const { data, error } = await service
    .from('unmatched_payments')
    .select('id, state')
    .eq('stripe_payment_intent_id', paymentIntent)
    .maybeSingle();
  if (error || !data) {
    console.error('unmatched payment read failed (code):', error?.code ?? 'absent');
    return 'failed';
  }
  if (data.state !== 'refund_due') return 'not_due';
  const settled = await handSettlement(service, data.id);
  if (settled === 'failed') return 'failed';
  return settled === 'none' ? 'due' : 'not_due';
}

/// Stripe has taken the refund. A write that fails leaves a returned payment on
/// the list, which `charge.refunded` or the next sweep then clears.
export async function markUnmatchedRefunded(service: DbClient, paymentIntent: string): Promise<void> {
  await moveUnmatched(service, paymentIntent, ['refund_due'], 'refunded');
}

/// `charge.refunded` for a payment no ledger holds: ours, or one a person
/// refunded from the Stripe dashboard. Null when it is on no list either.
export async function settleUnmatchedRefund(service: DbClient, charge: Charge): Promise<Response | null> {
  if (charge.paymentIntentId === null || charge.refunded !== true) return null;
  return await answer(service, charge.paymentIntentId, ['refund_due', 'needs_person'], 'refunded');
}

/// The bank sent the refund of an unmatched payment back, so it is owed again
/// and a person has to return it another way. Stripe does not order its events,
/// so this can come before the `charge.refunded` of the same refund, which then
/// finds a state it does not touch. One already `refund_failed` is stamped again:
/// what a person settled was the refund before this one.
export async function reopenUnmatchedRefund(service: DbClient, refund: Refund): Promise<Response | null> {
  if (refund.paymentIntentId === null) return null;
  return await answer(service, refund.paymentIntentId, ANY_STATE, 'refund_failed');
}

type UnmatchedState = 'refund_due' | 'needs_person' | 'refunded' | 'refund_failed';
const ANY_STATE: UnmatchedState[] = ['refund_due', 'needs_person', 'refunded', 'refund_failed'];

async function answer(
  service: DbClient,
  paymentIntent: string,
  from: UnmatchedState[],
  to: UnmatchedState,
): Promise<Response | null> {
  const moved = await moveUnmatched(service, paymentIntent, from, to);
  if (moved === 'failed') {
    return Response.json({ ok: false, error: 'unmatched_update_failed' }, { status: 500 });
  }
  return moved === 'moved' ? Response.json({ ok: true, unmatched_payment: to }) : null;
}

async function moveUnmatched(
  service: DbClient,
  paymentIntent: string,
  from: UnmatchedState[],
  to: UnmatchedState,
): Promise<'moved' | 'none' | 'failed'> {
  const { data, error } = await service
    .from('unmatched_payments')
    .update({ state: to, state_changed_at: new Date().toISOString() })
    .eq('stripe_payment_intent_id', paymentIntent)
    .in('state', from)
    .select('id')
    .maybeSingle();
  if (error) {
    console.error('unmatched payment update failed (code):', error?.code ?? 'unknown');
    return 'failed';
  }
  return data ? 'moved' : 'none';
}
