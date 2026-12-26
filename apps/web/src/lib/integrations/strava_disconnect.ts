/// What the `strava-import` Edge Function's `disconnect` answers, and how
/// much of it a client may claim (decisions § 3348).
///
/// `200 { ok: true, strava_deauth }` means the link and tokens are gone here.
/// `strava_deauth` is the separate question of whether Strava ended its side:
/// `ok` it did, `skipped` there was nothing of this account's to end,
/// `failed` it may not have. Only the first two earn a plain "disconnected";
/// anything else, an absent field included, says the app may still be listed
/// at Strava. A needless mention costs a look at one page; a missing one
/// leaves an access the runner believes is gone.
///
/// TS↔Dart parity pair with
/// `packages/core_models/lib/src/strava_disconnect.dart`, except
/// `stravaDisconnectRefusal`, which is web-only wording.

import { AppError } from '../core/app_error';
import { edgeFunctionErrorCode } from '../core/edge_function_error';
import { stravaRefusal } from './strava_connect_error';

/// Where an athlete revokes an app's access themselves.
export const STRAVA_APPS_URL = 'https://www.strava.com/settings/apps';

export type DisconnectOutcome = 'done' | 'grant_may_remain';

export function stravaDisconnectOutcome(data: unknown): DisconnectOutcome {
	if (data === null || typeof data !== 'object' || Array.isArray(data)) return 'grant_may_remain';
	const deauth = (data as Record<string, unknown>).strava_deauth;
	return deauth === 'ok' || deauth === 'skipped' ? 'done' : 'grant_may_remain';
}

/// The refusals (`500`) that leave the link in place: the tokens could not be
/// dropped, or the row could not be stamped. Trying again is the repair.
export function isStravaDisconnectUnfinished(code: string | null | undefined): boolean {
	return code === 'vault_cleanup_failed' || code === 'stamp_failed';
}

/// What to throw for a disconnect that failed: the unfinished case in its own
/// words, everything else as any other `strava-import` refusal.
export async function stravaDisconnectRefusal(fnError: unknown): Promise<unknown> {
	const code = await edgeFunctionErrorCode(fnError);
	if (code && isStravaDisconnectUnfinished(code)) {
		return new AppError('settingsIntegrations.stravaErrDisconnectUnfinished', { message: code });
	}
	return stravaRefusal(fnError);
}
