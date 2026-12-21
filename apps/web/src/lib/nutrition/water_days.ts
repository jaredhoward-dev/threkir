/// The water counts /nutrition shows, one per diary day, so a reply that lands
/// after the runner stepped to another day can only change the day it was sent
/// for. Reads and taps on one day run one after another: a read cannot return
/// a total from before a tap it raced, and each tap's reply is the day's whole
/// total with the taps still waiting counted on top.

export interface WaterDayView {
	/// Null until the day's count is known, and again when reading it failed.
	ml: number | null;
	failed: boolean;
}

export interface WaterDaysIo {
	read(day: string): Promise<number>;
	/// Adds `deltaMl` and answers the day's new total.
	adjust(day: string, deltaMl: number): Promise<number>;
	onchange(day: string, view: WaterDayView): void;
}

interface DayState {
	saved: number | null;
	failed: boolean;
	pending: number[];
	last: Promise<unknown>;
}

export class WaterDays {
	#io: WaterDaysIo;
	#days = new Map<string, DayState>();

	constructor(io: WaterDaysIo) {
		this.#io = io;
	}

	#state(day: string): DayState {
		let s = this.#days.get(day);
		if (!s) {
			s = { saved: null, failed: false, pending: [], last: Promise.resolve() };
			this.#days.set(day, s);
		}
		return s;
	}

	#show(day: string, s: DayState): void {
		const ml = s.saved === null ? null : s.pending.reduce((sum, d) => Math.max(0, sum + d), s.saved);
		this.#io.onchange(day, { ml, failed: s.failed });
	}

	#queue<T>(s: DayState, op: () => Promise<T>): Promise<T> {
		const run = s.last.then(op);
		s.last = run.catch(() => {});
		return run;
	}

	/// Reads the day's count. Rejects when it cannot be read: a count already
	/// known stays, and one that is not is unknown rather than 0.
	async load(day: string): Promise<void> {
		const s = this.#state(day);
		try {
			s.saved = await this.#queue(s, () => this.#io.read(day));
			s.failed = false;
		} catch (e) {
			s.failed = s.saved === null;
			throw e;
		} finally {
			this.#show(day, s);
		}
	}

	/// Shows the change at once and saves it. Rejects, with the change taken
	/// back, when it was not saved. A day whose count is unknown takes none.
	async change(day: string, deltaMl: number): Promise<void> {
		const s = this.#state(day);
		if (s.saved === null) return;
		s.pending.push(deltaMl);
		this.#show(day, s);
		try {
			const total = await this.#queue(s, () => this.#io.adjust(day, deltaMl));
			s.saved = total;
			s.failed = false;
		} finally {
			s.pending.shift();
			this.#show(day, s);
		}
	}
}
