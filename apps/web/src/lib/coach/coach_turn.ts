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

/// Whether `text` is the question on screen whose answer stopped. Typing it
/// again asks for that answer, as Retry does, not for a second question.
export function isCutQuestion(
	messages: readonly TurnMessage[],
	cut: CutAnswer | null,
	text: string,
): boolean {
	return stillCut(messages, cut) && messages.some((m) => m.id === cut?.questionId && m.content === text);
}

/// Whether another question was asked after `questionId`, so an ask typed since
/// is not answered by what came of it.
export function askedAfter(messages: readonly TurnMessage[], questionId: string): boolean {
	const at = messages.findIndex((m) => m.id === questionId);
	return at !== -1 && messages.slice(at + 1).some((m) => m.role === 'user');
}

/// One ask of the Coach, and the id it was sent under. `text` is null when the
/// answer to a question already in the conversation is asked for: `questionId`
/// is that question.
export interface AskedTurn {
	text: string | null;
	anchorId: string | null;
	questionId: string | null;
	planId: string | null;
	turnId: string;
}

/// The question an ask without text is about: the one `thread` ends with.
export function askedQuestionId(thread: readonly TurnMessage[], text: string | null): string | null {
	const last = thread[thread.length - 1];
	return text == null && last?.role === 'user' ? last.id : null;
}

/// The id to repeat when `ask` is `last` again, else null. Two asks without
/// text are the same only when they are about the same question.
export function repeatedTurnId(last: AskedTurn | null, ask: Omit<AskedTurn, 'turnId'>): string | null {
	if (!last || last.text !== ask.text || last.anchorId !== ask.anchorId || last.planId !== ask.planId) return null;
	if (ask.text == null && (ask.questionId == null || ask.questionId !== last.questionId)) return null;
	return last.turnId;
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

/// Whether `rows` show the answer the server says it has given. It may have
/// been on screen before the retry, unless the retry carried the question.
export function answeredInView(
	rows: readonly TurnMessage[],
	known: ReadonlySet<string>,
	text: string | null,
): boolean {
	return answerArrived(rows, text == null ? new Set() : known);
}

/// How long a retry waits for the answer another request is writing, and how
/// often it looks. The server lets a dead request's question go after 45 s.
export const COACH_ANSWER_WAIT_MS = 48 * 1000;
export const COACH_ANSWER_POLL_MS = 3 * 1000;
