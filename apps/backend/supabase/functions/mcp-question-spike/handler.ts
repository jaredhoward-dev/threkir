/// The spike's MCP server: the connector's sign-in, four tools that each ask
/// one question, and one that lists what this instance has seen.
///
/// The token check is the `mcp` function's own (mcp/handler.ts), restated
/// here because that function builds it inside `makeMcpHandler`: a connector
/// token only (`connectorClaims`), then a live session with Auth.

import {
  type AuthInfo,
  createMcpHandler,
  createRequestStateCodec,
  fromJsonSchema,
  inputRequired,
  McpServer,
  OAuthError,
  OAuthErrorCode,
  requireBearerAuth,
} from 'npm:@modelcontextprotocol/server@2.6.0';
import {
  connectorClaims,
  isProtectedResourceMetadataPath,
  originAllowed,
  protectedResourceMetadata,
  protectedResourceMetadataUrl,
} from '../mcp/lib.ts';
import {
  logLine,
  nextStep,
  QUESTION_KEY,
  QUESTION_KINDS,
  type QuestionKind,
  type QuestionState,
  type Report,
  resultText,
} from './questions.ts';

export const SPIKE_NAME = 'mcp-question-spike';

/// Long enough that a late answer reaches the tool and is reported as late,
/// instead of being refused before the tool runs.
const STATE_TTL_S = 3600;
const KEPT_PER_ACCOUNT = 20;
const KEPT_ACCOUNTS = 50;

export type SessionCheck = 'live' | 'invalid';

export interface SpikeDeps {
  /// MCP_QUESTION_SPIKE_ENABLED === 'true'.
  enabled: boolean;
  /// The project this function runs in, from its own SUPABASE_URL.
  projectRef: string;
  /// MCP_QUESTION_SPIKE_PROJECT_REF: the one project the spike may serve.
  allowedProjectRef: string | undefined;
  /// MCP_QUESTION_SPIKE_STATE_KEY: signs the state a question carries.
  stateKey: string | undefined;
  resource: string;
  allowedOrigins: readonly string[];
  checkSession: (token: string) => Promise<SessionCheck>;
  now?: () => number;
  log?: (line: string) => void;
}

/// Every Edge Function directory is deployed to production by the backend
/// release, this one included. It serves only where all three settings are
/// present and the named project is the one it is running in; production has
/// none of them and `prod_config.json` cannot set them.
export function spikeOpen(deps: Pick<SpikeDeps, 'enabled' | 'projectRef' | 'allowedProjectRef' | 'stateKey'>): boolean {
  return deps.enabled &&
    typeof deps.allowedProjectRef === 'string' && deps.allowedProjectRef !== '' &&
    deps.allowedProjectRef === deps.projectRef &&
    typeof deps.stateKey === 'string' && new TextEncoder().encode(deps.stateKey).length >= 32;
}

export function projectRefOf(supabaseUrl: string): string {
  const host = new URL(supabaseUrl).hostname;
  return host.endsWith('.supabase.co') ? host.split('.')[0] : 'local';
}

export function spikeResourceUrl(base: string): string {
  return `${base.replace(/\/+$/, '')}/functions/v1/${SPIKE_NAME}`;
}

function json(status: number, body: unknown, headers: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', 'X-Content-Type-Options': 'nosniff', ...headers },
  });
}

type SpikeAuth = AuthInfo & { extra: { userId: string } };

function spikeAuth(auth: AuthInfo | undefined): SpikeAuth {
  const userId = (auth?.extra as { userId?: unknown } | undefined)?.userId;
  if (!auth || typeof userId !== 'string') throw new Error('tool called without a verified connector token');
  return auth as SpikeAuth;
}

const NO_INPUT = { type: 'object', properties: {}, additionalProperties: false } as const;

const TOOLS: Record<QuestionKind, { title: string; description: string }> = {
  confirm_change: {
    title: 'Question test 1: yes or no',
    description:
      'Threkir question test. Asks the person one yes-or-no question that shows a before and an after value, then reports what came back. Changes nothing. Call it with no arguments and do not answer for the person.',
  },
  choose_option: {
    title: 'Question test 2: a choice',
    description:
      'Threkir question test. Asks the person to pick one of three options and tick an optional box, then reports what came back. Changes nothing. Call it with no arguments and do not answer for the person.',
  },
  long_text: {
    title: 'Question test 3: long quoted text',
    description:
      'Threkir question test. Asks the person one question that quotes a long note, then reports what came back. Changes nothing. Call it with no arguments and do not answer for the person.',
  },
  wait_for_answer: {
    title: 'Question test 4: no answer',
    description:
      'Threkir question test. Asks the person one question that they will leave unanswered, decline or close, then reports what came back. Changes nothing. Call it with no arguments and do not answer for the person.',
  },
};

export function makeSpikeHandler(deps: SpikeDeps): (req: Request) => Promise<Response> {
  if (!spikeOpen(deps)) return () => Promise.resolve(json(404, { error: 'not_found' }));

  const now = deps.now ?? Date.now;
  const log = deps.log ?? ((line: string) => console.log(`[${SPIKE_NAME}] ${line}`));
  const prmUrl = protectedResourceMetadataUrl(deps.resource);
  const prm = protectedResourceMetadata(deps.resource);
  const seen = new Map<string, Report[]>();

  const keep = (userId: string, report: Report) => {
    log(logLine(report));
    const list = seen.get(userId) ?? [];
    list.push(report);
    seen.delete(userId);
    seen.set(userId, list.slice(-KEPT_PER_ACCOUNT));
    if (seen.size > KEPT_ACCOUNTS) seen.delete(seen.keys().next().value as string);
  };

  // Bound to the account and the app, so one person's question cannot be
  // answered from another's conversation.
  const codec = createRequestStateCodec<QuestionState>({
    key: deps.stateKey!,
    ttlSeconds: STATE_TTL_S,
    bind: (ctx) => {
      const auth = spikeAuth(ctx.http?.authInfo);
      return `${auth.extra.userId}\0${auth.clientId}`;
    },
  });

  const buildServer = () => {
    const server = new McpServer(
      { name: 'threkir-question-spike', title: 'Threkir question test', version: '0.0.1' },
      { requestState: { verify: codec.verify } },
    );
    for (const kind of QUESTION_KINDS) {
      server.registerTool(
        `spike_${kind}`,
        {
          ...TOOLS[kind],
          inputSchema: fromJsonSchema<Record<string, never>>(NO_INPUT),
          annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: false, openWorldHint: false },
        },
        async (_args, ctx) => {
          const auth = spikeAuth(ctx.http?.authInfo);
          const step = nextStep(kind, {
            envelope: ctx.mcpReq.envelope,
            inputResponses: ctx.mcpReq.inputResponses,
            droppedKeys: ctx.mcpReq.droppedInputResponseKeys,
            state: ctx.mcpReq.requestState<QuestionState>(),
            nowMs: now(),
            newId: () => crypto.randomUUID(),
          });
          keep(auth.extra.userId, step.report);
          if (step.step === 'done') return { content: [{ type: 'text' as const, text: resultText(step.report) }] };
          return inputRequired({
            inputRequests: { [QUESTION_KEY]: inputRequired.elicit(step.question) },
            requestState: await codec.mint(step.state, ctx),
          });
        },
      );
    }
    server.registerTool(
      'spike_report',
      {
        title: 'Question test: what the server saw',
        description:
          'Threkir question test. Lists what this server has seen of your test questions, oldest first. A question that shows "asked" and nothing after it got no second call here. The list is kept in memory by one server instance, so it can be short or empty: the function logs are the full record.',
        inputSchema: fromJsonSchema<Record<string, never>>(NO_INPUT),
        annotations: { readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false },
      },
      (_args, ctx) => {
        const lines = seen.get(spikeAuth(ctx.http?.authInfo).extra.userId) ?? [];
        return {
          content: [{
            type: 'text' as const,
            text: ['Show the person this block exactly as it is:', JSON.stringify({ seen_by_this_instance: lines }, null, 1)].join('\n'),
          }],
        };
      },
    );
    return server;
  };

  const mcp = createMcpHandler(buildServer);

  const gate = requireBearerAuth({
    resourceMetadataUrl: prmUrl,
    verifier: {
      async verifyAccessToken(token: string): Promise<SpikeAuth> {
        const claims = connectorClaims(token);
        if (!claims) throw new OAuthError(OAuthErrorCode.InvalidToken, 'Not a Threkir connector token');
        if ((await deps.checkSession(token)) !== 'live') {
          throw new OAuthError(OAuthErrorCode.InvalidToken, 'Token expired or access was revoked');
        }
        return { token, clientId: claims.clientId, scopes: [], expiresAt: claims.expiresAt, extra: { userId: claims.userId } };
      },
    },
  });

  return async (req: Request) => {
    if (isProtectedResourceMetadataPath(new URL(req.url).pathname)) {
      if (req.method !== 'GET' && req.method !== 'HEAD') {
        return json(405, { error: 'method_not_allowed' }, { Allow: 'GET, HEAD' });
      }
      return json(200, prm, { 'Cache-Control': 'no-store' });
    }
    if (!originAllowed(req.headers.get('Origin'), deps.allowedOrigins)) return json(403, { error: 'origin_not_allowed' });
    const auth = await gate(req);
    if (auth instanceof Response) return auth;
    return mcp.fetch(req, { authInfo: auth });
  };
}
