/// The race poll behind realtime: asks one question at a time, only while the
/// tab is visible, backs off while the answers fail, and spreads its viewers
/// out so a field of spectators does not ask in step (decisions § 3450).
///
/// `startVisiblePoll` is the fixed-cadence sibling for a page one person reads.

import type { VisibilitySource } from '../format/local_day_ticker';

/// The live board when no ping has brought a read: a third of
/// `LIVE_STALE_AFTER_MS`, so a runner still sending is not marked delayed for
/// want of asking.
export const LIVE_BOARD_POLL_MS = 30_000;
export const LIVE_BOARD_POLL_CAP_MS = 120_000;
/// The event page's race row.
export const RACE_ROW_POLL_MS = 2_000;
export const RACE_ROW_POLL_CAP_MS = 30_000;
/// Failures in a row before the event page says its race is old: one dropped
/// answer is not news.
export const RACE_ROW_TELL_AFTER = 3;
/// An answer slower than this counts as a failure, so a request that never
/// settles cannot end the poll.
export const RACE_POLL_LIMIT_MS = 15_000;

export function racePollDelay(baseMs: number, capMs: number, failures: number, random: number): number {
	return Math.min(baseMs * 2 ** failures, capMs) * (1 + random / 4);
}

export interface RacePollOptions<T> {
	baseMs: number;
	capMs: number;
	/// When the answer on screen was last read by any path. Younger than
	/// `baseMs`, and the poll waits out the rest instead of asking.
	freshAt?: () => number;
	ask: () => Promise<T>;
	/// Never called with an answer older than a later ask, or after teardown.
	apply: (value: T) => void;
	onFail: (failures: number, err: unknown) => void;
}

export interface RacePollDeps {
	setTimeout: (fn: () => void, ms: number) => unknown;
	clearTimeout: (handle: unknown) => void;
	now: () => number;
	random: () => number;
	doc: VisibilitySource | null;
}

const browserDeps = (): RacePollDeps => ({
	setTimeout: (fn, ms) => globalThis.setTimeout(fn, ms),
	clearTimeout: (h) => globalThis.clearTimeout(h as ReturnType<typeof setTimeout>),
	now: Date.now,
	random: Math.random,
	doc: typeof document === 'undefined' ? null : document
});

export function startRacePoll<T>(o: RacePollOptions<T>, deps: RacePollDeps = browserDeps()): () => void {
	let timer: unknown = null;
	let limit: unknown = null;
	let ended = false;
	let failures = 0;
	let turn = 0;

	const visible = () => deps.doc === null || deps.doc.visibilityState === 'visible';
	const clear = () => {
		if (timer !== null) deps.clearTimeout(timer);
		timer = null;
	};
	const clearLimit = () => {
		if (limit !== null) deps.clearTimeout(limit);
		limit = null;
	};
	const wait = (ms: number) => {
		clear();
		if (!ended && visible()) timer = deps.setTimeout(beat, ms);
	};
	const next = () => wait(racePollDelay(o.baseMs, o.capMs, failures, deps.random()));
	const fail = (err: unknown) => {
		clearLimit();
		failures++;
		next();
		o.onFail(failures, err);
	};

	function beat() {
		timer = null;
		const age = o.freshAt ? deps.now() - o.freshAt() : Infinity;
		if (age >= 0 && age < o.baseMs) {
			failures = 0;
			wait(racePollDelay(o.baseMs - age, o.capMs, 0, deps.random()));
			return;
		}
		const mine = ++turn;
		let late = false;
		limit = deps.setTimeout(() => {
			late = true;
			fail(new Error('race poll: no answer in time'));
		}, RACE_POLL_LIMIT_MS);
		o.ask().then(
			(value) => {
				if (ended || mine !== turn) return;
				clearLimit();
				failures = 0;
				next();
				o.apply(value);
			},
			(err) => {
				if (!ended && mine === turn && !late) fail(err);
			}
		);
	}

	const onVisibility = () => {
		if (!visible()) clear();
		else if (timer === null && limit === null) beat();
	};

	next();
	deps.doc?.addEventListener('visibilitychange', onVisibility);
	return () => {
		ended = true;
		clear();
		clearLimit();
		deps.doc?.removeEventListener('visibilitychange', onVisibility);
	};
}
