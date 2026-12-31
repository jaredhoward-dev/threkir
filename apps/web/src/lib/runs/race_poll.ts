/// The race poll behind realtime: asks one question at a time, only while the
/// tab is visible, backs off while the answers fail, and spreads its viewers
/// out so a field of spectators does not ask in step (decisions § 3450).
///
/// `startVisiblePoll` is the fixed-cadence sibling for a page one person reads.

import type { VisibilitySource } from '../format/local_day_ticker';
import type { RaceSessionStatus } from '../types';
import { RACE_ARM_AFTER_MS, RACE_ARM_LEAD_MS } from '../social/event_primary';
import type { ReadOrder, ReadTurn } from './change_reads';
import { LIVE_STALE_AFTER_MS } from './live_freshness';

/// The live board while its race runs: 6 to 7.5 seconds with the jitter
/// (decisions § 3526).
export const LIVE_BOARD_RUN_POLL_MS = 6_000;
/// The same board once no ping has reached it for `LIVE_STALE_AFTER_MS`, when
/// every runner on it is already marked delayed. A phone sends every ten
/// seconds, so somebody who moves again is on the board by about the time of
/// their second ping.
export const LIVE_BOARD_QUIET_POLL_MS = 15_000;
/// What stands behind realtime on the live page, the most the running board
/// backs off to while it fails, and the board of a race that is not running:
/// a third of `LIVE_STALE_AFTER_MS`, so a runner still sending is not marked
/// delayed for want of asking.
export const LIVE_BOARD_POLL_MS = 30_000;
export const LIVE_BOARD_POLL_CAP_MS = 120_000;
/// The event page's race row.
export const RACE_ROW_POLL_MS = 2_000;
export const RACE_ROW_POLL_CAP_MS = 30_000;
/// The same row while nobody is about to arm or start the race.
export const RACE_ROW_IDLE_POLL_MS = 30_000;
export const RACE_ROW_IDLE_POLL_CAP_MS = 120_000;
/// The same row once the race was cancelled, while it could be armed again.
export const RACE_REARM_POLL_MS = 30_000;
export const RACE_REARM_POLL_CAP_MS = 120_000;
/// Results once the race has finished: they come in late and few, the read is
/// the whole list, and the field's spectators are still there. Two hours of
/// watching is at most sixty asks a tab, and a last ask that fails is asked up
/// to three times more; then the page says it has stopped (decisions §§ 3459,
/// 3623).
export const RACE_RESULTS_POLL_MS = 120_000;
export const RACE_RESULTS_POLL_CAP_MS = 600_000;
export const RACE_RESULTS_POLL_FOR_MS = 2 * 3_600_000;
export const RACE_RESULTS_LAST_TRIES = 3;
/// Failures in a row before the event page says its race is old: one dropped
/// answer is not news.
export const RACE_ROW_TELL_AFTER = 3;
/// An answer slower than this counts as a failure, so a request that never
/// settles cannot end the poll.
export const RACE_POLL_LIMIT_MS = 15_000;

export function racePollDelay(baseMs: number, capMs: number, failures: number, random: number): number {
	return Math.min(baseMs * 2 ** failures, capMs) * (1 + random / 4);
}

/// How much longer a cancelled race could be armed again: until the end of
/// the time in which Arm is the director's next step. 0 once that is over.
export function raceRearmMs(start: string, nowMs: number): number {
	const until = new Date(start).getTime() + RACE_ARM_AFTER_MS;
	return Number.isFinite(until) ? Math.max(0, until - nowMs) : 0;
}

export type RaceRowPace = { baseMs: number; capMs: number; forMs?: number };

/// How often the event page asks for a race that is not over: every two seconds
/// while it runs, while a host could fire GO, and around the start, and every
/// thirty at any other time. `forMs` is how long that answer holds.
export function raceRowPace(
	race: { status: RaceSessionStatus | null; hostGo: boolean; start: string },
	nowMs: number
): RaceRowPace {
	const quick = { baseMs: RACE_ROW_POLL_MS, capMs: RACE_ROW_POLL_CAP_MS };
	const idle = { baseMs: RACE_ROW_IDLE_POLL_MS, capMs: RACE_ROW_IDLE_POLL_CAP_MS };
	const startMs = new Date(race.start).getTime();
	if (race.status === 'running' || (race.status === 'armed' && race.hostGo) || !Number.isFinite(startMs)) {
		return quick;
	}
	const until = (atMs: number) => atMs - nowMs;
	if (until(startMs - RACE_ARM_LEAD_MS) > 0) return { ...idle, forMs: until(startMs - RACE_ARM_LEAD_MS) };
	if (until(startMs + RACE_ARM_AFTER_MS) > 0) return { ...quick, forMs: until(startMs + RACE_ARM_AFTER_MS) };
	return idle;
}

/// How often to read the board of a running race: less often once no ping has
/// come for a while. The quiet is timed on the viewer's clock, because a
/// ping's `at` is the runner's own.
export class BoardPace {
	#at = new Map<string, string>();
	#movedAt: number;

	constructor(nowMs: number) {
		this.#movedAt = nowMs;
	}

	saw(board: readonly { user_id: string; at: string }[], nowMs: number): void {
		if (board.some((p) => this.#at.get(p.user_id) !== p.at)) this.#movedAt = nowMs;
		this.#at = new Map(board.map((p) => [p.user_id, p.at]));
	}

	baseMs(nowMs: number): number {
		return nowMs - this.#movedAt < LIVE_STALE_AFTER_MS ? LIVE_BOARD_RUN_POLL_MS : LIVE_BOARD_QUIET_POLL_MS;
	}
}

export interface RacePollOptions<T> {
	/// Asked again for each wait when the pace can change.
	baseMs: number | (() => number);
	capMs: number;
	/// When the answer on screen was last read by any path. Younger than
	/// `baseMs`, and the poll waits out the rest instead of asking.
	freshAt?: () => number;
	/// Ends the poll with the first ask answered or failed this long after it
	/// began, so a tab shown again later still asks once.
	lastMs?: number;
	/// How many more times that ask is made while it fails, at the poll's own
	/// backoff. None unless given.
	lastTries?: number;
	/// Called after that ask's own `apply` or `onFail`.
	onEnd?: () => void;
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
	let triesLeft = o.lastTries ?? 0;
	const startedAt = deps.now();

	const base = () => (typeof o.baseMs === 'number' ? o.baseMs : o.baseMs());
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
	const next = () => {
		const last = o.lastMs !== undefined && deps.now() - startedAt >= o.lastMs;
		if (last && (failures === 0 || triesLeft-- <= 0)) {
			stop();
			return true;
		}
		wait(racePollDelay(base(), o.capMs, failures, deps.random()));
		return false;
	};
	const fail = (err: unknown) => {
		clearLimit();
		failures++;
		const over = next();
		o.onFail(failures, err);
		if (over) o.onEnd?.();
	};

	function beat() {
		timer = null;
		const age = o.freshAt ? deps.now() - o.freshAt() : Infinity;
		const due = base();
		if (age >= 0 && age < due) {
			failures = 0;
			wait(racePollDelay(due - age, o.capMs, 0, deps.random()));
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
				const over = next();
				o.apply(value);
				if (over) o.onEnd?.();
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

	function stop() {
		ended = true;
		clear();
		clearLimit();
		deps.doc?.removeEventListener('visibilitychange', onVisibility);
	}

	next();
	deps.doc?.addEventListener('visibilitychange', onVisibility);
	return stop;
}

export interface TurnPollOptions<T> {
	ask: () => Promise<T>;
	apply: (value: T, turn: ReadTurn) => void;
	onFail: (failures: number, err: unknown, turn: ReadTurn) => void;
}

/// Gives each ask of a poll a turn among the page's other reads, taken as the
/// ask begins, so its answer and its failure are ordered with theirs.
/// `startRacePoll` answers only its latest ask, so one turn is held.
export function pollInTurn<T>(
	reads: ReadOrder,
	o: TurnPollOptions<T>
): Pick<RacePollOptions<T>, 'ask' | 'apply' | 'onFail'> {
	let turn = 0;
	return {
		ask: () => {
			turn = reads.begin();
			return o.ask();
		},
		apply: (value) => o.apply(value, reads.at(turn)),
		onFail: (failures, err) => o.onFail(failures, err, reads.at(turn))
	};
}
