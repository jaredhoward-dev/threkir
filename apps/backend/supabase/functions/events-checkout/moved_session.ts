import type { DbClient } from '../_shared/database.ts';

export interface CheckoutSessions {
  expire(id: string): Promise<unknown>;
  retrieve(id: string): Promise<{ status: string | null }>;
}

/// Close the Checkout Session a moved order had for its old date. True when it
/// can no longer be paid.
///
/// The caller has already stored the new session id on the order, and that
/// order matters: `checkout.session.expired` cancels an order only when it
/// names the order's current session, so expiring first would cancel the hold.
///
/// When the old session cannot be closed (the buyer has just paid it, or Stripe
/// did not answer) the old id goes back on the order, so the next click tries
/// again instead of handing out a second session.
export async function retireMovedSession(
  service: DbClient,
  sessions: CheckoutSessions,
  ids: { orderId: string; oldSessionId: string; newSessionId: string },
): Promise<boolean> {
  try {
    await sessions.expire(ids.oldSessionId);
    return true;
  } catch (e) {
    console.error('moved checkout session expire failed:', e instanceof Error ? e.message : 'unknown');
  }
  try {
    // A second click racing this one may have closed it first.
    if ((await sessions.retrieve(ids.oldSessionId)).status === 'expired') return true;
  } catch (e) {
    console.error('moved checkout session read failed:', e instanceof Error ? e.message : 'unknown');
  }
  const { error } = await service
    .from('event_orders')
    .update({ stripe_checkout_session_id: ids.oldSessionId })
    .eq('id', ids.orderId)
    .eq('stripe_checkout_session_id', ids.newSessionId);
  if (error) {
    console.error('moved session id restore failed (code):', error?.code ?? 'unknown');
  }
  return false;
}
