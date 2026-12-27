// What a refused refresh at Strava's token endpoint was about. Strava answers a
// bad client id or secret with a 4xx too, and that says nothing about the
// runner's grant, so the status alone must never end a link (decisions § 3357).
// Twin of the worker's strava_refresh_refusal.go, held to it by
// fixtures/strava_refresh_refusals.json.

export interface StravaRefreshRefusal {
	/// The answer names the refresh token, and not our application.
	grantRefused: boolean;
	/// What it names, for the log. Identifiers only, never a value.
	names: string;
}

const IDENTIFIER = /^\w{1,40}$/;

const identifier = (v: unknown): string => (typeof v === 'string' && IDENTIFIER.test(v) ? v : '');

export function readStravaRefreshRefusal(status: number, body: string): StravaRefreshRefusal {
	let parsed: { error?: unknown; errors?: unknown } | null = null;
	try {
		parsed = JSON.parse(body);
	} catch (_) {
		/* not JSON: it names nothing */
	}
	const oauthError = identifier(parsed?.error);
	const named = (Array.isArray(parsed?.errors) ? parsed.errors : []).map((e) => ({
		resource: identifier(e?.resource),
		field: identifier(e?.field),
	}));
	const refusal = status >= 400 && status < 500 && status !== 408 && status !== 425 && status !== 429;
	return {
		grantRefused: refusal &&
			!named.some((n) => n.resource === 'Application') &&
			(oauthError === 'invalid_grant' || named.some((n) => n.resource === 'RefreshToken')),
		names: [oauthError, ...named.map((n) => [n.resource, n.field].filter(Boolean).join('.'))]
			.filter(Boolean)
			.slice(0, 4)
			.join(' ') || 'nothing',
	};
}
