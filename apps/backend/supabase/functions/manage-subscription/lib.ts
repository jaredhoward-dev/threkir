import { revenueCatSubscriberUrl } from '../_shared/revenuecat.ts';

const LOOKUP_TIMEOUT_MS = 10_000;

/// `found` with a null url is an answer: this person holds Pro with no store
/// subscription behind it, or RevenueCat names no page for the store.
export type ManagementLookup = { kind: 'found'; url: string | null } | { kind: 'failed' };

/// The page this customer manages their own subscription on. RevenueCat has no
/// shared portal address: each web subscriber has their own, and an App Store
/// or Play subscriber gets the store's.
export function readManagementUrl(body: unknown): string | null {
  const url = (body as { subscriber?: { management_url?: unknown } } | null)?.subscriber
    ?.management_url;
  if (typeof url !== 'string') return null;
  try {
    return new URL(url).protocol === 'https:' ? url : null;
  } catch {
    return null;
  }
}

export async function lookUpManagementUrl(
  userId: string,
  apiKey: string,
  fetcher: typeof fetch = fetch,
): Promise<ManagementLookup> {
  try {
    const r = await fetcher(revenueCatSubscriberUrl(userId), {
      headers: { Authorization: `Bearer ${apiKey}` },
      signal: AbortSignal.timeout(LOOKUP_TIMEOUT_MS),
    });
    if (!r.ok) {
      await r.body?.cancel();
      console.error('manage-subscription: revenuecat answered', r.status);
      return { kind: 'failed' };
    }
    return { kind: 'found', url: readManagementUrl(await r.json()) };
  } catch (e) {
    console.error(
      'manage-subscription: revenuecat lookup failed:',
      e instanceof Error ? e.name : 'unknown',
    );
    return { kind: 'failed' };
  }
}
