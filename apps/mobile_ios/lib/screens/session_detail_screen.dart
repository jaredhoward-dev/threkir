import 'dart:async';

import 'package:api_client/api_client.dart'
    hide SessionPlanBlockInput, SessionPlanItemInput;
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../a11y_announce.dart';
import '../audio_cues.dart';
import '../event_gym_template.dart';
import '../exercise_demonstration.dart';
import '../l10n/gen/app_localizations.dart';
import '../health_consent_gate.dart';
import '../local_gym_store.dart';
import '../offline_sync_store.dart';
import '../preferences.dart' show activePreferences;
import '../run_haptics_bridge.dart';
import '../session_catch_up.dart';
import '../session_change.dart';
import '../session_checkin.dart';
import '../session_outline.dart';
import '../session_pacing.dart';
import '../session_phase_line.dart';
import '../session_resume.dart';
import '../session_resume_store.dart';
import '../session_step_label.dart';
import '../session_steps.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/error_state.dart';
import '../widgets/held_key_guard.dart';
import '../widgets/official_badge.dart';
import '../widgets/pinned_action_bar.dart';
import '../widgets/session_checkin_picker.dart';
import '../widgets/session_progress_strip.dart';
import '../widgets/session_summary.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import '../screen_names.dart';
import '../undo_queue.dart';
import '../widgets/undo_bar.dart';
import '../widgets/visibility_icon.dart';

typedef SessionDemonstration = Widget? Function(
    BuildContext context, SessionStep step);

/// Read-only mobile view of a session plan's blocks and movements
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
    this.demonstration,
  });

  final ApiClient api;
  final LocalGymStore? gymStore;
  final String planId;
  final String? titleHint;

  /// The runner's in-progress record (issue #1655); a test swaps it.
  final SessionResumeStore resumeStore;

  /// How a movement goes, drawn above its name in the player; null from it
  /// for a movement with nothing to show. The player is laid out to look
  /// right without one. Left out, it is the bundled exercise demonstration.
  final SessionDemonstration? demonstration;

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
  String? _equipment;
  List<SessionStep> _steps = const [];
  List<SessionOutlineBlock> _outline = const [];
  bool _isPublic = false;
  bool _waitBetweenSteps = false;
  String? _checkinLabel;
  SessionCheckin? _checkin;
  String? _workoutId;
  late final AccountMark? _mark;
  bool _isOwner = false;
  bool _visibilityBusy = false;
  String _planVersion = '';
  SessionResumeRecord? _offerRecord;

  /// Whose [_offerRecord] is.
  String? _offerFor;

  /// Who began the session running now. Its record, check-in score included,
  /// is filed for nobody else, and for nobody while they are signed out: a
  /// sign-out takes the record away (decisions § 3476).
  String? _account;
  ResumePlan? _offerPlan;
  bool _savingPartial = false;
  final ScrollController _scroll = ScrollController();
  final FocusNode _resumeFocus = FocusNode(debugLabel: 'session resume');

  @override
  void dispose() {
    _scroll.dispose();
    _resumeFocus.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _mark = widget.gymStore?.accountMark();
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
              repeats: it.repeats,
              restS: it.restS,
              sideOrder: sessionSideOrderFromString(it.sideOrder),
            ),
        ],
      );
      setState(() {
        _title = data.plan.title;
        _isOfficial = data.isOfficial;
        _discipline = data.plan.discipline;
        _equipment = data.plan.equipment;
        _steps = expandSessionSteps(input).steps;
        _outline = outlineSession(input);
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
    if (plan is! ResumeAt && !_canSavePartial(record)) {
      // There is nothing to go back to and nothing in it was done: there is
      // no choice to offer.
      await widget.resumeStore.clear(uid);
      return;
    }
    setState(() {
      _offerRecord = record;
      _offerFor = uid;
      _offerPlan = plan;
    });
  }

  /// Whether the offer on screen is the signed-in account's. One left from
  /// before a sign-out is taken down.
  bool _offerStands() {
    if (widget.api.userId == _offerFor) return true;
    setState(() {
      _offerRecord = null;
      _offerPlan = null;
    });
    return false;
  }

  static bool _canSavePartial(SessionResumeRecord record) =>
      hasCompletedMovement([for (final r in record.results) r.toStepResult()]);

  /// Whether the session is now kept on this phone.
  Future<bool> _saveProgress(RunnerProgress progress) async {
    final uid = _account;
    if (uid == null || widget.api.userId != uid) return false;
    return widget.resumeStore.save(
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
        catchUp: recordCatchUp(_steps, progress.catchUp),
      ),
    );
  }

  Future<void> _forgetRun() async {
    final uid = _account;
    if (uid != null) await widget.resumeStore.clear(uid);
  }

  // The record is one per user, so a cancelled run clears it only when it is
  // this plan's: a cancel before the first save must not wipe another plan's
  // unfinished session.
  Future<void> _forgetThisPlanRun() async {
    final uid = _account;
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

  /// The score the end summary may show: consent is on record now, not only
  /// when the question was asked; unknown counts as no.
  Future<int?> _checkinScoreToShow() async {
    final score = _checkin?.score;
    if (score == null) return null;
    return await healthDataConsented(widget.api) == true ? score : null;
  }

  int get _estimateS => _steps.isEmpty ? 0 : _steps.last.cumulativeS;

  Future<void> _play({RunnerResume? resumeFrom}) async {
    if (widget.gymStore == null) return;
    _account = resumeFrom == null ? widget.api.userId : _offerFor;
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
    final result = await Navigator.of(context).push<_RunnerExit>(
      MaterialPageRoute(
        settings: ScreenName.sessionRunner.settings,
        builder: (_) => _SessionRunnerPage(
          steps: _steps,
          outline: _outline,
          checkinScore: _checkinScoreToShow(),
          demonstration:
              widget.demonstration ?? sessionExerciseDemonstration,
          waitBetweenSteps: _waitBetweenSteps,
          resumeFrom: resumeFrom,
          onProgress: _saveProgress,
        ),
      ),
    );
    switch (result) {
      case null:
        await _forgetThisPlanRun();
      case _StoppedForNow():
        await _showStopped();
      case _SessionRunOutcome():
        await _saveRun(result, l10n);
    }
  }

  /// Stopped for now: the record already holds the session, so offering it
  /// back is all there is to do.
  Future<void> _showStopped() async {
    await _offerResume();
    if (!mounted) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_resumeFocus.context?.mounted ?? false) _resumeFocus.requestFocus();
    });
  }

  Future<void> _saveRun(_SessionRunOutcome result, AppLocalizations l10n) async {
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
    if (record == null || plan is! ResumeAt || !_offerStands()) return;
    unawaited(_start.openOnce(() {
      _checkin = _recordedCheckin(record);
      _workoutId = record.workoutId ?? OfflineSyncStore.newUuid();
      return _play(
        resumeFrom: RunnerResume(
          index: plan.index,
          outcomes: plan.outcomes,
          activeMs: record.activeMs,
          startedAtMs: record.startedAtMs,
          catchUp: plan.catchUp,
        ),
      );
    }));
  }

  /// Logs the record: Save as partial, or, for a finished run whose save
  /// did not land (a `done` record, or a catch-up opened from its end), Finish
  /// saving with the verdict the run earned. Either way under the record's workout id, so a save that did
  /// land before its answer was lost is not logged twice.
  Future<void> _logPartial() async {
    final record = _offerRecord;
    if (record == null || _savingPartial || widget.gymStore == null) return;
    if (!_offerStands()) return;
    _account = _offerFor;
    final l10n = AppLocalizations.of(context);
    final finishing = sessionHadEnded(record);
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
    final uid = _offerFor;
    if (record == null || uid == null || !_offerStands()) return;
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
  /// finish minus pauses, session_resume.dart), not the plan's estimate, and
  /// the sets are what was done, whichever way the session ended.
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
    try {
      await widget.gymStore!.createLocal(
        mark: _mark!,
        id: _workoutId,
        title: draft.title,
        startedAt:
            DateTime.fromMillisecondsSinceEpoch(startedAtMs, isUtc: true),
        durationS: durationS,
        sets: [
          for (final s in setsFromSessionResults(_steps, results))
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
    final ended = sessionHadEnded(record);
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
                  focusNode: _resumeFocus,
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
                  key: ValueKey(ended
                      ? 'session-resume-finish-saving'
                      : 'session-resume-save-partial'),
                  onPressed: _savingPartial ? null : _logPartial,
                  child: Text(ended
                      ? l10n.sessionResumeFinishSaving
                      : l10n.sessionResumeSavePartial),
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

  List<Widget> _meta(AppLocalizations l10n) {
    final discipline = _discipline?.trim() ?? '';
    final equipment = _equipment?.trim() ?? '';
    return [
      if (discipline.isNotEmpty)
        DetailMeta(icon: Icons.self_improvement, text: discipline),
      if (_estimateS > 0)
        DetailMeta(
          icon: Icons.schedule,
          text: l10n.sessionEstDuration((_estimateS / 60).round()),
        ),
      if (equipment.isNotEmpty)
        DetailMeta(icon: Icons.fitness_center, text: equipment),
      DetailMeta(
        icon: Icons.timer,
        text: _waitBetweenSteps ? l10n.sessionWaitsForStart : l10n.sessionRunsOn,
      ),
      if (sessionCheckinLabel(_checkinLabel) != null)
        DetailMeta(icon: Icons.favorite_border, text: l10n.sessionCheckinFirst),
      DetailMeta(
        icon: visibilityIcon(isPublic: _isPublic),
        text: _isPublic ? l10n.sessionPublic : l10n.sessionPrivate,
      ),
    ];
  }

  Widget _startButton(AppLocalizations l10n) {
    void start() => _start.openOnce(_play);
    const key = Key('session-start');
    const icon = Icon(Icons.play_arrow);
    final label = Text(l10n.sessionRunStart);
    // Resume is the page's filled button while there is a run to go back to.
    return _offerRecord != null
        ? OutlinedButton.icon(
            key: key, onPressed: start, icon: icon, label: label)
        : FilledButton.icon(
            key: key, onPressed: start, icon: icon, label: label);
  }

  /// One block as it is read: its movements once each, with the rounds and
  /// rests said once beside them.
  Widget _blockCard(
      AppLocalizations l10n, int index, SessionOutlineBlock block) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final name = block.name ??
        (block.id == null ? null : l10n.sessionBlockNumber(index + 1));
    return ListCard(
      margin: const EdgeInsets.only(bottom: AppSpace.smPlus),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (name != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(name, style: theme.textTheme.titleMedium),
                  ),
                ),
                if (block.seconds >= 30) ...[
                  const SizedBox(width: AppSpace.sm),
                  Text(
                    l10n.sessionBlockMinutes((block.seconds / 60).round()),
                    style: muted,
                  ),
                ],
              ],
            ),
            Text(sessionBlockMeta(l10n, block), style: muted),
            const SizedBox(height: AppSpace.sm),
          ],
          for (final (i, item) in block.items.indexed)
            MergeSemantics(
              key: ValueKey('session-movement-${item.id}'),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExcludeSemantics(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 28),
                        child: Text('${i + 1}', style: muted),
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text(
                                  item.movementName.isEmpty
                                      ? l10n.sessionRest
                                      : item.movementName,
                                  style: theme.textTheme.bodyLarge,
                                ),
                              ),
                              ExerciseHowToEntry(name: item.movementName),
                              const SizedBox(width: AppSpace.sm),
                              // As wide as it needs, so every amount ends at the edge.
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                    maxWidth: MediaQuery.sizeOf(context).width * 0.4),
                                child: Text(
                                  sessionAmount(
                                    l10n,
                                    kind: item.kind,
                                    durationS: item.durationS,
                                    reps: item.reps,
                                    perSide: item.perSide,
                                  ),
                                  textAlign: TextAlign.end,
                                  style: muted,
                                ),
                              ),
                            ],
                          ),
                          if (item.cue?.isNotEmpty ?? false)
                            Text(item.cue!, style: muted),
                          if (item.tempo?.isNotEmpty ?? false)
                            Text(item.tempo!, style: muted),
                          if (item.repeats > 1) ...[
                            Text(
                              (item.restS ?? 0) > 0
                                  ? l10n.sessionItemRepeatsRest(
                                      item.repeats, item.restS!)
                                  : l10n.sessionItemRepeats(item.repeats),
                              style: muted,
                            ),
                            if (item.perSide)
                              Text(
                                item.sideOrder == SessionSideOrder.halfway
                                    ? l10n.sessionItemSidesHalfway
                                    : l10n.sessionItemSidesAlternate,
                                style: muted,
                              ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          if (block.rounds > 1) ...[
            const SizedBox(height: AppSpace.sm),
            DetailMeta(
              icon: Icons.repeat,
              text: block.restBetweenRoundsS > 0
                  ? l10n.sessionRepeatBlock(
                      block.rounds, block.restBetweenRoundsS)
                  : l10n.sessionRepeatBlockNoRest(block.rounds),
            ),
          ],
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
                  controller: _scroll,
                  padding: const EdgeInsets.all(AppSpace.md),
                  children: [
                    if (_offerRecord != null && _offerPlan != null)
                      _resumeCard(l10n),
                    DetailHero(
                      title: _title ?? l10n.gymPeerSessions,
                      padding: const EdgeInsets.only(bottom: AppSpace.md),
                      badges: [
                        if (_isOfficial) const OfficialBadge(size: 16),
                      ],
                      meta: _meta(l10n),
                    ),
                    for (final (i, block) in _outline.indexed)
                      _blockCard(l10n, i, block),
                  ],
                ),
      bottomBar: (_loading || _steps.isEmpty || widget.gymStore == null)
          ? null
          : PinnedActionBar(child: _startButton(l10n)),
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

/// How the player was left; null when the session was discarded.
sealed class _RunnerExit {
  const _RunnerExit();
}

/// Stopped now to carry on later: nothing is logged.
class _StoppedForNow extends _RunnerExit {
  const _StoppedForNow();
}

class _SessionRunOutcome extends _RunnerExit {
  const _SessionRunOutcome(this.results, this.durationS, this.startedAtMs,
      {this.endedEarly = false});
  final List<SessionStepResult> results;

  /// Wall clock when the run began (resumes keep the first start), which the
  /// log's `started_at` is.
  final int startedAtMs;

  /// The measured session time (session_resume.dart), null when none ran.
  final int? durationS;

  /// Saved from a summary opened before the last step.
  final bool endedEarly;
}

enum _EndChoice { review, stop, discard }

/// Why the summary is up: the last step ended, or the reader ended it.
enum _SummaryKind { complete, early }

/// Where a resumed session picks up (session_resume.dart resolveResume).
class RunnerResume {
  const RunnerResume({
    required this.index,
    required this.outcomes,
    required this.activeMs,
    required this.startedAtMs,
    required this.catchUp,
  });

  final int index;
  final List<PacingOutcome?> outcomes;
  final int activeMs;
  final int startedAtMs;
  final CatchUpPlace? catchUp;
}

/// What the host persists after every transition and every few seconds.
class RunnerProgress {
  const RunnerProgress({
    required this.index,
    required this.phase,
    required this.outcomes,
    required this.activeMs,
    required this.startedAtMs,
    required this.catchUp,
  });

  final int index;
  final PacingPhase phase;
  final List<PacingOutcome?> outcomes;
  final int activeMs;
  final int startedAtMs;
  final CatchUpPlace? catchUp;
}

class SessionBandState {
  const SessionBandState({
    required this.step,
    required this.index,
    required this.total,
    required this.remainingS,
    this.next,
    this.afterNext,
    this.phase = PacingPhase.running,
    this.shownPhase = PacingPhase.running,
    this.countdownS,
    this.canPause = false,
    this.catchingUp = false,
  });

  final SessionStep? step;

  /// The step after [step], null on the last one.
  final SessionStep? next;

  /// The step after [next]: what a coming rest leads to.
  final SessionStep? afterNext;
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

  /// Doing one movement again from the summary: its last step ends that, not
  /// the session.
  final bool catchingUp;

  @override
  bool operator ==(Object other) =>
      other is SessionBandState &&
      other.step == step &&
      other.next == next &&
      other.afterNext == afterNext &&
      other.index == index &&
      other.total == total &&
      other.remainingS == remainingS &&
      other.phase == phase &&
      other.shownPhase == shownPhase &&
      other.countdownS == countdownS &&
      other.canPause == canPause &&
      other.catchingUp == catchingUp;

  @override
  int get hashCode => Object.hash(step, next, afterNext, index, total,
      remainingS, phase, shownPhase, countdownS, canPause, catchingUp);
}

final Stopwatch _sessionMonotonic = Stopwatch()..start();

/// The clock the runner reads: monotonic, so a wall-clock jump can't stretch
/// or skip a step. A test swaps it for a fake so the pacing flow runs without
/// real seconds passing.
@visibleForTesting
int Function() sessionRunnerClock = () => _sessionMonotonic.elapsedMilliseconds;

/// The shortest hold the halfway call speaks on, and how late past the
/// midpoint it may still be said (decisions § 3246).
const sessionHalfwayMinS = 30;
const sessionHalfwayLateMs = 2000;

/// The wall clock the in-progress record's anchors use (persisted, so they
/// must survive a restart); a test swaps it.
@visibleForTesting
int Function() sessionWallClock = () => DateTime.now().millisecondsSinceEpoch;

/// The keep-alive follow-along player page. Every timing decision is
/// session_pacing's (wait for Start, lead-in, switch sides, Back / Restart /
/// Skip, the double-tap guard), driven by explicit timestamps; this page only
/// ticks the clock while a phase is counting, plays the cues, and renders a
/// [SessionBandState]. The last step, or Review and save, opens the summary;
/// nothing is logged until Save session there, which pops a
/// [_SessionRunOutcome] (the per-step results). A run stopped for now pops
/// [_StoppedForNow], a discarded one null.
class _SessionRunnerPage extends StatefulWidget {
  const _SessionRunnerPage({
    required this.steps,
    required this.outline,
    required this.checkinScore,
    required this.waitBetweenSteps,
    this.demonstration,
    this.resumeFrom,
    required this.onProgress,
  });

  final List<SessionStep> steps;
  final List<SessionOutlineBlock> outline;

  /// Null when there is no score, or it may not be shown.
  final Future<int?> checkinScore;
  final bool waitBetweenSteps;
  final SessionDemonstration? demonstration;
  final RunnerResume? resumeFrom;

  /// Whether the session is now kept, to carry on later.
  final Future<bool> Function(RunnerProgress progress) onProgress;

  @override
  State<_SessionRunnerPage> createState() => _SessionRunnerPageState();
}

class _SessionRunnerPageState extends State<_SessionRunnerPage>
    with WidgetsBindingObserver {
  final FocusNode _mainFocus = FocusNode(debugLabel: 'session main button');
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
  late final List<PacingStep> _planSteps = [
    for (final s in widget.steps) PacingStep.of(s),
  ];

  // What is being played: the session, or one movement of it again from the
  // summary. [_steps] and [_pacing] count in it, [_planSteps] in the plan.
  late SessionLeg _leg;
  late PacingState _pacing;
  late List<SessionStep> _steps;
  late List<PacingStep> _pacingSteps;
  int? _caughtUpMs;
  Timer? _timer;
  Timer? _saveTimer;
  bool _finished = false;
  _SummaryKind? _summary;
  // The clock was stopped for the End session dialog or an early summary, and
  // keeping going starts it again.
  bool _held = false;
  int? _checkinScore;
  int _announcedIndex = -1;
  String _lastStatus = '';
  PacingPhase? _lastPhase;
  SessionMoment? _lastMoment;
  int? _lastCountdownSpoken;
  // The hold the halfway call is watching, and how far it had run.
  int _halfwayIndex = -1;
  int? _halfwaySeenMs;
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
    unawaited(widget.checkinScore.then(
      (score) {
        if (mounted && score != null) setState(() => _checkinScore = score);
      },
      onError: (Object e) =>
          debugPrint('session runner check-in consent failed: $e'),
    ));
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
    _play(switch (resume) {
      null => beginSession(_planSteps, now, _config),
      RunnerResume(:final catchUp?) => resumeCatchUp(
          _planSteps, resume.index, resume.outcomes, catchUp, now),
      _ => continueSession(_planSteps, resume.index, resume.outcomes, now),
    });
    // The record is rewritten every few seconds whatever the phase, not only
    // while a clock counts (the 250 ms ticker stops on a wait or a reps step),
    // so a run killed mid-wait resumes with its time.
    _startSaving();
    _sync();
  }

  bool get _catchingUp => _leg.session != null;

  SessionPlay get _playing => SessionPlay(_leg, _pacing);

  List<PacingOutcome?> get _outcomes => playOutcomes(_playing, _planSteps);

  // The cues compare a step with the one before it, and another leg's steps
  // are not that.
  void _play(SessionPlay next) {
    _leg = next.leg;
    _pacing = next.pacing;
    _steps = [for (final i in _leg.order) widget.steps[i]];
    _pacingSteps = [for (final i in _leg.order) _planSteps[i]];
    _announcedIndex = -1;
    _halfwayIndex = -1;
    _lastPhase = null;
    _lastMoment = null;
    _lastStatus = '';
    _owed = const [];
  }

  /// Does what is left of a movement, from the summary. The time spent reading
  /// the summary is not counted.
  void _catchUp(String itemId) {
    if (_finished) return;
    final now = sessionRunnerClock();
    _sampleMs = now;
    _lastLineOwed = false;
    setState(() {
      _play(beginCatchUp(_playing, _planSteps, itemId, now, _config));
      _summary = null;
    });
    _startSaving();
    _report(now);
    _sync();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_mainFocus.context?.mounted ?? false) _mainFocus.requestFocus();
    });
  }

  void _finishCatchUp(int now) {
    _play(endCatchUp(_playing, _planSteps, now));
    _caughtUpMs = now;
    _report(now);
    _openSummary(
      _pacing.phase == PacingPhase.done
          ? _SummaryKind.complete
          : _SummaryKind.early,
      caughtUp: true,
    );
  }

  void _leaveCatchUp() => _finishCatchUp(_advance());

  /// Whether the movement being done again just ended, which goes back to the
  /// summary.
  bool _caughtUp(int now) {
    if (!_catchingUp || _pacing.phase != PacingPhase.done) return false;
    if (_vibrationOn) {
      unawaited(const RunHapticsBridge().play(SessionChange.rest.haptic));
    }
    _say(AppLocalizations.of(context).sessionRunSummary);
    _finishCatchUp(now);
    return true;
  }

  void _startSaving() {
    try {
      _saveTimer = Timer.periodic(
          const Duration(milliseconds: sessionResumeSaveEveryMs),
          (_) => _saveNow());
    } catch (e) {
      debugPrint('session runner save timer start failed: $e');
    }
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
    // Reading the summary is not time spent training.
    if (_finished || !_started || _summary != null) return;
    _report(_advance());
  }

  int _advance() {
    final now = sessionRunnerClock();
    _activeMs = accrueActiveMs(_activeMs, _pacing.phase, _sampleMs, now,
        sessionIdleSinceMs(_pacing, _pacingSteps));
    _sampleMs = now;
    return now;
  }

  RunnerProgress _progressNow() {
    final place = playPlace(_playing, _planSteps);
    return RunnerProgress(
      index: place.index,
      phase: _pacing.phase,
      outcomes: _outcomes,
      activeMs: _activeMs,
      startedAtMs: _startedAtMs,
      catchUp: place.catchUp,
    );
  }

  void _report(int now) {
    _savedMs = now;
    // L4 auxiliary: a failed save must never stop the workout.
    try {
      unawaited(widget.onProgress(_progressNow()).then<void>((_) {},
          onError: (Object e) =>
              debugPrint('session runner progress save failed: $e')));
    } catch (e) {
      debugPrint('session runner progress save failed: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _saveTimer?.cancel();
    _band.dispose();
    _mainFocus.dispose();
    try {
      WakelockPlus.disable();
    } catch (e) {
      debugPrint('session runner wakelock disable failed: $e');
    }
    // Leaving cuts the voice off, except its "Session complete".
    if (!_lastLineOwed) {
      unawaited(_cues.stop().catchError((Object e) {
        debugPrint('session runner cue stop failed: $e');
      }));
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
      if (_caughtUp(now)) return;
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
    if (_caughtUp(now)) return;
    _report(now);
    _sync();
  }

  void _sync() {
    final s = _pacing;
    final shown = s.phase == PacingPhase.paused ? s.pausedFrom! : s.phase;
    _buzz((index: s.index, phase: shown));
    if (s.phase == PacingPhase.done) {
      _openSummary(_SummaryKind.complete);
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

    final step = _steps[s.index];
    final remaining =
        pacingRemainingS(s, _pacingSteps, sessionRunnerClock(), _config);
    _speak(s, step, shown, remaining);
    _announceStatus(step, shown);

    _band.value = SessionBandState(
      step: step,
      index: s.index,
      total: _steps.length,
      remainingS: shown == PacingPhase.running ? remaining : null,
      next: _stepAt(s.index + 1),
      afterNext: _stepAt(s.index + 2),
      phase: s.phase,
      shownPhase: shown,
      countdownS:
          shown == PacingPhase.leadIn || shown == PacingPhase.switching
              ? remaining
              : null,
      canPause: s.phase == PacingPhase.paused || _counting(s),
      catchingUp: _catchingUp,
    );
  }

  SessionStep? _stepAt(int index) =>
      index < _steps.length ? _steps[index] : null;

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
    _callHalfway(s, step);
  }

  // Said once as a long hold's clock crosses its midpoint, from the step's
  // length alone. A clock first seen past the midpoint, or one that jumped
  // over it, says nothing: the moment has gone.
  void _callHalfway(PacingState s, SessionStep step) {
    try {
      if (s.index != _halfwayIndex) {
        _halfwayIndex = s.index;
        _halfwaySeenMs = null;
      }
      final durationS = step.durationS;
      if (s.phase != PacingPhase.running ||
          step.kind != SessionItemKind.hold ||
          durationS == null ||
          durationS < sessionHalfwayMinS) {
        return;
      }
      final halfMs = durationS * 500;
      final seenMs = _halfwaySeenMs;
      final nowMs = runElapsedMs(s, sessionRunnerClock());
      _halfwaySeenMs = nowMs;
      if (seenMs == null ||
          seenMs >= halfMs ||
          nowMs < halfMs ||
          nowMs - halfMs > sessionHalfwayLateMs) {
        return;
      }
      if (!(activePreferences?.sessionHalfwayCall ?? false)) return;
      _say(AppLocalizations.of(context).sessionRunHalfway);
    } catch (e) {
      debugPrint('session runner halfway cue failed: $e');
    }
  }

  void _openSummary(_SummaryKind kind, {bool caughtUp = false}) {
    _timer?.cancel();
    _timer = null;
    _saveTimer?.cancel();
    _saveTimer = null;
    if (_finished || _summary != null || !mounted) return;
    if (kind == _SummaryKind.complete && !caughtUp) {
      final l10n = AppLocalizations.of(context);
      _say(_canSave ? l10n.sessionRunComplete : l10n.sessionRunSummary);
      _lastLineOwed = true;
    }
    setState(() => _summary = kind);
  }

  /// Back from an early summary to the step it was opened on.
  void _returnToRun() {
    setState(() => _summary = null);
    _sampleMs = sessionRunnerClock();
    _startSaving();
    _release();
    _sync();
  }

  void _release() {
    if (_held && _pacing.phase == PacingPhase.paused) _togglePauseUnguarded();
    _held = false;
  }

  int get _plannedS =>
      widget.steps.isEmpty ? 0 : widget.steps.last.cumulativeS;

  bool get _canSave => hasCompletedMovement(_results());

  void _save() {
    if (_finished || !_canSave) return;
    // A movement that ran out puts Save session where Finish move was.
    final caughtUpMs = _caughtUpMs;
    if (caughtUpMs != null &&
        sessionRunnerClock() - caughtUpMs < _config.doubleTapMs) {
      return;
    }
    _finished = true;
    Navigator.of(context).pop(_SessionRunOutcome(
        _results(), measuredDurationS(_activeMs, _plannedS), _startedAtMs,
        endedEarly: _summary == _SummaryKind.early));
  }

  void _discard() {
    _finished = true;
    Navigator.of(context).pop();
  }

  /// The steps with an outcome. One never reached has no row, which is what
  /// tells it from a skipped one.
  List<SessionStepResult> _results() => [
        for (final r in resumeResults(widget.steps, _outcomes))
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
    // time nobody spent.
    _held = _counting(_pacing);
    if (_held) _togglePauseUnguarded();
    if (_finished) return;
    final l10n = AppLocalizations.of(context);
    final canSave = _canSave;
    final soFar =
        sessionProgress(widget.outline, widget.steps, _outcomes, null);
    final choice = await showDialog<_EndChoice>(
      context: context,
      builder: (dialog) => _EndDialog(
        body: canSave
            ? l10n.sessionRunEndBody(soFar.done + soFar.partial, soFar.total)
            : l10n.sessionRunNothingDone,
        canSave: canSave,
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case _EndChoice.review:
        _openSummary(_SummaryKind.early);
      case _EndChoice.stop:
        await _stopForNow();
      case _EndChoice.discard:
        _discard();
      case null:
        _release();
    }
  }

  /// A phone that will not store the session keeps the player open, still
  /// paused, instead of losing it.
  Future<void> _stopForNow() async {
    var kept = false;
    try {
      kept = await widget.onProgress(_progressNow());
    } catch (e) {
      debugPrint('session runner stop failed: $e');
    }
    if (!mounted || _finished) return;
    if (!kept) {
      _held = false;
      showTopBanner(context, AppLocalizations.of(context).sessionRunStopFailed);
      return;
    }
    _finished = true;
    Navigator.of(context).pop(const _StoppedForNow());
  }

  /// With nothing done there is nothing to lose, so nothing to ask.
  Future<void> _confirmDiscard() async {
    if (!_canSave) return _discard();
    final l10n = AppLocalizations.of(context);
    final discard = await confirmDestructive(
      context,
      title: l10n.sessionRunDiscardTitle,
      body: l10n.sessionRunDiscardBody,
      confirmLabel: l10n.sessionRunDiscardConfirm,
    );
    if (mounted && discard) _discard();
  }

  // ── Cues — each effect in its own try/catch so a voice or vibration
  // failure never stops the timer or the runner (L4 layered resilience).
  // Both settings are read at every cue, so a change takes effect on the
  // next one. ──

  bool get _voiceOn => activePreferences?.audioCues ?? true;
  bool get _vibrationOn => activePreferences?.hapticFeedback ?? true;

  // Outside the voice setting: it is what reaches a runner with the voice off.
  void _buzz(SessionMoment now) {
    try {
      final change = sessionChange(_pacingSteps, _lastMoment, now);
      _lastMoment = now;
      if (change == null || !_vibrationOn) return;
      unawaited(const RunHapticsBridge().play(change.haptic));
    } catch (e) {
      debugPrint('session runner vibration cue failed: $e');
    }
  }

  void _say(String line) {
    if (!_voiceOn) return;
    try {
      unawaited(_cues.speakSessionStep(line).catchError((Object e) {
        debugPrint('session runner step cue failed: $e');
      }));
    } catch (e) {
      debugPrint('session runner step cue failed: $e');
    }
  }

  // Only with the voice off: it says the same phase and repeat aloud, and the
  // two would talk over each other.
  void _announceStatus(SessionStep step, PacingPhase shown) {
    final status = sessionPhaseStatus(AppLocalizations.of(context), step,
        _stepAt(_pacing.index + 1), shown);
    if (status == _lastStatus) return;
    _lastStatus = status;
    if (status.isNotEmpty && !_voiceOn) {
      announceForAccessibility(context, status);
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
          index + 1 < _steps.length ? _steps[index + 1] : null;
      _say(_sentences([
        _spokenName(step),
        if (length != null) length,
        if (next != null) l10n.sessionRunNext(_spokenName(next)),
        // As on screen: a rest between repeats names the one coming.
        if (next != null && step.repeatCount > 1)
          l10n.sessionRunRepeat(next.repeat, next.repeatCount),
      ]));
      return;
    }
    final repeat = isRepeatStep(_pacingSteps, index);
    final cue = step.cue;
    final details = [
      if (step.roundCount > 1)
        l10n.sessionRunRound(step.round, step.roundCount),
      if (step.repeatCount > 1)
        l10n.sessionRunRepeat(step.repeat, step.repeatCount),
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
    final otherSide =
        index > 0 && _pacingSteps[index - 1].side != _pacingSteps[index].side;
    _say(_sentences([
      // The rest before it already said what was next, but a reps side has no
      // switching pause to say the side in.
      repeat &&
              shown == PacingPhase.running &&
              (!otherSide ||
                  _pacingSteps[index - 1].kind == SessionItemKind.rest)
          ? _startWord(step)
          : _spokenName(step),
      ...details,
    ]));
  }

  // The word on screen for the same moment, from the step's kind.
  String _startWord(SessionStep step) {
    final l10n = AppLocalizations.of(context);
    return step.kind == SessionItemKind.hold
        ? l10n.sessionRunHold
        : l10n.sessionRunGo;
  }

  void _announceGo() {
    _say(_sentences([_startWord(_steps[_pacing.index]), ..._owed]));
    _owed = const [];
  }

  void _announceCountdown(int seconds) {
    if (!_voiceOn) return;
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
    final summary = _summary;
    // The close button, End session and the system back all ask first, except
    // from an early summary, where they go back to the player, and from a
    // movement being done again, where they go back to the summary.
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        switch (summary) {
          case null:
            _catchingUp ? _leaveCatchUp() : _confirmEnd();
          case _SummaryKind.early:
            _returnToRun();
          case _SummaryKind.complete:
            _confirmDiscard();
        }
      },
      child: summary == null
          ? ValueListenableBuilder<SessionBandState>(
              valueListenable: _band,
              builder: (context, state, _) => _player(context, l10n, state),
            )
          : _summaryPage(l10n, summary),
    );
  }

  Widget _player(
      BuildContext context, AppLocalizations l10n, SessionBandState state) {
    final progress = sessionProgress(widget.outline, widget.steps, _outcomes,
        playPlace(_playing, _planSteps).index);
    final title =
        l10n.sessionRunMovementCount(progress.currentNumber, progress.total);
    // Where the bar cannot hold the title, or the buttons a row, everything
    // but the buttons scrolls as one.
    final width = MediaQuery.sizeOf(context).width;
    final compact = width / (MediaQuery.textScalerOf(context).scale(14) / 14) < 340;
    final strip = SessionProgressStrip(progress: progress);
    final step = state.step;
    if (step == null) return const SizedBox.shrink();
    final band = _SessionExecutionBand(
      step: step,
      state: state,
      demonstration: widget.demonstration,
      onPause: () => _tap(PacingTap.pause),
      mainFocus: _mainFocus,
      header: compact
          ? [
              PageHeading(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: AppSpace.sm),
              strip,
              const SizedBox(height: AppSpace.md),
            ]
          : const [],
      footer: compact
          ? [const SizedBox(height: AppSpace.lg), _NextCard(state: state)]
          : const [],
    );
    return PushedPage(
      key: ValueKey('session-player-$compact'),
      title: title,
      leading: _catchingUp
          ? IconButton(
              key: const Key('session-catch-up-back'),
              icon: const BackButtonIcon(),
              tooltip: l10n.sessionRunBackToSummary,
              onPressed: _leaveCatchUp,
            )
          : IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.sessionRunAbandon,
              onPressed: _confirmEnd,
            ),
      moreKey: const Key('session-menu'),
      actions: [
        AppBarAction(
          key: const Key('session-restart'),
          icon: const Icon(Icons.replay),
          label: l10n.sessionRunRestart,
          description: l10n.sessionRunRestartHint,
          menuOnly: true,
          onPressed: () => _tap(PacingTap.restart),
        ),
        AppBarAction(
          key: const Key('session-back'),
          icon: const Icon(Icons.undo),
          label: l10n.sessionRunBack,
          description: l10n.sessionRunBackHint,
          menuOnly: true,
          onPressed: () => _tap(PacingTap.back),
        ),
        _catchingUp
            ? AppBarAction(
                key: const Key('session-catch-up-end'),
                icon: const BackButtonIcon(),
                label: l10n.sessionRunBackToSummary,
                description: l10n.sessionRunBackToSummaryHint,
                menuOnly: true,
                onPressed: _leaveCatchUp,
              )
            : AppBarAction(
                key: const Key('session-end'),
                icon: const Icon(Icons.close),
                label: l10n.sessionRunAbandon,
                description: l10n.sessionRunEndHint,
                menuOnly: true,
                onPressed: _confirmEnd,
              ),
      ],
      bottomBar: _PlayerControls(
        state: state,
        stacked: compact,
        mainFocus: _mainFocus,
        onStart: () => _tap(PacingTap.start),
        onDone: () => _tap(PacingTap.done),
        onSkip: () => _tap(PacingTap.skip),
      ),
      body: compact
          ? band
          : Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
                  child: strip,
                ),
                Expanded(child: band),
              ],
            ),
    );
  }

  Widget _saveOrDiscard(AppLocalizations l10n) => Row(
        children: [
          TextButton(
            key: const Key('session-summary-discard'),
            onPressed: _confirmDiscard,
            style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.error),
            child: Text(l10n.sessionRunDiscardConfirm),
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: FilledButton(
              key: const Key('session-summary-save'),
              onPressed: _save,
              style:
                  FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: Text(l10n.sessionRunSave, textAlign: TextAlign.center),
            ),
          ),
        ],
      );

  Widget _nothingToSave(AppLocalizations l10n) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.sessionRunNothingDone,
            key: const Key('session-summary-nothing'),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: AppSpace.sm),
          OutlinedButton(
            key: const Key('session-summary-discard'),
            onPressed: _confirmDiscard,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: Text(l10n.sessionRunDiscardConfirm),
          ),
        ],
      );

  Widget _summaryPage(AppLocalizations l10n, _SummaryKind kind) {
    final progress =
        sessionProgress(widget.outline, widget.steps, _outcomes, null);
    final early = kind == _SummaryKind.early;
    return PushedPage(
      key: const Key('session-summary-page'),
      title: progress.done == progress.total
          ? l10n.sessionRunComplete
          : _canSave
              ? l10n.sessionRunStatusPartial
              : l10n.sessionRunSummary,
      leading: early
          ? BackButton(
              key: const Key('session-summary-back'), onPressed: _returnToRun)
          : IconButton(
              icon: const Icon(Icons.close),
              tooltip: l10n.sessionRunDiscardConfirm,
              onPressed: _confirmDiscard,
            ),
      bottomBar: PinnedActionBar(
        child: _canSave ? _saveOrDiscard(l10n) : _nothingToSave(l10n),
      ),
      body: SessionSummary(
        progress: progress,
        activeS: measuredDurationS(_activeMs, _plannedS) ?? 0,
        plannedS: _plannedS,
        checkinScore: _checkinScore,
        onCatchUp: _catchUp,
      ),
    );
  }
}

/// What the close button and End session ask. Its buttons are stacked, so all
/// four read in full on the narrowest phone.
class _EndDialog extends StatelessWidget {
  const _EndDialog({required this.body, required this.canSave});

  final String body;

  /// Something was completed, so there is a workout to save.
  final bool canSave;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const size = Size.fromHeight(48);
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.sessionRunEndTitle),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpace.sm,
        children: [
          Text(body),
          Text(l10n.sessionRunStopBody),
          const SizedBox(height: AppSpace.xs),
          if (canSave)
            FilledButton(
              key: const Key('session-end-review'),
              onPressed: () => Navigator.pop(context, _EndChoice.review),
              style: FilledButton.styleFrom(minimumSize: size),
              child: Text(l10n.sessionRunReviewAndSave,
                  textAlign: TextAlign.center),
            ),
          OutlinedButton(
            key: const Key('session-stop-for-now'),
            onPressed: () => Navigator.pop(context, _EndChoice.stop),
            style: OutlinedButton.styleFrom(minimumSize: size),
            child: Text(l10n.sessionRunStopForNow, textAlign: TextAlign.center),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            style: OutlinedButton.styleFrom(minimumSize: size),
            child: Text(l10n.sessionRunKeepGoing, textAlign: TextAlign.center),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, _EndChoice.discard),
            style: OutlinedButton.styleFrom(
              minimumSize: size,
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child:
                Text(l10n.sessionRunDiscardConfirm, textAlign: TextAlign.center),
          ),
        ],
      ),
    );
  }
}

String _stepName(AppLocalizations l10n, SessionStep s) =>
    s.movementName.isEmpty ? l10n.sessionRest : s.movementName;

String? _sideName(AppLocalizations l10n, SessionStep s) => switch (s.side) {
      SessionSide.left => l10n.sessionRunLeftSide,
      SessionSide.right => l10n.sessionRunRightSide,
      null => null,
    };

/// The step on screen: how it goes when there is a demonstration, its name and
/// side, what the player is doing in words, and one number.
class _SessionExecutionBand extends StatelessWidget {
  const _SessionExecutionBand({
    required this.step,
    required this.state,
    required this.demonstration,
    required this.onPause,
    required this.mainFocus,
    this.header = const [],
    this.footer = const [],
  });

  final SessionStep step;
  final SessionBandState state;
  final SessionDemonstration? demonstration;
  final VoidCallback onPause;
  final FocusNode mainFocus;

  /// What scrolls with the step on a small screen or at a large text size.
  final List<Widget> header;
  final List<Widget> footer;

  Widget? _demonstration(BuildContext context, SessionStep shown) {
    try {
      return demonstration?.call(context, shown);
    } catch (e) {
      debugPrint('session demonstration failed: $e');
      return null;
    }
  }

  ({IconData icon, String label, Color? fill, Color? line}) _phase(
      BuildContext context, AppLocalizations l10n) {
    final scheme = Theme.of(context).colorScheme;
    final go = scheme.primary.withValues(alpha: 0.18);
    if (state.phase == PacingPhase.paused) {
      return (
        icon: Icons.pause,
        label: l10n.sessionRunPaused,
        fill: null,
        line: scheme.outline
      );
    }
    return switch (state.shownPhase) {
      PacingPhase.waiting => (
          icon: Icons.pause,
          label: l10n.sessionRunReady,
          fill: null,
          line: scheme.outline
        ),
      PacingPhase.leadIn => (
          icon: Icons.timer,
          label: l10n.sessionRunGetReady,
          fill: go,
          line: scheme.primary
        ),
      PacingPhase.switching => (
          icon: Icons.swap_horiz,
          label: l10n.sessionRunSwitchSides,
          fill: scheme.surfaceContainerHighest,
          line: scheme.onSurface
        ),
      _ when step.kind == SessionItemKind.rest => (
          icon: Icons.hourglass_empty,
          label: l10n.sessionRest,
          fill: scheme.surfaceContainerHighest,
          line: scheme.outline
        ),
      _ => (
          icon: Icons.play_arrow,
          label: step.kind == SessionItemKind.hold
              ? l10n.sessionRunHold
              : l10n.sessionRunGo,
          fill: go,
          line: scheme.primary
        ),
    };
  }

  /// The one number: what is counting down, or how much of the movement there
  /// is to do before it starts.
  (int, String, Key)? _clock(AppLocalizations l10n) {
    if (step.kind == SessionItemKind.reps) {
      final n = step.reps ?? 0;
      return n > 0
          ? (n, l10n.sessionRunRepsUnit(n), const Key('session-target'))
          : null;
    }
    final countdown = state.countdownS;
    if (countdown != null) {
      return (
        countdown,
        l10n.sessionRunSecondsUnit(countdown),
        const Key('session-lead-in-count')
      );
    }
    final remaining = state.remainingS;
    if (remaining != null) {
      return (
        remaining,
        l10n.sessionRunSecondsUnit(remaining),
        const Key('session-remaining')
      );
    }
    final target = step.durationS ?? 0;
    return target > 0
        ? (
            target,
            l10n.sessionRunSecondsUnit(target),
            const Key('session-target')
          )
        : null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final muted = theme.textTheme.titleMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final rest = step.kind == SessionItemKind.rest;
    final next = state.next;
    final side = _sideName(l10n, step);
    final phase = _phase(context, l10n);
    final clock = _clock(l10n);
    final shown = _demonstration(context, rest && next != null ? next : step);
    Widget line(String text, {TextStyle? style, Key? key}) => Text(text,
        key: key, textAlign: TextAlign.center, style: style ?? muted);

    // On a small screen or at a large text size the step scrolls, so the
    // number stays put above the buttons instead of going out of sight.
    final pinned = header.isNotEmpty;

    // Centred while it fits, scrolling when it does not.
    final content = LayoutBuilder(
      builder: (context, viewport) => SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpace.md),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: (viewport.maxHeight - 2 * AppSpace.md)
                .clamp(0, double.infinity),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ...header,
              if (shown != null) ...[
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 208),
                  child: shown,
                ),
                const SizedBox(height: AppSpace.md),
              ],
              line(_stepName(l10n, step),
                  key: const Key('session-step-name'),
                  style: theme.textTheme.headlineSmall),
              if (side != null) line(side),
              if (rest && next != null)
                line(l10n.sessionRunThen(_stepName(l10n, next))),
              if (step.roundCount > 1)
                line(l10n.sessionRunRound(step.round, step.roundCount),
                    style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
              if (step.repeatCount > 1)
                line(sessionRepeatLine(l10n, step, next),
                    key: const Key('session-repeat-count'),
                    style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant)),
              if (!pinned) ...[
                const SizedBox(height: AppSpace.md),
                Center(
                  child: Container(
                    key: const Key('session-phase'),
                    padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.md, vertical: AppSpace.sm),
                    decoration: ShapeDecoration(
                      color: phase.fill,
                      shape: StadiumBorder(
                        side: BorderSide(
                            width: 1.5,
                            color: phase.line ?? theme.colorScheme.outline),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(phase.icon),
                        const SizedBox(width: AppSpace.sm),
                        Flexible(
                          child: Text(phase.label,
                              style: theme.textTheme.titleMedium),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              if (clock case (final value, final unit, final key)
                  when !pinned) ...[
                const SizedBox(height: AppSpace.sm),
                MergeSemantics(
                  child: Column(
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '$value',
                          key: key,
                          style: theme.textTheme.displayLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      line(unit),
                    ],
                  ),
                ),
              ],
              for (final detail in [step.cue, step.tempo])
                if (detail != null && detail.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.sm),
                  line(detail,
                      style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant)),
                ],
              if (state.canPause) ...[
                const SizedBox(height: AppSpace.md),
                Center(
                  child: _HandsFocus(
                    to: mainFocus,
                    child: HeldKeyGuard(
                      child: OutlinedButton(
                        onPressed: onPause,
                        child: Text(state.phase == PacingPhase.paused
                            ? l10n.sessionRunResume
                            : l10n.sessionRunPause),
                      ),
                    ),
                  ),
                ),
              ],
              ...footer,
            ],
          ),
        ),
      ),
    );
    if (!pinned) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: content),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              AppSpace.md, AppSpace.sm, AppSpace.md, 0),
          child: MergeSemantics(
            child: Row(
              children: [
                if (clock case (final value, _, final key)) ...[
                  Text(
                    '$value',
                    key: key,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: AppSpace.smPlus),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(phase.label,
                          key: const Key('session-phase'),
                          style: theme.textTheme.titleSmall),
                      if (clock case (_, final unit, _))
                        Text(unit,
                            style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// What follows this step, always on screen, so a rest is not the first the
/// reader hears of it.
class _NextCard extends StatelessWidget {
  const _NextCard({required this.state});

  final SessionBandState state;

  String _line(AppLocalizations l10n) {
    final next = state.next;
    if (next == null) return l10n.sessionRunSummary;
    final after = state.afterNext;
    return [
      _stepName(l10n, next),
      ?_sideName(l10n, next),
      sessionAmount(
        l10n,
        kind: next.kind,
        durationS: next.durationS,
        reps: next.reps,
        perSide: false,
        // The number and its unit stay on one line.
      ).replaceAll(' ', '\u00A0'),
      if (next.kind == SessionItemKind.rest && after != null)
        l10n.sessionRunThen(_stepName(l10n, after)),
    ].where((part) => part.isNotEmpty).join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return ListCard(
      key: const Key('session-next'),
      dense: true,
      margin: EdgeInsets.zero,
      child: MergeSemantics(
        child: Row(
          children: [
            Icon(Icons.skip_next, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(width: AppSpace.smPlus),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.sessionRunNextLabel,
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                  Text(_line(l10n), style: theme.textTheme.bodyMedium),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Gives keyboard focus to [to] when [child] goes away while it holds it, so a
/// step that takes Skip or Pause off the screen never leaves a keyboard or
/// switch user with nothing focused.
class _HandsFocus extends StatefulWidget {
  const _HandsFocus({required this.to, required this.child});

  final FocusNode to;
  final Widget child;

  @override
  State<_HandsFocus> createState() => _HandsFocusState();
}

class _HandsFocusState extends State<_HandsFocus> {
  final FocusNode _node = FocusNode(
      debugLabel: 'hands focus on',
      canRequestFocus: false,
      skipTraversal: true);

  @override
  void deactivate() {
    if (_node.hasFocus) {
      final to = widget.to;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (to.context?.mounted ?? false) to.requestFocus();
      });
    }
    super.deactivate();
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, includeSemantics: false, child: widget.child);
}

/// The one filled button and Skip, where a thumb reaches them.
class _PlayerControls extends StatelessWidget {
  const _PlayerControls({
    required this.state,
    required this.stacked,
    required this.mainFocus,
    required this.onStart,
    required this.onDone,
    required this.onSkip,
  });

  final SessionBandState state;

  /// One under the other, without the Next card, where a row does not fit.
  final bool stacked;
  final FocusNode mainFocus;
  final VoidCallback onStart;
  final VoidCallback onDone;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final waiting = state.shownPhase == PacingPhase.waiting;
    final rest = state.step?.kind == SessionItemKind.rest;
    // Start is the one filled button while the step waits; a Done before it
    // has run would only record a skip.
    final primary = HeldKeyGuard(
        child: FilledButton(
      key: Key(waiting ? 'session-start-step' : 'session-done'),
      focusNode: mainFocus,
      onPressed: waiting ? onStart : onDone,
      style: FilledButton.styleFrom(minimumSize: const Size(0, 58)),
      child: Text(
        waiting
            ? l10n.sessionRunStartStep
            : state.next == null && !state.catchingUp
                ? l10n.sessionRunFinish
                : rest
                    ? l10n.sessionRunEndRest
                    : l10n.sessionRunDone,
        textAlign: TextAlign.center,
      ),
    ));
    // Ending a rest and skipping it are the same thing.
    final skip = rest
        ? null
        : _HandsFocus(
            to: mainFocus,
            child: HeldKeyGuard(
              child: OutlinedButton(
                key: const Key('session-skip'),
                onPressed: onSkip,
                style: OutlinedButton.styleFrom(
                    minimumSize: Size(0, stacked ? 48 : 58)),
                child: Text(l10n.sessionRunSkip),
              ),
            ),
          );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
            AppInsets.gutter, AppSpace.sm, AppInsets.gutter, AppSpace.md),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpace.sm,
          children: stacked
              ? [primary, ?skip]
              : [
                  Row(
                    spacing: AppSpace.sm,
                    children: [Expanded(child: primary), ?skip],
                  ),
                  _NextCard(state: state),
                ],
        ),
      ),
    );
  }
}
