/// Strava OAuth + sync helpers.
///
/// OAuth happens entirely in the browser: we kick the user to
/// Strava's /oauth/authorize page, Strava redirects back to
/// `/settings/integrations?code=...&scope=...`, and we POST the code
/// to the `strava-import` Edge Function. The function exchanges it
/// for tokens (secret stays server-side) and backfills the last 90
/// days of activities in the same call. A subsequent "Sync now" click
/// posts `{ action: 'sync' }` to the same function.

import { sessionStore } from '../core/browser_storage';
import { PUBLIC_STRAVA_CLIENT_ID as PUBLIC_STRAVA_CLIENT_ID_ENV } from '$app/env/public';
import { sessionAccessToken } from '../core/session';
import { supabase } from '../core/supabase';
import { edgeFunctionErrorBody, edgeFunctionErrorMessage } from '../core/edge_function_error';
import { markListsStale } from '../core/list_freshness';
import { dbError } from '../core/supabase_error';
import {
	STRAVA_LOOKBACK_DEFAULT_DAYS,
	parseStravaSyncResult,
	stravaRetryAfterS,
	type StravaSyncResult,
} from './strava_sync_result';
import { stravaRefusal } from './strava_connect_error';
import {
	completeStravaCallback,
	consumeOAuthState,
	storeOAuthState,
	stravaRedirectUri,
} from './strava_oauth_callback';
import { TABLES } from '../core/schema';
import {
	parseStravaClubsResult,
	stravaClubLinkError,
	type StravaClubLinkError,
	type StravaClubsResult,
} from './strava_clubs';

// Declared optional in src/env.ts so a build without
// `PUBLIC_STRAVA_CLIENT_ID` set falls back gracefully to "not configured".
// A required declaration would fail the entire SvelteKit build.
const PUBLIC_STRAVA_CLIENT_ID = PUBLIC_STRAVA_CLIENT_ID_ENV ?? '';

/// Returns `true` when the Vite build has a public Strava client ID
/// baked in. The UI uses this to decide whether to show a real Connect
/// button or a "Strava is not configured" placeholder.
export function isStravaConfigured(): boolean {
	return Boolean(PUBLIC_STRAVA_CLIENT_ID && PUBLIC_STRAVA_CLIENT_ID !== '12345');
}

/// Generate a fresh CSRF state token using crypto.randomUUID. The
/// returned value is what the caller passes to [stravaAuthUrl] and
/// what [completeStravaOAuth] checks against on callback.
export function mintStravaOAuthState(): string {
	return crypto.randomUUID();
}

/// Build the Strava authorization URL. `approval_prompt=auto` so users
/// who already authorised the app get bounced through without a second
/// consent screen. `activity:read_all` is the scope we need to see
/// non-public runs too.
///
/// [state] is the OAuth 2.0 CSRF guard (RFC 6749 §10.12). REQUIRED —
/// without it, an attacker can forge a callback URL that links the
/// victim's session to the attacker's Strava account. The caller
/// stores it in sessionStorage via [storeStravaOAuthState] and
/// [completeStravaOAuth] checks it on return.
export function stravaAuthUrl(origin: string, state: string): string {
	const params = new URLSearchParams({
		client_id: PUBLIC_STRAVA_CLIENT_ID,
		response_type: 'code',
		redirect_uri: stravaRedirectUri(origin),
		approval_prompt: 'auto',
		scope: 'activity:read_all,read',
		state,
	});
	return `https://www.strava.com/oauth/authorize?${params.toString()}`;
}

/// Stash the OAuth state for the callback to check.
export function storeStravaOAuthState(state: string): void {
	storeOAuthState(sessionStore(), state);
}

/// Complete the OAuth flow after Strava redirects back to the app: check the
/// state, then POST the code to the Edge Function. The check and the exchange
/// are `completeStravaCallback`; this binds it to the browser. The caller
/// strips the params from `history` so a refresh doesn't re-run the exchange
/// (Strava codes are single-use).
export async function completeStravaOAuth(
	searchParams: Pick<URLSearchParams, 'get'>,
	origin: string,
): Promise<StravaSyncResult> {
	return completeStravaCallback(searchParams, origin, {
		consumeState: () => consumeOAuthState(sessionStore()),
		signedIn: async () => Boolean(await sessionAccessToken()),
		connect: (body) => {
			markListsStale('runs', 'history', 'routes');
			return supabase.functions.invoke('strava-import', { body });
		},
	});
}

/// Trigger a manual sync for an already-connected user. Safe to call
/// repeatedly; the Edge Function dedupes against already-imported
/// activity IDs.
export async function syncStrava(
	lookbackDays = STRAVA_LOOKBACK_DEFAULT_DAYS,
): Promise<StravaSyncResult> {
	markListsStale('runs', 'history', 'routes');
	const { data, error } = await supabase.functions.invoke('strava-import', {
		body: { action: 'sync', lookbackDays },
	});
	if (error) throw await stravaRefusal(error);
	return parseStravaSyncResult(data);
}

/// How many of the runner's Strava runs are still waiting for the GPS track
/// a throttled sync could not fetch (`metadata.strava_track = 'owed'`,
/// decisions § 3018). Null when the count could not be read, so the card says
/// nothing rather than a wrong number.
export async function countStravaTracksOwed(userId: string): Promise<number | null> {
	const { count, error } = await supabase
		.from(TABLES.runs)
		.select('id', { count: 'exact', head: true })
		.eq('user_id', userId)
		.eq('source', 'strava')
		.eq('metadata->>strava_track', 'owed');
	if (error) {
		console.warn('countStravaTracksOwed failed', dbError(error));
		return null;
	}
	return count ?? 0;
}

/// The signed-in runner's own Strava clubs (decisions § 1959). Only called
/// where `isStravaConfigured()` holds; not being connected comes back as a
/// status, so the caller renders nothing rather than an error. A refusal the
/// function names throws `StravaClubLinkFailure`, with the wait when Strava
/// throttled the read.
export async function fetchMyStravaClubs(): Promise<StravaClubsResult> {
	const { data, error } = await supabase.functions.invoke('strava-clubs', {
		body: { action: 'list' },
	});
	if (error) {
		const failure = await stravaClubsRefusal(error);
		if (failure.reason !== 'generic') throw failure;
		throw new Error(await edgeFunctionErrorMessage(error, 'strava_clubs_failed'));
	}
	return parseStravaClubsResult(data);
}

export class StravaClubLinkFailure extends Error {
	readonly reason: StravaClubLinkError;
	readonly retryAfterS: number | null;
	constructor(reason: StravaClubLinkError, retryAfterS: number | null = null) {
		super(reason);
		this.reason = reason;
		this.retryAfterS = retryAfterS;
	}
}

async function stravaClubsRefusal(fnError: unknown): Promise<StravaClubLinkFailure> {
	const body = await edgeFunctionErrorBody(fnError);
	return new StravaClubLinkFailure(
		stravaClubLinkError(typeof body?.error === 'string' ? body.error : null),
		// Strava's throttle sends the first; our own limiter sends the second.
		stravaRetryAfterS(body?.retry_after_s ?? body?.retry_after_seconds),
	);
}

/// Record that a Threkir club IS this Strava club. The function checks on
/// Strava that the caller administers the Strava club, and in SQL that they
/// administer the Threkir one; a refusal throws `StravaClubLinkFailure`
/// naming which.
export async function linkStravaClub(clubId: string, stravaClubId: number): Promise<void> {
	const { error } = await supabase.functions.invoke('strava-clubs', {
		body: { action: 'link', club_id: clubId, strava_club_id: stravaClubId },
	});
	if (error) throw await stravaClubsRefusal(error);
}

/// Clear a club's Strava link. Needs no Strava call, so it is a plain RPC
/// gated on the caller administering the Threkir club.
export async function unlinkStravaClub(clubId: string): Promise<void> {
	const { data, error: rpcError } = await supabase.rpc('unlink_club_strava', { p_club_id: clubId });
	if (rpcError) throw dbError(rpcError);
	if (data !== true) throw new StravaClubLinkFailure('not_club_admin');
}
