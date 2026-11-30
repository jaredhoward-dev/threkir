import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../activity_type_labels.dart';
import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../park_courses.dart' show RunParkCourseTime;
import '../preferences.dart' show UnitFormat, formatEffortTime;
import '../screens/park_courses_screen.dart';
import 'single_flight.dart';
import 'top_banner.dart';

/// The owner's park courses on run detail that the run started but got no
/// time on, one card each saying which rule it missed and how far along it
/// got, opening the course. The same words as web run detail.
/// Nothing while loading, for a run with no attempt, or signed out; a failed
/// read leaves the section out, so run detail never depends on it.
///
/// Above them, the notes saying why a time the run did set is off the board
/// (issue #1455): an excluded or under-review time, or a run the boards'
/// run-level rule leaves out, read from [activityType] and [metadata].
class RunParkCourseAttempts extends StatefulWidget {
  final ApiClient api;
  final String runId;
  final DistanceUnit unit;

  /// The run's stored activity type (`metadata.activity_type`); null is a run.
  final String? activityType;

  /// The run's metadata, for `import_provenance`.
  final Map<String, dynamic>? metadata;

  const RunParkCourseAttempts({
    super.key,
    required this.api,
    required this.runId,
    required this.unit,
    this.activityType,
    this.metadata,
  });

  @override
  State<RunParkCourseAttempts> createState() => _RunParkCourseAttemptsState();
}

class _RunParkCourseAttemptsState extends State<RunParkCourseAttempts> {
  List<ParkCourseAttempt> _attempts = const [];
  List<RunParkCourseTime> _times = const [];
  final _opening = SingleFlight();

  @override
  void initState() {
    super.initState();
    _load();
    _loadTimes();
  }

  Future<void> _loadTimes() async {
    if (widget.api.userId == null) return;
    try {
      final rows = await widget.api
          .fetchRunParkCourseTimes(widget.runId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() => _times = [for (final r in rows) RunParkCourseTime.fromRow(r)]);
    } catch (e) {
      debugPrint('run park course attempts: times read failed: $e');
    }
  }

  Future<void> _load() async {
    if (widget.api.userId == null) return;
    try {
      final rows = await widget.api
          .fetchParkCourseAttempts(widget.runId)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() => _attempts = rows);
    } catch (e) {
      debugPrint('run park course attempts: read failed: $e');
    }
  }

  Future<void> _open(ParkCourseAttempt a) => _opening.openOnce(() async {
    try {
      final found = await widget.api
          .fetchParkCourseBySlugs(a.parkSlug, a.courseSlug)
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      if (found == null) {
        showTopBanner(
          context,
          AppLocalizations.of(context).runDetailParkCourseOpenFailed,
        );
        return;
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ParkCourseScreen(
            api: widget.api,
            listing: found.park,
            course: found.course,
          ),
        ),
      );
    } catch (e) {
      debugPrint('run park course attempts: open failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        AppLocalizations.of(context).runDetailParkCourseOpenFailed,
      );
    }
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return ParkCourseAttemptCards(
      attempts: _attempts,
      notes: parkCourseStandingNotes(
        l10n,
        _times,
        runBoardBlock(widget.activityType, widget.metadata),
        activityTypeLabelFor(l10n, widget.activityType),
      ),
      unit: widget.unit,
      onOpen: _open,
    );
  }
}

/// One card per attempt: the sentence saying why there is no time, then a bar
/// of how far along the course the run got with "2.10 km of 5.00 km" under
/// it. The reason is always words, never a colour.
class ParkCourseAttemptCards extends StatelessWidget {
  final List<ParkCourseAttempt> attempts;
  final List<StandingNote> notes;
  final DistanceUnit unit;
  final void Function(ParkCourseAttempt attempt) onOpen;

  const ParkCourseAttemptCards({
    super.key,
    required this.attempts,
    this.notes = const [],
    required this.unit,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    if (attempts.isEmpty && notes.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (notes.isNotEmpty) _StandingNotes(notes: notes),
        if (attempts.isNotEmpty) _attemptCards(context),
      ],
    );
  }

  Widget _attemptCards(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // semantics-children: a group name, read once before the cards inside it
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourseAttempts,
      child: Column(
        key: const Key('run-park-course-attempts'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final a in attempts)
            ListCard(
              key: Key('run-park-course-attempt-${a.parkCourseId}'),
              margin: const EdgeInsets.fromLTRB(
                AppInsets.gutter,
                AppSpace.sm,
                AppInsets.gutter,
                0,
              ),
              onTap: () => onOpen(a),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    parkCourseAttemptText(l10n, a, unit),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpace.sm),
                  _ProgressLine(attempt: a, unit: unit),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// One card per note saying why a time the run set is off the board. Plain
/// text: there is nothing to open, and no appeal endpoint exists yet.
class _StandingNotes extends StatelessWidget {
  final List<StandingNote> notes;

  const _StandingNotes({required this.notes});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    // semantics-children: a group name, read once before the notes inside it
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourseStanding,
      child: Column(
        key: const Key('run-park-course-standing'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final n in notes)
            ListCard(
              key: Key('run-park-course-standing-${n.id}'),
              margin: const EdgeInsets.fromLTRB(
                AppInsets.gutter,
                AppSpace.sm,
                AppInsets.gutter,
                0,
              ),
              child: Text(n.text, style: theme.textTheme.bodyLarge),
            ),
        ],
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  final ParkCourseAttempt attempt;
  final DistanceUnit unit;

  const _ProgressLine({required this.attempt, required this.unit});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final text = parkCourseAttemptProgressText(l10n, attempt, unit);
    return Semantics(
      container: true,
      label: l10n.runDetailParkCourseAttemptProgressLabel,
      value: text,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ProgressBar(value: parkCourseAttemptFraction(attempt)),
            const SizedBox(height: AppSpace.xs),
            Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How far along the course the run got, 0..1.
double parkCourseAttemptFraction(ParkCourseAttempt a) =>
    a.courseM <= 0 ? 0 : (a.progressM / a.courseM).clamp(0.0, 1.0);

/// "2.10 km of 5.00 km" in the runner's unit.
String parkCourseAttemptProgressText(
  AppLocalizations l10n,
  ParkCourseAttempt a,
  DistanceUnit unit,
) => l10n.runDetailParkCourseAttemptProgress(
  UnitFormat.shortDistance(a.progressM.toDouble(), unit),
  UnitFormat.shortDistance(a.courseM.toDouble(), unit),
);

/// The one sentence saying why [a] got no time and what to do next time.
String parkCourseAttemptText(
  AppLocalizations l10n,
  ParkCourseAttempt a,
  DistanceUnit unit,
) {
  switch (a.outcome) {
    case ParkCourseAttemptOutcome.stoppedShort:
      return l10n.runDetailParkCourseAttemptStoppedShort(
        a.courseName,
        UnitFormat.shortDistance(a.progressM.toDouble(), unit),
        UnitFormat.shortDistance(a.courseM.toDouble(), unit),
      );
    case ParkCourseAttemptOutcome.skippedCheckpoint:
      return l10n.runDetailParkCourseAttemptSkippedCheckpoint(
        a.courseName,
        a.missedCheckpoint ?? 1,
        a.checkpointCount,
      );
    case ParkCourseAttemptOutcome.offCourse:
      return l10n.runDetailParkCourseAttemptOffCourse(a.courseName);
    case ParkCourseAttemptOutcome.gpsGap:
      return l10n.runDetailParkCourseAttemptGpsGap(a.courseName);
    case ParkCourseAttemptOutcome.wrongDirection:
      return l10n.runDetailParkCourseAttemptWrongDirection(a.courseName);
    case ParkCourseAttemptOutcome.mockedLocation:
      return l10n.runDetailParkCourseAttemptMockedLocation(a.courseName);
  }
}

/// The activity types a board counts: `private.is_on_foot_activity`'s
/// allowlist. Mirrors `ON_FOOT_ACTIVITIES` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
const List<String> kOnFootActivities = ['run', 'walk', 'hike', 'stroller'];

/// Why every course time on a run is off the boards (issue #1455).
enum RunBoardBlock { activity, manual, trainer, flagged, imported }

/// The boards' run-level rule (decisions § 2617, § 2623): on foot, and
/// `import_provenance` absent, null or `recorded`; an unclassified value
/// counts nowhere. Null when the run counts. Mirrors `runBoardBlock` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
RunBoardBlock? runBoardBlock(
  String? activityType,
  Map<String, dynamic>? metadata,
) {
  if (!kOnFootActivities.contains(activityType ?? 'run')) {
    return RunBoardBlock.activity;
  }
  final raw = metadata?[MetadataKeys.importProvenance];
  if (raw == null || raw == 'recorded') return null;
  return switch (raw) {
    'manual' => RunBoardBlock.manual,
    'trainer' => RunBoardBlock.trainer,
    'flagged' => RunBoardBlock.flagged,
    _ => RunBoardBlock.imported,
  };
}

/// One note on run detail: the effort id (or `run`) and its sentence.
class StandingNote {
  final String id;
  final String text;
  const StandingNote(this.id, this.text);
}

/// One note per excluded or under-review time, with the reason the decider
/// wrote, then one for the whole run when [block] keeps its times off. A
/// state this build does not know is left out. Mirrors
/// `parkCourseStandingNotes` in
/// `apps/web/src/lib/parks/park_course_standing.ts`.
List<StandingNote> parkCourseStandingNotes(
  AppLocalizations l10n,
  List<RunParkCourseTime> times,
  RunBoardBlock? block,
  String activityLabel,
) {
  final out = <StandingNote>[];
  for (final t in times) {
    final time = formatEffortTime(t.timeSeconds.toDouble());
    final reason = t.stateReason?.trim() ?? '';
    final String? text = switch (t.state) {
      'excluded' => reason.isEmpty
          ? l10n.runDetailParkCourseExcludedNoReason(t.courseName, time)
          : l10n.runDetailParkCourseExcluded(t.courseName, time, reason),
      'under_review' => reason.isEmpty
          ? l10n.runDetailParkCourseUnderReviewNoReason(t.courseName, time)
          : l10n.runDetailParkCourseUnderReview(t.courseName, time, reason),
      _ => null,
    };
    if (text != null) out.add(StandingNote(t.effortId, text));
  }
  if (block != null && times.isNotEmpty) {
    out.add(StandingNote('run', switch (block) {
      RunBoardBlock.activity =>
        l10n.runDetailParkCourseOffBoardActivity(activityLabel),
      RunBoardBlock.manual => l10n.runDetailParkCourseOffBoardManual,
      RunBoardBlock.trainer => l10n.runDetailParkCourseOffBoardTrainer,
      RunBoardBlock.flagged => l10n.runDetailParkCourseOffBoardFlagged,
      RunBoardBlock.imported => l10n.runDetailParkCourseOffBoardImported,
    }));
  }
  return out;
}
