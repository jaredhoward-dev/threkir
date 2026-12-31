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

/// Numbers reads as they begin, so an answer is never put over one from a read
/// that began after it.
export class ReadOrder {
	#begun = 0;
	readonly #landed = new Map<string, number>();

	begin(): number {
		return ++this.#begun;
	}

	/// False when a later read of `what` has landed already.
	lands(what: string, turn: number): boolean {
		if (turn < (this.#landed.get(what) ?? 0)) return false;
		this.#landed.set(what, turn);
		return true;
	}
}

/// Whether the read being answered may still write `what`: false once a read
/// that began after it has landed there.
export type TurnLands = (what: string) => boolean;

export interface TurnReadsOptions {
	read: (turn: number) => Promise<void>;
	onFail: (err: unknown, lands: TurnLands) => void;
}

/// Gives each read of a `ChangeReads` a turn among the page's other reads,
/// taken as the read begins, so its failure is ordered with their answers as
/// its own answer is. A failure told through `lands` is not raised over a
/// newer read's rows, and keeps an older read from clearing it. `ChangeReads`
/// reports only its latest read, so one turn is held.
export function readsInTurn(reads: ReadOrder, o: TurnReadsOptions): Pick<ChangeReadsOptions, 'read' | 'onFail'> {
	let turn = 0;
	return {
		read: () => {
			turn = reads.begin();
			return o.read(turn);
		},
		onFail: (err) => o.onFail(err, (what) => reads.lands(what, turn))
	};
}

/// What one read came to: `late` when a read that began after it had landed.
export type Landed = 'read' | 'failed' | 'late';

/// Writes one read's answer, or its failure where that is told, only when its
/// turn lands, so whoever asked hears of that read and no other. `answer` is
/// null for a read that failed.
export function landRead<T>(
	lands: boolean,
	answer: { value: T } | null,
	to: { read: (value: T) => void; failed: () => void }
): Landed {
	if (!lands) return 'late';
	if (answer) to.read(answer.value);
	else to.failed();
	return answer ? 'read' : 'failed';
}
