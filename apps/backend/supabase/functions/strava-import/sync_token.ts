// Which access token a sync walks with, and what a failed refresh means.
//
// A refresh Strava refused for good (the grant is dead) and one that failed
// for now (a throttle, an outage, no answer) both come back as no token. Only
// the first is a reason to tell the runner to connect again.

import type { StravaRefreshFailureReason } from '../_shared/strava.ts';

export const SYNC_REFRESH_WINDOW_MS = 300_000;

export type SyncToken =
	| { kind: 'ok'; accessToken: string }
	| { kind: 'reconnect' }
	| { kind: 'unavailable' };

export interface StoredSyncTokens {
	access_token: string | null;
	refresh_token: string | null;
	token_expiry: string | null;
}

export type SyncRefresh = (
	refreshToken: string,
	onPermanentFailure: (reason: StravaRefreshFailureReason) => Promise<void>,
) => Promise<string | null>;

export async function accessTokenForSync(
	stored: StoredSyncTokens,
	refresh: SyncRefresh,
	now: number = Date.now(),
): Promise<SyncToken> {
	const accessToken = stored.access_token ?? '';
	if (!stored.token_expiry) return { kind: 'ok', accessToken };
	const expiryMs = new Date(stored.token_expiry).getTime();
	if (now + SYNC_REFRESH_WINDOW_MS <= expiryMs) return { kind: 'ok', accessToken };

	const grant = { refused: false };
	let refreshed: string | null = null;
	try {
		refreshed = await refresh(stored.refresh_token ?? '', () => {
			grant.refused = true;
			return Promise.resolve();
		});
	} catch (_) {
		refreshed = null;
	}
	if (refreshed) return { kind: 'ok', accessToken: refreshed };
	if (grant.refused) return { kind: 'reconnect' };
	// The stored token is still good for the minutes it has left.
	if (accessToken && now < expiryMs) return { kind: 'ok', accessToken };
	return { kind: 'unavailable' };
}
