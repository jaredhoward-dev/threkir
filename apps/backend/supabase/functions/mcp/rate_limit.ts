/// The connector's ceiling on tool calls (decisions § 3043, § 3114). The
/// ceiling itself is `public.mcp_spend_tool_call()` (migration
/// 20280310120000): 30 calls a minute and 1000 a UTC day for the token's user,
/// at most 600 of the day through any one connected app, spent as that user
/// because this function holds no secret key.
///
/// Every tool goes through it, the ones registered later included: the wrapper
/// replaces `registerTool` before any tool is registered, so a tool cannot be
/// added without it. Discovery, initialize and tools/list spend nothing. The
/// same wrapper records each call's outcome (audit.ts, decisions § 3051),
/// reports a failure of ours (failures.ts) and refuses a runner the connector
/// is not for (age_gate.ts).

import type { AuthInfo, McpServer } from 'npm:@modelcontextprotocol/server@2.5.0';
import { ageRefusal } from './age_gate.ts';
import { pageRefusal, partialNote, withPartialNote } from './consent_page.ts';
import { auditToolCall, outcomeOf, type RecordToolCall } from './audit.ts';
import { reportFailure, type ReportFailure } from './failures.ts';

export type ToolCallSpend = { allowed: true } | { allowed: false; retryAfterSeconds: number };

/// Spends one call for the token's user. Throws when the limiter cannot be
/// asked, which refuses the call: the ceiling is a protection, so it fails
/// closed.
export type SpendToolCall = (token: string) => Promise<ToolCallSpend>;

export const RATE_LIMIT_UNAVAILABLE =
  'Threkir could not check its limit on requests from connected apps, so this was not run. Try again in a minute.';

export function waitText(seconds: number): string {
  const s = Math.max(1, Math.ceil(seconds));
  if (s < 60) return s === 1 ? '1 second' : `${s} seconds`;
  const m = Math.ceil(s / 60);
  if (m < 60) return m === 1 ? '1 minute' : `${m} minutes`;
  const h = Math.ceil(m / 60);
  return h === 1 ? '1 hour' : `${h} hours`;
}

export function rateLimitedText(retryAfterSeconds: number): string {
  return `This app has reached Threkir's limit on how often it can use your Threkir account. Try again in ${waitText(retryAfterSeconds)}.`;
}

function refusal(text: string) {
  return { content: [{ type: 'text' as const, text }], isError: true };
}

/// A tool error rather than a JSON-RPC error: MCP reports a failure the model
/// should see and act on (here, wait and tell the runner) in the tool result,
/// and keeps JSON-RPC errors for protocol faults (unknown tool, bad params).
export async function toolCallRefusal(spend: SpendToolCall, auth: AuthInfo | undefined) {
  return (await toolCallVerdict(spend, auth))?.result ?? null;
}

/// The limiter's verdict with the audit outcome it is recorded as; null when
/// the call may run.
export async function toolCallVerdict(
  spend: SpendToolCall,
  auth: AuthInfo | undefined,
  report?: ReportFailure,
): Promise<{ result: ReturnType<typeof refusal>; outcome: 'rate_limited' | 'limit_unavailable' } | null> {
  if (!auth) return { result: refusal(RATE_LIMIT_UNAVAILABLE), outcome: 'limit_unavailable' };
  let verdict: ToolCallSpend;
  try {
    verdict = await spend(auth.token);
  } catch (e) {
    await reportFailure(report, 'rate limiter', e);
    return { result: refusal(RATE_LIMIT_UNAVAILABLE), outcome: 'limit_unavailable' };
  }
  return verdict.allowed ? null : { result: refusal(rateLimitedText(verdict.retryAfterSeconds)), outcome: 'rate_limited' };
}

/// Wraps `registerTool` so every tool, the ones registered later included,
/// is limited and then audited (audit.ts): the limiter decides first, so a
/// refused call is recorded as refused, and the tool runs only when allowed.
export function limitToolCalls(
  server: McpServer,
  spend: SpendToolCall,
  record: RecordToolCall,
  report?: ReportFailure,
): void {
  const register = server.registerTool.bind(server) as (...a: unknown[]) => unknown;
  server.registerTool = ((name: string, config: unknown, cb: (...a: unknown[]) => unknown) =>
    register(name, config, async (...cbArgs: unknown[]) => {
      const ctx = cbArgs[cbArgs.length - 1] as { http?: { authInfo?: AuthInfo } } | undefined;
      const auth = ctx?.http?.authInfo;
      const args = cbArgs.length > 1 ? cbArgs[0] : undefined;
      // Not audited: the database records nothing for an account it keeps out.
      const tooYoung = ageRefusal(auth?.extra?.ageState);
      if (tooYoung) return refusal(tooYoung);
      const refused = await toolCallVerdict(spend, auth, report);
      if (refused) {
        await auditToolCall(record, auth, name, args, refused.outcome, report);
        return refused.result;
      }
      const page = auth?.extra?.consentPage;
      const notListed = pageRefusal(name, page);
      if (notListed) {
        await auditToolCall(record, auth, name, args, 'refused', report);
        return refusal(notListed);
      }
      let result: unknown;
      try {
        result = withPartialNote(await cb(...cbArgs), partialNote(name, page));
      } catch (e) {
        await Promise.all([reportFailure(report, name, e), auditToolCall(record, auth, name, args, 'error', report)]);
        throw e;
      }
      await auditToolCall(record, auth, name, args, outcomeOf(result), report);
      return result;
    })) as typeof server.registerTool;
}
