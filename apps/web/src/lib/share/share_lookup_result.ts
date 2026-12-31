/// The two empty answers a share lookup can give, told apart.
///
/// supabase-js answers a failed read with an `error` and never throws, so a
/// lookup that returns its "no such thing" shape for both cases turns an
/// outage into a 404 with a noindex that the edge keeps for five minutes. A
/// lookup's result extends `SharedLookupState`, which makes it say which one
/// it means, and `share_lookup_unread.test.ts` runs every lookup against a
/// backend that is down (decisions § 3646).

export interface SharedLookupState {
	/// The row could not be asked for, which says nothing about whether it
	/// exists. A row the reader may not see is NOT this: it answers exactly
	/// what a row that never existed answers.
	unread: boolean;
}

export function emptyAnswers<L extends SharedLookupState>(
	empty: Omit<L, 'unread'>,
): { missing: L; unread: L } {
	return {
		missing: { ...empty, unread: false } as L,
		unread: { ...empty, unread: true } as L,
	};
}
