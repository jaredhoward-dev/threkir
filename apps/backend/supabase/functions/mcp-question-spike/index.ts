/// A throwaway test of MCP form questions in real Claude clients (issue #1684
/// P0.5). Runbook: docs/testing/connector_question_spike.md.
///
///   POST /functions/v1/mcp-question-spike                                       MCP requests
///   GET  /functions/v1/mcp-question-spike/.well-known/oauth-protected-resource  RFC 9728
///
/// It signs people in exactly as `mcp` does and reads and writes no table.
/// The backend release deploys every function directory, so this one reaches
/// production too, where it answers 404 to everything: it serves only in the
/// one project MCP_QUESTION_SPIKE_PROJECT_REF names (handler.ts `spikeOpen`).
/// Delete the directory, and name it under `retired_functions`, once the
/// results are recorded.

import { publishableKey } from '../_shared/api_keys.ts';
import { withSentry } from '../_shared/sentry.ts';
import { parseAllowedOrigins, sessionCheckFromStatus } from '../mcp/lib.ts';
import { makeSpikeHandler, projectRefOf, type SessionCheck, SPIKE_NAME, spikeResourceUrl } from './handler.ts';

const DEFAULT_ALLOWED_ORIGINS = ['https://claude.ai', 'https://claude.com'];
const AUTH_CHECK_TIMEOUT_MS = 5_000;

const supabaseUrl = Deno.env.get('SUPABASE_URL')!;

const handler = makeSpikeHandler({
  enabled: Deno.env.get('MCP_QUESTION_SPIKE_ENABLED') === 'true',
  projectRef: projectRefOf(supabaseUrl),
  allowedProjectRef: Deno.env.get('MCP_QUESTION_SPIKE_PROJECT_REF'),
  stateKey: Deno.env.get('MCP_QUESTION_SPIKE_STATE_KEY'),
  resource: spikeResourceUrl(Deno.env.get('API_EXTERNAL_URL') ?? supabaseUrl),
  allowedOrigins: parseAllowedOrigins(Deno.env.get('MCP_ALLOWED_ORIGINS'), DEFAULT_ALLOWED_ORIGINS),
  checkSession: async (token): Promise<SessionCheck> => {
    const res = await fetch(`${supabaseUrl}/auth/v1/user`, {
      headers: { apikey: publishableKey(), Authorization: `Bearer ${token}` },
      signal: AbortSignal.timeout(AUTH_CHECK_TIMEOUT_MS),
    });
    await res.body?.cancel();
    return sessionCheckFromStatus(res.status);
  },
});

Deno.serve(withSentry(SPIKE_NAME, handler));
