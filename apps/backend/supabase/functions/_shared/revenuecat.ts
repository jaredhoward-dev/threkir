/// RevenueCat's REST API v2. The secret key must be a v2 key: v2 refuses a v1
/// key and v1 a v2 one, which is how account deletion went on calling v1 with a
/// key that could not delete (decisions § 3682).
///
/// The project id is in every dashboard URL and is not a secret. Sandbox and
/// production purchases share the one project.
const PROJECT = 'https://api.revenuecat.com/v2/projects/proj437d415d';

/// A customer is keyed by the Supabase user id every client passes as the App
/// User ID. Unlike v1, reading one that does not exist is a 404, not a create.
export function revenueCatCustomerUrl(userId: string): string {
  return `${PROJECT}/customers/${encodeURIComponent(userId)}`;
}

export function revenueCatSubscriptionsUrl(userId: string): string {
  return `${revenueCatCustomerUrl(userId)}/subscriptions?limit=100`;
}

export function revenueCatManagementUrl(subscriptionId: string): string {
  return `${PROJECT}/subscriptions/${
    encodeURIComponent(subscriptionId)
  }/authenticated_management_url`;
}
