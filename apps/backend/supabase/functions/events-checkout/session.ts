/// One Checkout Session a buyer can pay, per buyer and date (decisions § 3406).
///
/// Two payable sessions let a buyer be charged twice, and so does a session
/// opened for somebody who has already paid. So nothing here is best-effort:
/// an old session is handed out only when Stripe says it is still open for this
/// date and price, and a new one only once the old one can no longer be paid.
///
/// Its own module so a deno test can drive every branch with a fake database
/// client and fake sessions. index.ts holds the gates and the Stripe client.

import type { Database, DbClient } from '../_shared/database.ts';
import type { PendingOrderRow } from './lib.ts';

export interface ExistingSession {
  status: string | null;
  url: string | null;
  metadata: Record<string, string> | null;
}

export interface CheckoutSessions {
  expire(id: string): Promise<unknown>;
  retrieve(id: string): Promise<ExistingSession>;
}

export interface CheckoutTerms {
  amount_cents: number;
  currency: string;
  platform_fee_cents: number;
  /// Kept on the order: a buyer is owed what they were shown (decisions § 3504).
  refund_policy: string;
}

export interface CheckoutRequest {
  orderId: string;
  /// The live hold this click reuses, or null for a new order.
  held: PendingOrderRow | null;
  /// The lapsed hold's session, which has to be closed first.
  supersedeSessionId: string | null;
  instanceStart: string;
  terms: CheckoutTerms;
  /// The rest of a new order's row.
  newOrder: Omit<
    Database['public']['Tables']['event_orders']['Insert'],
    'id' | 'instance_start' | 'stripe_checkout_session_id' | keyof CheckoutTerms
  >;
  create: () => Promise<{ id: string; url: string | null }>;
}

export type CheckoutOutcome =
  | { url: string | null }
  | { status: 404; error: 'instance_not_found' | 'event_not_found' }
  | { status: 409; error: 'already_registered' | 'payment_processing' | 'checkout_changed' }
  | { status: 500; error: 'checkout_failed' }
  | { status: 502; error: 'stripe_checkout_failed' };

const STRIPE_FAILED = { status: 502, error: 'stripe_checkout_failed' } as const;
const PROCESSING = { status: 409, error: 'payment_processing' } as const;
const CHANGED = { status: 409, error: 'checkout_changed' } as const;

const message = (e: unknown) => (e instanceof Error ? e.message : 'unknown');

/// Null when this buyer may pay for this date: no order of theirs holds money
/// for it. The database refuses the order as well; asking first means no
/// session is opened for it.
export async function gateAlreadyPaid(
  service: DbClient,
  eventId: string,
  instanceStart: string,
  buyerId: string,
): Promise<CheckoutOutcome | null> {
  const { data, error } = await service
    .from('event_orders')
    .select('id')
    .eq('event_id', eventId)
    .eq('instance_start', instanceStart)
    .eq('buyer_user_id', buyerId)
    .in('status', ['paid', 'partially_refunded'])
    .is('refund_initiated_at', null)
    .is('refund_owed_at', null)
    .limit(1)
    .maybeSingle();
  if (error) {
    console.error('paid order read failed (code):', error?.code ?? 'unknown');
    return { status: 500, error: 'checkout_failed' };
  }
  return data ? { status: 409, error: 'already_registered' } : null;
}

/// Null when the page the buyer pressed Register on showed the terms in force,
/// or did not say: a client from before § 3517 sends nothing. Anything it does
/// send has to match whole, so a part it left out counts as a difference.
export function gateShownTerms(
  shown: unknown,
  now: { price_cents: number; currency: string; refund_policy: string },
): { status: 409; error: 'checkout_changed' } | null {
  if (shown === undefined) return null;
  const seen = (shown ?? {}) as Record<string, unknown>;
  return seen.price_cents === now.price_cents &&
      seen.currency === now.currency &&
      seen.refund_policy === now.refund_policy
    ? null
    : CHANGED;
}

/// Make a session unpayable. `paid` when the buyer got there first, `unknown`
/// when Stripe would not say.
export async function closeSession(
  sessions: CheckoutSessions,
  id: string,
): Promise<'closed' | 'paid' | 'unknown'> {
  try {
    await sessions.expire(id);
    return 'closed';
  } catch (e) {
    console.error('checkout session expire failed:', message(e));
  }
  try {
    // Only an open session can be expired: this one has ended one way or the
    // other, or a second click closed it first.
    const { status } = await sessions.retrieve(id);
    if (status === 'expired') return 'closed';
    if (status === 'complete') return 'paid';
  } catch (e) {
    console.error('checkout session read failed:', message(e));
  }
  return 'unknown';
}

/// Close a session whose URL nobody has been given.
async function abandon(sessions: CheckoutSessions, id: string): Promise<void> {
  if (await closeSession(sessions, id) !== 'closed') {
    console.error('abandoned checkout session left open:', id);
  }
}

export async function openCheckout(
  service: DbClient,
  sessions: CheckoutSessions,
  req: CheckoutRequest,
): Promise<CheckoutOutcome> {
  return req.held ? await resume(service, sessions, req, req.held) : await start(service, sessions, req);
}

async function start(
  service: DbClient,
  sessions: CheckoutSessions,
  req: CheckoutRequest,
): Promise<CheckoutOutcome> {
  // The old hold gave its seat back 15 min in, but its session is payable for
  // longer.
  if (req.supersedeSessionId) {
    const old = await closeSession(sessions, req.supersedeSessionId);
    if (old === 'paid') return PROCESSING;
    if (old === 'unknown') return STRIPE_FAILED;
  }

  const session = await create(req);
  if (!session) return STRIPE_FAILED;

  const { error } = await service.from('event_orders').insert({
    ...req.newOrder,
    ...req.terms,
    id: req.orderId,
    instance_start: req.instanceStart,
    stripe_checkout_session_id: session.id,
  });
  if (!error) return { url: session.url };

  console.error('order insert failed (code):', error?.code ?? 'unknown');
  await abandon(sessions, session.id);
  // The three the database refuses on purpose: another click's order, an event
  // that moved off this date, and a block since the gate.
  if (error.code === '23505') return CHANGED;
  if (error.code === '23514') return { status: 404, error: 'instance_not_found' };
  if (error.code === '42501') return { status: 404, error: 'event_not_found' };
  return { status: 500, error: 'checkout_failed' };
}

async function resume(
  service: DbClient,
  sessions: CheckoutSessions,
  req: CheckoutRequest,
  held: PendingOrderRow,
): Promise<CheckoutOutcome> {
  const oldId = held.stripe_checkout_session_id;
  if (oldId) {
    let old: ExistingSession;
    try {
      old = await sessions.retrieve(oldId);
    } catch (e) {
      console.error('checkout session read failed:', message(e));
      return STRIPE_FAILED;
    }
    if (old.status === 'complete') return PROCESSING;
    if (old.status === 'open' && old.url && sells(old, held, req)) return { url: old.url };
  }

  const session = await create(req);
  if (!session) return STRIPE_FAILED;

  // The new id goes on the order BEFORE the old session is closed:
  // `checkout.session.expired` cancels an order only when it names the order's
  // current session, so the other way round would cancel the hold.
  // `reserved_until` is not extended: a seat is held for 15 min from the first
  // click however often the buyer comes back.
  const store = service
    .from('event_orders')
    .update({ stripe_checkout_session_id: session.id, ...req.terms })
    .eq('id', req.orderId)
    .eq('status', 'pending');
  const { data: stored, error } = await (oldId
    ? store.eq('stripe_checkout_session_id', oldId)
    : store.is('stripe_checkout_session_id', null)).select('id').maybeSingle();
  if (error || !stored) {
    if (error) console.error('order refresh failed (code):', error?.code ?? 'unknown');
    // A second click in the same second is given the same session by Stripe.
    if (!error && await holdsSession(service, req.orderId, session.id)) return { url: session.url };
    await abandon(sessions, session.id);
    return error ? { status: 500, error: 'checkout_failed' } : CHANGED;
  }
  if (!oldId) return { url: session.url };

  const closed = await closeSession(sessions, oldId);
  if (closed === 'closed') return { url: session.url };

  // The buyer has just paid the old session, or Stripe did not answer. The
  // order goes back to describing it, and the new one is never handed out.
  const { error: restoreErr } = await service
    .from('event_orders')
    .update({
      stripe_checkout_session_id: oldId,
      amount_cents: held.amount_cents,
      currency: held.currency,
      platform_fee_cents: held.platform_fee_cents,
      refund_policy: held.refund_policy,
    })
    .eq('id', req.orderId)
    .eq('stripe_checkout_session_id', session.id);
  if (restoreErr) {
    console.error('session restore failed (code):', restoreErr?.code ?? 'unknown');
  }
  await abandon(sessions, session.id);
  return closed === 'paid' ? PROCESSING : STRIPE_FAILED;
}

/// Whether an open session still sells what the page shows: this date, at this
/// price, under this refund policy.
function sells(old: ExistingSession, held: PendingOrderRow, req: CheckoutRequest): boolean {
  return Date.parse(old.metadata?.instance_start ?? '') === Date.parse(req.instanceStart) &&
    held.amount_cents === req.terms.amount_cents &&
    held.currency === req.terms.currency &&
    held.refund_policy === req.terms.refund_policy;
}

async function create(req: CheckoutRequest) {
  try {
    return await req.create();
  } catch (e) {
    console.error('stripe checkout create failed:', message(e));
    return null;
  }
}

async function holdsSession(service: DbClient, orderId: string, sessionId: string): Promise<boolean> {
  const { data, error } = await service
    .from('event_orders')
    .select('id')
    .eq('id', orderId)
    .eq('status', 'pending')
    .eq('stripe_checkout_session_id', sessionId)
    .maybeSingle();
  if (error) console.error('order re-read failed (code):', error?.code ?? 'unknown');
  return !error && data !== null;
}
