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
  addDays,
  choosePlan,
  dayContext,
  PLAN_DEFAULT_DAYS,
  PLAN_MAX_DAYS,
  type PersonalRecordRow,
  type PlanRow,
  type PlanWorkoutRow,
  RACES_DEFAULT_DAYS,
  RACES_MAX_DAYS,
  sortWorkouts,
  summarizePersonalRecords,
  summarizePlan,
  summarizeWorkout,
  type TrainingPrefs,
  upcomingRaces,
  WEEKLY_TOTALS_DEFAULT_WEEKS,
  WEEKLY_TOTALS_MAX_ROWS,
  WEEKLY_TOTALS_MAX_WEEKS,
  weeklyTotals,
  weeklyWindow,
} from './training.ts';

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
  /// The runner's `week_start_day` and `time_zone`; null with no settings row.
  readTrainingPrefs: (token: string, userId: string) => Promise<TrainingPrefs | null>;
  /// Their `active`, non-template plans.
  listActivePlans: (token: string, userId: string) => Promise<PlanRow[]>;
  /// Workouts of `planIds` dated within [fromIso, toIso], only `race` ones
  /// when `raceOnly`; filtered on the plan's owner as well as its id.
  listPlanWorkouts: (
    token: string,
    userId: string,
    opts: { planIds: string[]; fromIso: string; toIso: string; raceOnly: boolean },
  ) => Promise<PlanWorkoutRow[]>;
  listPersonalRecords: (token: string, userId: string) => Promise<PersonalRecordRow[]>;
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

  registerTrainingTools(server, deps, now);

  return server;
}

const READ_ONLY = { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false } as const;

function textResult<T extends Record<string, unknown>>(empty: string | null, body: T) {
  return { content: [{ type: 'text' as const, text: empty ?? JSON.stringify(body) }], structuredContent: body };
}

function registerTrainingTools(server: McpServer, deps: McpDeps, now: () => number): void {
  server.registerTool(
    'get_weekly_totals',
    {
      title: 'Weekly totals',
      description:
        'Totals per week (activity count, distance, moving time, elevation gain, and distance by activity type) for your last few weeks, newest first, on your own week start day and time zone. The current week is marked in progress. Apple Health and Health Connect workouts are not included.',
      inputSchema: fromJsonSchema<{ weeks?: number }>({
        type: 'object',
        properties: {
          weeks: {
            type: 'integer',
            minimum: 1,
            maximum: WEEKLY_TOTALS_MAX_WEEKS,
            description: `How many weeks, counting this one (default ${WEEKLY_TOTALS_DEFAULT_WEEKS}).`,
          },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const weeks = args.weeks ?? WEEKLY_TOTALS_DEFAULT_WEEKS;
      const day = dayContext(await deps.readTrainingPrefs(auth.token, auth.extra.userId), now());
      const { sinceIso } = weeklyWindow(day, weeks);
      const rows = await deps.listRecentRuns(auth.token, auth.extra.userId, { sinceIso, limit: WEEKLY_TOTALS_MAX_ROWS });
      const totals = weeklyTotals(rows, day, weeks);
      const body = {
        week_start_day: day.weekStartDay,
        time_zone: day.timeZone,
        complete: rows.length < WEEKLY_TOTALS_MAX_ROWS,
        weeks: totals,
      };
      const empty = totals.every((w) => w.activity_count === 0) ? `No activities in the last ${weeks} weeks.` : null;
      return textResult(empty, body);
    },
  );

  server.registerTool(
    'get_training_plan',
    {
      title: 'Training plan and next workouts',
      description:
        'Your current training plan (goal, dates, days per week) and its planned workouts for the next few days starting today, with each workout\'s kind, target distance, duration and pace, and whether it is done or skipped.',
      inputSchema: fromJsonSchema<{ days?: number }>({
        type: 'object',
        properties: {
          days: {
            type: 'integer',
            minimum: 1,
            maximum: PLAN_MAX_DAYS,
            description: `How many days of workouts from today (default ${PLAN_DEFAULT_DAYS}).`,
          },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const days = args.days ?? PLAN_DEFAULT_DAYS;
      const day = dayContext(await deps.readTrainingPrefs(auth.token, auth.extra.userId), now());
      const plans = await deps.listActivePlans(auth.token, auth.extra.userId);
      const { plan, next } = choosePlan(plans, day.todayIso);
      if (!plan) {
        return textResult('You have no active training plan.', { today: day.todayIso, plan: null, next_plan: null, workouts: [] });
      }
      const rows = await deps.listPlanWorkouts(auth.token, auth.extra.userId, {
        planIds: plans.map((p) => p.id),
        fromIso: day.todayIso,
        toIso: addDays(day.todayIso, days - 1),
        raceOnly: false,
      });
      const body = {
        today: day.todayIso,
        plan: summarizePlan(plan, day.todayIso),
        next_plan: next ? summarizePlan(next, day.todayIso) : null,
        workouts: sortWorkouts(rows).map(summarizeWorkout),
      };
      return textResult(null, body);
    },
  );

  server.registerTool(
    'list_upcoming_races',
    {
      title: 'Race calendar',
      description:
        'Your upcoming races from your active training plans, soonest first: date, days until, name, A/B/C priority, distance, goal time and the plan it belongs to.',
      inputSchema: fromJsonSchema<{ days?: number }>({
        type: 'object',
        properties: {
          days: {
            type: 'integer',
            minimum: 1,
            maximum: RACES_MAX_DAYS,
            description: `How many days ahead to look (default ${RACES_DEFAULT_DAYS}).`,
          },
        },
        additionalProperties: false,
      }),
      annotations: READ_ONLY,
    },
    async (args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const days = args.days ?? RACES_DEFAULT_DAYS;
      const day = dayContext(await deps.readTrainingPrefs(auth.token, auth.extra.userId), now());
      const plans = (await deps.listActivePlans(auth.token, auth.extra.userId)).filter((p) => p.end_date >= day.todayIso);
      // A week back: a plan's goal race may sit up to six days before its end
      // date, and planRaces needs it to know the end date is covered.
      const rows = plans.length === 0 ? [] : await deps.listPlanWorkouts(auth.token, auth.extra.userId, {
        planIds: plans.map((p) => p.id),
        fromIso: addDays(day.todayIso, -7),
        toIso: addDays(day.todayIso, days),
        raceOnly: true,
      });
      const races = upcomingRaces(plans, rows, day.todayIso, days);
      const empty = races.length === 0 ? `No races in your active plans in the next ${days} days.` : null;
      return textResult(empty, { today: day.todayIso, races });
    },
  );

  server.registerTool(
    'list_personal_records',
    {
      title: 'Personal records',
      description:
        'Your fastest time at each standard distance (1 mile, 5K, 8K, 10K, 12K, half marathon, marathon), with pace and the date it was set. Records set in Apple Health or Health Connect workouts are not included.',
      inputSchema: fromJsonSchema<Record<string, never>>({ type: 'object', properties: {}, additionalProperties: false }),
      annotations: READ_ONLY,
    },
    async (_args, ctx) => {
      const auth = connectorAuth(ctx.http?.authInfo);
      const records = summarizePersonalRecords(await deps.listPersonalRecords(auth.token, auth.extra.userId));
      return textResult(records.length === 0 ? 'No personal records yet.' : null, { records });
    },
  );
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
