/// What happened to a question the Coach did not finish answering, and which
/// message a row from the server is (decisions § 3519).
///
/// Dart twin of `apps/web/src/lib/coach/coach_turn.ts`. Keep the rules and the
/// test counts in lockstep.
library;

/// One message as these rules read it. `id` is null until the server says
/// which row it is.
typedef TurnMessage = ({String? id, String role, String content});

/// A question the server holds and whose answer stopped. `partial` is what had
/// been written, '' for nothing. `turnId` is the id the question was sent
/// under, repeated on a retry; null when it was asked before this chat was
/// opened.
typedef CutAnswer = ({String questionId, String partial, String? turnId});

/// A reply still missing after this long is not on its way: the Coach endpoint
/// is stopped at 30 seconds.
const coachReplyOverdue = Duration(minutes: 2);

/// False only when the server refused before it stored anything. Every 4xx of
/// `/api/coach` does; a 5xx, or no answer at all, can come after the insert.
bool mayHaveSaved(int? status) =>
    status == null || status < 400 || status >= 500;

/// The row a question was stored as: the newest one of the runner's with this
/// text that was not in the conversation when it was asked.
String? savedQuestionId(
  List<TurnMessage> rows,
  Set<String> known,
  String text,
) {
  for (final row in rows.reversed) {
    final id = row.id;
    if (row.role == 'user' &&
        id != null &&
        !known.contains(id) &&
        row.content == text) {
      return id;
    }
  }
  return null;
}

/// Where in [messages] a row that has just arrived belongs: the index it is
/// already at, or of the bubble drawn before its id was known, else -1 for a
/// message of its own.
int liveRowIndex(
  List<TurnMessage> messages, {
  required String id,
  required String role,
  required String content,
}) {
  final at = messages.indexWhere((m) => m.id == id);
  if (at != -1) return at;
  return messages.indexWhere(
    (m) =>
        m.id == null &&
        m.role == role &&
        m.content.isNotEmpty &&
        (role == 'user' ? content == m.content : content.startsWith(m.content)),
  );
}

/// Whether the answer is still the one that stopped, with nothing after it.
bool stillCut(List<TurnMessage> messages, CutAnswer? cut) {
  if (cut == null) return false;
  final at = messages.indexWhere((m) => m.id == cut.questionId);
  if (at == -1) return false;
  final after = messages.sublist(at + 1);
  if (after.isEmpty) return true;
  return after.length == 1 &&
      after.first.role == 'assistant' &&
      cut.partial.isNotEmpty &&
      after.first.content == cut.partial;
}

/// The last question of a conversation just read, when its reply is overdue.
CutAnswer? overdueQuestion(TurnMessage? last, DateTime? askedAt, DateTime now) {
  final id = last?.id;
  if (last == null || id == null || last.role != 'user') return null;
  if (askedAt == null || now.difference(askedAt) <= coachReplyOverdue) {
    return null;
  }
  return (questionId: id, partial: '', turnId: null);
}

/// The `code` of a 409 from `/api/coach` for a question it already has: another
/// request is answering it, or has answered it (decisions § 3622).
const coachTurnAnswering = 'coach_turn_answering';
const coachTurnAnswered = 'coach_turn_answered';

/// Whether a refusal is about a question the server is dealing with, so its
/// answer is waited for instead of asked for.
bool turnInHand(int status, Object? code) =>
    status == 409 && (code == coachTurnAnswering || code == coachTurnAnswered);

/// Whether a conversation just read ends with an answer that was not in it when
/// the question was asked.
bool answerArrived(List<TurnMessage> rows, Set<String> known) {
  if (rows.isEmpty) return false;
  final id = rows.last.id;
  return rows.last.role == 'assistant' && id != null && !known.contains(id);
}

/// How long a retry waits for the answer another request is writing, and how
/// often it looks. The server lets a dead request's question go after 45 s.
const coachAnswerWait = Duration(seconds: 48);
const coachAnswerPoll = Duration(seconds: 3);
