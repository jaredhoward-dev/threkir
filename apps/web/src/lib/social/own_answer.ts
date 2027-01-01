/// Whether the change that follows the viewer's own answer on an event page
/// has been read already, by the read the page makes after every answer.
///
/// It has when the change is the row exactly as the server answered the write,
/// and a whole read of the date, begun after that answer, has been drawn with
/// nothing failed and no other read of the date still out. One answer accounts
/// for one change at most: any change of the viewer's place uses it up, so a
/// later one that looks the same is read. The phone keeps its own form of this
/// in `event_detail_screen.dart` (decisions § 3502).

import { CHANGE_READ_LIMIT_MS } from '../runs/change_reads';
import { sameInstant } from './event_instance';
import type { RowChange } from './event_page_change';

/// The row the write left. A place given up has its key only, as the change
/// for a deleted row does.
export interface AnswerLeft {
	deleted: boolean;
	row: { event_id: string; user_id: string; instance_start: string };
}

const INSTANTS: readonly string[] = ['instance_start', 'joined_at', 'offer_expires_at'];

/// A column the change does not carry is a difference.
export function isAnswer(change: RowChange, left: AnswerLeft): boolean {
	if ((change.eventType === 'DELETE') !== left.deleted) return false;
	const row = (left.deleted ? change.old : change.new) as Record<string, unknown>;
	return Object.entries(left.row).every(
		([column, value]) =>
			row[column] === value ||
			(INSTANTS.includes(column) && sameInstant(row[column] as string | null, value as string | null))
	);
}

export interface OwnAnswerOptions {
	/// Reads the date again.
	read: () => void;
	/// Whether a read on the page has failed, so that the change must be read.
	owed: () => boolean;
}

export interface OwnAnswerDeps {
	setTimeout: (fn: () => void, ms: number) => unknown;
	clearTimeout: (handle: unknown) => void;
}

const browserDeps: OwnAnswerDeps = {
	setTimeout: (fn, ms) => globalThis.setTimeout(fn, ms),
	clearTimeout: (h) => globalThis.clearTimeout(h as ReturnType<typeof setTimeout>)
};

export class OwnAnswer {
	readonly #o: OwnAnswerOptions;
	readonly #deps: OwnAnswerDeps;
	#left: (AnswerLeft & { turn: number }) | null = null;
	#whole: { instance: string; turn: number } | null = null;
	#answering = 0;
	#reading = 0;
	#held: RowChange[] = [];
	#limit: unknown = null;

	constructor(options: OwnAnswerOptions, deps: OwnAnswerDeps = browserDeps) {
		this.#o = options;
		this.#deps = deps;
	}

	/// Around a press: the write, and the read of the page after it. Changes
	/// that arrive before the returned function is called wait for it, but not
	/// without end.
	answering(): () => void {
		this.#answering++;
		return () => {
			this.#answering--;
			if (this.#answering === 0) this.#release();
		};
	}

	/// The server took the answer. `turn` is taken from the page's `ReadOrder`
	/// now, so every read with a later one began after it.
	took(left: AnswerLeft, turn: number): void {
		this.#left = { ...left, turn };
	}

	/// Around every whole read of a date, whether or not it is drawn.
	reading(): () => void {
		this.#reading++;
		return () => void this.#reading--;
	}

	/// A whole read of `instance` was drawn and nothing in it failed.
	drewWhole(instance: string, turn: number): void {
		this.#whole = { instance, turn };
	}

	/// The viewer's place changed, here or elsewhere.
	changed(change: RowChange): void {
		if (this.#answering === 0) {
			this.#judge(change);
			return;
		}
		this.#held.push(change);
		this.#limit ??= this.#deps.setTimeout(() => this.#release(), CHANGE_READ_LIMIT_MS);
	}

	dispose(): void {
		this.#held = [];
		this.#deps.clearTimeout(this.#limit);
		this.#limit = null;
	}

	#release(): void {
		this.#deps.clearTimeout(this.#limit);
		this.#limit = null;
		for (const change of this.#held.splice(0)) this.#judge(change);
	}

	#judge(change: RowChange): void {
		const left = this.#left;
		this.#left = null;
		const drawn =
			left !== null &&
			isAnswer(change, left) &&
			this.#whole !== null &&
			sameInstant(this.#whole.instance, left.row.instance_start) &&
			this.#whole.turn > left.turn &&
			this.#reading === 0 &&
			!this.#o.owed();
		if (!drawn) this.#o.read();
	}
}
