/// Which came first, a refund or the failure of an earlier one (decisions § 3440).
///
/// Stripe's event times are whole seconds, so in the same second they do not say.
/// What is true of the payment now does: a full refund that stands at Stripe is
/// there after everything that failed. Only a tie asks, and only a clear yes takes
/// a payment off the list. The answer is kept as a `refunded_at` a millisecond
/// after the failure, which every other comparison here and in SQL then reads
/// right.
///
/// Free of a value import of Stripe, like completed.ts.

import { PaymentElsewhereError, type RefundCheck } from '../events-cancel/refund.ts';

const second = (ms: number) => Math.floor(ms / 1000);

export const sameSecond = (a: number, b: number) => second(a) === second(b);

/// `no_answer` leaves the payment listed too, and has Stripe deliver again.
export type Proof = 'stands' | 'unproven' | 'no_answer';

export async function fullRefundStands(check: RefundCheck | null, paymentIntent: string): Promise<Proof> {
  if (check === null) return 'unproven';
  try {
    return await check(paymentIntent) ? 'stands' : 'unproven';
  } catch (e) {
    console.error('refund check failed:', e instanceof Error ? e.message : 'unknown');
    return e instanceof PaymentElsewhereError ? 'unproven' : 'no_answer';
  }
}

/// The refund's time once it is proven to be after these failures.
export const afterFailures = (failures: number[]) => new Date(Math.max(...failures) + 1);

/// The same time with an earlier proof taken off it: a refund can stand when asked
/// and fail in that second after all.
export const unproven = (refundedAt: string) => new Date(second(Date.parse(refundedAt)) * 1000).toISOString();

export const askAgain = () => Response.json({ ok: false, error: 'refund_check_failed' }, { status: 500 });
