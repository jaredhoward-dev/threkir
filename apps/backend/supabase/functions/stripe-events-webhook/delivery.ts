/// Who handles one webhook delivery, and when a retry may take it over
/// (decisions § 3406).
///
/// The `webhook_events` row is inserted before the work so two concurrent
/// deliveries cannot both act. On its own that loses the event when the worker
/// dies: nothing deletes the row, and every retry Stripe sends is a duplicate.
/// So the row carries a lease. While it runs, a retry is told to come back;
/// once it has lapsed, the retry takes the event over; `processing_until` NULL
/// is the only state that answers "duplicate". The other webhooks that share
/// the table write no lease, so their rows are NULL and mean what they always
/// have.

import type { DbClient } from '../_shared/database.ts';

/// Longer than any worker lives: Supabase stops one at 400 s of wall clock.
export const LEASE_MS = 10 * 60 * 1000;

export type Claim =
  | { kind: 'mine'; lease: string }
  | { kind: 'done' }
  | { kind: 'in_progress' }
  | { kind: 'failed' };

export async function claimDelivery(
  service: DbClient,
  provider: string,
  eventId: string,
  nowMs: number,
): Promise<Claim> {
  const lease = new Date(nowMs + LEASE_MS).toISOString();
  const { error: insertErr } = await service
    .from('webhook_events')
    .insert({ provider, event_id: eventId, processing_until: lease });
  if (!insertErr) return { kind: 'mine', lease };
  if (insertErr.code !== '23505') {
    console.error('webhook dedupe insert failed (code):', insertErr?.code ?? 'unknown');
    return { kind: 'failed' };
  }

  const { data: taken, error: takeErr } = await service
    .from('webhook_events')
    .update({ processing_until: lease })
    .eq('provider', provider)
    .eq('event_id', eventId)
    .lt('processing_until', new Date(nowMs).toISOString())
    .select('event_id');
  if (takeErr) {
    console.error('webhook lease takeover failed (code):', takeErr?.code ?? 'unknown');
    return { kind: 'failed' };
  }
  if ((taken ?? []).length > 0) {
    console.error('webhook lease lapsed; taking over event:', eventId);
    return { kind: 'mine', lease };
  }

  const { data: row, error: readErr } = await service
    .from('webhook_events')
    .select('processing_until')
    .eq('provider', provider)
    .eq('event_id', eventId)
    .maybeSingle();
  if (readErr) {
    console.error('webhook dedupe read failed (code):', readErr?.code ?? 'unknown');
    return { kind: 'failed' };
  }
  // No row: the other delivery failed and gave it back a moment ago.
  return row && row.processing_until === null ? { kind: 'done' } : { kind: 'in_progress' };
}

/// The work is done: later copies of this event are duplicates. Best-effort. A
/// row left leased is taken over by the next copy, and every handler is safe to
/// run twice.
export async function finishDelivery(
  service: DbClient,
  provider: string,
  eventId: string,
  lease: string,
): Promise<void> {
  const { error } = await service
    .from('webhook_events')
    .update({ processing_until: null })
    .eq('provider', provider)
    .eq('event_id', eventId)
    .eq('processing_until', lease);
  if (error) console.error('webhook lease finish failed (code):', error?.code ?? 'unknown');
}

/// Give the row back so Stripe's retry is processed. Only ours: a worker that
/// outlived its lease must not drop the row of the one that took over. If this
/// fails the lease lapses and a later retry takes over.
export async function releaseDelivery(
  service: DbClient,
  provider: string,
  eventId: string,
  lease: string,
): Promise<void> {
  const { error } = await service
    .from('webhook_events')
    .delete()
    .eq('provider', provider)
    .eq('event_id', eventId)
    .eq('processing_until', lease);
  if (error) {
    console.error('failed to release dedupe row before retry (code):', error?.code ?? 'unknown');
  }
}
