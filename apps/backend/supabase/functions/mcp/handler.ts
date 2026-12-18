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
import {
  DATE_PATTERN,
  isUuid,
  PLAN_MAX_ITEMS,
  PLANS_DEFAULT_LIMIT,
  PLANS_MAX_LIMIT,
  type SessionPlanDetailRow,
  sessionPlanDetail,
  type SessionPlanRow,
  SESSIONS_DEFAULT_DAYS,
  SESSIONS_DEFAULT_LIMIT,
  SESSIONS_MAX_DAYS,
  SESSIONS_MAX_LIMIT,
  sessionWindow,
  type SessionWorkoutRow,
  summarizeSessionPlan,
  summarizeWorkoutSession,
  UUID_PATTERN,
  workoutSessionDetail,
} from './sessions.ts';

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
  /// Completed follow-along sessions: the user's gym_workouts carrying
  /// metadata.session_plan_id, newest first.
  listWorkoutSessions: (
    token: string,
    userId: string,
    opts: { fromIso: string; toExclusiveIso: string; planId: string | null; limit: number },
  ) => Promise<SessionWorkoutRow[]>;
  getWorkoutSession: (token: string, userId: string, workoutId: string) => Promise<SessionWorkoutRow | null>;
  /// Titles of those of `planIds` the user authored; others are left out.
  ownSessionPlanTitles: (token: string, userId: string, planIds: string[]) => Promise<Map<string, string>>;
  /// Session plans the user authored, not ones they can merely read through a
  /// club, a class event or a public link.
  listSessionPlans: (token: string, userId: string, opts: { limit: number }) => Promise<SessionPlanRow[]>;
  getSessionPlan: (
    token: string,
    userId: string,
    planId: string,
    opts: { maxItems: number },
  ) => Promise<SessionPlanDetailRow | null>;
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

function toolError(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

const READ_ONLY = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false };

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

  server.registerTool(
    'list_workout_sessions',
    {
      title: 'Follow-along sessions',
      description:
        'Lists your completed follow-along sessions (yoga, pilates, mobility and other session plans you followed and logged), newest first: date, plan, duration, adherence and which steps were skipped. Dates are whole UTC days.',
      inputSchema: fromJsonSchema<{ from?: string; to?: string; plan_id?: string; limit?: number }>({
        type: 'object',
        properties: {
          from: {
            type: 'string',
            pattern: DATE_PATTERN,
            description: `First day, YYYY-MM-DD (default: ${SESSIONS_DEFAULT_DAYS} days ending "to"). At most ${SESSIONS_MAX_DAYS} days from "from" to "to".`,
          },
          to: { type: 'string', pattern: DATE_PATTERN, description: 'Last day, YYYY-MM-DD, included (default today).' },
          plan_id: { type: 'string', pattern: UUID_PATTERN, description: 'Only sessions followed from this session plan.' },
          limit: {
            type: 'integer',
            minimum: 1,
            maximum: SESSIONS_MAX_LIMIT,
            description: `Most sessions to return (default ${SESSIONS_DEFAULT_LIMIT}).`,
          },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const w = sessionWindow(args, now());
      if (!w.ok) return toolError(w.error);
      if (args.plan_id !== undefined && !isUuid(args.plan_id)) return toolError('"plan_id" is not a session plan id.');
      const { window } = w;
      const rows = await deps.listWorkoutSessions(auth.token, auth.extra.userId, {
        fromIso: window.fromIso,
        toExclusiveIso: window.toExclusiveIso,
        planId: args.plan_id ?? null,
        limit: args.limit ?? SESSIONS_DEFAULT_LIMIT,
      });
      const planIds = [...new Set(rows.map((r) => r.plan_id).filter((id): id is string => id !== null))];
      const titles = planIds.length === 0
        ? new Map<string, string>()
        : await deps.ownSessionPlanTitles(auth.token, auth.extra.userId, planIds);
      const sessions = rows.map((r) => summarizeWorkoutSession(r, titles));
      const body = { from: window.from, to: window.to, sessions };
      const text = sessions.length === 0
        ? `No follow-along sessions from ${window.from} to ${window.to}.`
        : JSON.stringify(body);
      return { content: [{ type: 'text', text }], structuredContent: body };
    },
  );

  server.registerTool(
    'get_workout_session',
    {
      title: 'Follow-along session detail',
      description:
        'One completed follow-along session with every step, planned against actual: movement, side, target and actual time, and whether it was completed or skipped. Takes a workout_id from list_workout_sessions.',
      inputSchema: fromJsonSchema<{ workout_id: string }>({
        type: 'object',
        properties: { workout_id: { type: 'string', pattern: UUID_PATTERN, description: 'The session\'s workout_id.' } },
        required: ['workout_id'],
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      if (!isUuid(args.workout_id)) return toolError('"workout_id" is not a session id.');
      const row = await deps.getWorkoutSession(auth.token, auth.extra.userId, args.workout_id);
      if (!row) return toolError(`No follow-along session of yours has workout_id ${args.workout_id}.`);
      const titles = row.plan_id
        ? await deps.ownSessionPlanTitles(auth.token, auth.extra.userId, [row.plan_id])
        : new Map<string, string>();
      const session = workoutSessionDetail(row, titles);
      return { content: [{ type: 'text', text: JSON.stringify(session) }], structuredContent: { session } };
    },
  );

  server.registerTool(
    'list_session_plans',
    {
      title: 'Session plans',
      description:
        'Lists the session plans you made (yoga, pilates, mobility and other follow-along sequences), most recently changed first. Plans you can only see through a club or a class are not included.',
      inputSchema: fromJsonSchema<{ limit?: number }>({
        type: 'object',
        properties: {
          limit: {
            type: 'integer',
            minimum: 1,
            maximum: PLANS_MAX_LIMIT,
            description: `Most plans to return (default ${PLANS_DEFAULT_LIMIT}).`,
          },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const rows = await deps.listSessionPlans(auth.token, auth.extra.userId, { limit: args.limit ?? PLANS_DEFAULT_LIMIT });
      const plans = rows.map(summarizeSessionPlan);
      const text = plans.length === 0 ? 'You have no session plans yet.' : JSON.stringify({ plans });
      return { content: [{ type: 'text', text }], structuredContent: { plans } };
    },
  );

  server.registerTool(
    'get_session_plan',
    {
      title: 'Session plan',
      description:
        `One of your session plans with its blocks and items in order: movement, kind (hold, reps or flow), duration or reps, per-side, tempo and cue. Takes a plan_id from list_session_plans. At most ${PLAN_MAX_ITEMS} items.`,
      inputSchema: fromJsonSchema<{ plan_id: string }>({
        type: 'object',
        properties: { plan_id: { type: 'string', pattern: UUID_PATTERN, description: 'The plan\'s plan_id.' } },
        required: ['plan_id'],
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      if (!isUuid(args.plan_id)) return toolError('"plan_id" is not a session plan id.');
      const row = await deps.getSessionPlan(auth.token, auth.extra.userId, args.plan_id, { maxItems: PLAN_MAX_ITEMS + 1 });
      if (!row) return toolError(`You have no session plan with plan_id ${args.plan_id}. Only plans you made can be read.`);
      const plan = sessionPlanDetail(row);
      return { content: [{ type: 'text', text: JSON.stringify(plan) }], structuredContent: { plan } };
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
