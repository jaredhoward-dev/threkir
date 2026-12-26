/// `can_undo` on the runs and gym workouts the connector lists (decisions
/// § 3387): whether undo_manual_run or undo_gym_workout would take the item
/// back now. The database answers with the undo's own checks, for the calling
/// app's own writes only.

import { reportFailure, type ReportFailure } from './failures.ts';

export type CanUndo = (id: string) => boolean | null;
export type ReadCanUndo = (token: string, ids: string[]) => Promise<CanUndo>;

/// `read` is absent while the undo tool is not offered, so nothing can be
/// undone. A failed read leaves the answer unknown instead of losing the list.
export function canUndoReader(
  read: ((token: string, ids: string[]) => Promise<Set<string>>) | undefined,
  what: string,
  report: ReportFailure | undefined,
): ReadCanUndo {
  return async (token, ids) => {
    if (!read || ids.length === 0) return () => false;
    try {
      const undoable = await read(token, ids);
      return (id) => undoable.has(id);
    } catch (e) {
      await reportFailure(report, what, e);
      return () => null;
    }
  };
}
