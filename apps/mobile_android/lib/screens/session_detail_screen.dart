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
import '../session_pacing.dart';
import '../session_step_label.dart';
import '../session_step_rounds.dart';
import '../session_steps.dart';
import '../widgets/error_state.dart';
import '../widgets/official_badge.dart';
import '../widgets/session_checkin_picker.dart';
import '../widgets/top_banner.dart';
import '../screen_names.dart';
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
  });

  final ApiClient api;
  final LocalGymStore? gymStore;
  final String planId;
  final String? titleHint;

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
  bool _loading = true;
  bool _error = false;
  String? _title;
  bool _isOfficial = false;
  String? _discipline;
  List<SessionStep> _steps = const [];
  bool _isPublic = false;
  bool _waitBetweenSteps = false;
  String? _checkinLabel;
  int? _checkinScore;
  bool _isOwner = false;
  bool _visibilityBusy = false;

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
        _loading = false;
      });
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

  Future<void> _play() async {
    if (widget.gymStore == null) return;
    final l10n = AppLocalizations.of(context);
    _checkinScore = null;
    final label = _checkinLabel;
    // A check-in score is health data: the question is asked only of a
    // runner whose health-data consent is on record; unknown counts as no.
    if (label != null && await healthDataConsented(widget.api) == true) {
      if (!mounted) return;
      final choice = await Navigator.of(context).push<SessionCheckinChoice>(
        MaterialPageRoute(
          settings: ScreenName.sessionRunner.settings,
          builder: (_) => SessionCheckinPage(
            label: label,
            lastScore: lastSessionCheckinScore(
              widget.gymStore!.workouts,
              widget.planId,
            ),
          ),
        ),
      );
      if (choice == null || !mounted) return;
      _checkinScore = choice.score;
    }
    if (!mounted) return;
    final result = await Navigator.of(context).push<_SessionRunOutcome>(
      MaterialPageRoute(
        settings: ScreenName.sessionRunner.settings,
        builder: (_) => _SessionRunnerPage(
          steps: _steps,
          title: _title,
          waitBetweenSteps: _waitBetweenSteps,
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _logSession(result, l10n);
  }

  Future<void> _logSession(
    _SessionRunOutcome outcome,
    AppLocalizations l10n,
  ) async {
    final expanded = ExpandedSession(
      steps: _steps,
      totalS: _steps.isEmpty ? 0 : _steps.last.cumulativeS,
    );
    final draft = workoutDraftFromSession(expanded, _title, _discipline);
    final adherence = computeSessionAdherence(_steps, outcome.results);
    try {
      await widget.gymStore!.createLocal(
        title: draft.title,
        startedAt: DateTime.now().toUtc(),
        durationS: draft.durationS,
        sets: [
          for (final s in draft.sets)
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
            for (final r in outcome.results) _stepResultJson(r),
          ],
          MetadataKeys.sessionAdherence: _verdictWire(adherence.verdict),
          if (_checkinLabel != null && _checkinScore != null)
            MetadataKeys.sessionCheckin: sessionCheckinJson(
              _checkinLabel!,
              _checkinScore!,
            ),
        },
      );
      unawaited(widget.gymStore!.syncWithServer(widget.api));
      if (mounted) showTopBanner(context, l10n.sessionRunSaved);
    } catch (e) {
      debugPrint('session run save failed: $e');
      if (mounted) showTopBanner(context, l10n.sessionRunSaveFailed);
    }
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
            label: _isPublic ? l10n.sessionMakePrivate : l10n.sessionMakePublic,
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
                16,
                16,
                16,
                fabScrollClearance(context),
              ),
              children: [
                DetailHero(
                  title: _title ?? l10n.gymPeerSessions,
                  padding: const EdgeInsets.only(bottom: 16),
                  badges: [if (_isOfficial) const OfficialBadge(size: 16)],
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
      floatingActionButton:
          (_loading || _steps.isEmpty || widget.gymStore == null)
          ? null
          : FloatingActionButton.extended(
              onPressed: _play,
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
  if (r.side != null) 'side': r.side == SessionSide.left ? 'left' : 'right',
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
  const _SessionRunOutcome(this.results);
  final List<SessionStepResult> results;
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
  int get hashCode => Object.hash(
    step,
    next,
    index,
    total,
    remainingS,
    phase,
    shownPhase,
    countdownS,
    canPause,
  );
}

/// The clock the runner reads; a test swaps it for a fake so the pacing flow
/// runs without real seconds passing.
@visibleForTesting
int Function() sessionRunnerClock = () => DateTime.now().millisecondsSinceEpoch;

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
  });

  final List<SessionStep> steps;
  final String? title;
  final bool waitBetweenSteps;

  @override
  State<_SessionRunnerPage> createState() => _SessionRunnerPageState();
}

class _SessionRunnerPageState extends State<_SessionRunnerPage> {
  final ValueNotifier<SessionBandState> _band = ValueNotifier(
    const SessionBandState(step: null, index: 0, total: 0, remainingS: null),
  );
  final AudioCues _cues = AudioCues();

  late final PacingConfig _config = defaultPacing.copyWith(
    waitBetweenSteps: widget.waitBetweenSteps,
  );
  late final List<PacingStep> _pacingSteps = [
    for (final s in widget.steps) PacingStep.of(s),
  ];
  late PacingState _pacing;
  Timer? _timer;
  bool _finished = false;
  int _announcedIndex = -1;
  PacingPhase? _lastPhase;
  int? _lastCountdownSpoken;
  bool _lastThreeAnnounced = false;

  @override
  void initState() {
    super.initState();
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
    _pacing = startPacing(_pacingSteps, sessionRunnerClock(), _config);
    _sync();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _band.dispose();
    try {
      WakelockPlus.disable();
    } catch (e) {
      debugPrint('session runner wakelock disable failed: $e');
    }
    try {
      _cues.stop();
    } catch (e) {
      debugPrint('session runner cue stop failed: $e');
    }
    super.dispose();
  }

  bool _counting(PacingState s) =>
      s.phase == PacingPhase.leadIn ||
      s.phase == PacingPhase.switching ||
      (s.phase == PacingPhase.running && isTimedStep(_pacingSteps[s.index]));

  void _tick() {
    try {
      _pacing = tickPacing(
        _pacing,
        _pacingSteps,
        sessionRunnerClock(),
        _config,
      );
      _sync();
    } catch (e) {
      // L4 auxiliary: a tick failure must never wedge the runner; the buttons
      // still drive the state machine.
      debugPrint('session runner tick failed: $e');
    }
  }

  void _tap(PacingTap tap) {
    _pacing = tapPacing(
      _pacing,
      _pacingSteps,
      tap,
      sessionRunnerClock(),
      _config,
    );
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
            const Duration(milliseconds: 250),
            (_) => _tick(),
          );
        } catch (e) {
          debugPrint('session runner timer start failed: $e');
        }
      }
    } else {
      _timer?.cancel();
      _timer = null;
    }

    final step = widget.steps[s.index];
    final remaining = pacingRemainingS(
      s,
      _pacingSteps,
      sessionRunnerClock(),
      _config,
    );
    final shown = s.phase == PacingPhase.paused ? s.pausedFrom! : s.phase;
    _speak(s, step, shown, remaining);

    _band.value = SessionBandState(
      step: step,
      index: s.index,
      total: widget.steps.length,
      remainingS: shown == PacingPhase.running ? remaining : null,
      next: s.index + 1 < widget.steps.length
          ? widget.steps[s.index + 1]
          : null,
      phase: s.phase,
      shownPhase: shown,
      countdownS: shown == PacingPhase.leadIn || shown == PacingPhase.switching
          ? remaining
          : null,
      canPause: s.phase == PacingPhase.paused || _counting(s),
    );
  }

  void _speak(
    PacingState s,
    SessionStep step,
    PacingPhase shown,
    int? remaining,
  ) {
    if (s.index != _announcedIndex) {
      _announcedIndex = s.index;
      _lastCountdownSpoken = null;
      _lastThreeAnnounced = false;
      _announceEnter(step);
    }
    if (s.phase == PacingPhase.leadIn &&
        remaining != null &&
        remaining > 0 &&
        remaining != _lastCountdownSpoken) {
      _lastCountdownSpoken = remaining;
      _announceCountdown(remaining);
    }
    if (_lastPhase == PacingPhase.leadIn && s.phase == PacingPhase.running) {
      _announceGo();
    }
    if (_lastPhase != PacingPhase.running && s.phase == PacingPhase.running) {
      _lastThreeAnnounced = false;
    }
    if (s.phase == PacingPhase.running &&
        isTimedStep(_pacingSteps[s.index]) &&
        remaining != null &&
        remaining <= 3 &&
        remaining > 0 &&
        !_lastThreeAnnounced) {
      _lastThreeAnnounced = true;
      _announceCountdown(remaining);
    }
    _lastPhase = s.phase;
  }

  void _finish() {
    _timer?.cancel();
    _timer = null;
    if (_finished || !mounted) return;
    _finished = true;
    final results = <SessionStepResult>[];
    for (var i = 0; i < widget.steps.length; i++) {
      final outcome = _pacing.outcomes[i];
      if (outcome == null) continue;
      final step = widget.steps[i];
      results.add(
        SessionStepResult(
          itemId: step.itemId,
          movementName: step.movementName,
          kind: step.kind,
          side: step.side,
          round: step.round,
          targetDurationS: step.durationS,
          actualDurationS: outcome.actualS,
          status: outcome.status == PacingStatus.completed
              ? SessionStepStatus.completed
              : SessionStepStatus.skipped,
        ),
      );
    }
    Navigator.of(context).pop(_SessionRunOutcome(results));
  }

  Future<void> _confirmAbandon() async {
    final l10n = AppLocalizations.of(context);
    final ok =
        await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            title: Text(l10n.sessionRunDiscardTitle),
            content: Text(l10n.sessionRunDiscardBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.sessionRunResume),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                child: Text(l10n.sessionRunDiscardConfirm),
              ),
            ],
          ),
        ) ??
        false;
    if (ok && mounted) Navigator.of(context).pop();
  }

  // ── Audio cues — each effect in its own try/catch so a TTS failure never
  // stops the timer or the runner (L4 layered resilience). ──

  void _announceEnter(SessionStep step) {
    final l10n = AppLocalizations.of(context);
    final movement = switch (step.side) {
      SessionSide.left => l10n.sessionSideLeft(step.movementName),
      SessionSide.right => l10n.sessionSideRight(step.movementName),
      null => step.movementName.isEmpty ? l10n.sessionRest : step.movementName,
    };
    // A right-side step is the second half of a per-side movement: announce the
    // switch-sides cue first, then the movement + its coaching cue.
    if (step.side == SessionSide.right) {
      try {
        _cues.speakGuidedCue(l10n.sessionRunSwitchSides);
      } catch (e) {
        debugPrint('session runner switch-sides cue failed: $e');
      }
    }
    try {
      final cue = step.cue;
      _cues.speakGuidedCue(
        cue == null || cue.isEmpty
            ? movement
            : l10n.commonSentencePair(movement, cue),
      );
    } catch (e) {
      debugPrint('session runner movement cue failed: $e');
    }
  }

  void _announceGo() {
    try {
      _cues.speakGuidedCue(AppLocalizations.of(context).sessionRunGo);
    } catch (e) {
      debugPrint('session runner go cue failed: $e');
    }
  }

  void _announceCountdown(int seconds) {
    try {
      _cues.speakGuidedCue('$seconds');
    } catch (e) {
      debugPrint('session runner countdown cue failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = widget.title ?? l10n.gymPeerSessions;
    // The close button and the system back both abandon the session, so
    // both ask first; finishing pops past the guard with the results.
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmAbandon();
      },
      child: PushedPage(
        title: title,
        leading: IconButton(
          icon: const Icon(Icons.close),
          tooltip: l10n.sessionRunAbandon,
          onPressed: _confirmAbandon,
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
            onAbandon: _confirmAbandon,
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
    required this.onAbandon,
  });

  final String title;
  final SessionBandState state;
  final VoidCallback onDone;
  final VoidCallback onSkip;
  final VoidCallback onPause;
  final VoidCallback onStart;
  final VoidCallback onBack;
  final VoidCallback onRestart;
  final VoidCallback onAbandon;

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
      return EmptyState(icon: Icons.task_alt, title: l10n.sessionRunComplete);
    }
    final isTimed =
        step.kind != SessionItemKind.reps &&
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
                style: theme.textTheme.labelMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (step.roundCount > 1) ...[
                const SizedBox(height: 4),
                Text(
                  l10n.sessionRunRound(step.round, step.roundCount),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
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
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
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
              if (step.kind == SessionItemKind.rest && state.next != null) ...[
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
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 32),
              FilledButton(onPressed: onDone, child: Text(l10n.sessionRunDone)),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: onSkip,
                child: Text(l10n.sessionRunSkip),
              ),
              if (state.canPause) ...[
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: onPause,
                  child: Text(
                    state.phase == PacingPhase.paused
                        ? l10n.sessionRunResume
                        : l10n.sessionRunPause,
                  ),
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
                onPressed: onAbandon,
                style: TextButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                ),
                child: Text(l10n.sessionRunAbandon),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
