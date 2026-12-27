/// The words for a Strava throttle's wait, slotted into the sentences that
/// report one. The lookup arrives as an argument, as in
/// `i18n/rate_limit_message.ts`.

import type { Translate } from '../i18n/rate_limit_message';
import { STRAVA_CLUB_LINK_ERROR_KEYS, type StravaClubLinkError } from './strava_clubs';
import { stravaRetryWait } from './strava_sync_result';

export function stravaWaitText(m: Translate, retryAfterS: number | null): string {
	const wait = stravaRetryWait(retryAfterS);
	switch (wait.unit) {
		case 'minutes':
			return m('settingsIntegrations.stravaWaitMinutes', { n: wait.n });
		case 'hours':
			return m('settingsIntegrations.stravaWaitHours', { n: wait.n });
		case 'unknown':
			return m('settingsIntegrations.stravaWaitUnknown');
	}
}

/// The sentence for a club link that was refused, shared by the clubs list and
/// the create page.
export function stravaClubLinkErrorText(
	m: Translate,
	failure: { reason: StravaClubLinkError; retryAfterS: number | null },
): string {
	return m(STRAVA_CLUB_LINK_ERROR_KEYS[failure.reason], { wait: stravaWaitText(m, failure.retryAfterS) });
}

/// The sentence for a clubs list that did not load: the refusal's own words
/// when the function named one, otherwise the plain load failure.
export function stravaClubsLoadErrorText(
	m: Translate,
	failure: { reason: StravaClubLinkError; retryAfterS: number | null } | null,
): string {
	if (failure === null || failure.reason === 'generic') return m('stravaClubs.loadError');
	return stravaClubLinkErrorText(m, failure);
}
