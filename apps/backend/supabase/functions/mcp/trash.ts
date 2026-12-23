/// Whether what a delete tool removed can come back (issue #1684, decisions
/// § 3215). The SQL function answers it with every delete, because the
/// `recently_deleted` switch is per runner and can change between tools/list
/// and the call; a tool's description therefore promises neither.

export type Restorable = {
  /// When the item leaves Recently deleted, or null when it is gone for good.
  restorable_until: string | null;
};

/// `null` for a database older than the column, which deleted for good.
export function restorableOf(row: unknown): Restorable {
  const until = (row as { restorable_until?: unknown } | null)?.restorable_until;
  return { restorable_until: typeof until === 'string' ? until : null };
}

export const RESTORE_NOTICE =
  'The reply says whether the runner can get it back: "restorable_until" is the time until which they can restore it under Recently deleted in Threkir, and null means it is gone for good. Tell the runner which. You cannot know before the call, so do not promise that it can be restored, and you cannot restore it or see what is there yourself.';

export function restoreText(r: Restorable): string {
  return r.restorable_until === null
    ? 'It is gone for good and cannot be restored in Threkir.'
    : `The runner can restore it under Recently deleted in Threkir until ${r.restorable_until}.`;
}
