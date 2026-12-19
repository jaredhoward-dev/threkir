// The web server's twin of apps/backend/supabase/functions/_shared/connector_token.ts
// (issue #1650, decisions § 3039): a Claude connector's OAuth token is signed
// like a first-party session, so `auth.getUser` accepts it. The coach, route
// and plan endpoints refuse it; only the `mcp` Edge Function serves one. The
// payload is read, not verified: the handler still asks Auth who the bearer is.

export const CONNECTOR_TOKEN_REFUSAL = {
	error: 'connector_token_not_allowed',
	message:
		'This token was issued to a connected app and can only be used with the Threkir connector. Sign in to Threkir to do this.',
} as const;

function jwtPayload(token: string): Record<string, unknown> | null {
	const parts = token.split('.');
	if (parts.length !== 3) return null;
	try {
		const b64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
		const payload: unknown = JSON.parse(atob(b64 + '='.repeat((4 - (b64.length % 4)) % 4)));
		return payload && typeof payload === 'object' && !Array.isArray(payload)
			? (payload as Record<string, unknown>)
			: null;
	} catch {
		return null;
	}
}

/// True for a token issued to an OAuth client: a non-empty `client_id`, or the
/// `mcp_connector` role the custom access token hook gives one. Takes the bare
/// token `parseAuthHeader` returns, or a whole `Bearer` header.
export function isConnectorToken(token: string | null | undefined): boolean {
	if (!token) return false;
	const m = token.match(/^\s*bearer\s+(\S+)\s*$/i);
	const payload = jwtPayload(m ? m[1] : token.trim());
	if (!payload) return false;
	const clientId = payload.client_id;
	if (typeof clientId === 'string' && clientId !== '') return true;
	return payload.role === 'mcp_connector';
}
