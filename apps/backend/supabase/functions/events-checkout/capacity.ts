/// The capacity precheck `events-checkout` runs before it opens a Checkout
/// Session (club_events.md § Capacity, waitlist & the payment race; decisions
/// § 1840). Its own module so a deno test can drive it against a fake client.

import type { DbClient } from '../_shared/database.ts';

/// `event_place_open` counts everybody else who is going, mid-checkout or
/// holding a waitlist offer, each person once and all at one moment, and lets
/// somebody already going pay for the place they have (decisions § 3470,
/// § 3491). Anything but a clear answer is 'unknown' rather than 'available': a
/// seat must not be sold because a read errored.
export async function precheckCapacity(
  service: DbClient,
  eventId: string,
  instanceStart: string,
  callerId: string,
): Promise<'available' | 'full' | 'unknown'> {
  const { data, error } = await service.rpc('event_place_open', {
    p_event_id: eventId,
    p_instance_start: instanceStart,
    p_buyer_id: callerId,
  });
  if (error || typeof data !== 'boolean') {
    console.error('capacity read failed (code):', error?.code ?? 'no answer');
    return 'unknown';
  }
  return data ? 'available' : 'full';
}
