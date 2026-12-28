import { DbError } from '../core/supabase_error';
import type { ChallengeMetric } from '../types';

/// The metrics a `park_collection_id` may scope: `challenges_park_collection_id_ck`
/// refuses it on every other one (decisions § 2903).
export function isParkChallengeMetric(metric: ChallengeMetric): boolean {
	return metric === 'park_courses' || metric === 'parks';
}

export type CollectionRef = { id: string; title: string; slug: string };

/// The collection a challenge is scoped to, or null when it is unscoped or
/// the collection is not among the active ones the reader can see.
export function challengeCollection<T extends CollectionRef>(
	collections: readonly T[],
	parkCollectionId: string | null | undefined
): T | null {
	if (!parkCollectionId) return null;
	return collections.find((c) => c.id === parkCollectionId) ?? null;
}

/// Whether the server refused a challenge because the collection picked for it
/// was retired after the form read the list
/// (`challenges_refuse_retired_collection`, 20280725700000).
export function isRetiredCollectionRefusal(e: unknown): boolean {
	return e instanceof DbError && /^park_collection_retired\b/.test(e.message);
}

/// Whether a list of challenges needs the collections read at all.
export function anyCollectionScoped(
	challenges: readonly { park_collection_id: string | null }[]
): boolean {
	return challenges.some((c) => c.park_collection_id !== null);
}
