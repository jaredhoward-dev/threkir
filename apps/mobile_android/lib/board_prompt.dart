import 'park_courses.dart' show RunParkCourseTime;

// Run detail's "Show this run on the board?" prompt (issue #1588, decisions
// § 2973): whether to ask the owner of a private run that set a counted park
// course time to make the run public, and the runs they answered "Not now"
// for. Pure, and a parity pair with `apps/web/src/lib/parks/board_prompt.ts`.

/// The most runs a device remembers a "Not now" for; the oldest drop first.
const int kBoardPromptDismissedMax = 200;

/// The course time the prompt names, or null for no prompt. Only the owner of
/// a private run is asked, once per run, and only when every time the run
/// claimed counts on a board: a time that is excluded, under review or blocked
/// by the run-level rule has its own note, and making the run public would
/// not put it on a board. An `unclaimed` time is ignored: it stays private
/// until the runner adds it, so it neither blocks the question nor is named by
/// it (§ 3172). [isPrivate] is false for any audience wider than Only me, and
/// while the audience is unknown.
RunParkCourseTime? boardPromptTime({
  required bool owner,
  required bool isPrivate,
  required bool dismissed,
  required List<RunParkCourseTime> times,
}) {
  if (!owner || !isPrivate || dismissed) return null;
  final claimed = [for (final t in times) if (!t.unclaimed) t];
  if (claimed.isEmpty) return null;
  if (!claimed.every((t) => t.state == 'ok' && t.countsOnBoards)) return null;
  return claimed.first;
}

/// The stored list read back: run ids only, each once, nothing else trusted.
List<String> parseDismissedRuns(Object? stored) {
  if (stored is! List) return [];
  final out = <String>[];
  for (final id in stored) {
    if (id is String && id.isNotEmpty && !out.contains(id)) out.add(id);
  }
  return _newest(out);
}

/// [dismissed] with [runId] as its newest entry, capped at
/// [kBoardPromptDismissedMax].
List<String> withDismissedRun(List<String> dismissed, String runId) =>
    _newest([...dismissed.where((id) => id != runId), runId]);

List<String> _newest(List<String> ids) => ids.length <= kBoardPromptDismissedMax
    ? ids
    : ids.sublist(ids.length - kBoardPromptDismissedMax);
