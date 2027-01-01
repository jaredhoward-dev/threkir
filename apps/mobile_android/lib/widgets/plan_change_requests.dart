import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show FieldPair, ListCard;

import '../auth_error.dart' show friendlyError;
import '../backend_timeout.dart' show kBackendLoadTimeout;
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../plan_app_change.dart' show PlanAppChangeLines;
import '../plan_change.dart';
import '../training.dart' show fmtKm, toIsoDate, workoutKindFromDb;
import '../training_labels.dart';
import 'char_limit_counter.dart';
import 'confirm_destructive.dart';
import 'plan_app_changes.dart' show planAppChangeLineTexts;
import 'top_banner.dart';

/// Suggested changes to coach-assigned plans (issue #1215 Phase 2, decisions
/// § 2382) between the signed-in user and [partnerId] (the DM thread) or on
/// [planId] (the plan screen): pending first, then the three most recent
/// decided. Renders nothing when there are none. Web twin:
/// `PlanChangeRequests.svelte` + `PlanChangeRequestCard.svelte`.
class PlanChangeRequestsSection extends StatefulWidget {
  const PlanChangeRequestsSection({
    super.key,
    required this.api,
    this.planId,
    this.partnerId,
    this.onChanged,
    this.now = DateTime.now,
  }) : assert(planId != null || partnerId != null);

  final ApiClient api;
  final String? planId;
  final String? partnerId;
  final VoidCallback? onChanged;
  final DateTime Function() now;

  @override
  State<PlanChangeRequestsSection> createState() =>
      _PlanChangeRequestsSectionState();
}

const int _decidedShown = 3;

class _PlanChangeRequestsSectionState extends State<PlanChangeRequestsSection> {
  List<
      ({
        PlanChangeRequestRow request,
        PlanChangeLines lines,
      })> _items = const [];
  final Map<String, ({PlanChangeWarnings? warnings, bool checking})> _checks = {};
  bool _failed = false;

  /// The load that is current. What an earlier one, or a check it started,
  /// answers late is dropped.
  int _latest = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(PlanChangeRequestsSection old) {
    super.didUpdateWidget(old);
    if (old.planId != widget.planId || old.partnerId != widget.partnerId) {
      _items = const [];
      _load();
    }
  }

  /// The request can be answered without its check, so the card never waits
  /// for it, and a failed one is said there and never fails the list.
  Future<void> _check(PlanChangeRequestRow request) async {
    if (request.status != 'pending' || request.coachId != widget.api.userId) {
      return;
    }
    final last = _checks[request.id];
    if (last != null && last.checking) return;
    final mine = _latest;
    setState(() =>
        _checks[request.id] = (warnings: last?.warnings, checking: true));
    var warnings = PlanChangeWarnings.unchecked;
    try {
      warnings = planChangeWarnings(await widget.api
          .fetchPlanChangeWarnings(request.id, toIsoDate(widget.now()))
          .timeout(kBackendLoadTimeout));
    } catch (e) {
      debugPrint('plan change load check failed: $e');
    }
    if (!mounted || mine != _latest) return;
    setState(
        () => _checks[request.id] = (warnings: warnings, checking: false));
  }

  Future<void> _load() async {
    final mine = ++_latest;
    final planId = widget.planId;
    final partnerId = widget.partnerId;
    try {
      final all = await widget.api
          .fetchPlanChangeRequests(planId: planId, partnerId: partnerId);
      final shown = [
        ...all.where((r) => r.status == 'pending'),
        ...all.where((r) => r.status != 'pending').take(_decidedShown),
      ];
      final workoutIds = <String>{};
      final weekIds = <String>{};
      for (final r in shown) {
        final ids = planChangeIds(r.workouts, r.weeks);
        workoutIds.addAll(ids.workoutIds);
        weekIds.addAll(ids.weekIds);
      }
      final targets = shown.isEmpty
          ? (workouts: const <Map<String, dynamic>>[], weeks: const <Map<String, dynamic>>[])
          : await widget.api
              .fetchPlanChangeTargets(workoutIds.toList(), weekIds.toList());
      if (!mounted || mine != _latest) return;
      final workoutRows = [
        for (final w in targets.workouts)
          PlanChangeWorkoutRow(
            id: w['id'] as String,
            scheduledDate: w['scheduled_date'] as String,
            kind: w['kind'] as String,
            targetDistanceM: w['target_distance_m'] as num?,
            targetDurationSeconds: w['target_duration_seconds'] as num?,
            skipped: w['skipped_at'] != null,
          ),
      ];
      final weekRows = [
        for (final k in targets.weeks)
          PlanChangeWeekRow(
            id: k['id'] as String,
            weekIndex: (k['week_index'] as num).toInt(),
            targetVolumeM: k['target_volume_m'] as num?,
          ),
      ];
      setState(() {
        _failed = false;
        _checks.clear();
        _items = [
          for (final r in shown)
            (
              request: r,
              lines: planChangeLines(r.workouts, r.weeks, workoutRows, weekRows),
            ),
        ];
      });
      shown.forEach(_check);
    } catch (e) {
      debugPrint('plan change requests load failed: $e');
      if (!mounted || mine != _latest) return;
      setState(() => _failed = true);
    }
  }

  Future<void> _changed() async {
    await _load();
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final viewer = widget.api.userId;
    if (_failed) {
      return Padding(
        key: const Key('plan-change-load-failed'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: _withRetry(
          context,
          Text(
            l10n.planChangeLoadFailed,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          TextButton(onPressed: _load, child: Text(l10n.planChangeRetry)),
        ),
      );
    }
    if (_items.isEmpty || viewer == null) return const SizedBox.shrink();
    return Column(
      key: const Key('plan-change-requests'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in _items)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: PlanChangeRequestCard(
              key: ValueKey(item.request.id),
              api: widget.api,
              request: item.request,
              lines: item.lines,
              warnings: _checks[item.request.id]?.warnings,
              checking: _checks[item.request.id]?.checking ?? false,
              viewerId: viewer,
              now: widget.now,
              onChanged: _changed,
              onRecheck: () => _check(item.request),
            ),
          ),
      ],
    );
  }
}

/// The retry sits beside its message, or under it at large text, where the
/// button leaves the message a few letters a line.
Widget _withRetry(BuildContext context, Widget message, Widget? retry) =>
    MediaQuery.textScalerOf(context).scale(1) > 1.3
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              message,
              if (retry != null)
                Align(alignment: AlignmentDirectional.centerEnd, child: retry),
            ],
          )
        : Row(children: [Expanded(child: message), ?retry]);

class PlanChangeRequestCard extends StatefulWidget {
  const PlanChangeRequestCard({
    super.key,
    required this.api,
    required this.request,
    required this.lines,
    required this.warnings,
    required this.checking,
    required this.viewerId,
    required this.onChanged,
    required this.onRecheck,
    this.now = DateTime.now,
  });

  final ApiClient api;
  final PlanChangeRequestRow request;
  final PlanChangeLines lines;

  /// The load check, for the coach of a pending request; null otherwise, and
  /// until the first one answers.
  final PlanChangeWarnings? warnings;
  final bool checking;
  final String viewerId;
  final Future<void> Function() onChanged;
  final Future<void> Function() onRecheck;
  final DateTime Function() now;

  @override
  State<PlanChangeRequestCard> createState() => _PlanChangeRequestCardState();
}

class _PlanChangeRequestCardState extends State<PlanChangeRequestCard> {
  final Set<String> _excluded = {};
  final _note = TextEditingController();
  bool _busy = false;

  bool get _isCoach => widget.viewerId == widget.request.coachId;
  bool get _pending => parsePlanChangeStatus(widget.request.status) == 'pending';
  int get _total => widget.lines.workouts.length + widget.lines.weeks.length;
  PlanAppChangeLines? get _race => planChangeRaceLines(widget.request.race);
  bool get _canApprove {
    final race = _race;
    return race == null ? _excluded.length < _total : race.unreadable == 0;
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  String _status(AppLocalizations l10n) {
    switch (parsePlanChangeStatus(widget.request.status)) {
      case 'pending':
        return _isCoach ? l10n.planChangeWaitingForYou : l10n.planChangeWaitingForCoach;
      case 'approved':
        return widget.request.editedByCoach
            ? l10n.planChangeApprovedInPartByCoach
            : l10n.planChangeApprovedByCoach;
      case 'declined':
        return l10n.planChangeDeclinedByCoach;
      case 'withdrawn':
        return l10n.planChangeWithdrawnByAthlete;
      case 'overridden':
        return l10n.planChangeAppliedByAthlete;
      default:
        return '';
    }
  }

  String _describe(AppLocalizations l10n, PlanChangeWorkoutState s) {
    final tag = localeToTag(Localizations.localeOf(context));
    final day = formatDowDateShort(DateTime.parse(s.scheduledDate), tag);
    final kind = workoutKindLabel(l10n, workoutKindFromDb(s.kind));
    final distance = s.distanceM;
    final duration = s.durationS;
    final size = distance != null && distance > 0
        ? ' · ${fmtKm(distance)}'
        : duration != null && duration > 0
            ? ' · ${l10n.planChangeMinutes((duration / 60).round())}'
            : '';
    return '$day · $kind$size';
  }

  String _warning(AppLocalizations l10n, PlanChangeWarning w) {
    final tag = localeToTag(Localizations.localeOf(context));
    String day(String? iso) => formatDowDateShort(DateTime.parse(iso!), tag);
    return switch (w.kind) {
      'week_high' => l10n.planChangeWarnWeekHigh(day(w.date)),
      'week_elevated' => l10n.planChangeWarnWeekElevated(day(w.date)),
      'race_week' => l10n.planChangeWarnRaceWeek(day(w.date)),
      'near_race' => l10n.planChangeWarnNearRace(day(w.date)),
      'hard_days' => l10n.planChangeWarnHardDays(day(w.date), day(w.second)),
      'history_short' => l10n.planChangeWarnHistoryShort,
      _ => l10n.planChangeWarnOther,
    };
  }

  Widget _loadCheck(AppLocalizations l10n, ThemeData theme) {
    final check = widget.warnings;
    final checking = widget.checking;
    final unchecked = check != null && !check.checked;
    final warned = check != null && check.warnings.isNotEmpty;
    return _withRetry(
      context,
      Semantics(
        liveRegion: true,
        container: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (checking)
              _checkText(const Key('plan-change-checking'),
                  l10n.integrationsHrChecking)
            else if (unchecked)
              _checkText(const Key('plan-change-unchecked'),
                  l10n.planChangeWarnUnchecked)
            else ...[
              if (check != null && check.leftOut)
                _checkText(
                    const Key('plan-change-left-out'), l10n.planChangeWarnLeftOut),
              if (warned) _warningList(l10n, theme, check),
            ],
          ],
        ),
      ),
      unchecked
          ? TextButton(
              key: const Key('plan-change-recheck'),
              onPressed: _busy || checking ? null : widget.onRecheck,
              child: Text(l10n.planChangeRetry),
            )
          : null,
    );
  }

  Widget _checkText(Key key, String text) => Padding(
        key: key,
        padding: const EdgeInsets.only(top: 8),
        child: Text(text),
      );

  Widget _warningList(
          AppLocalizations l10n, ThemeData theme, PlanChangeWarnings check) =>
      Padding(
        key: const Key('plan-change-warnings'),
        padding: const EdgeInsets.only(top: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.warning_amber_rounded, size: 18),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                      check.leftOut
                          ? l10n.planChangeWarnTitleRest
                          : l10n.planChangeWarnTitle,
                      style: theme.textTheme.titleSmall),
                  for (final w in check.warnings)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(_warning(l10n, w)),
                    ),
                ],
              ),
            ),
          ],
        ),
      );

  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      showTopBanner(context, done);
      await widget.onChanged();
    } catch (e) {
      debugPrint('plan change request action failed: $e');
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final stale =
          _race != null && e is PostgrestException && e.code == '55000';
      showTopBanner(
        context,
        stale
            ? l10n.planChangePlanChangedSince
            : l10n.planChangeFailed(friendlyError(l10n, e)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _today() => toIsoDate(widget.now());

  void _approve(AppLocalizations l10n) {
    if (refuseTooLong(context, [_note])) return;
    final partial = _excluded.isNotEmpty;
    _run(
      () => widget.api.decidePlanChange(
        requestId: widget.request.id,
        approve: true,
        todayIso: _today(),
        workoutIds: partial
            ? [
                for (final l in widget.lines.workouts)
                  if (!_excluded.contains(l.workoutId)) l.workoutId,
              ]
            : null,
        weekIds: partial
            ? [
                for (final l in widget.lines.weeks)
                  if (!_excluded.contains(l.weekId)) l.weekId,
              ]
            : null,
        note: _note.text,
        race: _race != null,
      ),
      l10n.planChangeApprovedToast,
    );
  }

  void _decline(AppLocalizations l10n) {
    if (refuseTooLong(context, [_note])) return;
    _run(
      () => widget.api.decidePlanChange(
        requestId: widget.request.id,
        approve: false,
        todayIso: _today(),
        note: _note.text,
      ),
      l10n.planChangeDeclinedToast,
    );
  }

  Future<void> _withdraw(AppLocalizations l10n) async {
    final ok = await confirmDestructive(
      context,
      title: l10n.planChangeWithdrawConfirmTitle,
      body: l10n.planChangeWithdrawConfirmMessage,
      confirmLabel: l10n.planChangeWithdraw,
      cancelLabel: l10n.planChangeKeep,
    );
    if (!ok || !mounted) return;
    await _run(
      () => widget.api.withdrawPlanChange(widget.request.id),
      l10n.planChangeWithdrawnToast,
    );
  }

  void _applyMyself(AppLocalizations l10n) {
    _run(
      () => widget.api.applyPlanChangeMyself(widget.request.id, _today()),
      l10n.planChangeAppliedToast,
    );
  }

  Widget _line(
    BuildContext context,
    String id,
    String semantics,
    Widget content,
  ) {
    final l10n = AppLocalizations.of(context);
    if (!(_isCoach && _pending)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: content,
      );
    }
    return Row(
      children: [
        Checkbox(
          key: Key('plan-change-line-$id'),
          value: !_excluded.contains(id),
          onChanged: _busy
              ? null
              : (keep) => setState(() {
                    if (keep ?? false) {
                      _excluded.remove(id);
                    } else {
                      _excluded.add(id);
                    }
                  }),
          semanticLabel: l10n.planChangeIncludeLine(semantics),
        ),
        Expanded(child: content),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final note = widget.request.coachNote;
    final race = _race;
    return ListCard(
      key: const Key('plan-change-request'),
      margin: EdgeInsets.zero,
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.tune, size: 18),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.planChangeTitle,
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(_status(l10n), style: TextStyle(color: muted)),
          const SizedBox(height: 6),
          if (race != null)
            for (final text in planAppChangeLineTexts(
                l10n, localeToTag(Localizations.localeOf(context)), race))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(text),
              ),
          for (final l in widget.lines.workouts)
            _line(
              context,
              l.workoutId,
              _describe(l10n, l.before),
              Text.rich(
                TextSpan(children: [
                  TextSpan(
                    text: _describe(l10n, l.before),
                    style: TextStyle(
                      color: muted,
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                  const TextSpan(text: '  →  '),
                  TextSpan(
                    text: l.after.skipped
                        ? l10n.planChangeSkipped
                        : _describe(l10n, l.after),
                  ),
                ]),
              ),
            ),
          for (final w in widget.lines.weeks)
            _line(
              context,
              w.weekId,
              l10n.planChangeWeekLabel(w.weekIndex + 1),
              Text(l10n.planChangeWeekTarget(
                w.weekIndex + 1,
                fmtKm(w.beforeM ?? 0),
                fmtKm(w.afterM ?? 0),
              )),
            ),
          if (widget.lines.unreadable > 0 || (race?.unreadable ?? 0) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(l10n.planChangeUnreadable,
                  style: TextStyle(color: muted)),
            ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(l10n.planChangeCoachNote(note)),
            ),
          if (_pending && _isCoach) ...[
            _loadCheck(l10n, theme),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (context, constraints) {
              final label = l10n.planChangeNoteLabel;
              final fits =
                  FieldPair.labelFits(context, label, constraints.maxWidth);
              return MergeSemantics(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!fits)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(label),
                      ),
                    TextField(
                      key: const Key('plan-change-note-input'),
                      controller: _note,
                      enabled: !_busy,
                      minLines: 1,
                      maxLines: 3,
                      buildCounter:
                          charLimitCounter(_note, 500, onlyOver: true),
                      decoration: InputDecoration(
                        labelText: fits ? label : null,
                        hintText: l10n.planChangeNotePlaceholder,
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              runSpacing: 8,
              spacing: 8,
              children: [
                OutlinedButton(
                  key: const Key('plan-change-decline'),
                  onPressed: _busy ? null : () => _decline(l10n),
                  child: Text(l10n.planChangeDecline),
                ),
                FilledButton(
                  key: const Key('plan-change-approve'),
                  onPressed: _busy || !_canApprove
                      ? null
                      : () => _approve(l10n),
                  child: Text(_excluded.isEmpty
                      ? l10n.planChangeApprove
                      : l10n.planChangeApproveSelected),
                ),
              ],
            ),
          ] else if (_pending) ...[
            const SizedBox(height: 8),
            Text(l10n.planChangeApplyMyselfHint,
                style: TextStyle(color: muted)),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              runSpacing: 8,
              spacing: 8,
              children: [
                OutlinedButton(
                  key: const Key('plan-change-withdraw'),
                  onPressed: _busy ? null : () => _withdraw(l10n),
                  child: Text(l10n.planChangeWithdraw),
                ),
                FilledButton.tonal(
                  key: const Key('plan-change-apply-myself'),
                  onPressed: _busy ? null : () => _applyMyself(l10n),
                  child: Text(l10n.planChangeApplyMyself),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
