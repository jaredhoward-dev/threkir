/// The water counts /nutrition shows, one per diary day, and the sending of
/// the taps behind them. A tap is written to this browser before it is sent
/// and stays until its reply arrives, so one made offline, or whose reply was
/// lost, is sent again later under the same id and counted once
/// (decisions § 3121).
///
/// A reply can only change the day it was sent for. Reads and taps on one day
/// run one after another, so a read cannot return a total from before a tap it
/// raced. Other tabs share the stored queue: it is read again at every write,
/// and a day another tab saved a tap for is read again here.

import {
	dropStaleTaps,
	parseWaterQueue,
	removeTap,
	shownWaterMl,
	waterTapRefused,
	type WaterTap,
} from './water_queue.ts';

export interface WaterDayView {
	/// Null until the day's count is known, and again when reading it failed.
	ml: number | null;
	failed: boolean;
}

export interface WaterDaysIo {
	userId: string;
	/// Null where the browser has no storage: every tap is then sent at once.
	store: Pick<Storage, 'getItem' | 'setItem' | 'removeItem'> | null;
	now(): Date;
	newId(): string;
	read(day: string): Promise<number>;
	/// Moves the counts this browser held before the account did. It runs before
	/// any stored tap is sent: the import keeps a day's larger count, so a tap
	/// counted first would be lost under it.
	moveFirst(): Promise<void>;
	/// Sends one tap and answers its day's new total. An error's `code` is the
	/// server's SQLSTATE.
	adjust(tap: WaterTap): Promise<number>;
	/// Runs `send` while no other tab is sending.
	exclusive(send: () => Promise<void>): Promise<void>;
	onchange(day: string, view: WaterDayView): void;
	/// A tap that will never be saved has been taken back.
	onlost(error: unknown): void;
}

interface DayState {
	saved: number | null;
	failed: boolean;
	last: Promise<unknown>;
}

/// How long a read waits for the day's waiting taps to be sent first.
const SEND_BEFORE_READ_MS = 3000;

export function waterQueueKey(userId: string): string {
	return `water_queue_${userId}`;
}

/// Runs `send` under the Web Lock `name`, or plainly where locks are missing
/// or refused: sending twice is harmless, not sending is not.
export async function withTabLock(
	locks: Pick<LockManager, 'request'> | undefined,
	name: string,
	send: () => Promise<void>,
): Promise<void> {
	let started = false;
	const run = () => {
		started = true;
		return send();
	};
	if (!locks) return run();
	try {
		await locks.request(name, run);
	} catch (e) {
		if (started) throw e;
		await run();
	}
}

function refusedByServer(e: unknown): boolean {
	const code = (e as { code?: unknown } | null)?.code;
	return waterTapRefused(typeof code === 'string' ? code : null);
}

export class WaterDays {
	#io: WaterDaysIo;
	#key: string;
	#days = new Map<string, DayState>();
	/// Every tap not yet answered: the stored queue, plus this tab's own.
	#waiting: WaterTap[] = [];
	/// Taps made here. They leave only on an answer given here, so a write by
	/// another tab that raced ours cannot lose one.
	#mine = new Set<string>();
	/// Taps storage would not take, sent straight away instead.
	#unstored = new Set<string>();
	/// Taps sent without an answer: the server may have counted them.
	#unsure = new Set<string>();
	/// Taps answered here, in case storage still lists one.
	#answered = new Set<string>();
	#sending: Promise<void> | null = null;
	#again = false;

	constructor(io: WaterDaysIo) {
		this.#io = io;
		this.#key = waterQueueKey(io.userId);
		this.#sync();
	}

	#state(day: string): DayState {
		let s = this.#days.get(day);
		if (!s) {
			s = { saved: null, failed: false, last: Promise.resolve() };
			this.#days.set(day, s);
		}
		return s;
	}

	#show(day: string, s: DayState): void {
		this.#io.onchange(day, { ml: shownWaterMl(s.saved, this.#waiting, day), failed: s.failed });
	}

	#inTurn<T>(s: DayState, op: () => Promise<T>): Promise<T> {
		const run = s.last.then(op);
		s.last = run.catch(() => {});
		return run;
	}

	/// False when storage would not take the change.
	#write(change: (queue: WaterTap[]) => WaterTap[]): boolean {
		const { store } = this.#io;
		if (!store) return false;
		try {
			const raw = store.getItem(this.#key);
			const next = change(dropStaleTaps(parseWaterQueue(raw), this.#io.now().toISOString()));
			if (next.length === 0) {
				if (raw !== null) store.removeItem(this.#key);
			} else {
				const text = JSON.stringify(next);
				if (text !== raw) store.setItem(this.#key, text);
			}
			return true;
		} catch {
			return false;
		}
	}

	/// Takes in what other tabs stored, and answers the days whose taps they
	/// took out. Such a tap was most likely saved, so it is counted as saved
	/// until the day is read again.
	#sync(): Set<string> {
		let raw: string | null;
		try {
			raw = this.#io.store?.getItem(this.#key) ?? null;
		} catch {
			return new Set();
		}
		const stored = parseWaterQueue(raw).filter((t) => !this.#answered.has(t.id));
		const listed = new Set(stored.map((t) => t.id));
		const days = new Set<string>();
		for (const tap of this.#waiting) {
			if (listed.has(tap.id)) continue;
			if (this.#mine.has(tap.id)) {
				stored.push(tap);
				continue;
			}
			const s = this.#days.get(tap.day);
			if (!s) continue;
			s.saved = shownWaterMl(s.saved, [tap], tap.day);
			days.add(tap.day);
		}
		this.#waiting = dropStaleTaps(stored, this.#io.now().toISOString());
		return days;
	}

	#readAgain(days: Iterable<string>): void {
		for (const day of days) void this.load(day).catch(() => {});
	}

	#settle(tap: WaterTap): void {
		this.#answered.add(tap.id);
		this.#mine.delete(tap.id);
		this.#unstored.delete(tap.id);
		this.#unsure.delete(tap.id);
		this.#waiting = removeTap(this.#waiting, tap.id);
		this.#write((queue) => removeTap(queue, tap.id));
	}

	/// False when the tap was kept for later.
	async #sendTap(tap: WaterTap): Promise<boolean> {
		const s = this.#state(tap.day);
		try {
			const total = await this.#inTurn(s, () => this.#io.adjust(tap));
			this.#settle(tap);
			s.saved = total;
			s.failed = false;
			this.#show(tap.day, s);
			return true;
		} catch (e) {
			if (!refusedByServer(e) && !this.#unstored.has(tap.id)) {
				this.#unsure.add(tap.id);
				if (this.#mine.has(tap.id)) {
					this.#write((queue) => (queue.some((t) => t.id === tap.id) ? queue : [...queue, tap]));
				}
				return false;
			}
			this.#settle(tap);
			this.#show(tap.day, s);
			this.#io.onlost(e);
			return true;
		}
	}

	async #sendWaiting(): Promise<void> {
		this.#write((queue) => queue);
		let moved = false;
		for (;;) {
			this.#readAgain(this.#sync());
			const tap = this.#waiting.find((t) => !this.#unstored.has(t.id));
			if (!tap) return;
			if (!moved) {
				try {
					await this.#io.moveFirst();
				} catch (e) {
					if (!refusedByServer(e)) return;
				}
				moved = true;
			}
			if (!(await this.#sendTap(tap))) return;
		}
	}

	/// Sends the waiting taps one at a time, oldest first, stopping at the
	/// first that has to be kept. Never rejects.
	send(): Promise<void> {
		this.#again = true;
		this.#sending ??= Promise.resolve().then(async () => {
			while (this.#again) {
				this.#again = false;
				await this.#io.exclusive(() => this.#sendWaiting()).catch(() => {});
			}
			this.#sending = null;
		});
		return this.#sending;
	}

	/// Reads the day's count. Rejects when it cannot be read: a count already
	/// known stays, and one that is not is unknown rather than 0. The day's
	/// waiting taps go first: one whose reply was lost may already be in the
	/// total, so while it still has no answer a known count is not read again.
	async load(day: string): Promise<void> {
		if (this.#waiting.some((t) => t.day === day)) {
			let timer: ReturnType<typeof setTimeout> | undefined;
			const late = new Promise<void>((resolve) => (timer = setTimeout(resolve, SEND_BEFORE_READ_MS)));
			await Promise.race([this.send(), late]);
			clearTimeout(timer);
		}
		const s = this.#state(day);
		if (s.saved !== null && this.#waiting.some((t) => t.day === day && this.#unsure.has(t.id))) {
			this.#show(day, s);
			return;
		}
		try {
			s.saved = await this.#inTurn(s, () => this.#io.read(day));
			s.failed = false;
		} catch (e) {
			s.failed = s.saved === null;
			throw e;
		} finally {
			this.#show(day, s);
		}
	}

	/// Shows the change at once and sends it. One that cannot be sent now is
	/// kept for later; one that can never be saved is taken back and reported
	/// to `onlost`. A day whose count is unknown takes none.
	async change(day: string, deltaMl: number): Promise<void> {
		const s = this.#state(day);
		if (s.saved === null) return;
		const tap: WaterTap = { id: this.#io.newId(), day, delta_ml: deltaMl, at: this.#io.now().toISOString() };
		this.#mine.add(tap.id);
		this.#waiting = [...this.#waiting, tap];
		const stored = this.#write((queue) => [...queue, tap]);
		if (!stored) this.#unstored.add(tap.id);
		this.#show(day, s);
		if (stored) await this.send();
		else await this.#sendTap(tap);
	}

	/// Another tab wrote to localStorage: the window's storage event.
	storageChanged(key: string | null, oldValue: string | null): void {
		if (key !== null && key !== this.#key) return;
		const days = this.#sync();
		for (const tap of parseWaterQueue(oldValue)) {
			if (this.#answered.has(tap.id) || !this.#days.has(tap.day)) continue;
			if (!this.#waiting.some((t) => t.id === tap.id)) days.add(tap.day);
		}
		for (const [day, s] of this.#days) if (s.saved !== null) this.#show(day, s);
		this.#readAgain(days);
		if (this.#waiting.some((t) => this.#mine.has(t.id))) void this.send();
	}
}
