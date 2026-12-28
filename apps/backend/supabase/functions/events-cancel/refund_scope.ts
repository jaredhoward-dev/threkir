/// The organiser's Refund now: `scope: 'refund'` (decisions § 3467).
///
/// It gives back what is owed for a date that is called off or that an edit took
/// off the event, and changes nothing about the date. Refund now used to re-send
/// the cancel, so a date another organiser had put back in that moment was called
/// off again. This path has no write to `event_exceptions` or `events` at all.
///
/// Behind injected deps so a deno test can drive every branch; keep it free of a
/// value import of Stripe.

import type { DbClient } from '../_shared/database.ts';
import {
  hostCancelAction,
  OCCURRENCE_CANCEL_STATUSES,
  type OrderRefundResult,
  summarizeOccurrenceRefunds,
} from './lib.ts';
import { refundOrder, type StripeRefunds } from './refund.ts';
import { readRetainedPayments, refundRetainedPayment } from './retained.ts';

export interface RefundScopeDeps {
  /// Asked as the caller, like the cancel's own check.
  userClient: DbClient;
  service: DbClient;
  eventId: string;
  instanceStart: string;
  /// Null with Stripe unset.
  stripe: {
    refunds: StripeRefunds;
    release: (checkoutSessionId: string | null) => Promise<void>;
  } | null;
}

type DateState = 'called_off' | 'dropped' | 'on';

export async function refundDate(deps: RefundScopeDeps): Promise<Response> {
  const { userClient, service, eventId, instanceStart, stripe } = deps;

  const { data: allowed, error: authzErr } = await userClient.rpc(
    'can_cancel_event_occurrence',
    { p_event_id: eventId },
  );
  if (authzErr) {
    console.error('organiser check failed (code):', authzErr?.code ?? 'unknown');
    return refuse('refund_failed', 500);
  }
  if (allowed !== true) {
    // The check also says no for an event that is gone, to someone who organises
    // the club. Asked as the caller, so a hidden event is not given away.
    const { data: event, error: eventErr } = await userClient
      .from('events').select('id').eq('id', eventId).maybeSingle();
    if (eventErr) return refuse('refund_failed', 500);
    return event ? refuse('not_event_organiser', 403) : refuse('event_not_found', 404);
  }

  const state = await readDateState(service, eventId, instanceStart);
  if (state === null) return refuse('refund_failed', 500);
  if (state === 'on') return refuse('date_still_on', 409);

  const { data: orders, error } = await service
    .from('event_orders')
    .select('id, status, stripe_checkout_session_id, stripe_payment_intent_id, date_dropped_at')
    .eq('event_id', eventId)
    .eq('instance_start', instanceStart)
    .in('status', [...OCCURRENCE_CANCEL_STATUSES])
    .order('created_at', { ascending: true });
  if (error) {
    console.error('refund orders read failed (code):', error?.code ?? 'unknown');
    return refuse('refund_failed', 500);
  }
  // On a dropped date only what the database marked as paid for it: an open
  // checkout there is not a payment yet.
  // One a person settled as kept by the buyer, for another date, waits for the
  // date to be called off (decisions § 3503).
  const kept = state === 'dropped' ? await readKept(service, eventId, instanceStart) : new Set<string>();
  if (!kept) return refuse('refund_failed', 500);
  const planned = (orders ?? []).filter((o) => state === 'called_off' || (o.date_dropped_at !== null && !kept.has(o.id)));
  // The database marks an erased buyer's payment for a dropped date `needs_person`.
  const retained = (await readRetainedPayments(service, eventId, { on: instanceStart }))
    ?.filter((p) => state === 'called_off' || (p.state !== 'refunded' && !kept.has(p.id)));
  if (!retained) return refuse('refund_failed', 500);
  if (planned.length + retained.length > 0 && !stripe) return refuse('stripe_not_configured', 503);

  const work: Array<{ left: Pick<OrderRefundResult, 'orderId' | 'retained'>; refund: () => Promise<OrderRefundResult> }> = [
    ...planned.map((order) => ({
      left: { orderId: order.id },
      refund: async (): Promise<OrderRefundResult> => {
        if (hostCancelAction(order.status) !== 'release_reservation') {
          return await refundOrder(stripe!.refunds, service, order);
        }
        await stripe!.release(order.stripe_checkout_session_id);
        return { orderId: order.id, outcome: 'released' };
      },
    })),
    ...retained.map((payment) => ({
      left: { orderId: payment.id, retained: true as const },
      refund: () => refundRetainedPayment(stripe!.refunds, service, payment),
    })),
  ];
  const results: OrderRefundResult[] = [];
  for (const { refund } of work) {
    // Asked again before each one: every refund takes a second or more, and
    // another organiser can put the date back in between.
    const now = await readDateState(service, eventId, instanceStart);
    if (now === null || now === 'on') {
      if (results.length === 0) {
        return now === null ? refuse('refund_failed', 500) : refuse('date_still_on', 409);
      }
      // Some went out, so neither refusal would be true: say which did not.
      const code = now === null ? 'date_read_failed' : 'date_still_on';
      for (const { left } of work.slice(results.length)) {
        results.push({ ...left, outcome: 'failed', code });
      }
      break;
    }
    results.push(await refund());
  }

  return Response.json({
    ok: true,
    action: 'date_refunded',
    refunds: summarizeOccurrenceRefunds(results),
  });
}

/// Null when it could not be read, or says something this code does not know.
async function readDateState(
  service: DbClient,
  eventId: string,
  instanceStart: string,
): Promise<DateState | null> {
  const { data, error } = await service.rpc('event_date_refund_state', {
    p_event_id: eventId,
    p_instance_start: instanceStart,
  });
  if (error) {
    console.error('date state read failed (code):', error?.code ?? 'unknown');
    return null;
  }
  return data === 'called_off' || data === 'dropped' || data === 'on' ? data : null;
}

async function readKept(service: DbClient, eventId: string, instanceStart: string): Promise<Set<string> | null> {
  const { data, error } = await service.rpc('event_date_kept_payments', {
    p_event_id: eventId,
    p_instance_start: instanceStart,
  });
  if (error || !data) {
    console.error('kept payments read failed (code):', error?.code ?? 'no answer');
    return null;
  }
  return new Set(data);
}

function refuse(error: string, status: number): Response {
  return Response.json({ error }, { status });
}
