import type { DbClient } from '../_shared/database.ts';
import { refreshStravaToken } from '../_shared/strava.ts';
import { stravaClient } from '../_shared/strava_client.ts';

/// How long the sweep leaves a link alone after Strava refused its refresh and
/// the link was kept. The runner's own Sync does not wait for it. The worker's
/// `refusedRefreshBackoff`.
const REFUSED_REFRESH_BACKOFF_MS = 86_400_000;

/// Proactively refresh Strava integrations whose access token expires within
/// the hour. Deprecated rollback path — production runs the Go worker's
/// `token_refresh` dispatch (migration 20260821_001) — but kept in lockstep
/// with the CAS-protected on-demand + webhook paths by delegating each
/// per-integration refresh to `refreshStravaToken`. That helper's
/// compare-and-swap (keyed on the refresh token we read pre-Strava-call) is
/// what stops a concurrent refresh from overwriting the winner's freshly
/// rotated vault row with a stale-old token. A refusal goes to
/// `record_integration_refresh_refusal`, which ends the link or backs it off for
/// a day, and only while it still holds the token that was refused (decisions
/// § 3366). With no Strava credentials nothing is read or refreshed (§ 3357).
export async function refreshExpiringStravaTokens(
	supabase: DbClient,
): Promise<{ refreshed: number }> {
	if (!stravaClient()) {
		console.error('refresh-tokens: STRAVA_CLIENT_ID or STRAVA_CLIENT_SECRET is not set; nothing was refreshed');
		return { refreshed: 0 };
	}
	const { data: expiring } = await supabase
		.from('integrations')
		.select('id, user_id')
		.eq('provider', 'strava')
		.is('disconnected_at', null)
		.lt('token_expiry', new Date(Date.now() + 3600_000).toISOString())
		.or(
			'refresh_refused_at.is.null,refresh_refused_at.lt.' +
				new Date(Date.now() - REFUSED_REFRESH_BACKOFF_MS).toISOString(),
		)
		.order('refresh_refused_at', { ascending: true, nullsFirst: true })
		.order('token_expiry', { ascending: true })
		.limit(500);

	let refreshed = 0;

	for (const integration of expiring ?? []) {
		const { data: tokenRows, error: tokenErr } = await supabase.rpc('get_integration_tokens', {
			p_user_id: integration.user_id,
			p_provider: 'strava',
		});
		if (tokenErr || !tokenRows || tokenRows.length === 0) continue;
		const refreshToken = tokenRows[0]?.refresh_token;
		if (!refreshToken) continue;

		const recordRefusal = async (endsLink: boolean) => {
			const { error } = await supabase.rpc('record_integration_refresh_refusal', {
				p_user_id: integration.user_id,
				p_provider: 'strava',
				p_refused_refresh_token: refreshToken,
				p_ends_link: endsLink,
			});
			if (error) console.error('refresh-tokens: refusal not recorded (code):', error.code ?? 'unknown');
		};
		const accessToken = await refreshStravaToken(
			supabase,
			integration.user_id,
			refreshToken,
			() => recordRefusal(true),
			() => recordRefusal(false),
			// No waiting on up to 500 links: the write compares the token itself,
			// and the winning store takes back an end it lost to (§ 3366).
			[],
		);
		if (accessToken) refreshed++;
	}

	return { refreshed };
}
