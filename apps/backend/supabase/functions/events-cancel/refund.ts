/// Refund one charged event order: the one shape, the one key, the one stamp.
///
/// Three functions return a buyer's money. `events-cancel` does it for a buyer
/// cancel and for a host calling an occurrence off; `stripe-events-webhook`
/// does it for a checkout that completed on an occurrence already called off
/// (decisions § 1833); `events-refund-sweep` retries whatever a cancelled
/// occurrence still owes (§ 1839). All three go through `refundOrder` below,
/// so the params (`buildRefundParams`), the idempotency key
/// (`refundIdempotencyKey`) and the `refund_initiated_at` stamp discipline
/// exist once — and so does the request: every caller passes
/// `stripeRestRefunds`, the one transport. There used to be two (the
/// SDK's `refunds.create` in `events-cancel`, this REST post in the webhook)
/// sharing one idempotency key, and Stripe refuses a key replayed with
/// different parameters; nobody had shown the two encodings were the same
/// request, so § 1839 deleted the SDK one rather than prove it.
///
/// Keep this file free of a value import of Stripe: the webhook bundles it, and
/// a value import of the SDK is 4.4x its eszip on an endpoint Stripe retries on
/// timeout.

import type { DbClient } from '../_shared/database.ts';
import { paymentOrigin } from '../_shared/stripe_environment.ts';
import {
  buildRefundParams,
  isAlreadyRefundedError,
  type OrderRefundResult,
  refundIdempotencyKey,
  unrecordedPaymentRefundKey,
} from './lib.ts';

export type RefundParams = ReturnType<typeof buildRefundParams>;

/// The two Stripe calls a refund needs.
export interface StripeRefunds {
  /// Create one refund. Throws on failure; a thrown value carrying
  /// `code: 'charge_already_refunded'` is read by `isAlreadyRefundedError` as
  /// done rather than failed.
  create(params: RefundParams, idempotencyKey: string): Promise<unknown>;
  /// Whether nothing is left to refund on this payment. Throws when Stripe does
  /// not say.
  isRefunded(paymentIntentId: string): Promise<boolean>;
}

export interface RefundableOrder {
  id: string;
  status: string;
  stripe_payment_intent_id: string | null;
}

/// `event_orders.unseated_reason`: why a payment bought no seat.
export type UnseatedReason = 'full' | 'called_off' | 'already_paid';

/// Put an order on the refund sweep's worklist (`event_orders_owed_refund`) and
/// off every seat. Everything that decides an order's money goes back writes
/// this before it tries, so whatever happens next (a refused refund, an unset
/// key, a function killed half way, the host putting a called-off date back on)
/// the order is still listed until the refund lands (decisions § 3406).
///
/// `unseated` is why the payment bought no seat, for the buyer to be told
/// (decisions § 3422); a refund of a seat they had carries none.
export async function markRefundOwed(
  service: DbClient,
  orderId: string,
  unseated?: UnseatedReason,
): Promise<OwedMark> {
  const { data: marked, error } = await service
    .from('event_orders')
    .update({
      refund_owed_at: new Date().toISOString(),
      ...(unseated ? { unseated_reason: unseated } : {}),
    })
    .eq('id', orderId)
    .in('status', ['paid', 'partially_refunded'])
    .is('refund_owed_at', null)
    .select('id')
    .maybeSingle();
  if (error) {
    console.error('refund owed mark failed (code):', error?.code ?? 'unknown', 'order:', orderId);
    return 'failed';
  }
  if (marked) return 'owed';

  const { data: order, error: readErr } = await service
    .from('event_orders')
    .select('status')
    .eq('id', orderId)
    .maybeSingle();
  if (readErr) {
    console.error('refund owed re-read failed (code):', readErr?.code ?? 'unknown', 'order:', orderId);
    return 'failed';
  }
  if (!order) return 'gone';
  if (order.status === 'refunded') return 'refunded';
  return order.status === 'paid' || order.status === 'partially_refunded' ? 'owed' : 'not_charged';
}

/// Where a mark left the order: `owed` whether this call or an earlier one wrote
/// it, `gone` when an erasure took the row in the meantime, `not_charged` when it
/// holds no refundable payment (a refund the bank sent back is a person's).
export type OwedMark = 'owed' | 'gone' | 'refunded' | 'not_charged' | 'failed';

/// What a person said they did about a payment on `payment_problems`. `returned`
/// is money already back by another way. `handled` is anything else: a later debt
/// on it is listed again, and a person decides. Mirrors
/// `private.refund_settled_by_hand`, which keeps both off the sweep.
///
/// `date_dropped` and `paid_without_seat` are neither: they say the buyer kept
/// their payment, for another date or for a seat given by hand. A refund decided
/// after that is a new decision, and the buyer has been told it is coming
/// (decisions § 3467, § 3477). `unseated` is why a delivery refuses the seat: that
/// is no such decision, so `paid_without_seat` still holds against it.
export type HandSettlement = 'returned' | 'handled' | 'none' | 'failed';

export async function handSettlement(
  service: DbClient,
  problemId: string,
  unseated?: UnseatedReason,
): Promise<HandSettlement> {
  const { data, error } = await service
    .from('payment_problem_settlements')
    .select('reason')
    .eq('problem_id', problemId)
    .neq('reason', 'no_outcome');
  if (error) {
    console.error('payment settlement read failed (code):', error?.code ?? 'unknown', 'for:', problemId);
    return 'failed';
  }
  const refusedSeat = unseated === 'full' || unseated === 'already_paid';
  const reasons = (data ?? []).map((s) => s.reason)
    .filter((r) => r !== 'date_dropped' && (r !== 'paid_without_seat' || refusedSeat));
  if (reasons.length === 0) return 'none';
  return reasons.some((r) => r === 'refund_stuck' || r === 'refund_returned') ? 'returned' : 'handled';
}

/// Refund one charged order through the one shape and the one key. Call it only
/// once the refund is decided: it marks the order owed, and the sweep then
/// retries until the money is back. Returns the outcome instead of a Response so
/// the occurrence cancel can fold many of them; each caller maps it to its own
/// status codes.
///
/// The `refund_initiated_at` stamp is written only when absent and rolled back
/// only when it is still the one this call wrote, so a failed retry cannot wipe
/// the "refund in progress" mark an earlier, successful refund left behind.
/// Both writes are guarded on the status we READ, not a hardcoded 'paid': a
/// refundable order may be 'partially_refunded', and matching only 'paid'
/// silently stamped nothing while reporting success.
export async function refundOrder(
  stripe: StripeRefunds,
  service: DbClient,
  order: RefundableOrder,
  unseated?: UnseatedReason,
): Promise<OrderRefundResult> {
  const mark = await markRefundOwed(service, order.id, unseated);
  if (mark === 'refunded') return { orderId: order.id, outcome: 'already_refunded' };
  if (mark !== 'owed') {
    return { orderId: order.id, outcome: 'failed', code: MARK_FAILURES[mark] };
  }

  const settled = await handSettlement(service, order.id, unseated);
  if (settled === 'returned') return { orderId: order.id, outcome: 'already_refunded', byHand: true };
  if (settled !== 'none') {
    return {
      orderId: order.id,
      outcome: 'failed',
      code: settled === 'failed' ? 'settlement_read_failed' : 'settled_by_hand',
    };
  }

  const paymentIntent = order.stripe_payment_intent_id;
  if (!paymentIntent) {
    console.error('charged order missing payment_intent; cannot refund. order:', order.id);
    return { orderId: order.id, outcome: 'failed', code: 'missing_payment_intent' };
  }

  // NOT a status write — status stays where it is until the webhook confirms
  // (sole-writer invariant).
  const orderStatus = order.status;
  const stampedAt = new Date().toISOString();
  const { error: stampErr } = await service
    .from('event_orders')
    .update({ refund_initiated_at: stampedAt })
    .eq('id', order.id)
    .eq('status', orderStatus)
    .is('refund_initiated_at', null);
  if (stampErr) {
    console.error('refund stamp failed (code):', stampErr?.code ?? 'unknown', 'order:', order.id);
    return { orderId: order.id, outcome: 'failed', code: 'stamp_failed' };
  }

  let sent: number | null = null;
  try {
    const attempt = await readAttempt(service, order.id);
    // Asked before every create, because a new key is a new request to Stripe
    // and so is an old key past 24 hours. An earlier try whose answer was an
    // error or never came can still have moved the money.
    if (await stripe.isRefunded(paymentIntent)) {
      return { orderId: order.id, outcome: 'already_refunded' };
    }
    sent = attempt;
    await stripe.create(buildRefundParams(paymentIntent), refundIdempotencyKey(order.id, attempt));
  } catch (e) {
    if (isAlreadyRefundedError(e)) {
      // The money is already on its way back; charge.refunded reconciles the
      // order. Keep the stamp — "refund in progress" is the truth.
      return { orderId: order.id, outcome: 'already_refunded' };
    }
    if (sent !== null && spendsKey(e)) await advanceAttempt(service, order.id, sent);
    // Clear our optimistic stamp so the UI doesn't show "refund in progress"
    // forever and the next sweep takes the order. A rollback that fails, or a
    // function killed before it, leaves the stamp on an unrefunded order: it is
    // marked owed, so the sweep takes it once the stamp is a day old.
    const { error: rollbackErr } = await service
      .from('event_orders')
      .update({ refund_initiated_at: null })
      .eq('id', order.id)
      .eq('status', orderStatus)
      .eq('refund_initiated_at', stampedAt);
    if (rollbackErr) {
      console.error(
        'refund stamp rollback failed (code):',
        rollbackErr?.code ?? 'unknown',
        'order:',
        order.id,
      );
    }
    console.error(
      'stripe refund create failed:',
      e instanceof Error ? e.message : 'unknown',
      'order:',
      order.id,
    );
    return { orderId: order.id, outcome: 'failed', code: refundFailureCode(e) };
  }
  return { orderId: order.id, outcome: 'initiated' };
}

const MARK_FAILURES = {
  failed: 'owed_mark_failed',
  gone: 'order_gone',
  not_charged: 'order_not_charged',
} as const;

async function readAttempt(service: DbClient, orderId: string): Promise<number> {
  const { data, error } = await service
    .from('event_orders')
    .select('refund_attempt')
    .eq('id', orderId)
    .maybeSingle();
  if (error || !data) throw new Error(`refund attempt read failed: ${error?.code ?? 'no row'}`);
  return data.refund_attempt;
}

/// The next try uses a new key. Matched on the number this try used, so two
/// callers that got the same answer advance it once. A write that fails only
/// means the next try replays the same answer.
async function advanceAttempt(service: DbClient, orderId: string, attempt: number): Promise<void> {
  const { error } = await service
    .from('event_orders')
    .update({ refund_attempt: attempt + 1 })
    .eq('id', orderId)
    .eq('refund_attempt', attempt);
  if (error) {
    console.error('refund attempt advance failed (code):', error?.code ?? 'unknown', 'order:', orderId);
  }
}

/// Whether Stripe answered and saved that answer under the key, so the key can
/// only ever replay it. A timeout or a dropped connection is not an answer: the
/// refund may be running, and only the same key is sure to meet it. 401, 403
/// and 429 are refused before anything runs and 409 means the same key is still
/// running, so none of those is saved.
function spendsKey(e: unknown): boolean {
  return e instanceof StripeRefundError && e.answered && ![401, 403, 409, 429].includes(e.status);
}

/// Give back a payment no order row describes: a second one on an order that
/// already has one, or one for an order that no longer exists. Nothing can be
/// marked for the sweep, so the caller must have Stripe retry a failure. Its key
/// has no attempt number for the same reason: a saved error replays until Stripe
/// drops the key after a day, inside the three days it retries a webhook.
export async function refundUnrecordedPayment(
  stripe: StripeRefunds,
  orderId: string,
  paymentIntent: string,
): Promise<OrderRefundResult> {
  try {
    if (await stripe.isRefunded(paymentIntent)) return { orderId, outcome: 'already_refunded' };
    await stripe.create(buildRefundParams(paymentIntent), unrecordedPaymentRefundKey(orderId, paymentIntent));
  } catch (e) {
    if (isAlreadyRefundedError(e)) return { orderId, outcome: 'already_refunded' };
    console.error(
      'unrecorded payment refund failed:',
      e instanceof Error ? e.message : 'unknown',
      'order:',
      orderId,
    );
    return { orderId, outcome: 'failed', code: refundFailureCode(e) };
  }
  return { orderId, outcome: 'initiated' };
}

export const STRIPE_REFUNDS_URL = 'https://api.stripe.com/v1/refunds';
export const STRIPE_PAYMENT_INTENTS_URL = 'https://api.stripe.com/v1/payment_intents';

/// The version `isRefunded` reads a payment in. Without the header Stripe
/// answers in the account's default version, and one from before 2022-11-15 has
/// `charges` where this reads `latest_charge`.
export const STRIPE_READ_VERSION = '2026-11-18.endive';

/// A non-2xx answer from Stripe, carrying its error `code` so
/// `isAlreadyRefundedError` reads it exactly as it reads the SDK's error.
/// `answered` is false when the body is not a Stripe error: a gateway in between
/// spoke, and Stripe may have done anything.
export class StripeRefundError extends Error {
  constructor(
    message: string,
    readonly code: string | null,
    readonly status: number,
    readonly answered: boolean,
  ) {
    super(message);
    this.name = 'StripeRefundError';
  }
}

/// The form body for these params: every key, booleans as `true`. This is the
/// only encoding a refund ever has, so a replay under the order's key is the
/// same request whichever function sends it.
export function refundFormBody(params: RefundParams): URLSearchParams {
  const body = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) body.append(key, String(value));
  return body;
}

/// The payment carries another deployment's mark. A database copied from another
/// project holds that project's orders, and refunding them here would take money
/// back from people who still have their places (decisions § 3422).
export class PaymentElsewhereError extends Error {
  constructor() {
    super('payment belongs to another deployment');
    this.name = 'PaymentElsewhereError';
  }
}

const refundFailureCode = (e: unknown) =>
  e instanceof PaymentElsewhereError ? 'other_environment' : 'stripe_refund_failed';

/// The tier's one refund transport (decisions § 1839). `environments` are this
/// deployment's marks: every refund reads the payment first, so this is the one
/// place that can refuse another deployment's whoever asks.
export function stripeRestRefunds(
  secretKey: string,
  environments: readonly string[],
  fetchImpl: typeof fetch = fetch,
): StripeRefunds {
  const auth = { 'Authorization': `Bearer ${secretKey}` };
  return {
    async create(params, idempotencyKey) {
      const res = await fetchImpl(STRIPE_REFUNDS_URL, {
        method: 'POST',
        headers: {
          ...auth,
          'Content-Type': 'application/x-www-form-urlencoded',
          'Idempotency-Key': idempotencyKey,
        },
        body: refundFormBody(params),
      });
      if (!res.ok) throw await stripeError(res, 'refunds.create');
      await res.body?.cancel();
    },
    async isRefunded(paymentIntentId) {
      const res = await fetchImpl(
        `${STRIPE_PAYMENT_INTENTS_URL}/${encodeURIComponent(paymentIntentId)}?expand[]=latest_charge`,
        { headers: { ...auth, 'Stripe-Version': STRIPE_READ_VERSION } },
      );
      if (!res.ok) throw await stripeError(res, 'paymentIntents.retrieve');
      const { latest_charge: charge, metadata } = await res.json() as {
        latest_charge?: { refunded?: unknown } | null;
        metadata?: Record<string, string> | null;
      };
      if (paymentOrigin(metadata ?? {}, environments) === 'other') throw new PaymentElsewhereError();
      if (typeof charge?.refunded !== 'boolean') throw new Error('payment has no readable charge');
      return charge.refunded;
    },
  };
}

/// Whether refunds that have not failed cover the whole payment right now. Throws
/// when Stripe does not say.
export type RefundCheck = (paymentIntentId: string) => Promise<boolean>;

/// Reads each refund's own status, not only the charge's `refunded` (decisions
/// § 3440). A list Stripe did not send in full proves nothing.
export function stripeRefundCheck(
  secretKey: string,
  environments: readonly string[],
  fetchImpl: typeof fetch = fetch,
): RefundCheck {
  return async (paymentIntentId) => {
    const res = await fetchImpl(
      `${STRIPE_PAYMENT_INTENTS_URL}/${encodeURIComponent(paymentIntentId)}?expand[]=latest_charge.refunds`,
      { headers: { 'Authorization': `Bearer ${secretKey}`, 'Stripe-Version': STRIPE_READ_VERSION } },
    );
    if (!res.ok) throw await stripeError(res, 'paymentIntents.retrieve');
    const { latest_charge: charge, metadata } = await res.json() as {
      latest_charge?: {
        amount?: unknown;
        refunded?: unknown;
        refunds?: { data?: Array<{ amount?: unknown; status?: unknown }>; has_more?: unknown } | null;
      } | null;
      metadata?: Record<string, string> | null;
    };
    if (paymentOrigin(metadata ?? {}, environments) === 'other') throw new PaymentElsewhereError();
    if (typeof charge?.amount !== 'number' || !Array.isArray(charge.refunds?.data)) {
      throw new Error('payment has no readable refunds');
    }
    const standing = charge.refunds.data
      .filter((r) => r.status === 'succeeded' || r.status === 'pending')
      .reduce((sum, r) => sum + (typeof r.amount === 'number' ? r.amount : 0), 0);
    return charge.refunded === true && charge.refunds.has_more !== true && charge.amount > 0 && standing >= charge.amount;
  };
}

async function stripeError(res: Response, call: string): Promise<StripeRefundError> {
  let error: { code?: unknown; message?: unknown } | undefined;
  try {
    error = (await res.json() as { error?: typeof error })?.error;
  } catch {
    // Not JSON, so not Stripe's answer.
  }
  const answered = typeof error === 'object' && error !== null;
  return new StripeRefundError(
    typeof error?.message === 'string' ? error.message : `stripe ${call} answered ${res.status}`,
    typeof error?.code === 'string' ? error.code : null,
    res.status,
    answered,
  );
}
