import { localStore } from '../core/browser_storage.ts';

// Run detail's "Show this run on the board?" prompt (issue #1588, decisions
// § 2973): whether to ask the owner of a private run that set a counted park
// course time to make the run public, and the runs they answered "Not now"
// for. Pure but for the two storage calls at the foot, and a parity pair with
// `apps/mobile_android/lib/board_prompt.dart`.

/** The most runs a device remembers a "Not now" for; the oldest drop first. */
export const BOARD_PROMPT_DISMISSED_MAX = 200;

export interface BoardPromptTime {
	state: string;
	counts_on_boards: boolean;
}

export interface BoardPromptInput<T extends BoardPromptTime> {
	/** The viewer owns the run. */
	owner: boolean;
	/** The run's audience is Only me. False for any wider one, and while it is unknown. */
	isPrivate: boolean;
	/** The owner answered "Not now" for this run on this device. */
	dismissed: boolean;
	/** The run's park course times, as the server lists them. */
	times: readonly T[];
}

/**
 * The course time the prompt names, or null for no prompt. Only the owner of
 * a private run is asked, once per run, and only when every time the run
 * claimed counts on a board: a time that is excluded, under review or blocked
 * by the run-level rule has its own note, and making the run public would
 * not put it on a board. An `unclaimed` time is ignored: it stays private
 * until the runner adds it, so it neither blocks the question nor is named by
 * it (§ 3172).
 */
export function boardPromptTime<T extends BoardPromptTime>(input: BoardPromptInput<T>): T | null {
	if (!input.owner || !input.isPrivate || input.dismissed) return null;
	const claimed = input.times.filter((t) => t.state !== 'unclaimed');
	if (claimed.length === 0) return null;
	if (!claimed.every((t) => t.state === 'ok' && t.counts_on_boards)) return null;
	return claimed[0];
}

/** The stored list read back: run ids only, each once, nothing else trusted. */
export function parseDismissedRuns(stored: unknown): string[] {
	if (!Array.isArray(stored)) return [];
	const out: string[] = [];
	for (const id of stored) {
		if (typeof id === 'string' && id !== '' && !out.includes(id)) out.push(id);
	}
	return out.slice(-BOARD_PROMPT_DISMISSED_MAX);
}

/** [dismissed] with [runId] as its newest entry, capped at `BOARD_PROMPT_DISMISSED_MAX`. */
export function withDismissedRun(dismissed: readonly string[], runId: string): string[] {
	return [...dismissed.filter((id) => id !== runId), runId].slice(-BOARD_PROMPT_DISMISSED_MAX);
}

const KEY_PREFIX = 'run_app.board_prompt_dismissed_v1';

export function boardPromptStorageKey(userId: string): string {
	return `${KEY_PREFIX}:${userId}`;
}

/** The runs [userId] answered "Not now" for in this browser; none when storage is unreadable. */
export function readDismissedRuns(userId: string): string[] {
	try {
		const raw = localStore()?.getItem(boardPromptStorageKey(userId)) ?? null;
		return raw === null ? [] : parseDismissedRuns(JSON.parse(raw));
	} catch (_) {
		return [];
	}
}

/** Remembers the "Not now" for [runId]; returns the list either way, so the page hides the prompt even when the write fails. */
export function dismissBoardPrompt(userId: string, runId: string): string[] {
	const next = withDismissedRun(readDismissedRuns(userId), runId);
	try {
		localStore()?.setItem(boardPromptStorageKey(userId), JSON.stringify(next));
	} catch (_) {
		// Storage is blocked or full: the prompt stays hidden for this visit.
	}
	return next;
}
