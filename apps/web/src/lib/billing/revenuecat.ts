/// RevenueCat hosted-checkout wrapper.
///
/// Pro checkout and subscription management both run through RevenueCat's
/// HOSTED redirect surfaces — a Web Paywall Link for purchase and the
/// customer portal for management — rather than the embedded
/// `@revenuecat/purchases-js` SDK. The SDK shipped ~178 KB gzipped into
/// the `/settings/upgrade` bundle for two one-shot redirects; a hosted
/// link does the same job with zero client JS. See
/// docs/features/paywall.md § "Client → RevenueCat SDK" + decisions.md.
///
/// The CTA on `/settings/upgrade` renders only where `webCheckoutAvailable()`
/// holds. Without a usable link (local dev, previews, and production until
/// web checkout goes live) a sellable Pro is sold through the iPhone app's
/// In-App Purchase alone, and the page says so rather than rendering a buy
/// button that cannot take payment (decisions § 1826).
///
/// Production flow:
///   1. The buyer is redirected to the Web Paywall Link with their
///      Supabase user id appended, so RevenueCat keys the purchase to the
///      same identity the webhook sees (`app_user_id`).
///   2. On success RevenueCat sends the buyer to the Redirect URL saved on
///      the purchase link (paywall.md); the `revenuecat-webhook` Edge
///      Function flips `subscription_tier` server-side, and the page
///      refetches the profile on load.
///   3. Management opens the subscriber's own hosted page, which the
///      `manage-subscription` Edge Function looks up for them.
///
/// URL construction lives in the `$app/env`-free `revenuecat_links.ts` so it
/// stays unit-testable; this module is the thin env-reading shell.

import {
	PUBLIC_REVENUECAT_WEB_CHECKOUT_URL,
	PUBLIC_SUPABASE_URL,
} from '$app/env/public';

import { edgeFunctionErrorMessage } from '../core/edge_function_error';
import { supabase } from '../core/supabase';
import {
	buildCheckoutUrl,
	checkoutBaseProblem,
	PRO_PACKAGE_IDS,
	sandboxCheckoutAllowed,
	type ProPlan,
} from './revenuecat_links';

// Declared optional in src/env.ts rather than required, so an unconfigured
// build returns an empty string and `webCheckoutAvailable()` reports false,
// instead of failing the SvelteKit build with `env_invalid`.
//
// The checkout base is the project's Web Paywall Link of the form
// `https://pay.rev.cat/<token>`; `<token>` is a public, per-project value
// from the RevenueCat dashboard. It is public by design (a URL a browser is
// redirected to), so the PUBLIC_ prefix is correct.
const CHECKOUT_BASE = PUBLIC_REVENUECAT_WEB_CHECKOUT_URL ?? '';
const CHECKOUT_OPTIONS = {
	allowSandbox: sandboxCheckoutAllowed(import.meta.env.DEV, PUBLIC_SUPABASE_URL),
};

/// Whether this build can take a Pro payment on the web. Fail-closed: an
/// unset link and a malformed one (not https, not pay.rev.cat, a placeholder
/// token) both answer false, by the same `checkoutBaseProblem` test the
/// release guard applies. A sandbox link counts only on a local dev server.
export function webCheckoutAvailable(): boolean {
	return checkoutBaseProblem(CHECKOUT_BASE, CHECKOUT_OPTIONS) === null;
}

/// Build the Pro hosted-checkout URL for a specific Supabase user id,
/// preselecting the package for `plan`. Returns `null` when
/// `webCheckoutAvailable()` is false, so the caller can fail closed.
export function proCheckoutUrl(userId: string, plan: ProPlan, returnUrl?: string): string | null {
	return buildCheckoutUrl(CHECKOUT_BASE, userId, returnUrl, PRO_PACKAGE_IDS[plan], CHECKOUT_OPTIONS);
}

/// The signed-in person's own subscription page. RevenueCat has no shared
/// portal address, so the `manage-subscription` Edge Function looks theirs up.
/// Null when they hold no store subscription; throws when it could not be read.
export async function managementUrl(): Promise<string | null> {
	const { data, error } = await supabase.functions.invoke('manage-subscription', { body: {} });
	if (error) throw new Error(await edgeFunctionErrorMessage(error, 'manage_subscription_failed'));
	const url = (data as { url?: unknown } | null)?.url;
	return typeof url === 'string' ? url : null;
}
