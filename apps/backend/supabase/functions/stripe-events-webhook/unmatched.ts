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
import { handSettlement, type RefundCheck, refundUnrecordedPayment, type StripeRefunds } from '../events-cancel/refund.ts';
import type { OrderRefundResult } from '../events-cancel/lib.ts';
import type { Charge, CheckoutSession, Refund } from './lib.ts';
import { afterFailures, askAgain, fullRefundStands, sameSecond, unproven } from './refund_timing.ts';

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

/// Refund one payment the list says is owed, unless it has moved on since.
export async function refundUnmatchedPayment(
  stripe: StripeRefunds,
  service: DbClient,
  recordId: string,
  paymentIntent: string,
): Promise<OrderRefundResult> {
  const due = await unmatchedRefundDue(service, paymentIntent);
  if (due === 'not_due') return { orderId: recordId, outcome: 'already_refunded' };
  if (due === 'failed') return { orderId: recordId, outcome: 'failed', code: 'unmatched_read_failed' };
  const result = await refundUnrecordedPayment(stripe, recordId, paymentIntent);
  if (result.outcome !== 'failed') await markUnmatchedRefunded(service, paymentIntent);
  return result;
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
  check: RefundCheck | null = null,
): Promise<Response | null> {
  if (charge.paymentIntentId === null) return null;
  const row = await readUnmatched(service, charge.paymentIntentId);
  if (row === null) return null;
  if (row === 'failed') return updateFailed();
  const made = (refundedAt ?? new Date()).getTime();
  const at = new Date(made).toISOString();
  if (charge.refunded !== true) {
    // The bank can send this part back for as long as any other refund, so the
    // record is kept from here (decisions § 3440). For one put to a person,
    // `state_changed_at` is when that was, so only the part's own time moves
    // (decisions § 3503).
    if (row.state !== 'refunded' && row.state !== 'needs_person') return null;
    const later = row.state === 'refunded' && made > Date.parse(row.state_changed_at);
    if (!later && row.part_refunded_at && made <= Date.parse(row.part_refunded_at)) return null;
    return await writeUnmatched(service, row, {
      ...(later ? { state_changed_at: at } : {}),
      part_refunded_at: at,
    })
      ? Response.json({ ok: true, unmatched_payment: 'part_refunded' })
      : updateFailed();
  }
  const failures = readFailures(row);
  const listedAt = row.state === 'refund_failed' ? Date.parse(row.state_changed_at) : -Infinity;
  const tied = [...[...failures.values()].map((f) => f.at), listedAt].filter((t) => sameSecond(t, made));
  const known = refundTime(row);
  // Heard already, unless Stripe has still to settle a tie.
  const open = sameSecond(known, made) && tied.some((t) => t >= known);
  if (made <= known && !open && (row.state === 'refund_failed' || row.state === 'refunded')) {
    return Response.json({ ok: true, skipped: 'refund_known' });
  }
  // A part that failed after this refund is listed by its own amount instead.
  const lastFailure = Math.max(lastWholeFailure(row, failures), listedAt);
  const tie = sameSecond(lastFailure, made);
  const later = lastFailure > made && !tie;
  const proof = tied.length > 0 && !later ? await fullRefundStands(check, charge.paymentIntentId) : null;
  const failed = proof !== 'stands' && (later || tie);
  const written = await writeUnmatched(
    service,
    row,
    failed
      // The time is kept: the failure can turn out to be older than it looks.
      ? { state: 'refund_failed', state_changed_at: new Date(lastFailure).toISOString(), refunded_at: at }
      : {
        state: 'refunded',
        state_changed_at: at,
        refunded_at: proof === 'stands' ? afterFailures([...tied, made]).toISOString() : at,
      },
  );
  if (!written) return updateFailed();
  if (proof === 'no_answer') return askAgain();
  return Response.json({ ok: true, unmatched_payment: failed ? 'refund_failed' : 'refunded' });
}

/// The bank sent the refund of an unmatched payment back, so it is owed again
/// and a person has to return it another way. Stripe does not order its events,
/// so this can come before the `charge.refunded` of the same refund.
///
/// One failed refund sends several events, for weeks, and only the first says when
/// it failed. A later one would list again what a person has settled, so it is
/// skipped; if it is delivered before the first, the first corrects the time, and
/// a refund made in between closes the payment after all (decisions § 3431).
export async function reopenUnmatchedRefund(
  service: DbClient,
  refund: Refund,
  failedAt: Date | null,
  check: RefundCheck | null = null,
): Promise<Response | null> {
  if (refund.paymentIntentId === null) return null;
  const row = await readUnmatched(service, refund.paymentIntentId);
  if (row === null) return null;
  if (row === 'failed') return updateFailed();
  const failures = readFailures(row);
  const known = failures.get(refund.id ?? '');
  const refundedAt = refundTime(row);
  const heard = (failedAt ?? new Date()).getTime();
  // A tie nobody has settled is worth another question to Stripe.
  const open = (t: number) => sameSecond(t, refundedAt) && t >= refundedAt;
  if (known !== undefined && known.at <= heard && !open(known.at)) {
    return Response.json({ ok: true, skipped: 'refund_failure_known' });
  }
  const at = Math.min(heard, known?.at ?? heard);
  if (refund.id !== null) failures.set(refund.id, { at, cents: refund.amountCents ?? row.amount_cents ?? 0 });
  const times = [at, ...[...failures.values()].map((f) => f.at)];
  const tied = sameSecond(at, refundedAt) || times.some(open);
  const later = times.some((t) => t > refundedAt && !sameSecond(t, refundedAt));
  const proof = tied && !later ? await fullRefundStands(check, refund.paymentIntentId) : null;
  const stands = proof === 'stands';
  const kept = {
    failed_refund_ids: [...failures.keys()],
    failed_refund_at: [...failures.values()].map((f) => new Date(f.at).toISOString()),
    failed_refund_cents: [...failures.values()].map((f) => f.cents),
    ...(stands
      ? { refunded_at: afterFailures(times.filter((t) => sameSecond(t, refundedAt))).toISOString() }
      : tied
      ? { refunded_at: unproven(row.refunded_at!) }
      : {}),
  };
  const closed = row.state === 'refund_failed' ? { state: 'refunded' as const, state_changed_at: row.refunded_at! } : {};
  // payment_problems() lists a part from these. The rest of the payment is another
  // question, and `state` still answers it.
  if (refund.id !== null && !isWhole(row, refund.amountCents)) {
    if (!await writeUnmatched(service, row, { ...kept, ...(stands ? closed : {}) })) return updateFailed();
    if (proof === 'no_answer') return askAgain();
    return Response.json(stands ? { ok: true, skipped: 'refund_replaced' } : { ok: true, unmatched_payment: 'part_refund_returned' });
  }
  const last = Math.max(at, lastWholeFailure(row, failures));
  const replaced = stands || (last < refundedAt && !(tied && sameSecond(last, refundedAt)));
  const inDebt = row.state === 'refund_due' && await coveredByDebt(service, row, at);
  if (inDebt === 'failed') return updateFailed();
  const written = await writeUnmatched(service, row, {
    ...(inDebt
      ? {}
      : replaced
      ? closed
      : { state: 'refund_failed', state_changed_at: new Date(last).toISOString() }),
    ...kept,
  });
  if (!written) return updateFailed();
  if (proof === 'no_answer') return askAgain();
  if (inDebt) return Response.json({ ok: true, skipped: 'refund_due' });
  return Response.json(replaced ? { ok: true, skipped: 'refund_replaced' } : { ok: true, unmatched_payment: 'refund_failed' });
}

const refundTime = (row: UnmatchedRow) => row.refunded_at === null ? -Infinity : Date.parse(row.refunded_at);

interface Failure {
  at: number;
  cents: number;
}

const readFailures = (row: UnmatchedRow): Map<string, Failure> =>
  new Map(row.failed_refund_ids.map((id, i) => [id, {
    at: Date.parse(row.failed_refund_at[i] ?? row.state_changed_at),
    cents: row.failed_refund_cents[i] ?? row.amount_cents ?? 0,
  }]));

/// An amount nobody knows counts as all of it, which a person then checks.
const isWhole = (row: UnmatchedRow, cents: number | null) =>
  cents === null || row.amount_cents === null || cents >= row.amount_cents;

const lastWholeFailure = (row: UnmatchedRow, failures: Map<string, Failure>) =>
  Math.max(-Infinity, ...[...failures.values()].filter((f) => isWhole(row, f.cents)).map((f) => f.at));

/// Whether a payment still owed in full covers this failure, which must then not
/// hide the debt behind something settled earlier: one from before the debt. After a
/// person has settled the debt only a later failure is new.
async function coveredByDebt(service: DbClient, row: UnmatchedRow, at: number): Promise<boolean | 'failed'> {
  const { data, error } = await service
    .from('payment_problem_settlements')
    .select('settled_at')
    .eq('problem_id', row.id)
    .neq('reason', 'no_outcome');
  if (error) {
    console.error('payment settlement read failed (code):', error?.code ?? 'unknown');
    return 'failed';
  }
  const settled = (data ?? []).map((s) => Date.parse(s.settled_at));
  if (settled.length > 0) return at <= Math.max(...settled);
  return at < Date.parse(row.state_changed_at);
}

type UnmatchedState = 'refund_due' | 'needs_person' | 'refunded' | 'refund_failed';

interface UnmatchedRow {
  id: string;
  state: string;
  state_changed_at: string;
  refunded_at: string | null;
  part_refunded_at: string | null;
  failed_refund_ids: string[];
  failed_refund_at: string[];
  failed_refund_cents: number[];
  amount_cents: number | null;
}

const updateFailed = () => Response.json({ ok: false, error: 'unmatched_update_failed' }, { status: 500 });

async function readUnmatched(service: DbClient, paymentIntent: string): Promise<UnmatchedRow | null | 'failed'> {
  const { data, error } = await service
    .from('unmatched_payments')
    .select('id, state, state_changed_at, refunded_at, part_refunded_at, failed_refund_ids, failed_refund_at, failed_refund_cents, amount_cents')
    .eq('stripe_payment_intent_id', paymentIntent)
    .maybeSingle();
  if (error) {
    console.error('unmatched payment read failed (code):', error?.code ?? 'unknown');
    return 'failed';
  }
  return data;
}

/// False when the write failed or the row moved since it was read: the retry
/// reads it again. Two failures delivered at once change neither `state` nor its
/// time, so the lists have to be the ones read too.
async function writeUnmatched(
  service: DbClient,
  read: UnmatchedRow,
  set: Partial<UnmatchedRow> & { state?: UnmatchedState },
): Promise<boolean> {
  const write = service
    .from('unmatched_payments')
    .update(set)
    .eq('id', read.id)
    .eq('state', read.state)
    .eq('state_changed_at', read.state_changed_at)
    .filter('failed_refund_ids', 'eq', arrayLiteral(read.failed_refund_ids))
    .filter('failed_refund_at', 'eq', arrayLiteral(read.failed_refund_at));
  const { data, error } = await (read.refunded_at === null
    ? write.is('refunded_at', null)
    : write.eq('refunded_at', read.refunded_at))
    .select('id')
    .maybeSingle();
  if (error || !data) console.error('unmatched payment update failed (code):', error?.code ?? 'moved');
  return !error && data !== null;
}

/// PostgREST reads an array in a filter as Postgres writes one.
const arrayLiteral = (values: string[]) => `{${values.map((v) => JSON.stringify(v)).join(',')}}`;
