// The way into the admin effort panel from wherever a catalogue time is shown
// (issue #1455, decisions § 2630). The panel on /admin/reports opens from
// `?effort=<id>`; without these links an admin had to copy a uuid by hand.
// Pure, so the href and the once-per-session admin check are unit-tested.

/** The report queue with one catalogue time's exclude / restore panel open. */
export function adminEffortHref(effortId: string): string {
	return `/admin/reports?effort=${encodeURIComponent(effortId)}`;
}

/**
 * One `am_i_admin` read per signed-in user, shared by every link on the page,
 * so a board of a hundred rows asks once rather than a hundred times. A new
 * user id (sign-out, switch) asks again; no user is never an admin. A failed
 * read hides the link and is not kept, so the next link drawn asks again. The server
 * still refuses a non-admin on every admin RPC: this only hides the link.
 */
export function adminCheckCache(fetchIsAdmin: () => Promise<boolean>) {
	let cached: { userId: string; result: Promise<boolean> } | null = null;
	return (userId: string | null | undefined): Promise<boolean> => {
		if (!userId) return Promise.resolve(false);
		if (cached?.userId !== userId) {
			const asked = {
				userId,
				result: fetchIsAdmin().catch((e) => {
					console.warn('admin check failed', e);
					if (cached === asked) cached = null;
					return false;
				}),
			};
			cached = asked;
		}
		return cached.result;
	};
}
