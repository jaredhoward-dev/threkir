/// Who may reach the webhook, and what refusing everyone else costs.
///
/// Strava's deliveries all come from a few addresses, so a limit that counted
/// them answered a busy hour with 429 and lost the events once Strava's
/// redeliveries ran out (decisions § 3179). The secret is therefore compared
/// first, and only a wrong guess is counted, as `refresh-tokens` does (decisions
/// § 973). A request carrying no guess is refused at no cost. The limit never slowed
/// down a caller holding the right secret, and a secret of at least 32 random
/// characters cannot be found by guessing at any rate; it bounds how much
/// refused traffic one address may send. A refusal reads no body.

import { checkRateLimit, ipBucketKey, type RateLimitClient } from '../_shared/rate_limit.ts';
import { timingSafeEqual, WEBHOOK_SECRET_HEADER } from '../_shared/webhook_security.ts';

/// The answer to a caller who failed a credential check: 403, or 429 past 60
/// guesses an hour from one address, or 503 when the count could not be kept.
export async function refuseUncredentialed(
	req: Request,
	guess: string | null,
	limiter: RateLimitClient,
): Promise<Response> {
	if (guess) {
		const denied = await checkRateLimit(
			limiter,
			await ipBucketKey(req),
			'strava-webhook:anon',
			60,
			3600,
			{ failClosed: true },
		);
		if (denied) return denied;
	}
	return Response.json({ error: 'forbidden' }, { status: 403 });
}

/// Null when the request carries the webhook secret.
export async function secretRefusal(
	req: Request,
	webhookSecret: string,
	limiter: RateLimitClient,
): Promise<Response | null> {
	// Header first, and NOT as a preference among equals: if a caller
	// supplies the header it is the value we judge, so a wrong header
	// can't fall through to a second attempt at the query param.
	const headerSecret = req.headers.get(WEBHOOK_SECRET_HEADER);
	const suppliedSecret = headerSecret ?? new URL(req.url).searchParams.get('secret');
	if (!suppliedSecret || !timingSafeEqual(suppliedSecret, webhookSecret)) {
		return await refuseUncredentialed(req, suppliedSecret, limiter);
	}
	return null;
}
