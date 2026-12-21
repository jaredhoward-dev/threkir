/// The connector's per-tool feature flags (decisions § 3046), read once per
/// request through `public.mcp_tool_flags()` (migration 20280221130000), which
/// answers every key below in one query. A tool group gated by a flag is
/// registered only while its key is true, so tools/list matches what the
/// database allows.
///
/// A new gate is one key here and one row in the function's `values` list,
/// the key being the `private.feature_flags` name without its `mcp_` prefix.

export const TOOL_FLAGS = ['food_log', 'food_write', 'goal_write', 'gym_write', 'plan_write', 'training_write'] as const;

export type ToolFlag = (typeof TOOL_FLAGS)[number];
export type ToolFlags = Readonly<Record<ToolFlag, boolean>>;

export const NO_TOOL_FLAGS: ToolFlags = Object.freeze(
  Object.fromEntries(TOOL_FLAGS.map((f) => [f, false])) as Record<ToolFlag, boolean>,
);

/// Reads the RPC's jsonb fail-closed: only a literal `true` under a known key
/// turns a flag on, so a missing key, a string or a malformed body is off.
export function parseToolFlags(data: unknown): ToolFlags {
  if (data === null || typeof data !== 'object' || Array.isArray(data)) return NO_TOOL_FLAGS;
  const body = data as Record<string, unknown>;
  return Object.fromEntries(TOOL_FLAGS.map((f) => [f, body[f] === true])) as Record<ToolFlag, boolean>;
}

/// A stable key for the server variant a set of flags selects.
export function toolFlagsKey(flags: ToolFlags): string {
  return TOOL_FLAGS.map((f) => (flags[f] ? '1' : '0')).join('');
}
