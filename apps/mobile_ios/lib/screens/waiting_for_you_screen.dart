import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppSpace,
        EmptyState,
        ListCard,
        ListSkeleton,
        PageHeader,
        PageState,
        PushedPage,
        SectionHeader;

import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../backend_timeout.dart';
import '../change_request_text.dart';
import '../changed_items.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../run_deletion.dart' show runDeleteInUse;
import '../server_refresh.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/error_state.dart';
import '../widgets/top_banner.dart';

/// Waiting for you: what connected apps want to change or delete among the
/// things the runner logged, to approve or refuse, and what they changed
/// already, to undo (issue #1684 P3.4, decisions § 3223). Reached from Today
/// and from Settings, Account, only while the server's switch is on.
///
/// An answer needs a connection and is never kept to send later: by then the
/// item, or the runner's mind, may have changed.
class WaitingForYouScreen extends StatefulWidget {
  const WaitingForYouScreen({
    super.key,
    required this.api,
    required this.items,
  });

  final ApiClient api;
  final ChangedItems items;

  @override
  State<WaitingForYouScreen> createState() => _WaitingForYouScreenState();
}

enum _Press { approve, refuse, undo }

class _WaitingForYouScreenState extends State<WaitingForYouScreen>
    with AuthChangeAware<WaitingForYouScreen> {
  List<ChangeRequest> _requests = const [];
  bool _loading = true;
  Object? _loadError;

  /// The press being sent. Every button waits for it, and for the list to be
  /// read again, so none acts on a request already answered.
  ({String id, _Press press})? _busy;

  /// Why a request is still here after a press. Kept on its card, since a
  /// banner would be gone before a long reason is read.
  ({String id, String text})? _problem;

  /// Bumped by every read, so an answer a later one overtook is dropped.
  int _reads = 0;

  /// Bumped when the account changes, so a press for the last one says nothing
  /// to the next.
  int _accounts = 0;

  @override
  ApiClient? get authApi => widget.api;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(WaitingForYouScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items)) oldWidget.items.dispose();
  }

  @override
  void dispose() {
    widget.items.dispose();
    super.dispose();
  }

  @override
  void onAuthUserChanged(String? userId) {
    _accounts++;
    setState(() {
      _requests = const [];
      _busy = null;
      _problem = null;
    });
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _requests.isEmpty;
      _loadError = null;
      _problem = null;
    });
    final error = await _read();
    if (!mounted) return;
    setState(() => _loading = false);
    if (error != null && _requests.isNotEmpty) {
      showTopBanner(context, _loadMessage(AppLocalizations.of(context), error));
    }
  }

  /// Reads the list, and answers what went wrong. A failure keeps the list on
  /// screen, except when the feature is off.
  Future<Object?> _read() async {
    final read = ++_reads;
    try {
      final all = await widget.api
          .fetchChangeRequests()
          .timeout(kBackendLoadTimeout);
      if (!mounted || read != _reads) return null;
      setState(() {
        _loadError = null;
        _requests = [
          for (final r in all)
            if (r.isWaiting) r,
          for (final r in all)
            if (r.isApplied) r,
        ];
      });
      return null;
    } catch (e) {
      debugPrint('waiting for you: load failed: $e');
      if (!mounted || read != _reads) return null;
      if (_requests.isEmpty || e is ChangeRequestsOff) _showOnly(e);
      return e;
    }
  }

  void _showOnly(Object error) => setState(() {
        _requests = const [];
        _loadError = error;
      });

  /// The phone's copy of the item, then everything else the app keeps from
  /// the server. A setting is one of that refresh's own reads, so its answer
  /// there is the one waited for and the settings are read once.
  Future<bool> _show(ChangeRequest r) async {
    if (r.itemKind == 'setting') {
      final answered = await refreshAnsweringAfterServerChange('settings');
      if (answered != null) return answered;
    }
    final shown = await widget.items.show(r);
    unawaited(refreshAfterServerChange());
    return shown;
  }

  Future<void> _press(ChangeRequest r, _Press press) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final name = changeRequestName(l10n, r);
    // Nothing undoes the end of a plan, so it is confirmed first.
    if (press == _Press.approve && r.isEnd) {
      final yes = await confirmDestructive(
        context,
        title: l10n.waitingPlanEndConfirmTitle(name),
        body: l10n.waitingPlanEndNoUndo,
        confirmLabel: l10n.waitingPlanEndConfirm,
        confirmKey: ValueKey('waiting-end-confirm-${r.id}'),
      );
      if (!yes || !mounted || _busy != null) return;
    }
    final account = _accounts;
    bool here() => mounted && account == _accounts;
    setState(() {
      _busy = (id: r.id, press: press);
      _problem = null;
    });

    var done = false;
    var refused = false;
    var removed = false;
    String? said;
    String? failed;
    var maybeSent = false;
    try {
      if (press != _Press.refuse && !await widget.items.prepare(r)) {
        failed = l10n.waitingUnsent(name);
      } else if (!here()) {
        return;
      } else if (press == _Press.undo) {
        maybeSent = true;
        final answer =
            await widget.api.undoChangeRequest(r.id).timeout(kBackendLoadTimeout);
        done = answer == ChangeUndo.undone;
        removed = done || answer == ChangeUndo.notFound;
        said = switch (answer) {
          ChangeUndo.undone => l10n.waitingUndone(name),
          ChangeUndo.stale => l10n.waitingUndoStale(name),
          ChangeUndo.expired => l10n.waitingUndoExpired(name),
          ChangeUndo.notFound => l10n.waitingUndoGone,
        };
      } else {
        maybeSent = true;
        final answer = await widget.api
            .answerChangeRequest(r.id, approve: press == _Press.approve)
            .timeout(kBackendLoadTimeout);
        done = answer == ChangeAnswer.applied;
        refused = answer == ChangeAnswer.refused;
        removed = !done || r.isEnd;
        said = switch (answer) {
          ChangeAnswer.applied => r.isEnd
              ? l10n.waitingAppliedEnd(name)
              : r.isDelete
                  ? l10n.waitingAppliedDelete(name)
                  : l10n.waitingApplied(name),
          ChangeAnswer.refused => l10n.waitingRefused(name),
          ChangeAnswer.stale => l10n.waitingStale(name),
          ChangeAnswer.expired => l10n.waitingExpired(name),
          ChangeAnswer.notFound => l10n.waitingGone,
        };
      }
    } catch (e) {
      debugPrint('waiting for you: ${press.name} failed: $e');
      // Also how a delete is refused while only the trash is off, so the list
      // read below decides whether the page is off too.
      if (e is ChangeRequestsOff) maybeSent = false;
      failed = _offline(e)
          ? l10n.authErrorOffline
          : runDeleteInUse(e)
              ? l10n.recentlyDeletedRunInUse
              : press == _Press.undo
                  ? l10n.waitingUndoFailed
                  : l10n.waitingAnswerFailed;
    }

    // A lost reply can hide an answer that did arrive, so the phone's copy is
    // read again then too.
    var shown = true;
    if (done || (failed != null && maybeSent)) {
      shown = await _show(r);
    }
    changeRequestsAnswered.value++;
    if (!mounted || !here()) return;

    // What is known already, in case the list cannot be read again.
    if (said != null) {
      setState(() => _requests = [
            for (final q in _requests)
              if (q.id != r.id)
                q
              else if (done && press == _Press.approve && !r.isEnd)
                q.asApplied()
              else if (!removed)
                q,
          ]);
    }
    await _read();
    if (!mounted || !here()) return;
    setState(() => _busy = null);

    final still =
        _requests.any((q) => q.id == r.id && q.isApplied == r.isApplied);
    final notDone = failed ?? (done || refused ? null : said);
    if (notDone != null && still) {
      setState(() => _problem = (id: r.id, text: notDone));
      return;
    }
    if (failed != null && _loadError != null) return;
    showTopBanner(
      context,
      failed != null
          ? l10n.waitingUnsure
          : shown
              ? said!
              : l10n.waitingNotOnPhone(name),
      duration: kTopBannerMaxDuration,
    );
  }

  static bool _offline(Object error) =>
      classifyAuthError(error) == AuthErrorKind.offline;

  static String _loadMessage(AppLocalizations l10n, Object error) =>
      error is ChangeRequestsOff
          ? l10n.waitingOff
          : error is TimeoutException || _offline(error)
              ? l10n.authErrorOffline
              : l10n.waitingLoadFailed;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = l10n.waitingTitle;
    final error = _loadError;
    return PushedPage(
      title: title,
      body: _loading
          ? PageState(
              title: title,
              child: ListSkeleton(
                label: l10n.commonLoading,
                rowHeight: 160,
                hasLeading: false,
              ),
            )
          : error != null
              ? PageState(
                  title: title,
                  child: AppErrorState(
                    message: _loadMessage(l10n, error),
                    onRetry: _load,
                  ),
                )
              : _requests.isEmpty
                  ? PageState(
                      title: title,
                      child: EmptyState(
                        icon: Icons.check_circle_outline,
                        title: l10n.waitingEmptyTitle,
                        body: l10n.waitingEmptyBody,
                      ),
                    )
                  : _list(l10n),
    );
  }

  Widget _list(AppLocalizations l10n) {
    final waiting = [for (final r in _requests) if (r.isWaiting) r];
    final applied = [for (final r in _requests) if (r.isApplied) r];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpace.lg),
        children: [
          PageHeader(
            title: l10n.waitingTitle,
            subtitle: l10n.waitingIntro,
            padding: const EdgeInsets.only(bottom: AppSpace.md),
          ),
          if (waiting.isNotEmpty) ...[
            SectionHeader(label: l10n.waitingAskedHeading),
            for (final r in waiting) _card(l10n, r),
          ],
          if (applied.isNotEmpty) ...[
            SectionHeader(label: l10n.waitingDoneHeading),
            for (final r in applied) _card(l10n, r),
          ],
        ],
      ),
    );
  }

  static String _ask(AppLocalizations l10n, ChangeRequest r) {
    final app = r.appName;
    if (r.isEnd) {
      return app == null ? l10n.waitingAsksEndRemoved : l10n.waitingAsksEnd(app);
    }
    if (r.isApplied) {
      return r.isDelete
          ? (app == null ? l10n.waitingDeletedByRemoved : l10n.waitingDeletedBy(app))
          : (app == null ? l10n.waitingChangedByRemoved : l10n.waitingChangedBy(app));
    }
    return r.isDelete
        ? (app == null ? l10n.waitingAsksDeleteRemoved : l10n.waitingAsksDelete(app))
        : (app == null ? l10n.waitingAsksEditRemoved : l10n.waitingAsksEdit(app));
  }

  Widget _card(AppLocalizations l10n, ChangeRequest r) {
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final quiet = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final kind = changeRequestKind(l10n, r);
    final date = changeRequestDate(r);
    final expires = r.expiresAt;
    final problem = _problem;
    final answeredIn = changeRequestAnsweredIn(l10n, r);
    return Padding(
      key: ValueKey('waiting-${r.id}'),
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: ListCard(
        margin: EdgeInsets.zero,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(changeRequestName(l10n, r),
                      style: theme.textTheme.titleMedium),
                  Text(
                    date == null
                        ? kind
                        : l10n.waitingKindDate(kind, formatDateMed(date, tag)),
                    style: quiet,
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Text(_ask(l10n, r), style: theme.textTheme.bodyLarge),
                  if (answeredIn != null) Text(answeredIn, style: quiet),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            ...r.isEnd
                ? _planEnd(l10n, tag, r, quiet)
                : r.isDelete
                    ? _facts(l10n, tag, r, quiet)
                    : _changes(l10n, tag, r, quiet),
            if (expires != null)
              Text(
                r.isApplied
                    ? l10n.waitingUndoUntil(formatDateTime(expires, tag))
                    : l10n.waitingAnswerBy(formatDateTime(expires, tag)),
                style: quiet,
              ),
            if (problem != null && problem.id == r.id)
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.sm),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    problem.text,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.error),
                  ),
                ),
              ),
            const SizedBox(height: AppSpace.sm),
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.xs,
              children: [
                if (r.isApplied)
                  _button(l10n, r, _Press.undo, l10n.waitingUndo)
                else ...[
                  _button(l10n, r, _Press.refuse, l10n.waitingRefuse),
                  if (canApproveChangeRequest(r))
                    _button(l10n, r, _Press.approve, l10n.waitingApprove),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _changes(AppLocalizations l10n, String tag, ChangeRequest r,
      TextStyle? quiet) {
    final change = changeText(l10n, tag, r);
    final from = r.isApplied ? l10n.waitingBefore : l10n.waitingNow;
    final to = r.isApplied ? l10n.waitingNow : l10n.waitingNew;
    return [
      for (final line in change.lines)
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.sm),
          child: MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(line.label,
                    style: Theme.of(context).textTheme.titleSmall),
                Text(from, style: quiet),
                for (final v in _side(line.before, l10n.waitingNone)) Text(v),
                Text(to, style: quiet),
                for (final v in _side(line.after, l10n.waitingRemoved)) Text(v),
              ],
            ),
          ),
        ),
      if (change.partial) _note(l10n.waitingPartial, quiet),
    ];
  }

  static List<String> _side(List<String> lines, String none) =>
      lines.isEmpty ? [none] : lines;

  List<Widget> _facts(AppLocalizations l10n, String tag, ChangeRequest r,
      TextStyle? quiet) {
    final held = deleteFacts(l10n, tag, r);
    return [
      for (final fact in held.facts)
        Text(l10n.commonLabelValue(fact.label, fact.value)),
      if (held.partial) _note(l10n.waitingPartial, quiet),
      if (!r.isApplied) _note(l10n.waitingTrashNote, quiet),
    ];
  }

  /// Which plan by its days, how it would end, and that nothing undoes it.
  List<Widget> _planEnd(AppLocalizations l10n, String tag, ChangeRequest r,
      TextStyle? quiet) {
    final plan = planEndText(r);
    final start = plan.start;
    final end = plan.end;
    return [
      if (start != null && end != null)
        _note(
          l10n.waitingPlanDates(
              formatDateMed(start, tag), formatDateMed(end, tag)),
          quiet,
        ),
      _note(
        switch (plan.ending) {
          'completed' => l10n.waitingPlanEndCompleted,
          'abandoned' => l10n.waitingPlanEndAbandoned,
          _ => l10n.waitingPartial,
        },
        quiet,
      ),
      _note(l10n.waitingPlanEndNoUndo, Theme.of(context).textTheme.titleSmall),
    ];
  }

  Widget _note(String text, TextStyle? style) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: Text(text, style: style),
      );

  Widget _button(
      AppLocalizations l10n, ChangeRequest r, _Press press, String label) {
    final sending = _busy == (id: r.id, press: press);
    final key = ValueKey('waiting-${press.name}-${r.id}');
    final onPressed = _busy == null ? () => _press(r, press) : null;
    final child = Text(
      sending ? l10n.waitingSending : label,
      semanticsLabel: sending
          ? l10n.waitingSending
          : l10n.commonLabelValue(label, changeRequestName(l10n, r)),
    );
    const target = Size(48, 48);
    return press == _Press.approve
        ? FilledButton(
            key: key,
            style: FilledButton.styleFrom(minimumSize: target),
            onPressed: onPressed,
            child: child,
          )
        : OutlinedButton(
            key: key,
            style: OutlinedButton.styleFrom(minimumSize: target),
            onPressed: onPressed,
            child: child,
          );
  }
}
