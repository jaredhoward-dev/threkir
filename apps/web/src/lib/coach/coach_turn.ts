/// What happened to a question the Coach did not finish answering, and which
/// message a row from the server is (decisions § 3519).
///
/// Dart twin: `apps/mobile_android/lib/coach_turn.dart`. Keep the rules and the
/// test counts in lockstep.

export interface TurnMessage {
	/// Null until the server says which row this is.
	id: string | null;
	role: string;
	content: string;
}

/// A question the server holds and whose answer stopped. `partial` is what had
/// been written, '' for nothing.
export interface CutAnswer {
	questionId: string;
	partial: string;
	/// The id the question was sent under, repeated on a retry. Null when it was
	/// asked before this chat was opened.
	turnId: string | null;
}

/// A reply still missing after this long is not on its way: the Coach endpoint
/// is stopped at 30 seconds.
export const COACH_REPLY_OVERDUE_MS = 2 * 60 * 1000;

/// False only when the server refused before it stored anything. Every 4xx of
/// `/api/coach` does; a 5xx, or no answer at all, can come after the insert.
export function mayHaveSaved(status: number | null): boolean {
	return status == null || status < 400 || status >= 500;
}

/// The row a question was stored as: the newest one of the runner's with this
/// text that was not in the conversation when it was asked.
export function savedQuestionId(
	rows: readonly TurnMessage[],
	known: ReadonlySet<string>,
	text: string,
): string | null {
	for (let i = rows.length - 1; i >= 0; i--) {
		const row = rows[i];
		if (row.role === 'user' && row.id != null && !known.has(row.id) && row.content === text) {
			return row.id;
		}
	}
	return null;
}

/// Where in `messages` a row that has just arrived belongs: the index it is
/// already at, or of the bubble drawn before its id was known, else -1 for a
/// message of its own.
export function liveRowIndex(
	messages: readonly TurnMessage[],
	row: { id: string; role: string; content: string },
): number {
	const at = messages.findIndex((m) => m.id === row.id);
	if (at !== -1) return at;
	return messages.findIndex(
		(m) =>
			m.id == null &&
			m.role === row.role &&
			m.content !== '' &&
			(row.role === 'user' ? row.content === m.content : row.content.startsWith(m.content)),
	);
}

/// Whether the answer is still the one that stopped, with nothing after it.
export function stillCut(messages: readonly TurnMessage[], cut: CutAnswer | null): boolean {
	if (!cut) return false;
	const at = messages.findIndex((m) => m.id === cut.questionId);
	if (at === -1) return false;
	const after = messages.slice(at + 1);
	if (after.length === 0) return true;
	return (
		after.length === 1 &&
		after[0].role === 'assistant' &&
		cut.partial !== '' &&
		after[0].content === cut.partial
	);
}

/// The last question of a conversation just read, when its reply is overdue.
export function overdueQuestion(
	last: { id: string | null; role: string } | undefined,
	askedAtMs: number,
	nowMs: number,
): CutAnswer | null {
	if (!last || last.role !== 'user' || last.id == null) return null;
	if (!(nowMs - askedAtMs > COACH_REPLY_OVERDUE_MS)) return null;
	return { questionId: last.id, partial: '', turnId: null };
}

/// The `code` of a 409 from `/api/coach` for a question it already has: another
/// request is answering it, or has answered it (decisions § 3622).
export const COACH_TURN_ANSWERING = 'coach_turn_answering';
export const COACH_TURN_ANSWERED = 'coach_turn_answered';

/// Whether a refusal is about a question the server is dealing with, so its
/// answer is waited for instead of asked for.
export function turnInHand(status: number, code: unknown): boolean {
	return status === 409 && (code === COACH_TURN_ANSWERING || code === COACH_TURN_ANSWERED);
}

/// Whether a conversation just read ends with an answer that was not in it when
/// the question was asked.
export function answerArrived(rows: readonly TurnMessage[], known: ReadonlySet<string>): boolean {
	const last = rows[rows.length - 1];
	return last?.role === 'assistant' && last.id != null && !known.has(last.id);
}

/// How long a retry waits for the answer another request is writing, and how
/// often it looks. The server lets a dead request's question go after 45 s.
export const COACH_ANSWER_WAIT_MS = 48 * 1000;
export const COACH_ANSWER_POLL_MS = 3 * 1000;
