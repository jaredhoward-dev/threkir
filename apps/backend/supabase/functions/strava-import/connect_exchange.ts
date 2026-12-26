// The code-for-tokens exchange of a Strava connect.
//
// Strava's answer is checked before anything reads it: the handler goes on to
// `tokens.athlete.id`, the Vault write and the scope gate, and a 200 that is
// not a token set would throw there as a 500 instead of the coded refusal
// (decisions § 3345). Never throws, and never logs or returns Strava's body:
// it can echo the client id and the code.

import type { StravaClient } from '../_shared/strava_client.ts';
import type { StravaTokens } from '../_shared/strava.ts';

export type CodeExchange =
	| { ok: true; tokens: StravaTokens }
	| { ok: false; reason: 'refused'; status: number }
	| { ok: false; reason: 'unreachable' | 'malformed' };

export async function exchangeStravaCode(
	code: string,
	client: StravaClient,
	fetchImpl: typeof fetch = fetch,
): Promise<CodeExchange> {
	let response: Response;
	try {
		response = await fetchImpl('https://www.strava.com/oauth/token', {
			method: 'POST',
			headers: { 'Content-Type': 'application/json' },
			body: JSON.stringify({
				client_id: client.id,
				client_secret: client.secret,
				code,
				grant_type: 'authorization_code',
			}),
		});
	} catch (_) {
		return { ok: false, reason: 'unreachable' };
	}
	if (!response.ok) {
		await response.body?.cancel();
		return { ok: false, reason: 'refused', status: response.status };
	}
	let body: unknown;
	try {
		body = await response.json();
	} catch (_) {
		return { ok: false, reason: 'malformed' };
	}
	const tokens = tokenSet(body);
	return tokens ? { ok: true, tokens } : { ok: false, reason: 'malformed' };
}

function tokenSet(body: unknown): StravaTokens | null {
	if (body === null || typeof body !== 'object') return null;
	const b = body as Record<string, unknown>;
	const athlete = b.athlete as { id?: unknown } | null | undefined;
	if (typeof b.access_token !== 'string' || b.access_token === '') return null;
	if (typeof b.refresh_token !== 'string' || b.refresh_token === '') return null;
	if (typeof b.expires_at !== 'number' || !Number.isFinite(b.expires_at)) return null;
	if (typeof athlete?.id !== 'number' || !Number.isSafeInteger(athlete.id)) return null;
	if (b.scope !== undefined && typeof b.scope !== 'string') return null;
	return {
		access_token: b.access_token,
		refresh_token: b.refresh_token,
		expires_at: b.expires_at,
		athlete: { id: athlete.id },
		...(typeof b.scope === 'string' ? { scope: b.scope } : {}),
	};
}
