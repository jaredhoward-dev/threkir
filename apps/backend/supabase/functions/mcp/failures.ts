/// What the connector tells Sentry when a call fails through a fault of ours
/// (issue #1672 N2, decisions § 3114).
///
/// `withSentry` never sees one. The MCP SDK turns a tool's throw into an
/// ordinary 200 whose result says `isError`, the bearer gate turns a failed
/// session check into its own 500, and the limiter, the audit and the flag
/// read each answer their own failure. So each of those reports here.
///
/// A tool's error can hold what the runner typed or a URL with their id in it,
/// so the original never leaves: only the tool's name, a code-shaped message
/// and the stack's code locations do.

/// Must not throw and must not delay a healthy call: it runs on failure only.
export type ReportFailure = (where: string, error: Error) => Promise<void>;

/// index.ts's reads and writes throw `new Error(error.code ?? 'some_failure')`:
/// a SQLSTATE, a PostgREST code, or a lower-case name with an optional status.
/// The digit and the underscore are required because a bare word could be
/// something the runner typed.
const CODE = /^(?:(?=[A-Z]*\d)[0-9A-Z]{5}|PGRST\d{1,4}|[a-z]+(?:_[a-z]+)+(?::\d{3})?)$/;

export function failureCode(err: unknown): string {
  if (!(err instanceof Error)) return 'non_error';
  if (CODE.test(err.message)) return err.message;
  return /^[A-Za-z]{1,40}$/.test(err.name) ? err.name : 'Error';
}

/// A stack begins with the message, so only the frame lines are kept.
export function safeFailure(where: string, err: unknown): Error {
  const safe = new Error(`${where}: ${failureCode(err)}`);
  safe.name = 'McpToolFailure';
  const frames = err instanceof Error && typeof err.stack === 'string'
    ? err.stack.split('\n').filter((l) => /^\s+at .+:\d+:\d+\)?$/.test(l))
    : [];
  safe.stack = [`${safe.name}: ${safe.message}`, ...frames].join('\n');
  return safe;
}

export async function reportFailure(report: ReportFailure | undefined, where: string, err: unknown): Promise<void> {
  const safe = safeFailure(where, err);
  console.error(`[mcp] ${safe.message}`);
  if (!report) return;
  try {
    await report(where, safe);
  } catch {
    console.error('[mcp] failure report not sent');
  }
}

export const REFUSAL_MAX_CHARS = 1000;

/// The words of a refusal a SQL function raised on purpose, as the assistant
/// gets them. The functions write them as fixed sentences around numbers,
/// dates, ids and field names (refusal_text_guard.test.ts), and a few quote a
/// key or id of the call back. Whatever one holds arrives as one line, with no
/// control, invisible or direction-changing character, and no longer than the
/// longest sentence the functions write.
export function refusalWords(message: string): string {
  return message
    .replace(/[\u0000-\u001F\u007F-\u009F\u2028\u2029]+/g, ' ')
    .replace(/[\u00AD\u200B-\u200F\u202A-\u202E\u2060-\u2064\u2066-\u2069\uFEFF]/g, '')
    .replace(/ {2,}/g, ' ')
    .trim()
    .slice(0, REFUSAL_MAX_CHARS);
}
