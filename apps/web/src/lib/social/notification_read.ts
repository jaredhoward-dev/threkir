/// Optimistic "mark read" for the notification bell and the /notifications
/// page. The row and the badge change before the write lands; a refused write
/// puts back exactly the rows it changed, so a notification never shows read
/// and then comes back unread on the next load (issue #1374 FS-14).

export interface ReadableNotification {
	row: { id: string; read_at: string | null };
}

export interface ReadBadge {
	decrement(by?: number): void;
	increment(by?: number): void;
}

/// Marks the unread rows among [ids] read at [now]. Returns the new list and
/// the ids it actually changed; a row already read is left alone.
export function markRowsRead<T extends ReadableNotification>(
	items: T[],
	ids: Iterable<string>,
	now: string,
): { items: T[]; marked: string[] } {
	const wanted = new Set(ids);
	const marked: string[] = [];
	const next = items.map((x) => {
		if (!wanted.has(x.row.id) || x.row.read_at != null) return x;
		marked.push(x.row.id);
		return { ...x, row: { ...x.row, read_at: now } };
	});
	return { items: next, marked };
}

/// Puts [ids] back to unread, but only rows still carrying the [now] stamp
/// this mark wrote: a row a later mark-all settled keeps its newer state.
export function unmarkRows<T extends ReadableNotification>(
	items: T[],
	ids: Iterable<string>,
	now: string,
): T[] {
	const failed = new Set(ids);
	return items.map((x) =>
		failed.has(x.row.id) && x.row.read_at === now
			? { ...x, row: { ...x.row, read_at: null } }
			: x,
	);
}

/// Runs one write per id and resolves with the ids whose write failed.
export async function writeReads(
	ids: string[],
	write: (id: string) => Promise<void>,
): Promise<string[]> {
	const results = await Promise.allSettled(ids.map((id) => write(id)));
	const failed: string[] = [];
	results.forEach((r, i) => {
		if (r.status === 'rejected') {
			console.warn('mark read failed', r.reason);
			failed.push(ids[i]);
		}
	});
	return failed;
}

/// The whole optimistic mark: apply locally, decrement the badge, write, and
/// on failure restore the rows that failed and their share of the badge.
/// [get] / [set] read and replace the caller's list, so a list that changed
/// while the write was in flight is rolled back in its current form.
export async function markReadOptimistic<T extends ReadableNotification>(opts: {
	ids: Iterable<string>;
	get: () => T[];
	set: (items: T[]) => void;
	badge: ReadBadge;
	write: (id: string) => Promise<void>;
	now?: string;
}): Promise<void> {
	const now = opts.now ?? new Date().toISOString();
	const { items, marked } = markRowsRead(opts.get(), opts.ids, now);
	if (marked.length === 0) return;
	opts.set(items);
	opts.badge.decrement(marked.length);
	const failed = await writeReads(marked, opts.write);
	if (failed.length === 0) return;
	opts.set(unmarkRows(opts.get(), failed, now));
	opts.badge.increment(failed.length);
}
