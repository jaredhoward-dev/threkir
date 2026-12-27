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
/// deployment's marks.
export interface RefundDeps {
  stripeSecretKey: string | null;
  transport: (stripeSecretKey: string) => StripeRefunds;
  environments: readonly string[];
}

export type UnmatchedReason = 'second_payment' | 'unknown_order' | 'unknown_donation';

/// Another deployment took this payment and answers for it. Checked before any
/// read, because a database restored from another deployment holds its orders.
export function takenElsewhere(
  metadata: Readonly<Record<string, string | undefined>>,
  environments: readonly string[],
): Response | null {
  return paymentOrigin(metadata, environments) === 'other'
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
  const ours = paymentOrigin(session.metadata, deps.environments) === 'ours';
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
/// the list, which `charge.refunded` or the next sweep then clears. No
/// `refunded_at`: Stripe also answers this way when it replays the answer it gave
/// before the bank sent that refund back.
export async function markUnmatchedRefunded(service: DbClient, paymentIntent: string): Promise<void> {
  const { error } = await service
    .from('unmatched_payments')
    .update({ state: 'refunded', state_changed_at: new Date().toISOString() })
    .eq('stripe_payment_intent_id', paymentIntent)
    .eq('state', 'refund_due')
    .select('id')
    .maybeSingle();
  if (error) console.error('unmatched payment update failed (code):', error?.code ?? 'unknown');
}

/// `charge.refunded` for a payment no ledger holds: ours, or one a person
/// refunded from the Stripe dashboard. One made after the last refund failed
/// closes a `refund_failed` payment too. Null when it is on no list either.
export async function settleUnmatchedRefund(
  service: DbClient,
  charge: Charge,
  refundedAt: Date | null,
): Promise<Response | null> {
  if (charge.paymentIntentId === null || charge.refunded !== true) return null;
  const row = await readUnmatched(service, charge.paymentIntentId);
  if (row === null) return null;
  if (row === 'failed') return updateFailed();
  const at = refundedAt ?? new Date();
  const lastRefund = row.refunded_at === null ? -Infinity : Date.parse(row.refunded_at);
  if (
    (row.state === 'refund_failed' && at.getTime() <= Date.parse(row.state_changed_at)) ||
    (row.state === 'refunded' && at.getTime() <= lastRefund)
  ) {
    return Response.json({ ok: true, skipped: 'refund_known' });
  }
  const refunded = { state: 'refunded' as const, state_changed_at: at.toISOString(), refunded_at: at.toISOString() };
  return await writeUnmatched(service, row, refunded)
    ? Response.json({ ok: true, unmatched_payment: 'refunded' })
    : updateFailed();
}

/// The bank sent the refund of an unmatched payment back, so it is owed again
/// and a person has to return it another way. Stripe does not order its events,
/// so this can come before the `charge.refunded` of the same refund.
///
/// One failed refund sends several events, for weeks. Only the first is news:
/// a later one would list again what a person has settled, and pay twice.
export async function reopenUnmatchedRefund(
  service: DbClient,
  refund: Refund,
  failedAt: Date | null,
): Promise<Response | null> {
  if (refund.paymentIntentId === null) return null;
  const row = await readUnmatched(service, refund.paymentIntentId);
  if (row === null) return null;
  if (row === 'failed') return updateFailed();
  if (refund.id !== null && row.failed_refund_ids.includes(refund.id)) {
    return Response.json({ ok: true, skipped: 'refund_failure_known' });
  }
  // A refund made after this one failed stands.
  const replaced = row.state === 'refunded' && row.refunded_at !== null && failedAt !== null &&
    failedAt.getTime() < Date.parse(row.refunded_at);
  // The latest failure, in whatever order two of them are delivered.
  const at = Math.max(
    (failedAt ?? new Date()).getTime(),
    row.state === 'refund_failed' ? Date.parse(row.state_changed_at) : 0,
  );
  const written = await writeUnmatched(service, row, {
    ...(replaced ? {} : { state: 'refund_failed', state_changed_at: new Date(at).toISOString() }),
    failed_refund_ids: [...row.failed_refund_ids, ...(refund.id === null ? [] : [refund.id])],
  });
  if (!written) return updateFailed();
  return Response.json(replaced ? { ok: true, skipped: 'refund_replaced' } : { ok: true, unmatched_payment: 'refund_failed' });
}

type UnmatchedState = 'refund_due' | 'needs_person' | 'refunded' | 'refund_failed';

interface UnmatchedRow {
  id: string;
  state: string;
  state_changed_at: string;
  refunded_at: string | null;
  failed_refund_ids: string[];
}

const updateFailed = () => Response.json({ ok: false, error: 'unmatched_update_failed' }, { status: 500 });

async function readUnmatched(service: DbClient, paymentIntent: string): Promise<UnmatchedRow | null | 'failed'> {
  const { data, error } = await service
    .from('unmatched_payments')
    .select('id, state, state_changed_at, refunded_at, failed_refund_ids')
    .eq('stripe_payment_intent_id', paymentIntent)
    .maybeSingle();
  if (error) {
    console.error('unmatched payment read failed (code):', error?.code ?? 'unknown');
    return 'failed';
  }
  return data;
}

/// False when the write failed or the row moved since it was read: the retry
/// reads it again.
async function writeUnmatched(
  service: DbClient,
  read: UnmatchedRow,
  set: Partial<UnmatchedRow> & { state?: UnmatchedState },
): Promise<boolean> {
  const { data, error } = await service
    .from('unmatched_payments')
    .update(set)
    .eq('id', read.id)
    .eq('state', read.state)
    .eq('state_changed_at', read.state_changed_at)
    .select('id')
    .maybeSingle();
  if (error || !data) console.error('unmatched payment update failed (code):', error?.code ?? 'moved');
  return !error && data !== null;
}
