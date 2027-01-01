/// The RevenueCat REST v1 customer, keyed by the Supabase user id every client
/// passes as the App User ID. GET reads it (and CREATES it when absent, so ask
/// only about someone who has bought something); DELETE erases it. Both need a
/// v1 secret key: a v2 key is refused here.
export function revenueCatSubscriberUrl(userId: string): string {
  return `https://api.revenuecat.com/v1/subscribers/${encodeURIComponent(userId)}`;
}
