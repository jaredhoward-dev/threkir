/// Which deployment a Stripe payment belongs to (decisions § 3422).
///
/// Several deployments can share one Stripe account (preview and dev, or a
/// developer's `stripe listen`), and Stripe sends each of them every event. Our
/// checkouts write the deployment's mark on the session and on the payment, so
/// a webhook can tell a payment of its own whose order is gone from one that
/// was never its business.

/// The metadata key the mark is stored under.
export const ENVIRONMENT_KEY = 'env';

/// What a local stack writes. Every developer's stack has the same address, so
/// it names nobody: a payment carrying it is never "ours".
export const LOCAL_ENVIRONMENT = 'local';

/// The mark for a deployment: the host of its project URL, which is public.
/// Anything that is not a hosted https address is a local stack.
export function stripeEnvironment(supabaseUrl: string | undefined): string {
  let url: URL;
  try {
    url = new URL(supabaseUrl ?? '');
  } catch {
    return LOCAL_ENVIRONMENT;
  }
  const local = url.protocol !== 'https:' || !url.hostname.includes('.') ||
    /^[\d.]+$/.test(url.hostname) || url.hostname.endsWith('.local');
  return local ? LOCAL_ENVIRONMENT : url.hostname;
}

/// Every mark that is this deployment's: its own, then the hosts it had before a
/// move to another Supabase project (`STRIPE_FORMER_HOSTS`, comma-separated, unset
/// unless there was one). Payments taken before the move keep the old mark for
/// ever. A local stack has none, whatever it is told.
export function ownEnvironments(
  supabaseUrl: string | undefined,
  formerHosts: string | undefined,
): readonly string[] {
  const own = stripeEnvironment(supabaseUrl);
  if (own === LOCAL_ENVIRONMENT) return [own];
  const former = (formerHosts ?? '').split(',').map((h) => h.trim().toLowerCase());
  return [own, ...former.filter((h) => h !== '' && h !== LOCAL_ENVIRONMENT)];
}

/// `ours`: this deployment took the payment. `other`: another one did, and it
/// answers for it. `unknown`: nothing says, so a person has to look before any
/// money moves.
export type PaymentOrigin = 'ours' | 'other' | 'unknown';

export function paymentOrigin(
  metadata: Readonly<Record<string, string | undefined>>,
  environments: readonly string[],
): PaymentOrigin {
  const mark = metadata[ENVIRONMENT_KEY];
  if (!mark) return 'unknown';
  if (!environments.includes(mark)) return 'other';
  return mark === LOCAL_ENVIRONMENT ? 'unknown' : 'ours';
}
