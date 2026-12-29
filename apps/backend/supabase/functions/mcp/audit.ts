/// One audit row per connector tool call (decisions § 3051): which tool, the
/// names of the arguments it was given (never their values), and how it
/// ended. The row lands in `public.mcp_tool_calls` through
/// `public.mcp_record_tool_call()` (migration 20280222100000), written as the
/// token's user, which takes the user and the OAuth client from the token.
///
/// A failed audit write is reported and the call goes on. The rate limiter
/// fails closed because it is a protection: without it nothing bounds what
/// a looping client costs. The audit is a record of calls the role, the live
/// session check and the limiter already bounded; failing the runner's
/// request because the record could not be written would make the audit
/// table an availability dependency of every tool and protect nothing.

import { type AuthInfo, isInputRequiredResult } from 'npm:@modelcontextprotocol/server@2.6.0';
import { reportFailure, type ReportFailure } from './failures.ts';

export type ToolCallOutcome = 'ok' | 'refused' | 'error' | 'rate_limited' | 'limit_unavailable' | 'asked';

/// Appends one row as the token's user. Throws when the write fails.
export type RecordToolCall = (
  token: string,
  call: { tool: string; argKeys: string[]; outcome: ToolCallOutcome },
) => Promise<void>;

export const AUDIT_MAX_ARG_KEYS = 32;
const ARG_KEY = /^[a-z][a-z0-9_]{0,63}$/;

/// The argument names only, sorted. A name outside the snake_case shape every
/// tool schema uses is dropped rather than stored, so a client cannot smuggle
/// a value into the record through a key.
export function argumentShape(args: unknown): string[] {
  if (!args || typeof args !== 'object' || Array.isArray(args)) return [];
  return Object.keys(args)
    .filter((k) => ARG_KEY.test(k))
    .sort()
    .slice(0, AUDIT_MAX_ARG_KEYS);
}

/// A tool error result is a refusal the tool answered itself (bad arguments,
/// a write the database refused, a missing consent); a throw is an error.
/// A reply that is Threkir's question to the runner (change_question.ts) is
/// `asked`: the call did nothing but file the request and ask, and the call
/// that carries the answer is recorded by how it ends, as its own row.
export function outcomeOf(result: unknown): ToolCallOutcome {
  if (isInputRequiredResult(result)) return 'asked';
  return (result as { isError?: unknown } | null)?.isError === true ? 'refused' : 'ok';
}

export async function auditToolCall(
  record: RecordToolCall,
  auth: AuthInfo | undefined,
  tool: string,
  args: unknown,
  outcome: ToolCallOutcome,
  report?: ReportFailure,
): Promise<void> {
  if (!auth) return;
  try {
    await record(auth.token, { tool, argKeys: argumentShape(args), outcome });
  } catch (e) {
    await reportFailure(report, `audit write for ${tool}`, e);
  }
}
