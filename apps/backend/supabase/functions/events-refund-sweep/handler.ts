/// Request handler for the event refund reconciliation sweep, factored out of
/// index.ts behind injected deps (env lookup, the service client, the refund
/// transport) so a deno test can drive every gate and the refund loop against
/// a fake client, the way auth-email/handler.ts is driven. index.ts passes the
/// real environment, `createClient` and `stripeRestRefunds`.
///
/// Gates, each fail-closed, in this order: the cron bearer (503 when
/// CRON_SECRET is unset or short, 403 otherwise, a rate limit spent only on a
/// wrong bearer), then Stripe (503 `stripe_not_configured` before a row is
/// read), then the worklist read (500). A refund that fails again is reported,
/// not raised: the run answers 200 with the order ids, and the next run tries
/// them again (decisions § 1839).

import type { DbClient } from '../_shared/database.ts';
import { discardBody } from '../_shared/body_limit.ts';
import { checkRateLimit, ipBucketKey } from '../_shared/rate_limit.ts';
import { summarizeOccurrenceRefunds } from '../events-cancel/lib.ts';
import { type StripeRefunds, refundOrder, refundUnrecordedPayment } from '../events-cancel/refund.ts';
import { markUnmatchedRefunded, unmatchedRefundDue } from '../stripe-events-webhook/unmatched.ts';
import { cronGate, refundOwedOrders, SWEEP_BATCH_LIMIT } from './lib.ts';

export interface RefundSweepDeps {
  getEnv: (name: string) => string | undefined;
  serviceClient: () => DbClient;
  transport: (stripeSecretKey: string) => StripeRefunds;
}

export function makeRefundSweepHandler(
  deps: RefundSweepDeps,
): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    // No body input; drop the stream before the gate so a chunked POST cannot
    // hold the connection open.
    discardBody(req);

    const gate = cronGate(deps.getEnv('CRON_SECRET'), req.headers.get('Authorization'));
    if (gate === 'not_configured') {
      return Response.json({ error: 'cron_not_configured' }, { status: 503 });
    }
    if (gate !== 'ok') {
      // Spent only on a wrong bearer, never in front of the compare, for the
      // reason refresh-tokens gives (decisions § 973): a limiter there would let
      // an unidentified caller starve the cron out of a shared bucket.
      if (gate === 'mismatch') {
        const denied = await checkRateLimit(
          deps.serviceClient(),
          await ipBucketKey(req),
          'events-refund-sweep:anon',
          60,
          3600,
          { failClosed: true },
        );
        if (denied) return denied;
      }
      return Response.json({ error: 'forbidden' }, { status: 403 });
    }

    const stripeSecretKey = deps.getEnv('STRIPE_SECRET_KEY') || null;
    if (!stripeSecretKey) {
      return Response.json({ error: 'stripe_not_configured' }, { status: 503 });
    }

    const service = deps.serviceClient();
    const { data: owed, error: owedErr } = await service.rpc('event_orders_owed_refund', {
      p_limit: SWEEP_BATCH_LIMIT,
    });
    if (owedErr) {
      console.error('refund sweep: worklist read failed (code):', owedErr?.code ?? 'unknown');
      return Response.json({ error: 'sweep_read_failed' }, { status: 500 });
    }

    const { data: unmatched, error: unmatchedErr } = await service.rpc('unmatched_refunds_due', {
      p_limit: SWEEP_BATCH_LIMIT,
    });
    if (unmatchedErr) {
      console.error('refund sweep: unmatched read failed (code):', unmatchedErr?.code ?? 'unknown');
      return Response.json({ error: 'sweep_read_failed' }, { status: 500 });
    }

    const refunds = deps.transport(stripeSecretKey);
    const results = await refundOwedOrders(
      owed ?? [],
      (order) => refundOrder(refunds, service, order),
    );
    // Payments with no order row (decisions § 3422), under the key the webhook
    // used for them.
    results.push(...await refundOwedOrders(
      (unmatched ?? []).map((u) => ({
        id: u.record_id,
        status: 'paid',
        stripe_payment_intent_id: u.stripe_payment_intent_id,
      })),
      async ({ id, stripe_payment_intent_id: paymentIntent }) => {
        const due = await unmatchedRefundDue(service, paymentIntent!);
        if (due === 'not_due') return { orderId: id, outcome: 'already_refunded' as const };
        if (due === 'failed') return { orderId: id, outcome: 'failed' as const, code: 'unmatched_read_failed' };
        const result = await refundUnrecordedPayment(refunds, id, paymentIntent!);
        if (result.outcome !== 'failed') await markUnmatchedRefunded(service, paymentIntent!);
        return result;
      },
    ));
    const summary = summarizeOccurrenceRefunds(results);
    if (summary.failed > 0) {
      console.error(
        'refund sweep: refunds still owed after this run. orders:',
        summary.failed_order_ids.join(','),
      );
    }
    return Response.json({ ok: true, scanned: results.length, refunds: summary });
  };
}
