import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' show MetadataKeys;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppBarAction,
        AppSemanticColors,
        DetailHero,
        DetailMeta,
        DetailPage,
        EmptyState;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, ListCard, StatusPill, StatusPillSize;

import '../backend_timeout.dart';
import '../fab_clearance.dart';
import '../gym_prs.dart';
import '../gym_routine_edit_gate.dart';
import '../gym_session_draft.dart';
import '../exercise_demonstration.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/number_format.dart';
import '../l10n/locale_support.dart';
import '../local_gym_store.dart';
import '../local_routine_store.dart';
import '../offline_sync_store.dart' show AccountMark;
import '../preferences.dart';
import '../routine_edit_conflict.dart';
import '../routine_history.dart';
import '../social_service.dart';
import '../widgets/error_state.dart';
import '../widgets/pending_sync_banner.dart';
import '../widgets/routine_builder_sheet.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import 'gym_detail_screen.dart';
import 'gym_screen.dart' show gymExerciseSuggestions;
import 'gym_session_screen.dart';
import '../screen_names.dart';
import '../widgets/delete_item_dialog.dart';
import '../deleted_items.dart';

/// Detail view for a single routine — mirrors web `/gym/routines/[id]`.
/// Planned targets per exercise; ONE primary action, `Start session`, which
/// opens the guided [GymSessionScreen] runner, plus Delete behind a confirm
/// dialog. Reads from [LocalRoutineStore] (offline-first).
///
/// The P1 prefill-only path (seed the gym composer from the routine's targets
/// and let the athlete edit them as a flat log) used to sit beside it as a
/// second extended FAB labelled `Start routine`. Web retired that modal when
/// the runner shipped and left one Start; mobile kept both, which put two
/// unexplained primary actions on one screen with nothing saying which one a
/// routine is for. Resolved web's way — the runner supersedes the prefill, and
/// its leave-with-draft path covers logging a routine without being guided.
class RoutineDetailScreen extends StatefulWidget {
  final ApiClient? api;
  final LocalRoutineStore store;
  final LocalGymStore gymStore;
  final String routineId;

  /// Optional. When supplied (and the viewer authors this personal routine
  /// with at least one admin club), the detail grows a publish-as-template
  /// control mirroring web `/gym/routines/[id]`'s publish-row. Omitting it
  /// just hides the control — older callers don't need to wire it.
  final SocialService? social;

  /// Test seam — overrides the Supabase auth uid the publish gate compares
  /// against the routine's author_id (mirrors plan_detail_screen).
  final String? viewerIdOverride;

  const RoutineDetailScreen({
    super.key,
    required this.api,
    required this.store,
    required this.gymStore,
    required this.routineId,
    this.social,
    this.viewerIdOverride,
  });

  @override
  State<RoutineDetailScreen> createState() => _RoutineDetailScreenState();
}

class _RoutineDetailScreenState extends State<RoutineDetailScreen> {
  static const int _recentSessionLimit = 5;

  final _startFlight = SingleFlight();
  bool _isOnline = true;
  bool _isAuthor = false;
  bool _isOwner = false;
  /// The author, or a routine built on this phone that has none yet.
  bool _isMine = false;
  bool _resolving = false;
  bool _askingForDraft = false;
  List<ClubView> _adminClubs = const [];
  bool _clubsFailed = false;
  String _publishingTo = '';
  bool _publishBusy = false;
  bool _publicBusy = false;
  RoutineHistory? _history;
  bool _historyError = false;

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChange);
    gymRoutineEditGate.addListener(_onStoreChange);
    unawaited(gymRoutineEditGate.ask(widget.api));
    unawaited(recentlyDeletedSwitch.ask(widget.api));
    _computeOwner();
    _loadAdminClubs();
    _loadHistory();
  }

  /// [_isAuthor] is whoever wrote the routine, club-owned or not — the gate
  /// the history panel wears, mirroring web's `isOwner` on `/gym/routines/[id]`.
  /// [_isOwner] narrows that to a PERSONAL routine, which is what the public
  /// publish/unpublish toggle needs. Independent of [_loadAdminClubs] (which
  /// additionally needs a SocialService for the club publish-row).
  void _computeOwner() {
    final r = widget.store.byId(widget.routineId);
    if (r == null) return;
    _isMine = r.row['author_id'] == null;
    String? uid = widget.viewerIdOverride;
    if (uid == null) {
      try {
        uid = Supabase.instance.client.auth.currentUser?.id;
      } catch (_) {
        // Supabase not initialised (e.g. a widget test without the override).
        return;
      }
    }
    if (uid == null || r.row['author_id'] != uid) return;
    _isAuthor = true;
    _isMine = true;
    _isOwner = r.clubId == null;
  }

  /// The routine's own past sessions, read from the server rather than the
  /// local gym store: that store holds only the most recent page of workouts,
  /// so a routine last run months ago would read as never run at all.
  Future<void> _loadHistory() async {
    final api = widget.api;
    if (api == null || !_isAuthor) return;
    setState(() {
      _history = null;
      _historyError = false;
    });
    try {
      final agg = await api.fetchGymRoutineHistory(
        widget.routineId,
        recentLimit: _recentSessionLimit,
      );
      if (!mounted) return;
      final recent = agg['recent_sessions'];
      setState(() {
        _history = routineHistoryFromAggregate(
          RoutineHistoryAggregate(
            sessionCount: (agg['session_count'] as num?)?.toInt() ?? 0,
            lastPerformedAt: agg['last_performed_at'] as String?,
            gradedCount: (agg['graded_count'] as num?)?.toInt() ?? 0,
            completedCount: (agg['completed_count'] as num?)?.toInt() ?? 0,
            recentRows: [
              if (recent is List)
                for (final row in recent.whereType<Map>())
                  RoutineSessionRow(
                    id: row['id'] as String? ?? '',
                    startedAt: row['started_at'] as String? ?? '',
                    title: row['title'] as String?,
                    metadata: row['metadata'],
                  ),
            ],
          ),
          DateTime.now().millisecondsSinceEpoch,
        );
      });
    } catch (e) {
      if (!mounted) return;
      debugPrint('routine history load failed: $e');
      setState(() {
        _history = null;
        _historyError = true;
      });
    }
  }

  void _openSession(String workoutId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.gymWorkout.settings,
        builder: (_) => GymDetailScreen(
          api: widget.api,
          store: widget.gymStore,
          workoutId: workoutId,
        ),
      ),
    );
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChange);
    gymRoutineEditGate.removeListener(_onStoreChange);
    super.dispose();
  }

  void _onStoreChange() {
    if (mounted) setState(() {});
  }

  /// Mirrors web's publish gate: only the author of a personal (non-club)
  /// routine with at least one admin club sees the publish control, so fetch
  /// the viewer's admin clubs up front. A failure is said in the control's
  /// place, never blocks the screen.
  Future<void> _loadAdminClubs() async {
    final social = widget.social;
    final r = widget.store.byId(widget.routineId);
    if (social == null || r == null || r.clubId != null) return;
    final uid = widget.viewerIdOverride ??
        Supabase.instance.client.auth.currentUser?.id;
    if (uid == null || r.row['author_id'] != uid) return;
    if (_clubsFailed) setState(() => _clubsFailed = false);
    try {
      final clubs = await social.fetchMyClubs().timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() {
        _adminClubs = clubs.where((c) => c.isAdmin).toList();
      });
    } catch (e) {
      debugPrint('routine clubs load failed: $e');
      if (mounted) setState(() => _clubsFailed = true);
    }
  }

  Future<void> _publishToClub(StoredRoutine r) async {
    final social = widget.social;
    if (social == null || _publishingTo.isEmpty || _publishBusy) return;
    final api = widget.api;
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    setState(() => _publishBusy = true);
    try {
      await api.publishGymRoutineAsTemplate(
        routineId: r.id,
        clubId: _publishingTo,
      );
      if (!mounted) return;
      setState(() => _publishingTo = '');
      showTopBanner(context, l10n.gymRoutinePublishSuccess);
    } catch (_) {
      if (!mounted) return;
      showTopBanner(context, l10n.gymRoutinePublishFailed);
    } finally {
      if (mounted) setState(() => _publishBusy = false);
    }
  }

  Future<void> _togglePublic(StoredRoutine r) async {
    final api = widget.api;
    if (api == null || _publicBusy) return;
    final l10n = AppLocalizations.of(context);
    final next = !r.isPublicTemplate;
    setState(() => _publicBusy = true);
    try {
      await api.setGymRoutinePublic(routineId: r.id, isPublic: next);
      await widget.store.setPublicLocal(r.id, next);
      if (!mounted) return;
      showTopBanner(
        context,
        next
            ? l10n.gymRoutinePublishPublicSuccess
            : l10n.gymRoutineUnpublishPublicSuccess,
      );
    } catch (_) {
      if (!mounted) return;
      showTopBanner(context, l10n.gymRoutinePublishPublicFailed);
    } finally {
      if (mounted) setState(() => _publicBusy = false);
    }
  }

  /// Pushes the local change and answers whether row [id] reached the
  /// server, waiting only briefly (issue #1374 FS-15).
  Future<bool> _maybeSync(String id) async {
    final api = widget.api;
    if (api == null) return true;
    if (!_isOnline) return false;
    final synced = await widget.store.syncRowBriefly(api, id);
    if (mounted && widget.store.hasPending) setState(() {});
    return synced;
  }

  Future<void> _edit(StoredRoutine r) async {
    final mark = widget.gymStore.accountMark();
    final l10n = AppLocalizations.of(context);
    final drafts = [
      for (final w in widget.gymStore.workouts)
        if (w.row['metadata'] case final Map meta
            when hasGymSessionDraft(meta) &&
                meta[MetadataKeys.routineId] == r.id)
          w,
    ];
    final saved = await showRoutineBuilderSheet(
      context: context,
      store: widget.store,
      suggestions: gymExerciseSuggestions(widget.gymStore.workouts),
      existing: r,
      unfinishedSets: [
        for (final w in drafts) gymDraftLoggedCount(w.row['metadata']),
      ].fold(0, (a, b) => a + b),
      onSaveUnfinished: drafts.isEmpty ? null : () => _keepDrafts(drafts, mark),
    );
    if (saved == null) return;
    final synced = await _maybeSync(r.id);
    if (!mounted || widget.store.byId(r.id)?.conflict != null) return;
    showTopBanner(
        context, synced ? l10n.gymRoutineCreated : l10n.commonSavedOnPhone);
  }

  Future<bool> _keepDrafts(
      List<StoredGymWorkout> drafts, AccountMark mark) async {
    final l10n = AppLocalizations.of(context);
    final api = widget.api;
    try {
      for (final draft in drafts) {
        await saveGymDraftAsIs(widget.gymStore, draft, mark);
      }
      if (api != null) unawaited(widget.gymStore.syncWithServer(api));
      if (mounted) showTopBanner(context, l10n.gymSessionSaved);
      return true;
    } catch (e) {
      debugPrint('routine_detail_screen: draft save-as-is failed: $e');
      if (mounted) showTopBanner(context, l10n.gymSessionSaveFailed);
      return false;
    }
  }

  /// Runs the runner's answer to a refused edit; [failed] is said when it
  /// throws, with the edit still here.
  Future<void> _resolve(Future<void> Function() answer, String failed) async {
    if (_resolving) return;
    setState(() => _resolving = true);
    try {
      await answer();
    } catch (e) {
      debugPrint('routine_detail_screen: resolving the edit failed: $e');
      if (mounted) showTopBanner(context, failed);
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  Future<void> _keepMine(StoredRoutine r) async {
    final l10n = AppLocalizations.of(context);
    await widget.store.keepMine(r.id);
    final synced = await _maybeSync(r.id);
    if (!mounted || widget.store.byId(r.id)?.conflict != null) return;
    showTopBanner(
        context, synced ? l10n.gymRoutineCreated : l10n.commonSavedOnPhone);
  }

  Future<void> _loadNewer(StoredRoutine r) async {
    final api = widget.api;
    if (api == null) throw StateError('no server to read');
    await widget.store.loadNewer(api, r.id).timeout(kBackendLoadTimeout);
  }

  Future<void> _saveAsNew(StoredRoutine r) async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final created = await widget.store.saveAsNew(r.id);
    if (created == null) return;
    final synced = await _maybeSync(created.id);
    if (!mounted) return;
    showTopBanner(
        context, synced ? l10n.gymRoutineCreated : l10n.commonSavedOnPhone);
    // single-flight: _resolving is set before the write and drops a second tap.
    unawaited(navigator.pushReplacement(MaterialPageRoute<void>(
      settings: ScreenName.routineDetail.settings,
      builder: (_) => RoutineDetailScreen(
        api: widget.api,
        store: widget.store,
        gymStore: widget.gymStore,
        routineId: created.id,
        social: widget.social,
        viewerIdOverride: widget.viewerIdOverride,
      ),
    )));
  }

  Future<void> _delete(StoredRoutine r) async {
    final mark = widget.store.accountMark();
    final l10n = AppLocalizations.of(context);
    final choice = await confirmDeleteItem(
      context,
      api: widget.api,
      store: widget.store,
      id: r.id,
      title: l10n.gymRoutineDeleteConfirmTitle,
      permanentBody: l10n.gymRoutineDeleteConfirmBody,
      unsureBody: l10n.gymRoutineDeleteUnsureBody,
      confirmLabel: l10n.gymRoutineDelete,
    );
    if (choice == null || !mounted) return;
    if (!mark.stands) {
      showTopBanner(context, l10n.deleteAfterSignOut);
      if (widget.store.byId(r.id) == null) Navigator.pop(context);
      return;
    }
    final forGood = choice == DeleteChoice.forGood;
    await widget.store.deleteLocal(r.id, promise: choice.promise);
    final synced = await _maybeSync(r.id);
    if (!mounted) return;
    // Not deleted: the store put it back and has said so itself
    // (LocalRoutineStore.onDeleteRefused, OfflineSyncStore.onDeleteNotKept).
    if (widget.store.byId(r.id) != null) return;
    // Signed out while it was sent: whether it went is not known.
    if (!mark.stands) return Navigator.pop(context);
    final title = r.title.trim();
    final name = title.isEmpty ? l10n.recentlyDeletedKindRoutine : title;
    if (!synced) {
      showTopBanner(context, l10n.commonDeletedOnPhone);
    } else if (forGood) {
      showTopBanner(context, l10n.recentlyDeletedDeletedForGood(name));
    } else if (widget.store.wentToTrash(r.id)) {
      showTopBanner(context, l10n.recentlyDeletedMoved(name),
          duration: kTopBannerMaxDuration);
    } else {
      showTopBanner(context, l10n.gymRoutineDeleted);
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final r = widget.store.byId(widget.routineId);
    final title = r?.title.trim();

    return DetailPage(
      title: title == null || title.isEmpty ? l10n.gymRoutineTitle : title,
      moreTooltip: l10n.commonMore,
      actions: [
        // A refused edit is answered on the page before another is made.
        if (r != null &&
            _isMine &&
            r.conflict == null &&
            gymRoutineEditGate.value)
          AppBarAction(
            icon: const Icon(Icons.edit_outlined),
            label: l10n.gymRoutineEdit,
            onPressed: () => _edit(r),
          ),
        if (r != null && _isMine)
          AppBarAction(
            icon: const Icon(Icons.delete_outline),
            label: l10n.gymRoutineDelete,
            destructive: true,
            onPressed: () => _delete(r),
          ),
      ],
      body: Column(
        children: [
          PendingSyncBanner(
            api: widget.api,
            isOnline: _isOnline,
            stores: [widget.store],
          ),
          Expanded(
            child: r == null
                ? EmptyState(
                    icon: Icons.list_alt,
                    title: l10n.gymRoutineNotFound,
                  )
                : _body(r, theme, l10n),
          ),
        ],
      ),
      floatingActionButtonLocation: pageFabLocation(context),
      floatingActionButton: r == null
          ? null
          : FloatingActionButton.extended(
              heroTag: 'routine_start_session',
              onPressed: () => _startFlight.openOnce(() => _startSession(r)),
              icon: _askingForDraft
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.play_arrow),
              label: Text(l10n.gymSessionStart),
            ),
    );
  }

  /// An unfinished session of this routine is carried on, never started over:
  /// a second draft would hide the first (decisions § 3377). Mirrors web's
  /// `/gym/session/[routineId]`.
  Future<void> _startSession(StoredRoutine shown) async {
    final mark = widget.gymStore.accountMark();
    await _askForUnfinished(shown);
    // The page stays usable during the wait: whoever has opened another one
    // since is not pulled out of it, and an edit saved meanwhile counts.
    if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
    final r = widget.store.byId(widget.routineId);
    if (r == null) return;
    final offer = _unfinishedSession(r);
    if (offer != null && offer.block != null) {
      if (await _confirmKeepOutdated(offer.draft) && mounted) {
        await _keepDrafts([offer.draft], mark);
      }
      return;
    }
    final saved = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        settings: ScreenName.gymSession.settings,
        builder: (_) => GymSessionScreen(
          api: widget.api,
          routine: offer?.routine ?? r,
          gymStore: widget.gymStore,
          resumeDraft: offer?.draft,
        ),
      ),
    );
    if (saved != null && mounted) Navigator.pop(context);
  }

  Future<void> _askForUnfinished(StoredRoutine r) async {
    setState(() => _askingForDraft = true);
    await askForOpenGymDraft(
      widget.api,
      widget.gymStore,
      routineId: r.id,
      offer: () => _unfinishedSession(r),
    );
    if (mounted) setState(() => _askingForDraft = false);
  }

  // L4 auxiliary read: a malformed draft must not leave Start doing nothing.
  GymDraftOffer? _unfinishedSession(StoredRoutine r) {
    try {
      return gymDraftOffer(
        widget.gymStore.workouts,
        routineById: (_) => r,
        routineId: r.id,
      );
    } catch (e) {
      debugPrint('routine_detail_screen: draft scan failed: $e');
      return null;
    }
  }

  Future<bool> _confirmKeepOutdated(StoredGymWorkout draft) async {
    final l10n = AppLocalizations.of(context);
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(l10n.gymDraftRoutineChangedTitle),
            content: Text(
              '${l10n.gymDraftSetCount(gymDraftLoggedCount(draft.row['metadata']))}\n'
              '${l10n.gymDraftRoutineChangedBody}',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.commonCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.gymDraftSave),
              ),
            ],
          ),
        ) ??
        false;
  }

  Widget _body(StoredRoutine r, ThemeData theme, AppLocalizations l10n) {
    final notes = r.notes?.trim();
    return ListView(
      padding: EdgeInsets.fromLTRB(
          16, 16, 16, fabScrollClearance(context)),
      children: [
        if (r.conflict case final conflict?) ...[
          _conflictCard(r, conflict, theme, l10n),
          const SizedBox(height: 16),
        ],
        DetailHero(
          title: r.title.trim().isEmpty ? l10n.gymRoutineTitle : r.title.trim(),
          padding: EdgeInsets.zero,
          meta: [
            DetailMeta(
              icon: Icons.fitness_center,
              text: l10n.gymRoutineExerciseCount(r.exerciseCount),
            ),
          ],
          description: notes != null && notes.isNotEmpty
              ? Text(notes, style: theme.textTheme.bodyMedium)
              : null,
        ),
        if (r.clubId != null) ...[
          const SizedBox(height: 12),
          _clubTemplateBadge(theme, l10n),
        ] else if (_adminClubs.isNotEmpty) ...[
          const SizedBox(height: 12),
          _publishRow(r, theme, l10n),
        ] else if (_clubsFailed) ...[
          const SizedBox(height: 12),
          AppErrorState.inline(
            key: const Key('routine-clubs-error'),
            message: l10n.routeDetailClubsLoadFailed,
            onRetry: _loadAdminClubs,
          ),
        ],
        if (_isOwner && r.clubId == null) ...[
          const SizedBox(height: 12),
          _publicRow(r, theme, l10n),
        ],
        const SizedBox(height: 16),
        if (_historyError)
          _historyErrorCard(theme, l10n)
        else if (_history case final h? when h.sessionCount > 0)
          _historyCard(h, theme, l10n),
        for (final ex in r.exercises) _exerciseCard(ex, theme, l10n),
      ],
    );
  }

  Widget _conflictCard(StoredRoutine r, RoutineEditConflict conflict,
          ThemeData theme, AppLocalizations l10n) =>
      ListCard(
        margin: EdgeInsets.zero,
        dense: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(routineConflictTitle(l10n, conflict),
                style: theme.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(
              conflict.isGone
                  ? l10n.gymRoutineEditorGoneBody
                  : l10n.gymRoutineEditorChangedBody,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (conflict.isGone)
                  FilledButton(
                    onPressed: _resolving
                        ? null
                        : () => _resolve(
                            () => _saveAsNew(r), l10n.gymRoutineSaveFailed),
                    child: Text(l10n.gymRoutineEditorSaveAsNew),
                  )
                else ...[
                  FilledButton(
                    onPressed: _resolving
                        ? null
                        : () => _resolve(
                            () => _keepMine(r), l10n.gymRoutineSaveFailed),
                    child: Text(l10n.gymRoutineEditorKeepMine),
                  ),
                  OutlinedButton(
                    onPressed: _resolving
                        ? null
                        : () => _resolve(() => _loadNewer(r),
                            l10n.gymRoutineEditorLoadNewerFailed),
                    child: Text(l10n.gymRoutineEditorLoadNewer),
                  ),
                ],
              ],
            ),
          ],
        ),
      );

  Widget _historyErrorCard(ThemeData theme, AppLocalizations l10n) => ListCard(
        margin: const EdgeInsets.only(bottom: AppSpace.smPlus),
        dense: true,
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.gymRoutineHistoryLoadError,
                  style: theme.textTheme.bodyMedium),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _loadHistory,
                  child: Text(l10n.errorStateRetry),
                ),
              ),
            ],
          ),
      );

  Widget _historyCard(
      RoutineHistory h, ThemeData theme, AppLocalizations l10n) {
    final tag = localeToTag(Localizations.localeOf(context));
    final lastDone = l10n.gymRoutineHistoryLastDone(h.daysSinceLast ?? 0);
    return ListCard(
      margin: const EdgeInsets.only(bottom: AppSpace.smPlus),
      dense: true,
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title and count share a line while they fit; the count drops
            // under the title in a long translation at large text.
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Text(l10n.gymRoutineHistoryTitle,
                    style: theme.textTheme.titleSmall),
                Text(
                  l10n.gymRecordsSessions(h.sessionCount),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              h.gradedCount > 0
                  ? '$lastDone  ·  ${l10n.gymRoutineHistoryCompletedRate(h.completedCount, h.gradedCount)}'
                  : lastDone,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.gymRoutineHistoryRecent,
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            for (final s in h.recentSessions)
              InkWell(
                onTap: () => _openSession(s.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              formatDateMed(DateTime.parse(s.startedAt), tag),
                              style: theme.textTheme.bodyMedium,
                            ),
                            Text(
                              (s.title ?? '').trim().isEmpty
                                  ? l10n.gymUntitled
                                  : s.title!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(child: _verdictChip(s.verdict, theme, l10n)),
                    ],
                  ),
                ),
              ),
          ],
        ),
    );
  }

  Widget _verdictChip(
      RoutineSessionVerdict v, ThemeData theme, AppLocalizations l10n) {
    final (String label, Color fg, Color bg) = switch (v) {
      RoutineSessionVerdict.completed => (
          l10n.gymReviewVerdictCompleted,
          theme.colorScheme.onPrimaryContainer,
          theme.colorScheme.primaryContainer,
        ),
      RoutineSessionVerdict.partial => (
          l10n.gymReviewVerdictPartial,
          theme.colorScheme.onTertiaryContainer,
          theme.colorScheme.tertiaryContainer,
        ),
      RoutineSessionVerdict.abandoned => (
          l10n.gymReviewVerdictAbandoned,
          theme.colorScheme.onSurfaceVariant,
          theme.colorScheme.surfaceContainerHighest,
        ),
      RoutineSessionVerdict.ungraded => (
          l10n.gymRoutineHistoryVerdictUngraded,
          theme.colorScheme.onSurfaceVariant,
          Colors.transparent,
        ),
    };
    return StatusPill(
      label: label,
      foreground: fg,
      fill: bg,
      outline: v == RoutineSessionVerdict.ungraded
          ? theme.colorScheme.outlineVariant
          : null,
      size: StatusPillSize.compact,
    );
  }

  Widget _clubTemplateBadge(ThemeData theme, AppLocalizations l10n) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.groups_outlined, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 6),
          Text(
            l10n.gymRoutineClubTemplateBadge,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: AppSemanticColors.ofTheme(theme).primaryText),
          ),
        ],
      );

  Widget _publishRow(
      StoredRoutine r, ThemeData theme, AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.gymRoutinePublishLabel,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                initialValue: _publishingTo.isEmpty ? null : _publishingTo,
                isExpanded: true,
                decoration: const InputDecoration(
                  isDense: true,
                ),
                hint: Text(l10n.gymRoutinePublishPick),
                items: [
                  for (final c in _adminClubs)
                    DropdownMenuItem<String>(
                      value: c.row.id,
                      child: Text(c.row.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: _publishBusy
                    ? null
                    : (v) => setState(() => _publishingTo = v ?? ''),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: (_publishingTo.isEmpty || _publishBusy)
                  ? null
                  : () => _publishToClub(r),
              child: Text(l10n.gymRoutinePublish),
            ),
          ],
        ),
      ],
    );
  }

  Widget _publicRow(StoredRoutine r, ThemeData theme, AppLocalizations l10n) {
    final isPublic = r.isPublicTemplate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.gymRoutinePublishPublicLabel,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 4),
        if (isPublic)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.public, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 6),
              Text(
                l10n.gymRoutinePublicBadge,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: AppSemanticColors.ofTheme(theme).primaryText),
              ),
            ],
          )
        else
          Text(
            l10n.gymRoutinePublishPublicHint,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _publicBusy ? null : () => _togglePublic(r),
          child: Text(isPublic
              ? l10n.gymRoutineUnpublishPublic
              : l10n.gymRoutinePublishPublic),
        ),
      ],
    );
  }

  Widget _exerciseCard(
      StoredRoutineExercise ex, ThemeData theme, AppLocalizations l10n) {
    return ListCard(
      margin: const EdgeInsets.only(bottom: AppSpace.smPlus),
      dense: true,
      child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  namesAnExercise(ex.exerciseName) ? ex.exerciseName : '—',
                  style: theme.textTheme.titleSmall,
                ),
                ExerciseHowToEntry(name: ex.exerciseName),
                if (ex.supersetGroup != null)
                  _chip(
                    Icons.repeat,
                    l10n.gymRoutineSupersetBadge(ex.supersetGroup!),
                    theme.colorScheme.onPrimaryContainer,
                    theme.colorScheme.primaryContainer,
                    theme,
                  ),
                if (ex.progression != 'none')
                  _chip(
                    Icons.trending_up,
                    _schemeLabel(ex.progression, l10n),
                    theme.colorScheme.onSurfaceVariant,
                    theme.colorScheme.surfaceContainerHighest,
                    theme,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.gymRoutineSetType,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                Expanded(
                  child: Text(
                    l10n.gymRoutineTargetReps,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                Expanded(
                  child: Text(
                    l10n.gymRoutineRestLabel,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            for (final s in ex.sets)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(_setTypeLabel(s.setType, l10n),
                          style: theme.textTheme.bodyMedium),
                    ),
                    Expanded(
                      child: Text(_targetLabel(ex.modality, s, l10n),
                          style: theme.textTheme.bodyMedium),
                    ),
                    Expanded(
                      child: Text(
                        s.restS == null
                            ? '—'
                            : l10n.gymDurationValue('${s.restS}'),
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
    );
  }

  Widget _chip(IconData icon, String label, Color fg, Color bg,
          ThemeData theme) =>
      StatusPill(
        icon: icon,
        label: label,
        foreground: fg,
        fill: bg,
        size: StatusPillSize.compact,
      );

  String _repLabel(StoredRoutineSet s) {
    final lo = s.targetRepsMin;
    if (lo == null) return '—';
    final hi = s.targetRepsMax;
    if (hi != null && hi != lo) return '$lo–$hi';
    return '$lo';
  }

  String _targetLabel(
      String modality, StoredRoutineSet s, AppLocalizations l10n) {
    if (modality == 'time') {
      return s.targetDurationS == null
          ? '—'
          : l10n.gymDurationValue('${s.targetDurationS}');
    }
    if (modality == 'distance') {
      return s.targetDistanceM == null ? '—' : '${s.targetDistanceM} m';
    }
    final reps = _repLabel(s);
    if (modality == 'bodyweight_reps') return reps;
    final percent = s.targetPercent1rm;
    final weight = s.targetWeightKg != null
        ? WeightFormat.format(s.targetWeightKg!, activeWeightUnit)
        : percent != null
            ? l10n.gymPercentOfMax(formatTrimmed(percent, activeLocaleTag))
            : '—';
    return '$reps × $weight';
  }

  String _setTypeLabel(String s, AppLocalizations l10n) {
    switch (s) {
      case 'warmup':
        return l10n.gymRoutineSetTypeWarmup;
      case 'working':
        return l10n.gymRoutineSetTypeWorking;
      case 'dropset':
        return l10n.gymRoutineSetTypeDropset;
      case 'amrap':
        return l10n.gymRoutineSetTypeAmrap;
      case 'failure':
        return l10n.gymRoutineSetTypeFailure;
      case 'backoff':
        return l10n.gymRoutineSetTypeBackoff;
    }
    return s;
  }

  String _schemeLabel(String s, AppLocalizations l10n) {
    switch (s) {
      case 'linear':
        return l10n.gymRoutineProgressionLinear;
      case 'double_progression':
        return l10n.gymRoutineProgressionDoubleProgression;
      case 'five_by_five':
        return l10n.gymRoutineProgressionFiveByFive;
      case 'percent_cycle':
        return l10n.gymRoutineProgressionPercentCycle;
      case 'rpe_autoreg':
        return l10n.gymRoutineProgressionRpeAutoreg;
    }
    return l10n.gymRoutineProgressionNone;
  }
}
