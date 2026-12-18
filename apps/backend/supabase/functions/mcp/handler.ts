/// Request handler for the Claude connector's MCP endpoint, factored out of
/// index.ts behind injected deps (token check, data reads) so handler.test.ts
/// drives discovery, the 401 handshake and every tool with no stack.
///
/// Off unless MCP_CONNECTOR_ENABLED is `true` (apps/backend/ops/prod_config.json
/// `function_env` turns it on in production, with its sign-off).
///
/// Order: the protected resource metadata is public; everything else needs a
/// Bearer token that Auth accepts (signature and a live session, so a revoked
/// grant stops at once rather than when its access token expires) AND that
/// carries `client_id` (an OAuth client's, not a first-party app session's).
/// A refusal is a 401 with `WWW-Authenticate: Bearer resource_metadata=…`,
/// which is what starts Claude's sign-in.
///
/// The user id comes from the verified token only, never from a tool
/// argument, and every read filters on it explicitly: the coach-read policy
/// on `runs` would otherwise hand a coach's connector their athletes' runs.

import {
  type AuthInfo,
  createMcpHandler,
  fromJsonSchema,
  McpServer,
  OAuthError,
  OAuthErrorCode,
  requireBearerAuth,
} from 'npm:@modelcontextprotocol/server@2.5.0';
import {
  connectorClaims,
  isProtectedResourceMetadataPath,
  originAllowed,
  protectedResourceMetadata,
  protectedResourceMetadataUrl,
  RECENT_RUNS_DEFAULT_DAYS,
  RECENT_RUNS_DEFAULT_LIMIT,
  RECENT_RUNS_MAX_DAYS,
  RECENT_RUNS_MAX_LIMIT,
  type RunRow,
  summarizeRun,
} from './lib.ts';

export const SERVER_VERSION = '0.1.0';

export type SessionCheck = 'live' | 'invalid';

export interface McpDeps {
  /// MCP_CONNECTOR_ENABLED, off unless set to `true`. Off, every path is a
  /// 404, discovery included, so Claude finds nothing to connect to.
  enabled: boolean;
  resource: string;
  allowedOrigins: readonly string[];
  /// Asks Auth whether the token is valid and its session still exists.
  /// Throws on an infrastructure failure (answered 500, never 401, so a
  /// blip does not send Claude back through sign-in).
  checkSession: (token: string) => Promise<SessionCheck>;
  listRecentRuns: (
    token: string,
    userId: string,
    opts: { sinceIso: string; limit: number },
  ) => Promise<RunRow[]>;
  now?: () => number;
}

interface ConnectorAuth extends AuthInfo {
  extra: { userId: string };
}

function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', 'X-Content-Type-Options': 'nosniff', ...headers },
  });
}

function connectorAuth(auth: AuthInfo | undefined): ConnectorAuth {
  const userId = (auth?.extra as { userId?: unknown } | undefined)?.userId;
  if (!auth || typeof userId !== 'string') throw new Error('tool called without a verified connector token');
  return auth as ConnectorAuth;
}

function buildServer(deps: McpDeps, now: () => number): McpServer {
  const server = new McpServer({ name: 'threkir', title: 'Threkir', version: SERVER_VERSION });

  server.registerTool(
    'list_recent_runs',
    {
      title: 'Recent runs',
      description:
        'Lists your recent runs and other activities, newest first, as summaries: date, activity type, distance, duration, pace, elevation gain and whether it was a DNF. Apple Health and Health Connect workouts are not included.',
      inputSchema: fromJsonSchema<{ days?: number; limit?: number }>({
        type: 'object',
        properties: {
          days: {
            type: 'integer',
            minimum: 1,
            maximum: RECENT_RUNS_MAX_DAYS,
            description: `How many days back to look (default ${RECENT_RUNS_DEFAULT_DAYS}).`,
          },
          limit: {
            type: 'integer',
            minimum: 1,
            maximum: RECENT_RUNS_MAX_LIMIT,
            description: `Most runs to return (default ${RECENT_RUNS_DEFAULT_LIMIT}).`,
          },
        },
        additionalProperties: false,
      }),
      annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const days = args.days ?? RECENT_RUNS_DEFAULT_DAYS;
      const limit = args.limit ?? RECENT_RUNS_DEFAULT_LIMIT;
      const sinceIso = new Date(now() - days * 86_400_000).toISOString();
      const rows = await deps.listRecentRuns(auth.token, auth.extra.userId, { sinceIso, limit });
      const runs = rows.map(summarizeRun);
      const text = runs.length === 0
        ? `No runs in the last ${days} days.`
        : JSON.stringify({ days, runs });
      return { content: [{ type: 'text', text }], structuredContent: { days, runs } };
    },
  );

  return server;
}

export function makeMcpHandler(deps: McpDeps): (req: Request) => Promise<Response> {
  const now = deps.now ?? Date.now;
  const prmUrl = protectedResourceMetadataUrl(deps.resource);
  const prm = protectedResourceMetadata(deps.resource);
  const mcp = createMcpHandler(() => buildServer(deps, now));

  const gate = requireBearerAuth({
    resourceMetadataUrl: prmUrl,
    verifier: {
      async verifyAccessToken(token: string): Promise<ConnectorAuth> {
        const claims = connectorClaims(token);
        if (!claims) throw new OAuthError(OAuthErrorCode.InvalidToken, 'Not a Threkir connector token');
        if ((await deps.checkSession(token)) !== 'live') {
          throw new OAuthError(OAuthErrorCode.InvalidToken, 'Token expired or access was revoked');
        }
        return {
          token,
          clientId: claims.clientId,
          scopes: [],
          expiresAt: claims.expiresAt,
          extra: { userId: claims.userId },
        };
      },
    },
  });

  return async (req: Request) => {
    if (!deps.enabled) return json(404, { error: 'not_found' });
    const url = new URL(req.url);
    if (isProtectedResourceMetadataPath(url.pathname)) {
      if (req.method !== 'GET' && req.method !== 'HEAD') {
        return json(405, { error: 'method_not_allowed' }, { Allow: 'GET, HEAD' });
      }
      return json(200, prm, { 'Cache-Control': 'public, max-age=3600' });
    }
    if (!originAllowed(req.headers.get('Origin'), deps.allowedOrigins)) {
      return json(403, { error: 'origin_not_allowed' });
    }
    const auth = await gate(req);
    if (auth instanceof Response) return auth;
    return mcp.fetch(req, { authInfo: auth });
  };
}
