/// What the Recently deleted page decides (issue #1684 P3.7, decisions
/// § 3213): how one page of the list becomes rows, how long an item has left,
/// what each answer from the database means, and where focus goes once a row
/// has gone. The reads and writes are in `recently_deleted_api.ts`.
export type DeletedItemKind = 'food' | 'gym_workout' | 'gym_routine' | 'session_plan' | 'run' | 'saved_meal' | 'recipe';

export function parseDeletedItemKind(value: string): DeletedItemKind | null {
	switch (value) {
		case 'food':
		case 'gym_workout':
		case 'gym_routine':
		case 'session_plan':
		case 'run':
		case 'saved_meal':
		case 'recipe':
			return value;
		default:
			return null;
	}
}

/// Where a restore puts each kind back. Exhaustive, so a new kind has to say,
/// and a list that starts to show one of these tables is outdated by its
/// restore without a change here (`LISTS_BY_TABLE`, `core/list_freshness.ts`).
export const TABLE_BY_KIND = {
	food: 'food_log',
	gym_workout: 'gym_workouts',
	gym_routine: 'gym_routines',
	session_plan: 'session_plans',
	run: 'runs',
	saved_meal: 'meal_templates',
	recipe: 'recipes',
} as const satisfies Record<DeletedItemKind, string>;

/// A row as `list_deleted_items` returns it. The generated type leaves out
/// that an item can have no name.
export interface DeletedItemRow {
	item_kind: string;
	item_id: string;
	name: string | null;
	/// Null for an item that has no day of its own, such as a routine.
	item_date: string | null;
	deleted_at: string;
	expires_at: string;
	/// Missing from a database older than this build.
	gone_on_strava?: boolean;
	/// A run's; null for the rest, missing from a database older than this build.
	distance_m?: number | null;
	duration_s?: number | null;
}

export interface DeletedItem {
	/// Unique in the list: an id is only unique within its kind.
	key: string;
	kind: DeletedItemKind;
	id: string;
	name: string | null;
	itemDate: string | null;
	deletedAt: string;
	expiresAt: string;
	/// The activity was deleted on Strava, so the run is erased at `expiresAt`
	/// even when it is restored (decisions § 3412).
	goneOnStrava: boolean;
	distanceM: number | null;
	durationS: number | null;
}

/// What an import can know a deleted run by when a file does not name it.
export type DeletedRun = Pick<DeletedItem, 'itemDate' | 'distanceM' | 'durationS'>;

/// Null for a kind added to the database since this build, which has no name
/// to show it by. The phone leaves it out too.
export function asDeletedItem(row: DeletedItemRow): DeletedItem | null {
	const kind = parseDeletedItemKind(row.item_kind);
	if (!kind) return null;
	return {
		key: `${kind}:${row.item_id}`,
		kind,
		id: row.item_id,
		name: row.name?.trim() || null,
		itemDate: row.item_date,
		deletedAt: row.deleted_at,
		expiresAt: row.expires_at,
		goneOnStrava: row.gone_on_strava === true,
		distanceM: row.distance_m ?? null,
		durationS: row.duration_s ?? null,
	};
}

export const DELETED_ITEMS_PAGE_SIZE = 20;

export interface DeletedItemsPage {
	items: DeletedItem[];
	/// `deleted_at` of the last row, exactly as the server wrote it: a `Date`
	/// drops the microseconds, and the next page would then start with a row
	/// already shown or miss one. Counted over every row sent, shown or not, so
	/// what lies past one left out can be reached. Null when there is no more.
	before: string | null;
}

export function deletedItemsPage(rows: readonly DeletedItemRow[], pageSize: number): DeletedItemsPage {
	return {
		items: rows.map(asDeletedItem).filter((i) => i !== null),
		before: rows.length < pageSize ? null : (rows.at(-1)?.deleted_at ?? null),
	};
}

type FetchPage = (before: string | null) => Promise<DeletedItemsPage>;

/// Every run on every page of the list, by id; none while the trash is off.
/// Throws when a page could not be read.
export async function runsInTrash(fetchPage: FetchPage): Promise<Map<string, DeletedRun>> {
	const runs = new Map<string, DeletedRun>();
	let before: string | null = null;
	do {
		let page: DeletedItemsPage;
		try {
			page = await fetchPage(before);
		} catch (e) {
			if (isRecentlyDeletedOff(e)) return runs;
			throw e;
		}
		for (const item of page.items) if (item.kind === 'run') runs.set(item.id, item);
		before = page.before;
	} while (before !== null);
	return runs;
}

const DAY_MS = 24 * 60 * 60 * 1000;

/// Whole days left, rounded up so an item deleted a moment ago has 28; 0 in
/// the last 24 hours, which the copy calls less than a day. The phone counts
/// the same way.
export function daysLeft(expiresAt: string, now: number): number {
	const ms = Date.parse(expiresAt) - now;
	return ms < DAY_MS ? 0 : Math.ceil(ms / DAY_MS);
}

export type RestoreResult = 'restored' | 'already_restored' | 'conflict' | 'not_found';

/// Null for an answer this build does not know, which the page reports as a
/// failure rather than guessing that the item is back.
export function parseRestoreResult(value: unknown): RestoreResult | null {
	switch (value) {
		case 'restored':
		case 'already_restored':
		case 'conflict':
		case 'not_found':
			return value;
		default:
			return null;
	}
}

/// SQLSTATE 0A000 — every function of the trash refuses with it while the
/// `recently_deleted` switch is off for the caller.
export function isRecentlyDeletedOff(error: unknown): boolean {
	return typeof error === 'object' && error !== null && (error as { code?: unknown }).code === '0A000';
}

/// What the runner was told before a delete (decisions § 3225).
///   * restorable: that they can restore it, so it may only go to the trash.
///   * for_good: that nothing brings it back.
///   * unasked: neither, so the trash takes it when there is one.
export type DeleteChoice = 'restorable' | 'for_good' | 'unasked';
export type DeleteOutcome = 'trashed' | 'deleted';

export interface DeleteSteps {
	/// `move_to_trash`; the answer, or a throw.
	move: () => Promise<unknown>;
	/// `delete_for_good`, for an older copy of the item already in the trash.
	eraseCopy: () => Promise<unknown>;
	/// The live row, permanently.
	remove: () => Promise<void>;
}

/// The one rule for a delete the trash can take: only the switch being off
/// leads from the trash to a permanent delete, and only when the runner was
/// not promised a restore. Every other failure is thrown with nothing deleted.
export async function runDelete(choice: DeleteChoice, steps: DeleteSteps): Promise<DeleteOutcome> {
	const trash = choice === 'for_good' ? steps.eraseCopy : steps.move;
	let answer: unknown;
	try {
		answer = await trash();
	} catch (e) {
		if (choice === 'restorable' || !isRecentlyDeletedOff(e)) throw e;
		await steps.remove();
		return 'deleted';
	}
	if (choice === 'for_good') {
		await steps.remove();
		return 'deleted';
	}
	if (answer === 'moved') return 'trashed';
	// The runner has no such item: deleted elsewhere, or by a call whose reply
	// was lost.
	if (answer === 'not_found') return 'deleted';
	throw new Error('move_to_trash: unexpected answer');
}

/// No version of a run has this stamp, so a run that was not there when it was
/// asked for is not deleted when it has come back since.
export const NO_VERSION = '1970-01-01T00:00:00Z';

/// Sends a delete of a run as the version just read, so one that arrives after
/// the run was kept and uploaded again does nothing (decisions § 3408). The
/// server answers `changed` then. A job can move the stamp in between, so it is
/// read again, three times at most.
export async function atRunVersion(
	read: () => Promise<{ updated_at: string | null } | null>,
	send: (updatedAt: string | undefined) => Promise<unknown>,
): Promise<unknown> {
	for (let tries = 0; tries < 3; tries++) {
		const row = await read();
		const answer = await send(row ? (row.updated_at ?? undefined) : NO_VERSION);
		if (answer !== 'changed') return answer;
	}
	throw new Error('run delete: the run kept changing');
}

/// SQLSTATE 55006: this run cannot be deleted now, because it is still being
/// recorded or a payment must always find it.
const RUN_IN_USE = '55006';

export function isRunInUse(error: unknown): boolean {
	return typeof error === 'object' && error !== null && (error as { code?: unknown }).code === RUN_IN_USE;
}

export interface BulkDeleteOutcome {
	trashed: string[];
	/// Gone, and not to the trash.
	deleted: string[];
	failed: string[];
	/// How many of `failed` were refused because they are in use.
	inUse: number;
	/// Set when the trash was switched off part way through a delete that
	/// promised a restore. The ids it stopped are in `failed`.
	off: unknown;
}

/// Sorts what became of each item of a bulk delete.
export function bulkDeleteOutcome(
	ids: readonly string[],
	results: readonly PromiseSettledResult<DeleteOutcome>[],
	choice: DeleteChoice,
): BulkDeleteOutcome {
	const out: BulkDeleteOutcome = { trashed: [], deleted: [], failed: [], inUse: 0, off: null };
	for (const [i, r] of results.entries()) {
		if (r.status === 'fulfilled') out[r.value].push(ids[i]);
		else {
			out.failed.push(ids[i]);
			if (isRunInUse(r.reason)) out.inUse++;
			if (choice === 'restorable' && isRecentlyDeletedOff(r.reason)) out.off = r.reason;
		}
	}
	return out;
}

/// The row that takes focus when `removed` leaves the list: the one that moves
/// into its place, else the one before it, else none.
export function rowAfterRemoval(keys: readonly string[], removed: string): string | null {
	const at = keys.indexOf(removed);
	if (at < 0) return null;
	return keys[at + 1] ?? keys[at - 1] ?? null;
}
