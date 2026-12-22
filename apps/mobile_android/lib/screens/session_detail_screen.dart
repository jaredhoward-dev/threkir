import 'dart:async';

import 'package:api_client/api_client.dart'
    hide SessionPlanBlockInput, SessionPlanItemInput;
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../audio_cues.dart';
import '../event_gym_template.dart';
import '../l10n/gen/app_localizations.dart';
import '../fab_clearance.dart';
import '../health_consent_gate.dart';
import '../local_gym_store.dart';
import '../offline_sync_store.dart';
import '../session_checkin.dart';
import '../session_pacing.dart';
import '../session_resume.dart';
import '../session_resume_store.dart';
import '../session_step_label.dart';
import '../session_step_rounds.dart';
import '../session_steps.dart';
import '../widgets/error_state.dart';
import '../widgets/official_badge.dart';
import '../widgets/session_checkin_picker.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import '../screen_names.dart';
import '../undo_queue.dart';
import '../widgets/undo_bar.dart';
import '../widgets/visibility_icon.dart';

/// Read-only mobile view of a session plan's expanded sequence
/// (session_planner.md P1) plus the timed follow-along runner (P2). The editor
/// lives on web first; mobile reads + plays back.
class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.api,
    this.gymStore,
    required this.planId,
    this.titleHint,
    this.resumeStore = const SessionResumeStore(),
  });

  final ApiClient api;
  final LocalGymStore? gymStore;
  final String planId;
  final String? titleHint;

  /// The runner's in-progress record (issue #1655); a test swaps it.
  final SessionResumeStore resumeStore;

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

SessionItemKind sessionKindFromString(String raw) {
  switch (raw) {
    case 'reps':
      return SessionItemKind.reps;
    case 'flow':
      return SessionItemKind.flow;
    case 'rest':
      return SessionItemKind.rest;
    default:
      return SessionItemKind.hold;
  }
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  // Start and Resume read consent, then open the check-in or the runner: one
  // at a time, so a double tap cannot open two.
  final _start = SingleFlight();
  bool _loading = true;
  bool _error = false;
  String? _title;
  bool _isOfficial = false;
  String? _discipline;
  List<SessionStep> _steps = const [];
  bool _isPublic = false;
  bool _waitBetweenSteps = false;
  String? _checkinLabel;
  SessionCheckin? _checkin;
  String? _workoutId;
  bool _isOwner = false;
  bool _visibilityBusy = false;
  String _planVersion = '';
  SessionResumeRecord? _offerRecord;
  ResumePlan? _offerPlan;
  bool _savingPartial = false;

  @override
  void initState() {
    super.initState();
    _title = widget.titleHint;
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final data = await widget.api.fetchSessionPlan(widget.planId);
      if (!mounted) return;
      if (data == null) {
        setState(() => _loading = false);
        return;
      }
      final input = SessionPlanInput(
        blocks: [
          for (final b in data.blocks)
            SessionPlanBlockInput(
              id: b.id,
              position: b.position,
              name: b.name,
              rounds: b.rounds,
              restBetweenS: b.restBetweenS,
              restBetweenRoundsS: b.restBetweenRoundsS,
            ),
        ],
        items: [
          for (final it in data.items)
            SessionPlanItemInput(
              id: it.id,
              blockId: it.blockId,
              position: it.position,
              movementName: it.movementName,
              kind: sessionKindFromString(it.kind),
              durationS: it.durationS,
              reps: it.reps,
              perSide: it.perSide,
              tempo: it.tempo,
              cue: it.cue,
            ),
        ],
      );
      setState(() {
        _title = data.plan.title;
        _isOfficial = data.isOfficial;
        _discipline = data.plan.discipline;
        _steps = expandSessionSteps(input).steps;
        _isPublic = data.plan.isPublic;
        _waitBetweenSteps = data.plan.waitBetweenSteps;
        _checkinLabel = data.plan.checkinLabel;
        _isOwner = widget.api.userId == data.plan.authorId;
        _planVersion = data.plan.updatedAt.toUtc().toIso8601String();
        _loading = false;
      });
      unawaited(_offerResume());
    } catch (e, s) {
      debugPrint('SessionDetailScreen._load failed: $e\n$s');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
    }
  }

  Future<void> _toggleVisibility() async {
    if (_visibilityBusy) return;
    final l10n = AppLocalizations.of(context);
    final next = !_isPublic;
    setState(() => _visibilityBusy = true);
    try {
      await widget.api.setSessionPlanPublic(widget.planId, next);
      if (mounted) setState(() => _isPublic = next);
    } catch (e) {
      debugPrint('toggle session visibility failed: $e');
      if (mounted) showTopBanner(context, l10n.sessionVisibilityError);
    } finally {
      if (mounted) setState(() => _visibilityBusy = false);
    }
  }

  // The in-progress record (issue #1655): one per user, rewritten by the
  // runner after every transition and every few seconds, offered back here
  // when the plan is opened again.
  Future<void> _offerResume() async {
    final uid = widget.api.userId;
    if (uid == null) return;
    final record = await widget.resumeStore.load(uid);
    if (!mounted || record == null || record.planId != widget.planId) return;
    final plan =
        resolveResume(record, _steps, _planVersion, sessionWallClock());
    if (plan is ResumePartialOnly && !_canSavePartial(record)) {
      // It can't be resumed and nothing in it was done: there is no choice
      // to offer.
      await widget.resumeStore.clear(uid);
      return;
    }
    setState(() {
      _offerRecord = record;
      _offerPlan = plan;
    });
  }

  static bool _canSavePartial(SessionResumeRecord record) =>
      hasCompletedMovement([for (final r in record.results) r.toStepResult()]);

  void _saveProgress(RunnerProgress progress) {
    final uid = widget.api.userId;
    if (uid == null) return;
    unawaited(widget.resumeStore.save(
      uid,
      SessionResumeRecord(
        planId: widget.planId,
        planUpdatedAt: _planVersion,
        planTitle: _title ?? '',
        stepIndex: progress.index,
        stepKey:
            progress.index < _steps.length ? _steps[progress.index].key : '',
        phase: progress.phase,
        startedAtMs: progress.startedAtMs,
        savedAtMs: sessionWallClock(),
        activeMs: progress.activeMs,
        results: resumeResults(_steps, progress.outcomes),
        checkin: _checkin == null
            ? null
            : ResumeCheckin(label: _checkin!.label, score: _checkin!.score),
        workoutId: _workoutId,
      ),
    ));
  }

  Future<void> _forgetRun() async {
    final uid = widget.api.userId;
    if (uid != null) await widget.resumeStore.clear(uid);
  }

  // The record is one per user, so a cancelled run clears it only when it is
  // this plan's: a cancel before the first save must not wipe another plan's
  // unfinished session.
  Future<void> _forgetThisPlanRun() async {
    final uid = widget.api.userId;
    if (uid == null) return;
    final record = await widget.resumeStore.load(uid);
    if (record != null && record.planId == widget.planId) {
      await widget.resumeStore.clear(uid);
    }
  }

  /// The check-in the record carries, as it was asked: its own label, so an
  /// edited or removed question does not change what the score meant.
  static SessionCheckin? _recordedCheckin(SessionResumeRecord record) {
    final c = record.checkin;
    return c == null ? null : parseSessionCheckin(c.toJson());
  }

  int get _estimateS => _steps.isEmpty ? 0 : _steps.last.cumulativeS;

  Future<void> _play({RunnerResume? resumeFrom}) async {
    if (widget.gymStore == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _offerRecord = null;
      _offerPlan = null;
    });
    if (resumeFrom == null) {
      _checkin = null;
      _workoutId = OfflineSyncStore.newUuid();
      final label = sessionCheckinLabel(_checkinLabel);
      // A check-in score is health data: the question is asked only of a
      // runner whose health-data consent is on record; unknown counts as no.
      if (label != null && await healthDataConsented(widget.api) == true) {
        if (!mounted) return;
        final choice = await Navigator.of(context).push<SessionCheckinChoice>(
          MaterialPageRoute(
            settings: ScreenName.sessionRunner.settings,
            builder: (_) => SessionCheckinPage(
              label: label,
              lastScore: lastSessionCheckin(
                [for (final w in widget.gymStore!.workouts) w.row],
                widget.planId,
              )?.score,
            ),
          ),
        );
        if (choice == null || !mounted) return;
        final score = choice.score;
        _checkin =
            score == null ? null : SessionCheckin(label: label, score: score);
      }
    }
    if (!mounted) return;
    final result = await Navigator.of(context).push<_SessionRunOutcome>(
      MaterialPageRoute(
        settings: ScreenName.sessionRunner.settings,
        builder: (_) => _SessionRunnerPage(
          steps: _steps,
          title: _title,
          waitBetweenSteps: _waitBetweenSteps,
          resumeFrom: resumeFrom,
          onProgress: _saveProgress,
        ),
      ),
    );
    if (result == null) {
      await _forgetThisPlanRun();
      return;
    }
    if (!mounted) return;
    // Ended early is partial however much was done: some of the plan was
    // never reached.
    final saved = await _logSession(
      result.results,
      result.endedEarly
          ? SessionVerdict.partial
          : computeSessionAdherence(_steps, result.results).verdict,
      result.durationS,
      result.startedAtMs,
      l10n,
      partial: result.endedEarly,
    );
    if (saved && result.endedEarly && mounted) {
      showTopBanner(context, l10n.sessionResumePartialSaved);
    }
  }

  void _resumeRun() {
    final record = _offerRecord;
    final plan = _offerPlan;
    if (record == null || plan is! ResumeAt) return;
    unawaited(_start.openOnce(() {
      _checkin = _recordedCheckin(record);
      _workoutId = record.workoutId ?? OfflineSyncStore.newUuid();
      return _play(
        resumeFrom: RunnerResume(
          index: plan.index,
          outcomes: plan.outcomes,
          activeMs: record.activeMs,
          startedAtMs: record.startedAtMs,
        ),
      );
    }));
  }

  /// Logs the record: Save as partial, or, for a finished run whose save
  /// did not land (a `done` record), Finish saving with the verdict the run
  /// earned. Either way under the record's workout id, so a save that did
  /// land before its answer was lost is not logged twice.
  Future<void> _logPartial() async {
    final record = _offerRecord;
    if (record == null || _savingPartial || widget.gymStore == null) return;
    final l10n = AppLocalizations.of(context);
    final finishing = _offerPlan is ResumeFinish;
    _checkin = _recordedCheckin(record);
    _workoutId = record.workoutId ?? OfflineSyncStore.newUuid();
    setState(() {
      _savingPartial = true;
      _offerRecord = null;
      _offerPlan = null;
    });
    final results = [for (final r in record.results) r.toStepResult()];
    final verdict = finishing
        ? computeSessionAdherence(_steps, results).verdict
        : SessionVerdict.partial;
    final saved = await _logSession(
      results,
      verdict,
      measuredDurationS(record.activeMs, _estimateS),
      record.startedAtMs,
      l10n,
      partial: !finishing,
    );
    if (!mounted) return;
    setState(() => _savingPartial = false);
    if (saved && !finishing) {
      showTopBanner(context, l10n.sessionResumePartialSaved);
    }
  }

  // Throwing a half-done session away can be undone, so it is held for the
  // undo window rather than confirmed (conventions.md § Destructive actions).
  // The commit only clears the record it was asked to: a session started
  // inside the window has already replaced it.
  void _discardRun() {
    final record = _offerRecord;
    final plan = _offerPlan;
    final uid = widget.api.userId;
    if (record == null || uid == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() {
      _offerRecord = null;
      _offerPlan = null;
    });
    deferDestructive(
      context,
      DeferredDestruction(
        message: l10n.sessionResumeDiscarded,
        commit: () async {
          final current = await widget.resumeStore.load(uid);
          if (current?.startedAtMs == record.startedAtMs) {
            await widget.resumeStore.clear(uid);
          }
        },
        restore: () {
          if (!mounted) return;
          setState(() {
            _offerRecord = record;
            _offerPlan = plan;
          });
        },
      ),
    );
  }

  /// Logs the session. The duration is the time actually spent (start to
  /// finish minus pauses, session_resume.dart), not the plan's estimate, and a
  /// set is logged per step: every step for a finished run, the completed
  /// steps for a partial one.
  Future<bool> _logSession(
    List<SessionStepResult> results,
    SessionVerdict verdict,
    int? durationS,
    int startedAtMs,
    AppLocalizations l10n, {
    bool partial = false,
  }) async {
    final expanded = ExpandedSession(
      steps: _steps,
      totalS: _steps.isEmpty ? 0 : _steps.last.cumulativeS,
    );
    final draft = workoutDraftFromSession(expanded, _title, _discipline);
    final repsByItem = {for (final s in _steps) s.itemId: s.reps};
    final sets = verdict == SessionVerdict.partial && results.length < _steps.length
        ? [
            for (final r in results)
              if (r.kind != SessionItemKind.rest &&
                  r.status == SessionStepStatus.completed)
                SessionDraftItem(
                  exerciseName: r.movementName,
                  durationS: r.targetDurationS,
                  reps: repsByItem[r.itemId],
                ),
          ]
        : draft.sets;
    try {
      await widget.gymStore!.createLocal(
        id: _workoutId,
        title: draft.title,
        startedAt:
            DateTime.fromMillisecondsSinceEpoch(startedAtMs, isUtc: true),
        durationS: durationS,
        sets: [
          for (final s in sets)
            (
              exerciseName: s.exerciseName,
              reps: s.reps,
              weightKg: null,
              rpe: null,
              setType: 'working',
              durationS: s.durationS,
              exerciseId: null,
            ),
        ],
        metadata: {
          MetadataKeys.sessionPlanId: widget.planId,
          MetadataKeys.sessionStepResults: [
            for (final r in results) _stepResultJson(r),
          ],
          MetadataKeys.sessionAdherence: _verdictWire(verdict),
          if (_discipline?.trim().isNotEmpty ?? false)
            MetadataKeys.sessionDiscipline: _discipline!.trim(),
          if (_checkin != null) MetadataKeys.sessionCheckin: _checkin!.toJson(),
        },
      );
      await _forgetRun();
      unawaited(widget.gymStore!.syncWithServer(widget.api));
      if (mounted && !partial) showTopBanner(context, l10n.sessionRunSaved);
      return true;
    } catch (e) {
      // The in-progress record stays, so the next open still offers it.
      debugPrint('session run save failed: $e');
      if (mounted) showTopBanner(context, l10n.sessionRunSaveFailed);
      return false;
    }
  }

  Widget _resumeCard(AppLocalizations l10n) {
    final record = _offerRecord!;
    final plan = _offerPlan!;
    final name = record.planTitle.isEmpty ? l10n.sessionUntitled : record.planTitle;
    final String prompt;
    if (plan is ResumeFinish) {
      prompt = l10n.sessionResumeFinishPrompt(name);
    } else if (plan is ResumeAt) {
      prompt = l10n.sessionResumePrompt(name, plan.index + 1);
    } else if (isResumeExpired(record, sessionWallClock())) {
      prompt = l10n.sessionResumeExpiredPrompt(name);
    } else {
      prompt = l10n.sessionResumeChangedPrompt(name);
    }
    return ListCard(
      key: const ValueKey('session-resume-offer'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(prompt, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (plan is ResumeAt)
                FilledButton(
                  key: const ValueKey('session-resume'),
                  onPressed: _resumeRun,
                  child: Text(l10n.sessionResumeResume),
                ),
              if (plan is ResumeFinish)
                FilledButton(
                  key: const ValueKey('session-resume-finish-saving'),
                  onPressed: _savingPartial ? null : _logPartial,
                  child: Text(l10n.sessionResumeFinishSaving),
                )
              else if (plan is ResumeAt && _canSavePartial(record))
                OutlinedButton(
                  key: const ValueKey('session-resume-save-partial'),
                  onPressed: _savingPartial ? null : _logPartial,
                  child: Text(l10n.sessionResumeSavePartial),
                )
              else if (plan is! ResumeAt)
                FilledButton(
                  key: const ValueKey('session-resume-save-partial'),
                  onPressed: _savingPartial ? null : _logPartial,
                  child: Text(l10n.sessionResumeSavePartial),
                ),
              TextButton(
                key: const ValueKey('session-resume-discard'),
                onPressed: _discardRun,
                child: Text(l10n.sessionResumeDiscard),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return DetailPage(
      title: _title ?? l10n.gymPeerSessions,
      actions: [
        if (_isOwner && !_loading)
          AppBarAction(
            icon: Icon(visibilityIcon(isPublic: _isPublic)),
            label:
                _isPublic ? l10n.sessionMakePrivate : l10n.sessionMakePublic,
            onPressed: _visibilityBusy ? null : _toggleVisibility,
          ),
      ],
      body: _loading
          ? ListSkeleton(
              label: l10n.commonLoading,
              rows: 5,
              rowHeight: 48,
              hasLeading: false,
            )
          : _error
              ? AppErrorState(message: l10n.sessionDetailLoadError, onRetry: _load)
              : _steps.isEmpty
              ? EmptyState(
                  icon: Icons.self_improvement,
                  title: l10n.sessionNotFound,
                )
              : ListView(
                  padding: EdgeInsets.fromLTRB(
                      16, 16, 16, fabScrollClearance(context)),
                  children: [
                    if (_offerRecord != null && _offerPlan != null)
                      _resumeCard(l10n),
                    DetailHero(
                      title: _title ?? l10n.gymPeerSessions,
                      padding: const EdgeInsets.only(bottom: 16),
                      badges: [
                        if (_isOfficial) const OfficialBadge(size: 16),
                      ],
                    ),
                    SectionHeader.title(label: l10n.sessionSteps),
                    const SizedBox(height: 8),
                    for (final group in groupSessionStepsByRound(_steps)) ...[
                      if (group.showHeading)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          child: Text(
                            l10n.sessionRunRound(group.round, group.roundCount),
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                        ),
                      for (final s in group.steps)
                        ListTile(
                          dense: true,
                          title: Text(sessionStepLabel(l10n, s)),
                          subtitle: s.cue == null ? null : Text(s.cue!),
                        ),
                    ],
                  ],
                ),
      floatingActionButtonLocation: pageFabLocation(context),
      floatingActionButton: (_loading || _steps.isEmpty || widget.gymStore == null)
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _start.openOnce(_play),
              icon: const Icon(Icons.play_arrow),
              label: Text(l10n.sessionRunStart),
            ),
    );
  }
}

Map<String, dynamic> _stepResultJson(SessionStepResult r) => {
      'item_id': r.itemId,
      'movement_name': r.movementName,
      'kind': switch (r.kind) {
        SessionItemKind.reps => 'reps',
        SessionItemKind.flow => 'flow',
        SessionItemKind.hold => 'hold',
        SessionItemKind.rest => 'rest',
      },
      if (r.side != null)
        'side': r.side == SessionSide.left ? 'left' : 'right',
      'target_duration_s': r.targetDurationS,
      'actual_duration_s': r.actualDurationS,
      'status': r.status == SessionStepStatus.completed ? 'completed' : 'skipped',
      'round': r.round,
    };

String _verdictWire(SessionVerdict v) => switch (v) {
      SessionVerdict.completed => 'completed',
      SessionVerdict.partial => 'partial',
      SessionVerdict.abandoned => 'abandoned',
    };

class _SessionRunOutcome {
  const _SessionRunOutcome(this.results, this.durationS, this.startedAtMs,
      {this.endedEarly = false});
  final List<SessionStepResult> results;

  /// Wall clock when the run began (resumes keep the first start), which the
  /// log's `started_at` is.
  final int startedAtMs;

  /// The measured session time (session_resume.dart), null when none ran.
  final int? durationS;

  /// Saved from the End session dialog, before the last step.
  final bool endedEarly;
}

enum _EndChoice { save, discard }

/// Where a resumed session picks up (session_resume.dart resolveResume).
class RunnerResume {
  const RunnerResume({
    required this.index,
    required this.outcomes,
    required this.activeMs,
    required this.startedAtMs,
  });

  final int index;
  final List<PacingOutcome?> outcomes;
  final int activeMs;
  final int startedAtMs;
}

/// What the host persists after every transition and every few seconds.
class RunnerProgress {
  const RunnerProgress({
    required this.index,
    required this.phase,
    required this.outcomes,
    required this.activeMs,
    required this.startedAtMs,
  });

  final int index;
  final PacingPhase phase;
  final List<PacingOutcome?> outcomes;
  final int activeMs;
  final int startedAtMs;
}

class SessionBandState {
  const SessionBandState({
    required this.step,
    required this.index,
    required this.total,
    required this.remainingS,
    this.next,
    this.phase = PacingPhase.running,
    this.shownPhase = PacingPhase.running,
    this.countdownS,
    this.canPause = false,
  });

  final SessionStep? step;

  /// The step after [step], previewed while a rest runs.
  final SessionStep? next;
  final int index;
  final int total;

  /// Seconds remaining on a running timed step, else null (a reps step waits
  /// on Done; a step not yet running shows no clock).
  final int? remainingS;
  final PacingPhase phase;

  /// [phase], or the phase a pause froze.
  final PacingPhase shownPhase;

  /// Seconds left on the lead-in or the switch-sides pause, else null.
  final int? countdownS;
  final bool canPause;

  @override
  bool operator ==(Object other) =>
      other is SessionBandState &&
      other.step == step &&
      other.next == next &&
      other.index == index &&
      other.total == total &&
      other.remainingS == remainingS &&
      other.phase == phase &&
      other.shownPhase == shownPhase &&
      other.countdownS == countdownS &&
      other.canPause == canPause;

  @override
  int get hashCode => Object.hash(step, next, index, total, remainingS, phase,
      shownPhase, countdownS, canPause);
}

final Stopwatch _sessionMonotonic = Stopwatch()..start();

/// The clock the runner reads: monotonic, so a wall-clock jump can't stretch
/// or skip a step. A test swaps it for a fake so the pacing flow runs without
/// real seconds passing.
@visibleForTesting
int Function() sessionRunnerClock = () => _sessionMonotonic.elapsedMilliseconds;

/// The wall clock the in-progress record's anchors use (persisted, so they
/// must survive a restart); a test swaps it.
@visibleForTesting
int Function() sessionWallClock = () => DateTime.now().millisecondsSinceEpoch;

/// The keep-alive follow-along player page. Every timing decision is
/// session_pacing's (wait for Start, lead-in, switch sides, Back / Restart /
/// Skip, the double-tap guard), driven by explicit timestamps; this page only
/// ticks the clock while a phase is counting, speaks the cues, and renders a
/// [SessionBandState]. Pops a [_SessionRunOutcome] on finish (the per-step
/// results); pops null on a discarded abandon.
class _SessionRunnerPage extends StatefulWidget {
  const _SessionRunnerPage({
    required this.steps,
    required this.title,
    required this.waitBetweenSteps,
    this.resumeFrom,
    this.onProgress,
  });

  final List<SessionStep> steps;
  final String? title;
  final bool waitBetweenSteps;
  final RunnerResume? resumeFrom;
  final void Function(RunnerProgress progress)? onProgress;

  @override
  State<_SessionRunnerPage> createState() => _SessionRunnerPageState();
}

class _SessionRunnerPageState extends State<_SessionRunnerPage>
    with WidgetsBindingObserver {
  final ValueNotifier<SessionBandState> _band =
      ValueNotifier(const SessionBandState(
    step: null,
    index: 0,
    total: 0,
    remainingS: null,
  ));
  final AudioCues _cues = AudioCues();

  late final PacingConfig _config =
      defaultPacing.copyWith(waitBetweenSteps: widget.waitBetweenSteps);
  late final List<PacingStep> _pacingSteps = [
    for (final s in widget.steps) PacingStep.of(s),
  ];
  late PacingState _pacing;
  Timer? _timer;
  Timer? _saveTimer;
  bool _finished = false;
  int _announcedIndex = -1;
  PacingPhase? _lastPhase;
  int? _lastCountdownSpoken;
  // What a 3 s countdown had no room for, said after "Go".
  List<String> _owed = const [];
  bool _lastLineOwed = false;
  late final int _startedAtMs =
      widget.resumeFrom?.startedAtMs ?? sessionWallClock();
  late int _activeMs = widget.resumeFrom?.activeMs ?? 0;
  late int _sampleMs;
  late int _savedMs;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      WakelockPlus.enable();
    } catch (e) {
      debugPrint('session runner wakelock enable failed: $e');
    }
  }

  bool _started = false;

  // The first step announces itself in the reader's language, which
  // initState cannot read yet.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final now = sessionRunnerClock();
    _sampleMs = now;
    _savedMs = now;
    final resume = widget.resumeFrom;
    _pacing = resume == null
        ? startPacing(_pacingSteps, now, _config)
        : resumePacing(_pacingSteps, resume.index, resume.outcomes, now);
    // The record is rewritten every few seconds whatever the phase, not only
    // while a clock counts (the 250 ms ticker stops on a wait or a reps step),
    // so a run killed mid-wait resumes with its time.
    try {
      _saveTimer = Timer.periodic(
          const Duration(milliseconds: sessionResumeSaveEveryMs),
          (_) => _saveNow());
    } catch (e) {
      debugPrint('session runner save timer start failed: $e');
    }
    _sync();
  }

  // Backgrounding is the last moment the app is sure to run.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.hidden) {
      _saveNow();
    }
  }

  void _saveNow() {
    if (_finished || !_started) return;
    _report(_advance());
  }

  int _advance() {
    final now = sessionRunnerClock();
    _activeMs = accrueActiveMs(_activeMs, _pacing.phase, _sampleMs, now,
        sessionIdleSinceMs(_pacing, _pacingSteps));
    _sampleMs = now;
    return now;
  }

  void _report(int now) {
    _savedMs = now;
    final onProgress = widget.onProgress;
    if (onProgress == null) return;
    try {
      onProgress(RunnerProgress(
        index: _pacing.index,
        phase: _pacing.phase,
        outcomes: List<PacingOutcome?>.of(_pacing.outcomes),
        activeMs: _activeMs,
        startedAtMs: _startedAtMs,
      ));
    } catch (e) {
      // L4 auxiliary: a failed save must never stop the workout.
      debugPrint('session runner progress save failed: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _saveTimer?.cancel();
    _band.dispose();
    try {
      WakelockPlus.disable();
    } catch (e) {
      debugPrint('session runner wakelock disable failed: $e');
    }
    // Leaving cuts the voice off, except its "Session complete".
    if (!_lastLineOwed) {
      try {
        _cues.stop();
      } catch (e) {
        debugPrint('session runner cue stop failed: $e');
      }
    }
    super.dispose();
  }

  bool _counting(PacingState s) =>
      s.phase == PacingPhase.leadIn ||
      s.phase == PacingPhase.switching ||
      (s.phase == PacingPhase.running && isTimedStep(_pacingSteps[s.index]));

  void _tick() {
    try {
      final before = _pacing;
      final now = _advance();
      _pacing = tickPacing(_pacing, _pacingSteps, now, _config);
      if (_pacing.index != before.index ||
          _pacing.phase != before.phase ||
          now - _savedMs >= sessionResumeSaveEveryMs) {
        _report(now);
      }
      _sync();
    } catch (e) {
      // L4 auxiliary: a tick failure must never wedge the runner; the buttons
      // still drive the state machine.
      debugPrint('session runner tick failed: $e');
    }
  }

  void _tap(PacingTap tap) {
    final now = _advance();
    _pacing = tapPacing(_pacing, _pacingSteps, tap, now, _config);
    _report(now);
    _sync();
  }

  void _sync() {
    final s = _pacing;
    if (s.phase == PacingPhase.done) {
      _finish();
      return;
    }
    if (_counting(s)) {
      if (_timer == null) {
        try {
          _timer = Timer.periodic(
              const Duration(milliseconds: 250), (_) => _tick());
        } catch (e) {
          debugPrint('session runner timer start failed: $e');
        }
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }

    final step = widget.steps[s.index];
    final remaining =
        pacingRemainingS(s, _pacingSteps, sessionRunnerClock(), _config);
    final shown = s.phase == PacingPhase.paused ? s.pausedFrom! : s.phase;
    _speak(s, step, shown, remaining);

    _band.value = SessionBandState(
      step: step,
      index: s.index,
      total: widget.steps.length,
      remainingS: shown == PacingPhase.running ? remaining : null,
      next: s.index + 1 < widget.steps.length ? widget.steps[s.index + 1] : null,
      phase: s.phase,
      shownPhase: shown,
      countdownS:
          shown == PacingPhase.leadIn || shown == PacingPhase.switching
              ? remaining
              : null,
      canPause: s.phase == PacingPhase.paused || _counting(s),
    );
  }

  void _speak(
      PacingState s, SessionStep step, PacingPhase shown, int? remaining) {
    if (s.index != _announcedIndex) {
      _announcedIndex = s.index;
      _lastCountdownSpoken = null;
      _announceEnter(step, shown);
    }
    if (s.phase == PacingPhase.running &&
        (_lastPhase == PacingPhase.leadIn ||
            _lastPhase == PacingPhase.switching)) {
      _lastCountdownSpoken = null;
      _announceGo();
    }
    final counts = s.phase == PacingPhase.leadIn ||
        (s.phase == PacingPhase.running &&
            isTimedStep(_pacingSteps[s.index]) &&
            remaining != null &&
            remaining <= 3);
    if (counts &&
        remaining != null &&
        remaining > 0 &&
        remaining != _lastCountdownSpoken) {
      _lastCountdownSpoken = remaining;
      _announceCountdown(remaining);
    }
    _lastPhase = s.phase;
  }

  void _finish({bool endedEarly = false}) {
    _timer?.cancel();
    _timer = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_finished || !mounted) return;
    _finished = true;
    if (!endedEarly) {
      _say(AppLocalizations.of(context).sessionRunComplete);
      _lastLineOwed = true;
    }
    final estimateS =
        widget.steps.isEmpty ? 0 : widget.steps.last.cumulativeS;
    Navigator.of(context).pop(_SessionRunOutcome(
        _results(), measuredDurationS(_activeMs, estimateS), _startedAtMs,
        endedEarly: endedEarly));
  }

  /// The steps with an outcome. One never reached has no row, which is what
  /// tells it from a skipped one.
  List<SessionStepResult> _results() => [
        for (final r in resumeResults(widget.steps, _pacing.outcomes))
          r.toStepResult(),
      ];

  // The guard against a double tap must not swallow the hold the dialog puts
  // on the clock.
  void _togglePauseUnguarded() {
    final now = _advance();
    _pacing = tapPacing(
        _pacing.copyWith(lastTapMs: now - _config.doubleTapMs),
        _pacingSteps,
        PacingTap.pause,
        now,
        _config);
    _report(now);
    _sync();
  }

  Future<void> _confirmEnd() async {
    // Held while the dialog is up: a step running out behind it would log
    // time nobody spent, and the last one would close the dialog, not the
    // page.
    final held = _counting(_pacing);
    if (held) _togglePauseUnguarded();
    if (_finished) return;
    final l10n = AppLocalizations.of(context);
    final canSave = hasCompletedMovement(_results());
    final choice = await showDialog<_EndChoice>(
      context: context,
      builder: (dialog) {
        final discard = TextButton(
          onPressed: () => Navigator.pop(dialog, _EndChoice.discard),
          style: TextButton.styleFrom(
              foregroundColor: Theme.of(dialog).colorScheme.error),
          child: Text(l10n.sessionRunDiscardConfirm),
        );
        final resume = TextButton(
          onPressed: () => Navigator.pop(dialog),
          child: Text(l10n.sessionRunResume),
        );
        return AlertDialog(
          title: Text(
              canSave ? l10n.sessionRunEndTitle : l10n.sessionRunDiscardTitle),
          content: Text(
              canSave ? l10n.sessionRunEndBody : l10n.sessionRunDiscardBody),
          actions: canSave
              ? [
                  discard,
                  resume,
                  FilledButton(
                    key: const Key('session-end-save'),
                    onPressed: () => Navigator.pop(dialog, _EndChoice.save),
                    child: Text(l10n.sessionResumeSavePartial),
                  ),
                ]
              : [resume, discard],
        );
      },
    );
    if (!mounted) return;
    switch (choice) {
      case _EndChoice.save:
        _finish(endedEarly: true);
      case _EndChoice.discard:
        Navigator.of(context).pop();
      case null:
        if (held && _pacing.phase == PacingPhase.paused) {
          _togglePauseUnguarded();
        }
    }
  }

  // ── Audio cues — each effect in its own try/catch so a TTS failure never
  // stops the timer or the runner (L4 layered resilience). ──

  void _say(String line) {
    try {
      unawaited(_cues.speakSessionStep(line).catchError((Object e) {
        debugPrint('session runner step cue failed: $e');
      }));
    } catch (e) {
      debugPrint('session runner step cue failed: $e');
    }
  }

  String _sentences(List<String> parts) =>
      parts.reduce(AppLocalizations.of(context).commonSentencePair);

  String _spokenName(SessionStep step) {
    final l10n = AppLocalizations.of(context);
    return switch (step.side) {
      SessionSide.left => l10n.sessionSideLeft(step.movementName),
      SessionSide.right => l10n.sessionSideRight(step.movementName),
      null => step.movementName.isEmpty ? l10n.sessionRest : step.movementName,
    };
  }

  // Enough to follow along without looking: the movement, which round, how
  // long, and the plan's cue. A repeat is not told its cue again, since a
  // short hold would be over before the voice was.
  void _announceEnter(SessionStep step, PacingPhase shown) {
    final l10n = AppLocalizations.of(context);
    final index = _pacing.index;
    final length = isTimedStep(_pacingSteps[index])
        ? spokenDuration(step.durationS!, l10n)
        : null;
    if (step.kind == SessionItemKind.rest) {
      final next =
          index + 1 < widget.steps.length ? widget.steps[index + 1] : null;
      _say(_sentences([
        _spokenName(step),
        if (length != null) length,
        if (next != null) l10n.sessionRunNext(_spokenName(next)),
      ]));
      return;
    }
    final repeat = isRepeatStep(_pacingSteps, index);
    final cue = step.cue;
    final details = [
      if (step.roundCount > 1)
        l10n.sessionRunRound(step.round, step.roundCount),
      if (length != null) length,
      if (!repeat && cue != null && cue.isNotEmpty) cue,
    ];
    if (shown == PacingPhase.leadIn || shown == PacingPhase.switching) {
      _owed = details;
      _say(_sentences([
        if (shown == PacingPhase.switching) l10n.sessionRunSwitchSides,
        _spokenName(step),
      ]));
      return;
    }
    _owed = const [];
    _say(_sentences([
      // The rest before it already said what was next.
      repeat && shown == PacingPhase.running
          ? l10n.sessionRunGo
          : _spokenName(step),
      ...details,
    ]));
  }

  void _announceGo() {
    final l10n = AppLocalizations.of(context);
    _say(_sentences([l10n.sessionRunGo, ..._owed]));
    _owed = const [];
  }

  void _announceCountdown(int seconds) {
    try {
      unawaited(_cues.countSessionStep(seconds).catchError((Object e) {
        debugPrint('session runner countdown cue failed: $e');
      }));
    } catch (e) {
      debugPrint('session runner countdown cue failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = widget.title ?? l10n.gymPeerSessions;
    // The close button, End session and the system back all ask first;
    // finishing pops past the guard with the results.
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmEnd();
      },
      child: PushedPage(
        title: title,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.sessionRunAbandon,
          onPressed: _confirmEnd,
        ),
        body: ValueListenableBuilder<SessionBandState>(
          valueListenable: _band,
          builder: (_, state, child) => _SessionExecutionBand(
            title: title,
            state: state,
            onDone: () => _tap(PacingTap.done),
            onSkip: () => _tap(PacingTap.skip),
            onPause: () => _tap(PacingTap.pause),
            onStart: () => _tap(PacingTap.start),
            onBack: () => _tap(PacingTap.back),
            onRestart: () => _tap(PacingTap.restart),
            onEnd: _confirmEnd,
          ),
        ),
      ),
    );
  }
}

class _SessionExecutionBand extends StatelessWidget {
  const _SessionExecutionBand({
    required this.title,
    required this.state,
    required this.onDone,
    required this.onSkip,
    required this.onPause,
    required this.onStart,
    required this.onBack,
    required this.onRestart,
    required this.onEnd,
  });

  final String title;
  final SessionBandState state;
  final VoidCallback onDone;
  final VoidCallback onSkip;
  final VoidCallback onPause;
  final VoidCallback onStart;
  final VoidCallback onBack;
  final VoidCallback onRestart;
  final VoidCallback onEnd;

  String _movementName(AppLocalizations l10n, SessionStep s) {
    switch (s.side) {
      case SessionSide.left:
        return l10n.sessionSideLeft(s.movementName);
      case SessionSide.right:
        return l10n.sessionSideRight(s.movementName);
      case null:
        return s.movementName.isEmpty ? l10n.sessionRest : s.movementName;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final step = state.step;
    if (step == null) {
      return EmptyState(
        icon: Icons.task_alt,
        title: l10n.sessionRunComplete,
      );
    }
    final isTimed = step.kind != SessionItemKind.reps &&
        (step.durationS ?? 0) > 0 &&
        state.remainingS != null;
    final target = step.durationS ?? 0;
    final progress = (isTimed && target > 0)
        ? ((target - state.remainingS!) / target).clamp(0.0, 1.0)
        : 0.0;

    // Centred while it fits, scrolling when it does not: at a large text
    // size the step, timer, cue and four buttons outgrow a phone.
    return LayoutBuilder(
      builder: (context, viewport) => SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (viewport.maxHeight - 32).clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeading(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 12),
              Text(
                l10n.sessionRunStepCount(state.index + 1, state.total),
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              if (step.roundCount > 1) ...[
                const SizedBox(height: 4),
                Text(
                  l10n.sessionRunRound(step.round, step.roundCount),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                _movementName(l10n, step),
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              if (isTimed) ...[
                const SizedBox(height: 24),
                Text(
                  l10n.sessionRunRemaining(state.remainingS!),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.displayMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 12),
                ProgressBar(value: progress),
              ],
              if (!isTimed &&
                  step.kind != SessionItemKind.reps &&
                  target > 0) ...[
                const SizedBox(height: 4),
                Text(
                  l10n.sessionRunRemaining(target),
                  key: const Key('session-target'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              if (state.shownPhase == PacingPhase.waiting) ...[
                const SizedBox(height: 24),
                FilledButton(
                  key: const Key('session-start-step'),
                  onPressed: onStart,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(64),
                    textStyle: theme.textTheme.titleLarge,
                  ),
                  child: Text(l10n.sessionRunStartStep),
                ),
              ],
              if (state.countdownS != null) ...[
                const SizedBox(height: 24),
                Text(
                  state.shownPhase == PacingPhase.switching
                      ? l10n.sessionRunSwitchSides
                      : l10n.sessionRunGetReady,
                  key: const Key('session-lead-in-label'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
                Text(
                  '${state.countdownS}',
                  key: const Key('session-lead-in-count'),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.displayMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
              if (step.kind == SessionItemKind.rest &&
                  state.next != null) ...[
                const SizedBox(height: 16),
                Text(
                  l10n.sessionRunNext(sessionStepLabel(l10n, state.next!)),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleSmall,
                ),
              ],
              if (step.cue != null && step.cue!.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  step.cue!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 32),
              // Start is the one filled button while the step waits; a Done
              // before it has run would only record a skip.
              if (state.shownPhase != PacingPhase.waiting) ...[
                FilledButton(
                  onPressed: onDone,
                  child: Text(state.index + 1 == state.total
                      ? l10n.sessionRunFinish
                      : step.kind == SessionItemKind.rest
                          ? l10n.sessionRunEndRest
                          : l10n.sessionRunDone),
                ),
                const SizedBox(height: 8),
              ],
              OutlinedButton(
                onPressed: onSkip,
                child: Text(l10n.sessionRunSkip),
              ),
              if (state.canPause) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: onPause,
                  child: Text(state.phase == PacingPhase.paused
                      ? l10n.sessionRunResume
                      : l10n.sessionRunPause),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onBack,
                      child: Text(l10n.sessionRunBack),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: onRestart,
                      child: Text(l10n.sessionRunRestart),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextButton(
                onPressed: onEnd,
                child: Text(l10n.sessionRunAbandon),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
