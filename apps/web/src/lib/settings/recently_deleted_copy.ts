/// The words for a deleted item's kind and for what a restore answered. Apart
/// from `recently_deleted.ts` because `core/data.ts` imports that one: a
/// message named there is downloaded by every reader (decisions § 1802).
import type { MessageKey } from '../i18n/messages';
import type { DeletedItemKind, RestoreResult } from './recently_deleted';

export const DELETED_ITEM_KIND_KEYS = {
	food: 'recentlyDeleted.kindFood',
	gym_workout: 'recentlyDeleted.kindWorkout',
	gym_routine: 'recentlyDeleted.kindRoutine',
	session_plan: 'recentlyDeleted.kindSessionPlan',
	run: 'recentlyDeleted.kindRun',
	saved_meal: 'recentlyDeleted.kindSavedMeal',
	recipe: 'recentlyDeleted.kindRecipe',
} as const satisfies Record<DeletedItemKind, MessageKey>;

/// What to say about a restore, and whether the item is still in the trash.
export const RESTORE_RESULTS = {
	restored: { key: 'recentlyDeleted.restored', tone: 'success', leaves: true },
	already_restored: { key: 'recentlyDeleted.alreadyRestored', tone: 'success', leaves: true },
	conflict: { key: 'recentlyDeleted.conflict', tone: 'error', leaves: false },
	not_found: { key: 'recentlyDeleted.restoreGone', tone: 'info', leaves: true },
} as const satisfies Record<
	RestoreResult,
	{ key: MessageKey; tone: 'success' | 'info' | 'error'; leaves: boolean }
>;
