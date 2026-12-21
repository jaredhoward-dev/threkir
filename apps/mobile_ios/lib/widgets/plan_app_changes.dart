import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show ListCard;

import '../auth_error.dart' show friendlyError;
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../plan_app_change.dart';
import '../plan_app_change_api.dart';
import '../plan_draft_start.dart';
import '../server_refresh.dart';
import '../training.dart' show fmtKm, workoutKindFromDb;
import '../training_labels.dart';
import 'confirm_destructive.dart';
import 'top_banner.dart';

String _describe(
    AppLocalizations l10n, String tag, PlanAppWorkoutState s) {
  final day = formatDowDateShort(DateTime.parse(s.scheduledDate), tag);
  final kind = workoutKindLabel(l10n, workoutKindFromDb(s.kind));
  final distance = s.distanceM;
  final duration = s.durationS;
  final size = distance != null
      ? ' · ${fmtKm(distance)}'
      : duration != null
          ? ' · ${l10n.planChangeMinutes((duration / 60).round())}'
          : '';
  return '$day · $kind$size';
}

List<String> planAppChangeLineTexts(
    AppLocalizations l10n, String tag, PlanAppChangeLines lines) {
  String d(PlanAppWorkoutState s) => _describe(l10n, tag, s);
  return [
    for (final line in lines.lines)
      switch (line.kind) {
        PlanAppChangeKind.added => l10n.planAppChangeLineAdded(d(line.after)),
        PlanAppChangeKind.skipped =>
          l10n.planAppChangeLineSkipped(d(line.after)),
        PlanAppChangeKind.unskipped =>
          l10n.planAppChangeLineUnskipped(d(line.after)),
        PlanAppChangeKind.moved =>
          l10n.planAppChangeLineMoved(d(line.before!), d(line.after)),
        PlanAppChangeKind.changed =>
          l10n.planAppChangeLineChanged(d(line.before!), d(line.after)),
      },
  ];
}

String _app(AppLocalizations l10n, String? name) =>
    name ?? l10n.planAppChangeUnknownApp;

/// What Undo's refusal says, or null when it was not one of its refusals.
String? undoRefusalText(AppLocalizations l10n, String tag, Object error) {
  if (error is! PostgrestException) return null;
  final r = undoRefusal(error.message);
  if (r == null) return null;
  final day = r.date == null
      ? l10n.planAppChangeADay
      : formatDowDateShort(DateTime.parse(r.date!), tag);
  return switch (r.reason) {
    UndoRefusalReason.done => l10n.planAppChangeUndoRefusedDone(day),
    UndoRefusalReason.changed => l10n.planAppChangeUndoRefusedChanged(day),
    UndoRefusalReason.removed => l10n.planAppChangeUndoRefusedRemoved,
    UndoRefusalReason.dayTaken => l10n.planAppChangeUndoRefusedDayTaken,
    UndoRefusalReason.steps => l10n.planAppChangeUndoRefusedSteps,
    UndoRefusalReason.alreadyUndone => l10n.planAppChangeUndoRefusedAlready,
    UndoRefusalReason.notFound => l10n.planAppChangeUndoRefusedGone,
  };
}

/// The plan screen's record of what a connected app did to this plan: open
/// drafts with Discard, then the last saved changes, "Made with <app>", with
/// Undo. Both confirm first, as on web. Renders nothing when there are none.
/// Web twin: `PlanAppChanges.svelte`.
class PlanAppChangesSection extends StatefulWidget {
  const PlanAppChangesSection({
    super.key,
    required this.api,
    required this.planId,
    this.onChanged,
    this.reloadOn,
    this.now = DateTime.now,
  });

  final PlanAppChangeApi api;
  final String planId;

  /// Fires when the server may have changed (`TrainingService.serverChanges`):
  /// the section reads again in place, so a dialog left open stays usable.
  final Listenable? reloadOn;
  final VoidCallback? onChanged;
  final DateTime Function() now;

  @override
  State<PlanAppChangesSection> createState() => _PlanAppChangesSectionState();
}

class _PlanAppChangesSectionState extends State<PlanAppChangesSection> {
  List<PlanAppDraftRow> _drafts = const [];
  List<PlanAppChangeRow> _changes = const [];
  bool _failed = false;
  String? _busy;

  @override
  void initState() {
    super.initState();
    widget.reloadOn?.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(PlanAppChangesSection old) {
    super.didUpdateWidget(old);
    if (old.reloadOn != widget.reloadOn) {
      old.reloadOn?.removeListener(_load);
      widget.reloadOn?.addListener(_load);
    }
    if (old.planId != widget.planId) _load();
  }

  @override
  void dispose() {
    widget.reloadOn?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final planId = widget.planId;
    try {
      final drafts = await widget.api.openDrafts(planId, widget.now());
      final changes = await widget.api.changes(planId);
      if (!mounted || planId != widget.planId) return;
      setState(() {
        _drafts = drafts;
        _changes = changes;
        _failed = false;
      });
    } catch (e) {
      debugPrint('plan app changes: load failed: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _undo(PlanAppChangeRow change) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final ok = await confirmDestructive(
      context,
      title: l10n.planAppChangeUndoConfirmTitle(_app(l10n, change.appName)),
      body: l10n.planAppChangeUndoConfirmMessage,
      confirmLabel: l10n.planAppChangeUndo,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = change.id);
    try {
      await widget.api.undo(change.id);
      if (!mounted) return;
      showTopBanner(context, l10n.planAppChangeUndoneToast);
      unawaited(refreshAfterServerChange());
      widget.onChanged?.call();
    } catch (e) {
      debugPrint('plan app changes: undo failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        undoRefusalText(l10n, tag, e) ??
            l10n.planAppChangeUndoFailed(friendlyError(l10n, e)),
      );
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    unawaited(_load());
  }

  Future<void> _discard(PlanAppDraftRow draft) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.planAppChangeDiscardConfirmTitle,
      body: l10n.planAppChangeDiscardConfirmMessage,
      confirmLabel: l10n.planAppChangeDiscard,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = draft.id);
    try {
      await widget.api.discardDraft(draft.id);
      if (!mounted) return;
      showTopBanner(context, l10n.planAppChangeDiscardedToast);
    } catch (e) {
      debugPrint('plan app changes: discard failed: $e');
      if (mounted) {
        showTopBanner(
            context, l10n.planAppChangeDiscardFailed(friendlyError(l10n, e)));
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    unawaited(_load());
  }

  Widget _lines(List<String> texts, ThemeData theme) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final t in texts) Text(t, style: theme.textTheme.bodySmall),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_failed) {
      return Padding(
        key: const ValueKey('plan-app-changes-load-failed'),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(l10n.planAppChangeLoadFailed),
      );
    }
    if (_drafts.isEmpty && _changes.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    return ListCard(
      key: const ValueKey('plan-app-changes'),
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.planAppChangeTitle, style: theme.textTheme.titleSmall),
          for (final d in _drafts)
            Padding(
              key: ValueKey('plan-app-draft-${d.id}'),
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.planAppChangeDraftTitle(_app(l10n, d.appName)),
                      style: theme.textTheme.titleSmall),
                  Text(l10n.planAppChangeDraftHint(_app(l10n, d.appName)),
                      style: theme.textTheme.bodySmall),
                  _lines(planAppChangeLineTexts(l10n, tag, d.lines), theme),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: TextButton(
                      key: ValueKey('plan-app-draft-discard-${d.id}'),
                      onPressed: _busy == null ? () => _discard(d) : null,
                      child: Text(l10n.planAppChangeDiscard),
                    ),
                  ),
                ],
              ),
            ),
          for (final c in _changes)
            Padding(
              key: ValueKey('plan-app-change-${c.id}'),
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.planAppChangeMadeWith(_app(l10n, c.appName)),
                      style: theme.textTheme.titleSmall),
                  Text(formatDateTime(c.createdAt, tag),
                      style: theme.textTheme.bodySmall),
                  _lines(planAppChangeLineTexts(l10n, tag, c.lines), theme),
                  Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: switch (c.undoneAt) {
                      final at? => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            l10n.planAppChangeUndoneAt(formatDateTime(at, tag)),
                            key: ValueKey('plan-app-change-undone-${c.id}'),
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                      null => TextButton(
                          key: ValueKey('plan-app-change-undo-${c.id}'),
                          onPressed: _busy == null ? () => _undo(c) : null,
                          child: Text(l10n.planAppChangeUndo),
                        ),
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String planDraftReasonText(
    AppLocalizations l10n, String tag, PlanDraftReason r) {
  String day(String iso) => formatDowDateShort(DateTime.parse(iso), tag);
  return switch (r.code) {
    PlanDraftReasonCode.weekLoadElevated =>
      l10n.planDraftReasonWeekLoad(r.week!.round()),
    PlanDraftReasonCode.hardDaysAdjacent =>
      l10n.planDraftReasonHardDays(day(r.first!), day(r.second!)),
    PlanDraftReasonCode.historyTooShort => l10n.planDraftReasonHistory,
    PlanDraftReasonCode.moreNearRace =>
      l10n.planDraftReasonNearRace(day(r.date!)),
    PlanDraftReasonCode.raceDropped =>
      l10n.planDraftReasonRaceDropped(day(r.date!)),
    PlanDraftReasonCode.raceMoved =>
      l10n.planDraftReasonRaceMoved(day(r.from!), day(r.to!)),
    PlanDraftReasonCode.replacesPlan =>
      l10n.planDraftReasonReplaces(r.name ?? ''),
    PlanDraftReasonCode.trimsPlan => r.endsOn == null
        ? l10n.planDraftReasonReplaces(r.name ?? '')
        : l10n.planDraftReasonTrims(r.name ?? '', day(r.endsOn!)),
    PlanDraftReasonCode.other => l10n.planDraftReasonOther,
  };
}

String? planDraftRefusalText(AppLocalizations l10n, Object error) {
  if (error is! PostgrestException) return null;
  return switch (planDraftRefusal(error.code, error.details)) {
    PlanDraftRefusal.expired => l10n.planDraftRefusedExpired,
    PlanDraftRefusal.gone => l10n.planDraftRefusedGone,
    PlanDraftRefusal.planChanged => l10n.planDraftRefusedPlanChanged,
    PlanDraftRefusal.regraded => l10n.planDraftRefusedRegraded,
    PlanDraftRefusal.needsYes => l10n.planDraftRefusedNeedsYes,
    null => null,
  };
}

/// Whole plans a connected app drafted, on the plans list. Only Start plan
/// here makes one the runner's plan; a yes in the chat never does. When the
/// grade asked for a yes, the dialog lists every reason (and the plan it would
/// end), and that tap is the runner's yes. Renders nothing when there are none or the list can't
/// be read.
class WholePlanDraftsSection extends StatefulWidget {
  const WholePlanDraftsSection({
    super.key,
    required this.api,
    this.onStarted,
    this.reloadOn,
    this.now = DateTime.now,
  });

  final PlanAppChangeApi api;
  final void Function(String? planId)? onStarted;

  /// As [PlanAppChangesSection.reloadOn].
  final Listenable? reloadOn;
  final DateTime Function() now;

  @override
  State<WholePlanDraftsSection> createState() => _WholePlanDraftsSectionState();
}

class _WholePlanDraftsSectionState extends State<WholePlanDraftsSection> {
  List<WholePlanDraftRow> _drafts = const [];
  String? _busy;

  @override
  void initState() {
    super.initState();
    widget.reloadOn?.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(WholePlanDraftsSection old) {
    super.didUpdateWidget(old);
    if (old.reloadOn != widget.reloadOn) {
      old.reloadOn?.removeListener(_load);
      widget.reloadOn?.addListener(_load);
    }
  }

  @override
  void dispose() {
    widget.reloadOn?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final drafts = await widget.api.wholePlanDrafts(widget.now());
      if (mounted) setState(() => _drafts = drafts);
    } catch (e) {
      debugPrint('whole plan drafts: load failed: $e');
    }
  }

  Future<void> _start(WholePlanDraftRow d) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final reasons = [
      if (d.sentToCoach) l10n.planDraftStartMyselfHint,
      for (final r in d.reasons) planDraftReasonText(l10n, tag, r),
    ];
    final ends = d.reasons.any((r) =>
        r.code == PlanDraftReasonCode.replacesPlan ||
        r.code == PlanDraftReasonCode.trimsPlan);
    // As web: a plan graded ok starts on the tap itself. One that ends or
    // shortens another plan confirms with error emphasis, naming it; any other
    // yes the grade asked for is a plain confirm, since nothing is lost.
    final bool ok;
    if (!d.needsYes && !d.sentToCoach) {
      ok = true;
    } else if (ends) {
      ok = await confirmDestructive(
        context,
        title: l10n.planDraftStartTitle,
        body: [l10n.planDraftStartReasons, for (final r in reasons) '• $r']
            .join('\n'),
        confirmLabel:
            d.sentToCoach ? l10n.planDraftStartMyself : l10n.planDraftStart,
      );
    } else {
      ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: Text(l10n.planDraftStartTitle),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.planDraftStartBody),
                    if (reasons.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(l10n.planDraftStartReasons),
                      for (final r in reasons)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text('• $r'),
                        ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: Text(l10n.commonCancel),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(d.sentToCoach
                      ? l10n.planDraftStartMyself
                      : l10n.planDraftStart),
                ),
              ],
            ),
          ) ??
          false;
    }
    if (!ok || !mounted) return;
    setState(() => _busy = d.id);
    try {
      final result = await widget.api.startWholePlan(
        d.id,
        confirmed: d.needsYes || d.sentToCoach,
        applyWithoutCoach: d.sentToCoach,
      );
      if (!mounted) return;
      showTopBanner(
        context,
        result?.outcome == 'sent_to_coach'
            ? l10n.planDraftSentToCoach
            : l10n.planDraftStarted,
      );
      unawaited(refreshAfterServerChange());
      widget.onStarted?.call(result?.planId);
    } catch (e) {
      debugPrint('whole plan drafts: start failed: $e');
      if (mounted) {
        showTopBanner(context,
            planDraftRefusalText(l10n, e) ?? l10n.planDraftStartFailed);
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    unawaited(_load());
  }

  Future<void> _discard(WholePlanDraftRow d) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.planDraftDiscardTitle,
      body: l10n.planDraftDiscardMessage,
      confirmLabel: l10n.planAppChangeDiscard,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = d.id);
    try {
      await widget.api.discardWholePlan(d.id);
      if (mounted) showTopBanner(context, l10n.planDraftDiscarded);
    } catch (e) {
      debugPrint('whole plan drafts: discard failed: $e');
      if (mounted) {
        showTopBanner(
            context, l10n.planAppChangeDiscardFailed(friendlyError(l10n, e)));
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    if (_drafts.isEmpty) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: ListCard(
        key: const ValueKey('whole-plan-drafts'),
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.planDraftsTitle, style: theme.textTheme.titleSmall),
            for (final d in _drafts)
              Padding(
                key: ValueKey('whole-plan-draft-${d.id}'),
                padding: const EdgeInsets.only(top: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.summary.name.isEmpty
                          ? l10n.planDraftUntitled
                          : d.summary.name,
                      style: theme.textTheme.titleMedium,
                    ),
                    Text(
                      [
                        l10n.planAppChangeMadeWith(_app(l10n, d.appName)),
                        if (d.summary.weeks > 0)
                          l10n.planDraftWeeks(d.summary.weeks),
                        if (d.summary.startDate case final s?)
                          l10n.planDraftStarts(
                              formatDowDateShort(DateTime.parse(s), tag)),
                      ].join(' · '),
                      style: theme.textTheme.bodySmall,
                    ),
                    if (d.sentToCoach)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(l10n.planDraftSentToCoachHint,
                            key: ValueKey('whole-plan-sent-to-coach-${d.id}'),
                            style: theme.textTheme.bodySmall),
                      ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          key: ValueKey('whole-plan-start-${d.id}'),
                          onPressed: _busy == null ? () => _start(d) : null,
                          child: Text(d.sentToCoach
                              ? l10n.planDraftStartMyself
                              : l10n.planDraftStart),
                        ),
                        TextButton(
                          key: ValueKey('whole-plan-discard-${d.id}'),
                          onPressed: _busy == null ? () => _discard(d) : null,
                          child: Text(l10n.planAppChangeDiscard),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
