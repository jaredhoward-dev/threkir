/// Reads what realtime said has changed: soon after the first change, then at
/// most once in each gap however many follow, one read at a time, and only in a
/// tab that can be seen. Changes that arrive meanwhile are one read when it can.
/// The web half of the phone's `change_reads.dart` (decisions §§ 3497, 3505).

import type { VisibilitySource } from '../format/local_day_ticker';

/// Changes that arrive together are read together.
export const CHANGE_SETTLE_MS = 250;
/// A list of names may lag by this much.
export const PEOPLE_READ_GAP_MS = 5_000;
export const RACE_READ_GAP_MS = 1_000;
/// A page with a read that keeps failing sends every change here.
export const PAGE_READ_GAP_MS = 1_000;
/// A request that never settles must not hold up every later change.
export const CHANGE_READ_LIMIT_MS = 15_000;

export interface ChangeReadsOptions {
	read: () => Promise<void>;
	/// Not called in a hidden tab: the change is read again on the way back.
	onFail: (err: unknown) => void;
	settleMs?: number;
	gapMs?: number;
}

export interface ChangeReadsDeps {
	setTimeout: (fn: () => void, ms: number) => unknown;
	clearTimeout: (handle: unknown) => void;
	doc: VisibilitySource | null;
}

const browserDeps = (): ChangeReadsDeps => ({
	setTimeout: (fn, ms) => globalThis.setTimeout(fn, ms),
	clearTimeout: (h) => globalThis.clearTimeout(h as ReturnType<typeof setTimeout>),
	doc: typeof document === 'undefined' ? null : document
});

export class ChangeReads {
	readonly #o: ChangeReadsOptions;
	readonly #deps: ChangeReadsDeps;
	#changed = false;
	#reading = false;
	#closed = false;
	#settle: unknown = null;
	#rest: unknown = null;
	#limit: unknown = null;

	constructor(options: ChangeReadsOptions, deps: ChangeReadsDeps = browserDeps()) {
		this.#o = options;
		this.#deps = deps;
		deps.doc?.addEventListener('visibilitychange', this.#arm);
	}

	changed(): void {
		this.#changed = true;
		this.#arm();
	}

	dispose(): void {
		this.#closed = true;
		for (const timer of [this.#settle, this.#rest, this.#limit]) {
			if (timer !== null) this.#deps.clearTimeout(timer);
		}
		this.#deps.doc?.removeEventListener('visibilitychange', this.#arm);
	}

	#visible(): boolean {
		return this.#deps.doc === null || this.#deps.doc.visibilityState === 'visible';
	}

	#arm = (): void => {
		if (this.#closed || !this.#visible()) {
			if (this.#settle !== null) this.#deps.clearTimeout(this.#settle);
			this.#settle = null;
			return;
		}
		if (!this.#changed || this.#reading || this.#rest !== null || this.#settle !== null) return;
		this.#settle = this.#deps.setTimeout(() => this.#beat(), this.#o.settleMs ?? CHANGE_SETTLE_MS);
	};

	#beat(): void {
		this.#settle = null;
		this.#changed = false;
		this.#reading = true;
		if (this.#o.gapMs) {
			this.#rest = this.#deps.setTimeout(() => {
				this.#rest = null;
				this.#arm();
			}, this.#o.gapMs);
		}
		let open = true;
		const settled = (failed: boolean, err?: unknown) => {
			if (!open || this.#closed) return;
			open = false;
			this.#deps.clearTimeout(this.#limit);
			this.#limit = null;
			this.#reading = false;
			if (failed && this.#visible()) this.#o.onFail(err);
			else if (failed) this.#changed = true;
			this.#arm();
		};
		this.#limit = this.#deps.setTimeout(
			() => settled(true, new Error('change read: no answer in time')),
			CHANGE_READ_LIMIT_MS
		);
		this.#o.read().then(
			() => settled(false),
			(err) => settled(true, err)
		);
	}
}

/// One read's place among a page's others. An answer and a told failure are
/// kept apart: rows are held back only by newer rows, a failure is told only
/// while no read begun after it has answered, and only a read begun after the
/// one that failed takes the message back (decisions § 3623).
export interface ReadTurn {
	/// Whether the answer is drawn over what is there.
	lands(what: string): boolean;
	/// Whether an answer that landed also takes back a failure told of `what`.
	clears(what: string): boolean;
	/// Whether the failure is told. Notes it, so an older answer keeps it up.
	fails(what: string): boolean;
	/// Whether a read begun after this one has answered already.
	late(what: string): boolean;
}

/// Numbers reads as they begin, so an answer is never put over one from a read
/// that began after it.
export class ReadOrder {
	#begun = 0;
	readonly #landed = new Map<string, number>();
	readonly #failed = new Map<string, number>();

	begin(): number {
		return ++this.#begun;
	}

	late(what: string, turn: number): boolean {
		return turn < (this.#landed.get(what) ?? 0);
	}

	/// False when a later read of `what` has landed already.
	lands(what: string, turn: number): boolean {
		if (this.late(what, turn)) return false;
		this.#landed.set(what, turn);
		return true;
	}

	clears(what: string, turn: number): boolean {
		return turn >= (this.#failed.get(what) ?? 0);
	}

	fails(what: string, turn: number): boolean {
		if (this.late(what, turn)) return false;
		if (this.clears(what, turn)) this.#failed.set(what, turn);
		return true;
	}

	at(turn: number): ReadTurn {
		return {
			lands: (what) => this.lands(what, turn),
			clears: (what) => this.clears(what, turn),
			fails: (what) => this.fails(what, turn),
			late: (what) => this.late(what, turn)
		};
	}
}

export interface TurnReadsOptions {
	read: (turn: number) => Promise<void>;
	onFail: (err: unknown, turn: ReadTurn) => void;
}

/// Gives each read of a `ChangeReads` a turn among the page's other reads,
/// taken as the read begins, so its failure is ordered with their answers as
/// its own answer is. `ChangeReads` reports only its latest read, so one turn
/// is held.
export function readsInTurn(reads: ReadOrder, o: TurnReadsOptions): Pick<ChangeReadsOptions, 'read' | 'onFail'> {
	let turn = 0;
	return {
		read: () => {
			turn = reads.begin();
			return o.read(turn);
		},
		onFail: (err) => o.onFail(err, reads.at(turn))
	};
}

/// What one read came to: `late` when a read that began after it had landed.
export type Landed = 'read' | 'failed' | 'late';

/// Writes one read's answer, or its failure, unless a read begun after it has
/// answered, so whoever asked hears of that read and no other. `answer` is
/// null for a read that failed; `tell` puts its failure over the rows, and
/// `clear` takes such a message back. A failure not told holds nothing back.
export function landRead<T>(
	turn: ReadTurn,
	what: string,
	answer: { value: T } | null,
	to: { read: (value: T) => void; clear: () => void; failed: () => void; tell?: () => void }
): Landed {
	if (answer) {
		if (!turn.lands(what)) return 'late';
		to.read(answer.value);
		if (turn.clears(what)) to.clear();
		return 'read';
	}
	if (turn.late(what)) return 'late';
	to.failed();
	if (to.tell && turn.fails(what)) to.tell();
	return 'failed';
}

/// What a message on the page is about. A poll that restarts has read nothing,
/// so the message is taken back only when `is` answers true: another date, or
/// a Retry.
export class ToldAbout {
	#key: string | undefined;

	is(key: string): boolean {
		if (key === this.#key) return false;
		this.#key = key;
		return true;
	}
}
