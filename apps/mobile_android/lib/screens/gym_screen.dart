import 'dart:async' show unawaited;

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../adaptive_width.dart';
import '../backend_timeout.dart';
import '../exercise_records.dart';
import '../fab_clearance.dart';
import '../gym_prs.dart';
import '../gym_session_draft.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../local_gym_store.dart';
import '../local_routine_store.dart';
import '../offline_sync_store.dart' show parseServerTimestamp;
import '../preferences.dart';
import '../social_service.dart';
import '../widgets/error_state.dart';
import '../widgets/gym_compose_sheet.dart';
import '../widgets/pending_sync_banner.dart';
import '../widgets/single_flight.dart';
import '../widgets/tab_view_bar.dart';
import '../widgets/top_banner.dart';
import 'gym_detail_screen.dart';
import 'gym_records_screen.dart';
import 'gym_session_screen.dart';
import 'routine_library_screen.dart';
import 'sessions_screen.dart';
import '../screen_names.dart';
import '../widgets/delete_item_dialog.dart';

/// Total working volume (Σ reps·weight, rounded) for a stored workout — the
/// list-row stat. Sets missing reps or weight contribute nothing.
int gymWorkoutVolume(StoredGymWorkout w) {
  var v = 0.0;
  for (final s in w.sets) {
    final reps = s['reps'] as num?;
    final weight = s['weight_kg'] as num?;
    if (reps != null && weight != null) v += reps * weight;
  }
  return v.round();
}

/// Distinct exercises in a stored workout, bucketed by the canonical grouping
/// key — the same one the PR engine and the server-stamped `exercise_key` use.
int gymExerciseCount(StoredGymWorkout w) => distinctExerciseCount(
      [for (final s in w.sets) (s['exercise_name'] as String?) ?? ''],
    );

List<GymSetLike> _setsToLikes(StoredGymWorkout w) => [
      for (final s in w.sets)
        GymSetLike(
          exerciseName: (s['exercise_name'] as String?) ?? '',
          reps: s['reps'] as num?,
          weightKg: s['weight_kg'] as num?,
        ),
    ];

/// Flatten every stored workout's sets into the dated set list the records
/// + progression surfaces consume (web's `GymSetWithDate`). Each
/// set inherits its workout's id + started_at so the roll-up can group by
/// session and date.
List<DatedGymSet> gymSetHistory(List<StoredGymWorkout> workouts) {
  final out = <DatedGymSet>[];
  for (final w in workouts) {
    final startedAt = w.row['started_at'] as String? ?? '';
    for (final s in w.sets) {
      out.add(DatedGymSet(
        workoutId: w.id,
        startedAt: startedAt,
        exerciseName: (s['exercise_name'] as String?) ?? '',
        reps: s['reps'] as num?,
        weightKg: s['weight_kg'] as num?,
      ));
    }
  }
  return out;
}

/// [gymSetHistory] of everything the store holds and the older sets read beside
/// it: what an all-time record, or an exercise's progression, is judged on.
List<DatedGymSet> gymFullSetHistory(LocalGymStore store) =>
    [...gymSetHistory(store.workouts), ...store.olderSets];

/// Which workouts set at least one PR. Walk oldest→newest with one running PR
/// tracker so each workout is judged against everything logged before it in a
/// single O(total sets) pass — mirrors web `/gym`'s `prWorkoutIds`. [older]
/// joins the walk at its own dates; its workouts are in no list to be badged.
Set<String> gymPrWorkoutIds(List<StoredGymWorkout> workouts,
    {List<DatedGymSet> older = const []}) {
  final ids = <String>{};
  // A workout whose started_at is missing or unparseable sorts last: comparing
  // it equal to every dated workout would make the comparator non-transitive,
  // so it could land anywhere and be judged "prior" to a dated one.
  final olderByWorkout = <String, List<DatedGymSet>>{};
  for (final s in older) {
    (olderByWorkout[s.workoutId] ??= []).add(s);
  }
  final ordered = [
    for (final w in workouts)
      (id: w.id, at: w.startedAt, sets: _setsToLikes(w)),
    for (final e in olderByWorkout.entries)
      (
        id: e.key,
        at: parseServerTimestamp(e.value.first.startedAt),
        sets: e.value,
      ),
  ]..sort((a, b) {
      final at = a.at;
      final bt = b.at;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return at.compareTo(bt);
    });
  final tracker = RunningPrTracker();
  for (final w in ordered) {
    if (tracker.judge(w.sets).isNotEmpty) ids.add(w.id);
  }
  return ids;
}

/// Distinct exercise names across all workouts, most-used first — the
/// composer's autocomplete source (history, not a database). The original
/// spelling of the first occurrence is kept for display.
List<String> gymExerciseSuggestions(List<StoredGymWorkout> workouts) {
  final counts = <String, int>{};
  final display = <String, String>{};
  for (final w in workouts) {
    for (final s in w.sets) {
      final raw = ((s['exercise_name'] as String?) ?? '').trim();
      final key = normaliseExerciseName(raw);
      if (key.isEmpty) continue;
      counts[key] = (counts[key] ?? 0) + 1;
      display.putIfAbsent(key, () => raw);
    }
  }
  final keys = counts.keys.toList()
    ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
  return [for (final k in keys) display[k]!];
}

/// The Gym tab's views, in chip and stack order.
enum GymShow { log, routines, sessions, records }

/// Loads the exercise catalogue into [into], which an open workout form
/// listens to. Best-effort (L4): a failure keeps whatever was last known, since
/// a stale entry still binds its id correctly, and marks it unavailable so the
/// form does not read an empty list as a complete one.
Future<void> refreshGymCatalogue(
    ApiClient api, ValueNotifier<GymCatalogueState> into) async {
  try {
    final cat = await api.fetchExerciseCatalogue().timeout(kBackendLoadTimeout);
    into.value = (
      entries: [
        for (final e in cat)
          (
            name: e.name,
            id: e.id,
            category: e.category,
            authorId: e.authorId,
            nameKey: e.nameKey,
          ),
      ],
      unavailable: false,
    );
  } catch (e) {
    into.value = (entries: into.value.entries, unavailable: true);
    debugPrint('gym catalogue fetch failed: $e');
  }
}

/// Phase 4 multi-modal Gym (decisions §63). Workout list + PR badges + a
/// log-workout composer, mirroring web `/gym`. Reads + writes route through
/// [LocalGymStore] so logging a lift works offline; a best-effort server
/// fetch overlays the latest workouts on mount and pending writes drain on
/// the next online refresh.
///
/// Chips `Log · Gym routines · Session plans · Records` switch the tab's view
/// in place, as Races & courses' do (decisions § 3162); the two planning
/// names say which is the strength template and which the timed yoga /
/// pilates sequence (§ 488).
class GymScreen extends StatefulWidget {
  /// Optional. When null (no Supabase env vars OR signed-out) the screen
  /// reads + writes exclusively to [LocalGymStore]; the pending queue
  /// drains on the next mount that does have an api.
  final ApiClient? api;
  final LocalGymStore store;

  /// Optional. Forwarded to the routine library → routine detail so a routine
  /// author can publish a personal routine as a club template. Omitting it
  /// hides publishing; reading / adopting club templates never needs it.
  final SocialService? social;

  /// Optional, for tests: an already-initialised routine store. When null the
  /// screen owns (and initialises) its own, as before.
  final LocalRoutineStore? routineStore;

  const GymScreen({
    super.key,
    required this.api,
    required this.store,
    this.social,
    this.routineStore,
  });

  @override
  State<GymScreen> createState() => _GymScreenState();
}

class _GymScreenState extends State<GymScreen>
    with AutomaticKeepAliveClientMixin {
  /// The Fitness hub mounts this screen inside a `TabBarView`, which is a
  /// `PageView` with no cache extent: without this the tab is torn down the
  /// moment the user taps a sibling, re-running the arrival refresh and
  /// dropping the scroll position. The shell's own pages already keep state
  /// this way (`_LazyKeepAliveTab`).
  @override
  bool get wantKeepAlive => true;

  bool _isOnline = true;

  // Exercise catalogue (seeded globals + the user's customs, migration
  // 20270222_001), fetched best-effort on refresh and merged into the
  // composer's autocomplete. Empty offline / signed-out — the composer falls
  // back to history-only suggestions and logs free-text, exactly as before.
  //
  // Published as a LISTENABLE rather than passed by value, because the composer
  // is presented as a pushed route whose builder runs once: a value handed to
  // it is fixed for the life of that route, so a read answering while the sheet
  // is open would never reach it (§ 1571).
  //
  // `unavailable` starts true because "not yet read" and "the read failed" are
  // the same state to every consumer: the catalogue is not known, so nothing
  // downstream may claim a typed name is free. Cleared only by a read that
  // answered.
  //
  // An empty catalogue is otherwise the state in which every name looks free —
  // the picker's exact-match test finds nothing and offers to create a name the
  // catalogue already holds, which mints a shadow against a seeded global the
  // author's partial unique cannot see, or 23505s against the user's own custom
  // after the affordance said the name was free.
  final ValueNotifier<GymCatalogueState> _catalogue =
      ValueNotifier((entries: const [], unavailable: true));

  // Routines (gym_programming.md P1) are a parallel planning surface owned by
  // this screen — the same "each surface owns its store" precedent the gym /
  // food stores follow (decisions §122). Lazily init'd; re-hydrates from disk.
  late final LocalRoutineStore? _ownRoutineStore =
      widget.routineStore == null ? LocalRoutineStore() : null;
  late final LocalRoutineStore _routineStore =
      _ownRoutineStore ?? widget.routineStore!;
  bool _routineStoreReady = false;

  GymShow _show = GymShow.log;

  /// Who was signed in at the last [_refresh].
  String? _account;

  final _resumeFlight = SingleFlight();
  bool _askingForDraft = false;

  /// What the server last said of a routine an unfinished session needs and
  /// this phone does not hold, and to whom. `routine` is null with `read` true
  /// when it is gone.
  ({String id, String? account, bool read, StoredRoutine? routine})?
      _draftRoutine;
  String? _askingForRoutine;

  /// The routines on this phone have been read, or could not be.
  bool _routinesSettled = false;

  /// Views are built the first time they are shown and kept from then on.
  final Set<GymShow> _opened = {GymShow.log};

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onStoreChange);
    _routineStore.addListener(_onStoreChange);
    _initRoutines();
    _refresh();
  }

  /// A pull to refresh asks for the older sets again too; a plain [_refresh]
  /// keeps the ones in hand.
  Future<void> _pullRefresh() => _refresh(olderToo: true);

  Future<void> _initRoutines() async {
    if (_ownRoutineStore != null) {
      try {
        await _routineStore.init();
      } catch (e) {
        debugPrint('gym_screen: routine store init failed: $e');
      }
    }
    // `dir`, not the absence of a throw: a failed init leaves the store
    // resident but directoryless, and every write to it then refuses (§ 660).
    // Offering the Routines peer over one is offering a surface that cannot
    // save anything.
    if (mounted) {
      setState(() {
        _routineStoreReady = _routineStore.dir != null;
        _routinesSettled = true;
      });
      unawaited(_askForDraftRoutine());
    }
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChange);
    _routineStore.removeListener(_onStoreChange);
    _ownRoutineStore?.dispose();
    _catalogue.dispose();
    super.dispose();
  }

  void _onStoreChange() {
    if (!mounted) return;
    // This tab is kept alive, so a sign-in in Settings reaches it only here.
    final account = widget.api?.userId;
    if (account != _account) {
      _account = account;
      if (account != null) unawaited(_refresh());
    }
    unawaited(_askForDraftRoutine());
    setState(() {
      // The view went with its last row; it must not come back on its own.
      if (!_views().contains(_show)) _show = GymShow.log;
    });
  }

  Future<void> _refresh({bool olderToo = false}) async {
    final api = widget.api;
    _account = api?.userId;
    widget.store.noteSignIn(api);
    if (api == null || api.userId == null) {
      if (mounted) setState(() => _isOnline = false);
      unawaited(_askForDraftRoutine(again: true));
      return;
    }
    try {
      await widget.store.carryOutDiscards(api);
      await widget.store.refreshFromServer(
        () => api
            .fetchGymWorkoutsWithSets(limit: kGymFetchLimit)
            .timeout(kBackendLoadTimeout),
        fetchLimit: kGymFetchLimit,
        ask: api.fetchGymWorkoutsWithSetsByIds,
      );
      if (widget.store.hasPending) {
        await widget.store.syncWithServer(api);
      }
      await refreshGymCatalogue(api, _catalogue);
      _isOnline = true;
    } catch (e) {
      _isOnline = false;
      debugPrint('gym_screen: refresh failed, using cache: $e');
    }
    if (olderToo && _isOnline) widget.store.discardOlderSets();
    // After the page, which says whether there is more behind it. Not awaited:
    // the list does not wait for its badges.
    unawaited(widget.store.ensureOlderSets(api));
    if (mounted) setState(() {});
    unawaited(_askForDraftRoutine(again: olderToo || _isOnline));
  }

  /// A session saved by an older app needs its routine to resume. One this
  /// phone does not hold may only not have synced yet, so the server is asked
  /// before the card says anything about it (decisions § 3483). Never throws.
  Future<void> _askForDraftRoutine({bool again = false}) async {
    if (!mounted || !_routinesSettled) return;
    final id = _neededRoutine();
    final account = widget.api?.userId;
    if (id == null || _heldRoutine(id) != null) {
      _draftRoutine = null;
      return;
    }
    if (_deletingRoutine(id)) return;
    final last = _draftRoutine;
    if (!again && last?.id == id && last?.account == account) return;
    if (_askingForRoutine == id) return;
    _askingForRoutine = id;
    var read = false;
    StoredRoutine? routine;
    try {
      final api = widget.api;
      if (api != null && account != null) {
        final found =
            await api.fetchGymRoutineDetail(id).timeout(kBackendLoadTimeout);
        if (found != null) {
          routine = StoredRoutine(
            row: found.routine.toJson(),
            exercises: StoredRoutineExercise.fromDetail(found.exercises),
            syncState: RoutineSyncState.synced,
          );
        }
        read = true;
      }
    } catch (e) {
      debugPrint('gym_screen: routine read for a draft failed: $e');
    } finally {
      _askingForRoutine = null;
    }
    if (!mounted) return;
    if (widget.api?.userId != account) return _askForDraftRoutine();
    // A failed read takes back nothing an earlier one answered.
    final known = _draftRoutine;
    if (!read && known != null && known.read && known.id == id &&
        known.account == account) {
      return;
    }
    setState(() => _draftRoutine =
        (id: id, account: account, read: read, routine: routine));
  }

  String? _neededRoutine() {
    try {
      return gymDraftRoutineNeeded(widget.store.workouts);
    } catch (e) {
      debugPrint('gym_screen: draft scan failed: $e');
      return null;
    }
  }

  StoredRoutine? _heldRoutine(String id) =>
      _routineStoreReady ? _routineStore.byId(id) : null;

  ({bool read, StoredRoutine? routine})? _askedRoutine(String id) {
    final asked = _draftRoutine;
    if (asked == null ||
        asked.id != id ||
        asked.account != widget.api?.userId) {
      return null;
    }
    return (read: asked.read, routine: asked.routine);
  }

  bool _deletingRoutine(String id) =>
      _routineStore.rowsById[id]?.isTombstone ?? false;

  GymDraftBlock? _whyRoutineMissing(String id) {
    if (_deletingRoutine(id)) return GymDraftBlock.routineGone;
    final asked = _askedRoutine(id);
    if (asked == null) return null;
    return asked.read ? GymDraftBlock.routineGone : GymDraftBlock.routineUnread;
  }

  Future<void> _maybeSync() async {
    final api = widget.api;
    if (api == null || !_isOnline) return;
    await widget.store.syncWithServer(api);
    if (mounted && widget.store.hasPending) setState(() {});
  }

  Future<void> _create() async {
    final saved = await showGymComposeSheet(
      context: context,
      store: widget.store,
      suggestions: gymExerciseSuggestions(widget.store.workouts),
      catalogueSource: _catalogue,
      api: widget.api,
    );
    if (saved == true) await _maybeSync();
  }

  /// `Log · Gym routines · Session plans · Records`. Routines waits on the
  /// routine store's disk hydration; session plans read the server, so they
  /// need a signed-in client; Records is data-gated exactly as web's link is.
  List<GymShow> _views() => [
        GymShow.log,
        if (_routineStoreReady) GymShow.routines,
        if (widget.api?.userId != null) GymShow.sessions,
        if (exerciseRecords(gymFullSetHistory(widget.store)).isNotEmpty)
          GymShow.records,
      ];

  void _select(GymShow view) => setState(() {
        _show = view;
        _opened.add(view);
      });

  /// Null while there is one view: a switch between one view is no switch.
  FilterBar? _viewBar(AppLocalizations l10n, List<GymShow> views,
          GymShow selected) =>
      views.length < 2
          ? null
          : tabViewBar<GymShow>(
              context: context,
              key: const ValueKey('gym-view-bar'),
              label: l10n.gymSurfaceLabel,
              options: [
                for (final v in views)
                  ChoiceChipOption(
                    value: v,
                    label: switch (v) {
                      GymShow.log => l10n.gymTabLog,
                      GymShow.routines => l10n.gymPeerRoutines,
                      GymShow.sessions => l10n.gymPeerSessions,
                      GymShow.records => l10n.gymTabRecords,
                    },
                  ),
              ],
              selected: selected,
              onSelected: _select,
            );

  Future<void> _open(StoredGymWorkout w) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.gymWorkout.settings,
        builder: (_) => GymDetailScreen(
          api: widget.api,
          store: widget.store,
          workoutId: w.id,
        ),
      ),
    );
    // The detail screen may have drained / mutated; the store listener
    // already refreshed the list, so nothing more to do here.
  }

  // L4 auxiliary read: a malformed row or a broken routine store must degrade
  // to "no card", never break the gym list.
  GymDraftOffer? _resumableDraft({String? routineId}) {
    try {
      return gymDraftOffer(
        widget.store.workouts,
        routineById: (id) =>
            _heldRoutine(id) ??
            (_deletingRoutine(id) ? null : _askedRoutine(id)?.routine),
        whyMissing: _whyRoutineMissing,
        routineId: routineId,
      );
    } catch (e) {
      debugPrint('gym_screen: draft scan failed: $e');
    }
    return null;
  }

  /// The card can be behind another device: a session finished there and
  /// resumed here would lose the sets added, because the server keeps the
  /// finished copy (decisions § 3396). One finished is shown instead.
  Future<void> _resumeDraft(GymDraftOffer tapped) async {
    final routineId = tapped.routine.id;
    setState(() => _askingForDraft = true);
    await askForOpenGymDraft(
      widget.api,
      widget.store,
      routineId: routineId,
      offer: () => _resumableDraft(routineId: routineId),
    );
    if (!mounted) return;
    setState(() => _askingForDraft = false);
    final d = _resumableDraft(routineId: routineId);
    if (d == null) {
      final finished = widget.store.byId(tapped.draft.id);
      if (finished != null) {
        await _open(finished);
      } else {
        showTopBanner(context, AppLocalizations.of(context).gymNotFound);
      }
      return;
    }
    // The card now says why it cannot be resumed, and offers to keep the sets.
    if (d.block != null) return;
    final saved = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        settings: ScreenName.gymSession.settings,
        builder: (_) => GymSessionScreen(
          api: widget.api,
          routine: d.routine,
          gymStore: widget.store,
          resumeDraft: d.draft,
        ),
      ),
    );
    if (saved != null) await _maybeSync();
  }

  /// The run screen's "Finish" analogue: keep the logged sets as a plain
  /// workout without re-entering the runner.
  Future<void> _saveDraftAsIs(StoredGymWorkout draft) async {
    final mark = widget.store.accountMark();
    final l10n = AppLocalizations.of(context);
    try {
      await saveGymDraftAsIs(widget.store, draft, mark);
      await _maybeSync();
      if (mounted) showTopBanner(context, l10n.gymSessionSaved);
    } catch (e) {
      debugPrint('gym_screen: draft save-as-is failed: $e');
      if (mounted) showTopBanner(context, l10n.gymSessionSaveFailed);
    }
  }

  Future<void> _discardDraft(StoredGymWorkout draft) async {
    final from = (
      copy: draft.copy,
      era: widget.store.era,
      mark: widget.store.accountMark(),
    );
    final l10n = AppLocalizations.of(context);
    final choice = await confirmDeleteItem(
      context,
      api: widget.api,
      store: widget.store,
      id: draft.id,
      title: l10n.gymSessionDiscardTitle,
      permanentBody: l10n.gymSessionDiscardBody,
      unsureBody: l10n.gymSessionDiscardBody,
      confirmLabel: l10n.gymSessionDiscardConfirm,
    );
    if (choice == null) return;
    try {
      if (widget.store.byId(draft.id) != null) {
        await widget.store.deleteLocal(draft.id, promise: choice.promise);
      } else {
        await widget.store
            .discardSession(draft.id, from: from, promise: choice.promise);
      }
      await _maybeSync();
    } catch (e) {
      debugPrint('gym_screen: draft discard failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final workouts = widget.store.workouts;
    final views = _views();
    // A view can go while it shows (signing out, deleting the last record).
    final show = views.contains(_show) ? _show : GymShow.log;
    final bar = _viewBar(l10n, views, show);
    final api = widget.api;
    Widget view(GymShow v, Widget Function() build) =>
        views.contains(v) && _opened.contains(v)
            ? build()
            : const SizedBox.shrink();
    return IndexedStack(
      index: show.index,
      sizing: StackFit.expand,
      children: [
        _buildLog(l10n, theme, workouts, bar, showing: show == GymShow.log),
        view(
          GymShow.routines,
          () => RoutineLibraryScreen(
            api: api,
            store: _routineStore,
            gymStore: widget.store,
            social: widget.social,
            views: bar,
            showing: show == GymShow.routines,
          ),
        ),
        view(
          GymShow.sessions,
          () => SessionsScreen(api: api!, gymStore: widget.store, views: bar),
        ),
        view(
          GymShow.records,
          () => GymRecordsScreen(api: api, store: widget.store, views: bar),
        ),
      ],
    );
  }

  Widget _buildLog(AppLocalizations l10n, ThemeData theme,
      List<StoredGymWorkout> workouts, FilterBar? bar,
      {required bool showing}) {
    final pending = widget.store.hasPending || _routineStore.hasPending;
    return HubTabBody(
      title: l10n.fitnessTabGym,
      // Every Fitness tab keeps its actions in the hub's ⋮. Never gated on
      // the arrival refresh: logging a lift is an offline-first write, and
      // the one thing that refresh feeds the composer — the exercise
      // catalogue — reaches an already-open sheet through its own listenable
      // (§ 1571).
      menu: [
        if (showing)
          HubMenuItem(
            itemKey: const Key('gymMenuLog'),
            label: l10n.gymLog,
            description: l10n.gymLogDescription,
            icon: Icons.add,
            onSelected: _create,
          ),
      ],
      filters: bar,
      banner: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!_isOnline && !pending)
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppInsets.gutter, vertical: AppSpace.sm),
              color: theme.colorScheme.surfaceContainerHigh,
              child: Row(
                children: [
                  const Icon(Icons.cloud_off, size: 16),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Text(
                      l10n.gymOfflineCached,
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          PendingSyncBanner(
            api: widget.api,
            isOnline: _isOnline,
            stores: [widget.store, _routineStore],
          ),
          if (_isOnline && widget.store.olderSetsFailed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
              child: AppErrorState.inline(
                message: l10n.gymOlderLoadFailed,
                onRetry: () => widget.store.retryOlderSets(widget.api),
              ),
            ),
          if (_resumableDraft() case final d?) _draftCard(d, theme, l10n),
        ],
      ),
      onRefresh: _pullRefresh,
      body: contentColumn(
        context,
        workouts.isEmpty
            ? EmptyState(
                icon: Icons.fitness_center,
                title: l10n.gymEmptyTitle,
                body: l10n.gymEmptyBody,
                ctaLabel: l10n.gymLog,
                ctaIcon: Icons.add,
                onCta: _create,
              )
            : _list(workouts, theme, l10n),
      ),
    );
  }

  Widget _list(
      List<StoredGymWorkout> workouts, ThemeData theme, AppLocalizations l10n) {
    // Judged on part of the history, a set that beat nothing gets a badge.
    final prIds = widget.store.olderSetsMissing
        ? const <String>{}
        : gymPrWorkoutIds(workouts, older: widget.store.olderSets);
    final tag = localeToTag(Localizations.localeOf(context));
    return ListView.separated(
      padding: EdgeInsets.fromLTRB(16, 16, 16, listEndClearance(context)),
      itemCount: workouts.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final w = workouts[i];
        final title = w.workout.title?.trim();
        final started = w.startedAt;
        final volume = gymWorkoutVolume(w);
        final unit = activeWeightUnit;
        return ListCard.row(
          margin: EdgeInsets.zero,
          dense: true,
          onTap: () => _open(w),
          chevron: true,
          title: title == null || title.isEmpty ? l10n.gymUntitled : title,
          badge: prIds.contains(w.id) ? _prBadge(theme, l10n) : null,
          subtitle: started == null
              ? null
              : formatDateMed(started.toLocal(), tag),
          // Count and volume on one line under the date rather than stacked
          // at the row's end, where at 2x they took the title's width.
          meta: Wrap(
            spacing: AppSpace.smPlus,
            children: [
              for (final fact in [
                if (isPartialSession(w)) l10n.sessionRunVerdictPartial,
                l10n.gymExercisesShort(gymExerciseCount(w)),
                // Volume is summed in canonical kg; show it in the user's
                // weight unit (rounded — it's an aggregate).
                if (volume > 0)
                  '${WeightFormat.toDisplay(volume.toDouble(), unit).round()} ${WeightFormat.label(unit)}',
              ])
                Text(
                  fact,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _draftCard(GymDraftOffer d, ThemeData theme, AppLocalizations l10n) {
    void resume() => _resumeFlight.openOnce(() => _resumeDraft(d));
    final blocked = switch (d.block) {
      null => null,
      GymDraftBlock.routineChanged => l10n.gymDraftRoutineChangedBody,
      GymDraftBlock.routineGone => l10n.gymDraftRoutineGone,
      GymDraftBlock.routineUnread => l10n.gymDraftRoutineUnread,
    };
    final title = d.routine.title.trim();
    final summary =
        '${title.isEmpty ? l10n.gymUntitled : title} · ${l10n.gymDraftSetCount(d.draft.sets.length)}';
    return ListCard.row(
      margin: const EdgeInsets.fromLTRB(
          AppInsets.gutter, AppInsets.pageTop, AppInsets.gutter, 0),
      dense: true,
      onTap: blocked != null || _askingForDraft ? null : resume,
      leading: Icon(
          blocked != null ? Icons.info_outline : Icons.play_circle_outline,
          color: theme.colorScheme.primary),
      title: d.block == GymDraftBlock.routineChanged
          ? l10n.gymDraftRoutineChangedTitle
          : l10n.gymDraftTitle,
      subtitle: blocked != null ? '$summary\n$blocked' : summary,
      subtitleMaxLines: blocked != null ? 12 : 2,
      actions: [
        TextButton(
          onPressed: _askingForDraft ? null : () => _discardDraft(d.draft),
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          child: Text(l10n.gymSessionDiscardConfirm),
        ),
        if (blocked != null)
          FilledButton(
            onPressed: () => _saveDraftAsIs(d.draft),
            child: Text(l10n.gymDraftSave),
          )
        else ...[
          TextButton(
            onPressed: _askingForDraft ? null : () => _saveDraftAsIs(d.draft),
            child: Text(l10n.gymDraftSave),
          ),
          FilledButton(
            onPressed: resume,
            child: _askingForDraft
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: theme.colorScheme.onPrimary,
                      semanticsLabel: l10n.gymDraftResume,
                    ),
                  )
                : Text(l10n.gymDraftResume),
          ),
        ],
      ],
    );
  }

  Widget _prBadge(ThemeData theme, AppLocalizations l10n) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: theme.colorScheme.primary,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          l10n.gymPrBadge,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onPrimary,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.4,
          ),
        ),
      );

}
