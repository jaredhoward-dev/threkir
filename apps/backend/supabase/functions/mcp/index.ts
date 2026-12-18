/// Claude connector: a remote MCP server over Streamable HTTP (issue #1650).
///   POST /functions/v1/mcp                                       MCP requests
///   GET  /functions/v1/mcp/.well-known/oauth-protected-resource  RFC 9728
///
/// Supabase Auth's OAuth 2.1 server is the authorization server; Claude signs
/// the user in there and calls this function with the access token it gets.
/// `verify_jwt = false` in config.toml because Claude's first call carries no
/// token and must get the 401 + `WWW-Authenticate` that starts sign-in, which
/// the platform gate would answer without the header. handler.ts is the gate.
///
/// Reads run as the user, through a supabase-js client carrying their token,
/// so RLS applies. This function never holds the secret key: handler.test.ts
/// fails if it ever imports it.

import { createClient } from 'npm:@supabase/supabase-js@2.120.0';
import type { Database } from '../_shared/database.ts';
import { publishableKey } from '../_shared/api_keys.ts';
import { withSentry } from '../_shared/sentry.ts';
import { makeMcpHandler, type SessionCheck } from './handler.ts';
import { EXCLUDED_RUN_SOURCES, resourceUrl, type RunRow, sessionCheckFromStatus } from './lib.ts';

const DEFAULT_ALLOWED_ORIGINS = ['https://claude.ai', 'https://claude.com'];

/// Claude's own discovery and token calls time out at 10 s; leave room.
const AUTH_CHECK_TIMEOUT_MS = 5_000;

const supabaseUrl = Deno.env.get('SUPABASE_URL')!;

function userClient(token: string) {
  return createClient<Database>(supabaseUrl, publishableKey(), {
    global: { headers: { Authorization: `Bearer ${token}` } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
}

const handler = makeMcpHandler({
  enabled: Deno.env.get('MCP_CONNECTOR_ENABLED') === 'true',
  resource: resourceUrl(Deno.env.get('API_EXTERNAL_URL') ?? supabaseUrl),
  allowedOrigins: (Deno.env.get('MCP_ALLOWED_ORIGINS') ?? DEFAULT_ALLOWED_ORIGINS.join(','))
    .split(',')
    .map((o) => o.trim())
    .filter(Boolean),
  // A raw call, not supabase-js `auth.getUser`: that one reports Auth's 403
  // `session_not_found` (a revoked grant) as a 400 AuthSessionMissingError,
  // indistinguishable from a malformed request.
  checkSession: async (token): Promise<SessionCheck> => {
    const res = await fetch(`${supabaseUrl}/auth/v1/user`, {
      headers: { apikey: publishableKey(), Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(AUTH_CHECK_TIMEOUT_MS),
    });
    await res.body?.cancel();
    return sessionCheckFromStatus(res.status);
  },
  listRecentRuns: async (token, userId, { sinceIso, limit }) => {
    const { data, error } = await userClient(token)
      .from('runs')
      .select('id, started_at, activity_type, distance_m, duration_s, elevation_gain_m, is_dnf, source')
      .eq('user_id', userId)
      .gte('started_at', sinceIso)
      .not('source', 'in', `(${EXCLUDED_RUN_SOURCES.join(',')})`)
      .order('started_at', { ascending: false })
      .limit(limit);
    if (error) throw new Error(error.code ?? 'runs_read_failed');
    return (data ?? []) as RunRow[];
  },
});

Deno.serve(withSentry('mcp', handler));
