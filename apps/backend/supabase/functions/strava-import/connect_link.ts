// Who may hold a Strava athlete, and which grant a connect may revoke.
//
// A Strava deauthorize revokes the athlete's grant to this app as a whole,
// not one token, so every decision below turns on who else holds the athlete
// live. One live account per athlete is the rule (decisions § 2622,
// `integrations_live_external_id_uniq`); these helpers keep a connect from
// breaking it and from revoking a grant someone still uses.

import type { AthleteHolders, StravaDeauthOutcome } from '../_shared/strava_disconnect.ts';
import { deauthorizeStravaToken } from '../_shared/strava_disconnect.ts';

export type ConnectLinkDecision = 'proceed' | 'already_linked' | 'lookup_failed';

/// Whether [userId] may link an athlete whose live holders are [holders].
/// A failed lookup refuses: the index may not exist yet where duplicates
/// predate it, so the lookup is the only guard there.
export function connectLinkDecision(userId: string, holders: AthleteHolders): ConnectLinkDecision {
	if (holders.status === 'lookup_failed') return 'lookup_failed';
	return holders.userIds.some((id) => id !== userId) ? 'already_linked' : 'proceed';
}

/// Whether a grant just issued without the scope we need may be revoked
/// before refusing. Only when nobody, the caller included, holds the athlete
/// live: otherwise the revoke would cut that live link off too.
export function mayDeauthorizeRefusedGrant(holders: AthleteHolders): boolean {
	return holders.status === 'ok' && holders.userIds.length === 0;
}

export type PreviousGrant = {
	externalId: string;
	accessToken: string | null;
	refreshToken: string | null;
	tokenExpiry: string | null;
};

/// Whether the caller's previous grant should be revoked once a reconnect
/// has stored the new one. Not when it is the same athlete (Strava's new
/// tokens replace the old, and a revoke would kill the new ones too), and
/// not when another live integration still holds the old athlete.
export function mayDeauthorizePreviousGrant(
	userId: string,
	previous: PreviousGrant | null,
	newAthleteId: string,
	previousHolders: AthleteHolders,
): boolean {
	if (!previous || !previous.accessToken) return false;
	if (previous.externalId === newAthleteId) return false;
	if (previousHolders.status !== 'ok') return false;
	return previousHolders.userIds.every((id) => id === userId);
}

/// Revoke the previous grant, refreshing its access token first when it has
/// expired (an expired token is refused by /oauth/deauthorize and the grant
/// would outlive the reconnect). The refreshed token is used once and never
/// stored: Vault already holds the new connection's tokens. Never throws.
export async function deauthorizePreviousGrant(
	previous: PreviousGrant,
	client: { id: string | undefined; secret: string | undefined },
	now: number = Date.now(),
	fetchImpl: typeof fetch = fetch,
): Promise<StravaDeauthOutcome> {
	let accessToken = previous.accessToken;
	const expiry = previous.tokenExpiry ? new Date(previous.tokenExpiry).getTime() : NaN;
	if (previous.refreshToken && Number.isFinite(expiry) && now + 60_000 > expiry) {
		try {
			const r = await fetchImpl('https://www.strava.com/oauth/token', {
				method: 'POST',
				headers: { 'Content-Type': 'application/json' },
				body: JSON.stringify({
					client_id: client.id,
					client_secret: client.secret,
					grant_type: 'refresh_token',
					refresh_token: previous.refreshToken,
				}),
			});
			if (r.ok) {
				const body = (await r.json()) as { access_token?: unknown };
				if (typeof body.access_token === 'string' && body.access_token) accessToken = body.access_token;
			} else {
				await r.body?.cancel();
			}
		} catch (_) {
			// Best effort: fall through with the stored token.
		}
	}
	return deauthorizeStravaToken(accessToken, fetchImpl);
}
