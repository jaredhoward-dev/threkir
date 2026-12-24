import { chunk } from '../social/feed_merge';

export const DELETE_RUNS_CONCURRENCY = 8;

/// Runs `deleteFn` across `ids` in bounded `concurrency`-sized waves,
/// preserving the `Promise.allSettled` partial-failure contract (one
/// rejection doesn't abort the rest) and the per-id ordering within a
/// wave. Returns what became of each id, in the order given. Extracted from
/// `deleteRuns` in data.ts so the concurrency bound is unit-testable
/// without importing the Supabase-backed data module (issue #343).
export async function deleteRunsBounded<T>(
	ids: string[],
	deleteFn: (id: string) => Promise<T>,
	concurrency = DELETE_RUNS_CONCURRENCY,
): Promise<PromiseSettledResult<T>[]> {
	const results: PromiseSettledResult<T>[] = [];
	for (const batch of chunk(ids, concurrency)) {
		results.push(...(await Promise.allSettled(batch.map((id) => deleteFn(id)))));
	}
	return results;
}
