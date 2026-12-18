/// Refuses a Claude connector's token at every Edge Function but `mcp`
/// (issue #1650, decisions § 3039).
///
/// Supabase Auth's OAuth server signs a connected client's token like a
/// first-party session, so `verify_jwt` and `auth.getUser()` both accept it.
/// The database limits it through the `mcp_connector` role, but a function
/// that identifies the caller and then acts with the service role (export,
/// delete the account, checkout) would hand a third-party client the user's
/// full power. Only `mcp` serves those tokens.
///
/// The payload is read, not verified: a token that passes here still goes
/// through the function's own `getUser`, and refusing a forged one costs
/// nothing.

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
      ? payload as Record<string, unknown>
      : null;
  } catch {
    return null;
  }
}

/// True for a token issued to an OAuth client: a non-empty `client_id`, or the
/// `mcp_connector` role the custom access token hook gives one. A first-party
/// session, a publishable key, a cron secret or an unreadable value is false.
export function isConnectorToken(authorization: string | null): boolean {
  if (!authorization) return false;
  const m = authorization.match(/^\s*bearer\s+(\S+)\s*$/i);
  const payload = jwtPayload(m ? m[1] : authorization.trim());
  if (!payload) return false;
  const clientId = payload.client_id;
  if (typeof clientId === 'string' && clientId !== '') return true;
  return payload.role === 'mcp_connector';
}

export function connectorTokenRefusal(): Response {
  return Response.json(CONNECTOR_TOKEN_REFUSAL, { status: 403 });
}

/// Wraps a function's handler so a connector token is refused before the
/// handler reads anything. Goes inside withCors/withSentry, at Deno.serve:
///
///   Deno.serve(withCors(withSentry('export-data', refuseConnectorTokens(async (req) => { ... }))));
export function refuseConnectorTokens(
  handler: (req: Request) => Promise<Response> | Response,
): (req: Request) => Promise<Response> {
  return async (req: Request) => {
    if (isConnectorToken(req.headers.get('Authorization'))) return connectorTokenRefusal();
    return await handler(req);
  };
}
