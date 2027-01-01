import { revenueCatManagementUrl, revenueCatSubscriptionsUrl } from '../_shared/revenuecat.ts';

const LOOKUP_TIMEOUT_MS = 10_000;

/// `found` with a null url is an answer: this person has no subscription to
/// manage, or the store names no page for it.
export type ManagementLookup = { kind: 'found'; url: string | null } | { kind: 'failed' };

interface Subscription {
  id?: unknown;
  gives_access?: unknown;
  auto_renewal_status?: unknown;
  status?: unknown;
}

/// The subscription someone pressing Manage means: one that will charge them
/// again, then any other that still gives Pro, then one whose payment is
/// being retried.
export function subscriptionToManage(body: unknown): string | null {
  const items = (body as { items?: unknown } | null)?.items;
  if (!Array.isArray(items)) return null;
  const subs = (items as (Subscription | null)[]).filter((s) => typeof s?.id === 'string');
  const pick =
    subs.find((s) => s?.gives_access === true && s.auto_renewal_status !== 'will_not_renew') ??
    subs.find((s) => s?.gives_access === true) ??
    subs.find((s) => s?.status === 'in_billing_retry');
  return pick ? pick.id as string : null;
}

export function readManagementUrl(body: unknown): string | null {
  const url = (body as { management_url?: unknown } | null)?.management_url;
  if (typeof url !== 'string') return null;
  try {
    return new URL(url).protocol === 'https:' ? url : null;
  } catch {
    return null;
  }
}

/// The page where this person manages their own subscription. For a web
/// subscription it is a single-use link that signs them in and lapses after
/// five minutes, so it is asked for on each press and never kept.
export async function lookUpManagementUrl(
  userId: string,
  apiKey: string,
  fetcher: typeof fetch = fetch,
): Promise<ManagementLookup> {
  const ask = (url: string) =>
    fetcher(url, {
      headers: { Authorization: `Bearer ${apiKey}` },
      signal: AbortSignal.timeout(LOOKUP_TIMEOUT_MS),
    });
  const refused = async (step: string, r: Response): Promise<ManagementLookup> => {
    await r.body?.cancel();
    console.error(`manage-subscription: revenuecat refused the ${step}:`, r.status);
    return { kind: 'failed' };
  };
  try {
    const list = await ask(revenueCatSubscriptionsUrl(userId));
    if (list.status === 404) {
      await list.body?.cancel();
      return { kind: 'found', url: null };
    }
    if (!list.ok) return await refused('subscription list', list);
    const id = subscriptionToManage(await list.json());
    if (!id) return { kind: 'found', url: null };
    const page = await ask(revenueCatManagementUrl(id));
    if (!page.ok) return await refused('management link', page);
    return { kind: 'found', url: readManagementUrl(await page.json()) };
  } catch (e) {
    console.error(
      'manage-subscription: revenuecat lookup failed:',
      e instanceof Error ? e.name : 'unknown',
    );
    return { kind: 'failed' };
  }
}
