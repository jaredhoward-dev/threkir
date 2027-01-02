/// What one verified, deduplicated RevenueCat event does to the profile row.
/// Apart from index.ts so a test can run it against a fake client.

import type { DbClient, TablesUpdate } from '../_shared/database.ts';
import {
  ACTIVATING_EVENTS,
  DEACTIVATING_EVENTS,
  mapEventToBillingIssue,
  mapEventToTier,
  tierEventGuardFilter,
} from './lib.ts';

export async function applyRevenueCatEvent(
  supabase: DbClient,
  event: RevenueCatEvent,
  userId: string,
  eventTsMs: number,
): Promise<Response> {
  // Resolve the user's current tier so the tier mapper can avoid demoting a
  // `lifetime` holder — for EVERY event that can move the tier, not only the
  // deactivating ones and PRODUCT_CHANGE. "Other activating events always
  // grant at least pro" was the reasoning for skipping the read, and it is
  // wrong in one direction: lifetime outranks pro. A lifetime owner carrying
  // a parallel monthly sub gets a RENEWAL on that sub every month, and each
  // one reached `mapEventToTier` with `currentTier: null`, wrote `pro` over
  // `lifetime`, and made the guard in the mapper unreachable for four of the
  // five activating types. The monthly's eventual EXPIRATION then read `pro`
  // and finished the job at `free`.
  let currentTier: string | null = null;
  if (
    (DEACTIVATING_EVENTS as readonly string[]).includes(event.type) ||
    (ACTIVATING_EVENTS as readonly string[]).includes(event.type)
  ) {
    const { data, error } = await supabase
      .from('user_profiles')
      .select('subscription_tier')
      .eq('id', userId)
      .maybeSingle();
    // A failed read is not "no lifetime tier". Carrying on would write `pro`
    // or `free` over a lifetime that no later event gives back; a 500 makes
    // RevenueCat send the event again.
    if (error) {
      console.error('user_profiles tier read failed (code):', error.code ?? 'unknown');
      return Response.json({ ok: false, error: 'profile read failed' }, { status: 500 });
    }
    currentTier = data?.subscription_tier ?? null;
  }

  const newTier = mapEventToTier(event.type, event.product_id ?? null, currentTier, {
    expirationAtMs: event.expiration_at_ms,
    cancelReason: event.cancel_reason,
  });
  const billingIssueAt = mapEventToBillingIssue(event.type);

  // Build the patch — at most one round trip per webhook. Tier and
  // billing flag are decoupled (BILLING_ISSUE writes the flag without
  // touching tier; RENEWAL / EXPIRATION write both). `undefined` means
  // "this event doesn't move that field".
  //
  // A tier change also stamps `tier_updated_event_ts` and gates the write
  // on it: RevenueCat can deliver events out of order, and the event-id
  // dedupe only stops replays of the same event — so without this an old
  // EXPIRATION arriving after a newer re-subscribe would map to 'free' and
  // silently downgrade a paying user. The conditional UPDATE applies the
  // change only when this event is at least as recent as the one that last
  // moved the tier; a stale deactivation matches zero rows atomically (no
  // read-then-write race) and the tier is left as-is. A billing-issue-only
  // write stays unconditional — it doesn't move the tier dimension.
  const patch: TablesUpdate<'user_profiles'> = {};
  if (newTier !== null) {
    patch.subscription_tier = newTier;
    patch.tier_updated_event_ts = eventTsMs;
  }
  if (billingIssueAt !== undefined) patch.billing_issue_at = billingIssueAt;

  if (Object.keys(patch).length > 0) {
    let query = supabase
      .from('user_profiles')
      .update(patch)
      .eq('id', userId);
    if (newTier !== null) {
      query = query.or(tierEventGuardFilter(eventTsMs));
    }
    const { error } = await query;
    if (error) {
      console.error('user_profiles patch failed (code):', error?.code ?? 'unknown');
      return Response.json({ ok: false, error: 'profile update failed' }, { status: 500 });
    }
  }

  return Response.json({
    ok: true,
    new_tier: newTier,
    billing_issue_at: billingIssueAt ?? undefined,
  });
}

export interface RevenueCatEvent {
  type: string;
  app_user_id: string;
  product_id?: string;
  id?: string;
  event_timestamp_ms?: number;
  expiration_at_ms?: number | null;
  cancel_reason?: string;
  [key: string]: unknown;
}
