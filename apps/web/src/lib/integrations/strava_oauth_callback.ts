/// The Strava OAuth callback, with everything it reaches passed in.
///
/// `strava.ts` binds this to sessionStorage, the session and the shared
/// client; it imports `$app/env/public`, so nothing in it runs under
/// `tsx --test`. The state check and the exchange live here so they do
/// (decisions § 3345).

import { AppError } from '../core/app_error';
import { stravaRefusal } from './strava_connect_error';
import { parseStravaSyncResult, type StravaSyncResult } from './strava_sync_result';

/// Same-tab sessionStorage is the scope of the CSRF check: the tab that left
/// for Strava is the tab that must come back.
export const STRAVA_OAUTH_STATE_KEY = 'strava_oauth_state';

type StateStore = Pick<Storage, 'getItem' | 'setItem' | 'removeItem'>;

/// Safari private mode refuses the write; the callback then finds no state
/// and refuses, which sends the runner round again.
export function storeOAuthState(store: StateStore | null, state: string): void {
	try {
		store?.setItem(STRAVA_OAUTH_STATE_KEY, state);
	} catch {
		/* the callback refuses a missing state */
	}
}

/// Read and clear in one step, whatever the caller then decides: a state is
/// good for one callback. The removal has its own try so a read that threw
/// still clears it.
export function consumeOAuthState(store: StateStore | null): string | null {
	let stored: string | null = null;
	try {
		stored = store?.getItem(STRAVA_OAUTH_STATE_KEY) ?? null;
	} catch {
		stored = null;
	}
	try {
		store?.removeItem(STRAVA_OAUTH_STATE_KEY);
	} catch {
		/* nothing to clear */
	}
	return stored;
}

export function stravaRedirectUri(origin: string): string {
	return `${origin}/settings/integrations`;
}

type Params = Pick<URLSearchParams, 'get'>;

/// Strava comes back with `code` when the runner allowed access and with
/// `error` (and no `code`) when they did not. Both echo `state`; an `error`
/// with none is not Strava's.
export function isStravaOAuthCallback(params: Params): boolean {
	return params.get('code') !== null || (params.get('error') !== null && params.get('state') !== null);
}

export interface StravaConnectBody {
	action: 'connect';
	code: string;
	scope: string;
	redirect_uri: string;
}

/// What to send the function for this callback, or the refusal to show.
/// `stashed` is the state this tab stored before it left for Strava.
///
/// RFC 6749 § 10.12: the state Strava echoes must be the one stored. With
/// none stored (sessionStorage cleared, Safari private mode, a callback URL
/// this tab never asked for) or a different one, the code is not sent: a
/// forged callback would link this session to someone else's Strava account.
export function stravaConnectRequest(
	params: Params,
	origin: string,
	stashed: string | null,
): StravaConnectBody {
	// `error` is whatever the callback URL carried, so it picks the sentence
	// and is never shown.
	const error = params.get('error');
	if (error) {
		throw new AppError(
			error === 'access_denied'
				? 'settingsIntegrations.stravaErrDenied'
				: 'settingsIntegrations.stravaErrCodeRejected',
			{ message: `strava_oauth_error: ${error}` },
		);
	}
	const code = params.get('code');
	if (!code) {
		throw new AppError('settingsIntegrations.stravaErrCodeRejected', {
			message: 'strava_oauth_missing_code',
		});
	}
	if (!stashed || stashed !== (params.get('state') ?? '')) {
		throw new AppError('settingsIntegrations.stravaErrStateMismatch', {
			message: 'strava_oauth_state_mismatch',
		});
	}
	// The function checks `redirect_uri` against its allow-list.
	return {
		action: 'connect',
		code,
		scope: params.get('scope') ?? '',
		redirect_uri: stravaRedirectUri(origin),
	};
}

export interface StravaCallbackDeps {
	consumeState: () => string | null;
	signedIn: () => Promise<boolean>;
	connect: (body: StravaConnectBody) => Promise<{ data: unknown; error: unknown }>;
}

/// The state is consumed before anything is decided, so a denied or
/// malformed callback spends it too.
export async function completeStravaCallback(
	params: Params,
	origin: string,
	deps: StravaCallbackDeps,
): Promise<StravaSyncResult> {
	const body = stravaConnectRequest(params, origin, deps.consumeState());
	if (!(await deps.signedIn())) throw new Error('Not signed in');
	const { data, error } = await deps.connect(body);
	// The function answers a stable code (`strava-import/connect_errors.ts`);
	// the card words the ones it knows and never shows the code itself.
	if (error) throw await stravaRefusal(error);
	// Graded, not cast: a body that says nothing about `complete` must not
	// render as a finished import. See `strava_sync_result.ts`.
	return parseStravaSyncResult(data);
}
