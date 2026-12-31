import 'dart:async';

import '../widgets/grisnir_moments.dart';
import '../activity_type_labels.dart';
import '../engagement_cache.dart';
import '../fab_clearance.dart';
import '../feed_highlights.dart';
import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show ActiveFilter, AppInsets, AppSpace, AsyncView, ChoiceChipOption, EmptyState, FilterBar, HubTabBody, IdentityAvatar, ListCard, LoadingState, buildChoiceChip, showFilterSheet, wrappingChoiceChip;

import '../adaptive_width.dart';
import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../backend_timeout.dart';
import '../badges.dart';
import '../feed_cache.dart';
import '../follow_state.dart';
import '../known_place.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart';
import '../social_service.dart';
import '../social_surface_requests.dart';
import '../widgets/badge_grid.dart';
import '../widgets/error_state.dart';
import '../widgets/held_sliver_list.dart';
import '../widgets/near_you_section.dart';
import '../widgets/run_track_preview.dart';
import '../widgets/sign_in_required_state.dart';
import '../widgets/stale_refresh_banner.dart';
import 'people_screen.dart';
import 'profile_screen.dart';
import 'public_run_screen.dart';
import '../widgets/top_banner.dart';
import '../screen_names.dart';

/// Activity feed of public runs from people you follow, capped to the
/// last 14 days. Mirrors the web `/feed` route (decisions §31).
///
/// The Social hub's Feed tab: a ui_kit `HubTabBody`, so in the hub it draws
/// no app bar and pushed on its own it gets a small titled one (issue #1374).
/// The activity kinds are the quick chips; who the activity is from is in the
/// Filters sheet and shows as a removable chip while it narrows the feed.
/// Badges earned by people you follow are rows of the feed, one per person
/// per day, placed by time (`feed_highlights.dart`); they show under the All
/// chip only, and the author filter narrows them as it narrows the activity.
///
/// It opens on the posts saved on the phone ([FeedCache]) while the first read
/// runs, and any good answer replaces them (decisions § 3645).
class FeedScreen extends StatefulWidget {
  final ApiClient api;

  /// Test seam for the Near you section's place; production leaves it null
  /// and the section reads the best place the app knows.
  final Future<SourcedPlace?> Function()? nearYouPlace;

  const FeedScreen({super.key, required this.api, this.nearYouPlace});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen>
    with AuthChangeAware<FeedScreen> {
  static const _activities = <_ActivityOption>[
    _ActivityOption('all', Icons.apps),
    _ActivityOption('run', Icons.directions_run),
    _ActivityOption('walk', Icons.directions_walk),
    _ActivityOption('cycle', Icons.directions_bike),
    _ActivityOption('hike', Icons.terrain),
    _ActivityOption('lift', Icons.fitness_center),
  ];

  String _activityLabel(AppLocalizations l10n, String value) {
    switch (value) {
      case 'run':
      case 'walk':
      case 'cycle':
      case 'hike':
        return activityTypeLabelFor(l10n, value);
      case 'lift':
        return l10n.feedActivityLift;
      default:
        return l10n.feedActivityAll;
    }
  }

  bool _loading = true;
  bool _loadingMore = false;
  bool _exhausted = false;

  /// Why the last read of this feed failed, until one answers. With rows on
  /// screen the list says they are not current.
  Object? _loadError;

  /// The rows are the phone's saved copy; no read has answered yet.
  bool _fromSaved = false;

  /// The viewer follows someone, so the filters have something to filter.
  /// Known before the follow list is read when there is a saved copy.
  bool _followsSomeone = false;

  /// Fingers on the list, and whether it is scrolled away from its top.
  int _fingers = 0;
  bool _scrolled = false;

  /// The runs drawn without a map because theirs cannot be loaded or drawn,
  /// each with the [_mapTry] that found out. The place for it comes back only
  /// with the map, so a retry that fails again moves nothing.
  Map<String, int> _noMap = const {};

  /// What is newly known about maps, kept back while a finger is on the list:
  /// the [_mapTry] that found there is none, or null when there is one.
  final _mapNews = <String, int?>{};

  /// Goes up with each good read, for the maps that are missing to be asked
  /// for again.
  int _mapTry = 0;

  List<ActivityFeedEntry> _entries = const [];
  Map<String, EngagementSummary> _engagement = const {};
  List<String> _followeeIds = const [];
  List<UserProfileRow> _followees = const [];
  int _loadGen = 0;
  /// The window the activity read applies (its default) and the badge read
  /// is bounded to, so a highlight never predates the feed it sits in.
  static const _feedWindowDays = 14;
  static const _badgePage = 20;
  static const _maxBadgePagesPerRead = 5;
  List<BadgeAwardEntry> _badgeAwards = const [];
  bool _badgeAwardsExhausted = false;
  bool _badgeAwardsFailed = false;
  DateTime _badgeSince = DateTime.now().toUtc();
  int _badgeGen = 0;
  int? _badgeBusyGen;

  String _authorFilter = 'all';
  String _activityFilter = 'all';

  final _follows = FollowState.instance;

  @override
  ApiClient? get authApi => widget.api;

  @override
  void initState() {
    super.initState();
    _follows.addListener(_onFollows);
    _loadInitial();
  }

  @override
  void dispose() {
    _follows.removeListener(_onFollows);
    super.dispose();
  }

  void _onFollows() {
    if (mounted) setState(() {});
  }

  /// The rows are the posts of people the last account followed.
  @override
  void onAuthUserChanged(String? userId) {
    _badgeGen++;
    _refilter(() {
      _authorFilter = 'all';
      _activityFilter = 'all';
      _followeeIds = const [];
      _followees = const [];
      _followsSomeone = false;
      _noMap = const {};
      _mapNews.clear();
      _badgeAwards = const [];
      _badgeAwardsExhausted = false;
      _badgeAwardsFailed = false;
    });
  }

  void _mapSettled(String runId, bool drawn) {
    _mapNews[runId] = drawn ? null : _mapTry;
    _showMapNews();
  }

  /// No read is coming that would let the maps of [saved] posts be asked for.
  void _dropMaps(List<ActivityFeedEntry> saved) {
    for (final id in _runIds(saved)) {
      _mapNews[id] = _mapTry;
    }
    _showMapNews();
  }

  void _showMapNews() {
    if (_fingers > 0 || !mounted) return;
    final next = {..._noMap};
    for (final MapEntry(key: id, value: failed) in _mapNews.entries) {
      failed == null ? next.remove(id) : next[id] = failed;
    }
    _mapNews.clear();
    if (!mapEquals(next, _noMap)) setState(() => _noMap = next);
  }

  void _fingerUp() {
    _fingers--;
    _showMapNews();
  }

  bool get _showHighlights => highlightsShowFor(_activityFilter);

  /// More rows can still load: older activity, or older highlights once the
  /// activity has run out. Never past the saved copy, which is not a page of
  /// what the server has now.
  bool get _moreToLoad =>
      !_fromSaved &&
      (!_exhausted ||
          (_showHighlights && !_badgeAwardsExhausted && !_badgeAwardsFailed));

  /// Whether [personId] is still followed as far as this phone knows. Someone
  /// blocked or unfollowed here leaves the list at once, not at the next read.
  bool _stillFollowed(String personId) =>
      _follows.of(widget.api.userId, personId) != false;

  List<ActivityFeedEntry> _followed(List<ActivityFeedEntry> entries) => [
        for (final e in entries)
          if (_stillFollowed(e.author.id)) e,
      ];

  List<FeedRow<ActivityFeedEntry>> _rows() {
    final entries = _followed(_entries);
    if (!_showHighlights) {
      return [for (final e in entries) FeedEntryRow<ActivityFeedEntry>(e)];
    }
    return interleaveHighlights<ActivityFeedEntry>(
        entries,
        (e) => e.startedAt,
        groupHighlights([
          for (final a in _badgeAwards)
            if (_stillFollowed(a.authorId)) a,
        ]),
        _exhausted);
  }

  // Badge awards from people you follow — an auxiliary feed adornment (L4).
  // A failure here must never blank the core feed, so they read on their own
  // cursor, only as far back as the activity has loaded, and a failure shows
  // as its own one-line error with a retry, never as "no badges" (§ 2501).
  // A restart (refresh, new filter) reads into a fresh list and replaces the
  // old one only when its first page lands, so a refresh never blanks them.
  Future<void> _topUpBadgeAwards({bool restart = false}) async {
    if (restart) _badgeGen++;
    final gen = _badgeGen;
    if (_badgeBusyGen == gen) return;
    if (!restart && _badgeAwardsFailed) return;
    if (!_showHighlights) return;
    _badgeBusyGen = gen;
    var awards = restart ? const <BadgeAwardEntry>[] : _badgeAwards;
    var exhausted = !restart && _badgeAwardsExhausted;
    final author = _authorFilter == 'all' ? null : _authorFilter;
    try {
      for (var i = 0; i < _maxBadgePagesPerRead; i++) {
        final oldest = awards.isEmpty ? null : awards.last.badge;
        final more = needsMoreHighlights(
          oldestAwardAt: oldest?.earnedAt,
          awardsExhausted: exhausted,
          oldestEntryAt: _entries.isEmpty ? null : _entries.last.startedAt,
          feedExhausted: _exhausted,
        );
        if (!more) break;
        final page = await widget.api.fetchFollowingBadgeAwards(
          limit: _badgePage,
          since: _badgeSince,
          authorId: author,
          followeeIds: _followeeIds,
          cursor: oldest == null
              ? null
              : (earnedAt: oldest.earnedAt, id: oldest.id),
        );
        if (!mounted || gen != _badgeGen) return;
        awards = [...awards, ...page];
        exhausted = page.length < _badgePage;
        setState(() {
          _badgeAwards = awards;
          _badgeAwardsExhausted = exhausted;
          _badgeAwardsFailed = false;
        });
      }
    } catch (e) {
      debugPrint('feed_screen: badge awards read failed: $e');
      if (!mounted || gen != _badgeGen) return;
      setState(() => _badgeAwardsFailed = true);
    } finally {
      if (_badgeBusyGen == gen) _badgeBusyGen = null;
    }
  }

  // Engagement (kudos / comments) only exists for runs. Lift cards carry no
  // engagement footer.
  static List<String> _runIds(List<ActivityFeedEntry> es) =>
      es.whereType<RunFeedEntry>().map((e) => e.run.id).toList();

  /// Reads the first page and paints it as soon as its rows are in; the
  /// author filter's names, the kudos and comment counts and the badge rows
  /// fill in after. Rows already on screen stay while it runs (a pull to
  /// refresh), and stay when it fails, with a line saying so: a failed read
  /// never blanks a feed that had loaded.
  Future<void> _loadInitial() async {
    if (!mounted) return;
    final gen = ++_loadGen;
    final viewer = widget.api.userId;
    final unfollowed = _follows.unfollowedBy(viewer);
    setState(() => _loading = true);
    if (viewer != null && _entries.isEmpty && _unfiltered) {
      unawaited(_drawSaved(gen, viewer));
    }

    // The follow list and the activity feed are the reads that must succeed:
    // a failure here is a genuine can't-show-a-feed error. The author
    // filter's names and the per-run kudos/comment footers are adornments;
    // each reads on its own after the feed is on screen, so one of them
    // failing or running slow can't blank or hold up the feed (issue #506).
    final List<String> followeeIds;
    final List<ActivityFeedEntry> entries;
    try {
      followeeIds = viewer == null
          ? const <String>[]
          : await widget.api.fetchFolloweeIds().timeout(kBackendLoadTimeout);
      entries = await widget.api
          .fetchFollowingActivityFeed(
            limit: 20,
            authorId: _authorFilter == 'all' ? null : _authorFilter,
            activityType: _activityFilter,
            feedWindowDays: _feedWindowDays,
            followeeIds: followeeIds,
          )
          .timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('feed load failed: $e');
      if (!mounted || gen != _loadGen) return;
      // The line saying so is at the top of the list, so a reader who cannot
      // see it, or who has just retried under it, is told over the list too.
      final unseen = _scrolled || _fingers > 0 || _loadError != null;
      setState(() {
        _loadError = e;
        _loading = false;
      });
      if (_fromSaved) _dropMaps(_entries);
      if (unseen && _entries.isNotEmpty) {
        showStaleRefreshBanner(context, e, onRetry: _loadInitial);
      }
      return;
    }

    if (!mounted || gen != _loadGen || widget.api.userId != viewer) return;
    // Someone unfollowed here before this read began and still in its answer
    // has been followed again somewhere else.
    for (final id in followeeIds) {
      if (unfollowed.contains(id)) _follows.put(viewer, id, following: true);
    }
    final runIds = _runIds(entries);
    setState(() {
      _entries = entries;
      _followeeIds = followeeIds;
      _followsSomeone = followeeIds.isNotEmpty;
      _fromSaved = false;
      _loadError = null;
      _mapTry++;
      _exhausted = entries.length < 20;
      _loading = false;
    });
    if (viewer != null && _unfiltered) {
      unawaited(FeedCache.instance.save(viewer, _followed(entries)));
    }
    _badgeSince = DateTime.now()
        .toUtc()
        .subtract(const Duration(days: _feedWindowDays));
    await Future.wait([
      _loadFollowees(gen, followeeIds),
      _loadEngagement(gen, runIds),
      _topUpBadgeAwards(restart: true),
    ]);
  }

  bool get _unfiltered => _activityFilter == 'all' && _authorFilter == 'all';

  /// Puts the phone's copy on screen, unless the read it stands in for has
  /// answered by then. One that has failed by then leaves its line over it.
  Future<void> _drawSaved(int gen, String viewer) async {
    final saved = await FeedCache.instance.read(viewer);
    if (!mounted || gen != _loadGen || widget.api.userId != viewer) return;
    final answered = !_loading && _loadError == null;
    if (answered || _followed(saved).isEmpty) return;
    setState(() {
      _entries = saved;
      _fromSaved = true;
      _followsSomeone = true;
    });
    if (_loadError != null) _dropMaps(saved);
  }

  // The followed people's names, for the author filter. Read whole (a cap
  // hid everyone past it from the filter). A failure here keeps the
  // previously-loaded list, never blanks the feed.
  Future<void> _loadFollowees(int gen, List<String> followeeIds) async {
    if (followeeIds.isEmpty) {
      if (_followees.isNotEmpty) setState(() => _followees = const []);
      return;
    }
    try {
      final followees = await widget.api.fetchFolloweeProfiles(followeeIds);
      if (!mounted || gen != _loadGen) return;
      setState(() => _followees = followees);
    } catch (e) {
      debugPrint('feed followees load failed: $e');
    }
  }

  /// The server's counts as of this load, shared app-wide so a card built
  /// later reads the newest of this and any change made elsewhere since.
  void _share(String? viewer, Map<String, EngagementSummary> engagement,
      Map<String, bool?> ownBefore) {
    for (final MapEntry(key: runId, value: eng) in engagement.entries) {
      EngagementCache.instance
          .putRead(viewer, runId, eng, ownBefore: ownBefore[runId]);
    }
  }

  // Per-run kudos / comment counts. Runs only (lift cards carry no
  // engagement footer). A failure leaves the cards without counts, never
  // blanks the feed.
  Future<void> _loadEngagement(int gen, List<String> runIds) async {
    if (runIds.isEmpty) return;
    final viewer = widget.api.userId;
    final ownBefore = {
      for (final id in runIds)
        id: EngagementCache.instance.ownKudos(viewer, id),
    };
    var engagement = const <String, EngagementSummary>{};
    try {
      final read = await widget.api.fetchEngagementSummaries(runIds);
      engagement = {
        for (final MapEntry(key: id, value: eng) in read.entries)
          id: EngagementSummary(
            kudosCount: eng.kudosCount,
            viewerHasKudos: eng.viewerHasKudos,
            commentCount: eng.commentCount,
          ),
      };
    } catch (e) {
      debugPrint('feed engagement load failed: $e');
    }
    if (!mounted || gen != _loadGen) return;
    _share(viewer, engagement, ownBefore);
    setState(() => _engagement = {..._engagement, ...engagement});
  }

  Future<void> _loadMore() async {
    if (_loadingMore) return;
    if (_exhausted) {
      setState(() => _loadingMore = true);
      await _topUpBadgeAwards();
      if (mounted) setState(() => _loadingMore = false);
      return;
    }
    if (_entries.isEmpty) return;
    final gen = _loadGen;
    setState(() => _loadingMore = true);
    try {
      final last = _entries.last;
      final more = await widget.api.fetchFollowingActivityFeed(
        limit: 20,
        cursor: (startedAt: last.startedAt, id: last.id),
        authorId: _authorFilter == 'all' ? null : _authorFilter,
        activityType: _activityFilter,
        feedWindowDays: _feedWindowDays,
        followeeIds: _followeeIds,
      );
      if (!mounted) return;
      if (gen != _loadGen) {
        setState(() => _loadingMore = false);
        return;
      }
      final moreIds = _runIds(more);
      setState(() {
        _entries = [..._entries, ...more];
        _exhausted = more.length < 20;
        _loadingMore = false;
      });
      await Future.wait([
        _loadEngagement(gen, moreIds),
        _topUpBadgeAwards(),
      ]);
    } catch (e) {
      debugPrint('feed load more failed: $e');
      if (!mounted) return;
      setState(() => _loadingMore = false);
      showTopBanner(
          context, AppLocalizations.of(context).feedLoadMoreFailed(friendlyError(AppLocalizations.of(context), e)));
    }
  }

  /// A new filter is a different feed: the rows for the old one go, so the
  /// loading frame shows rather than the old filter's rows.
  void _refilter(VoidCallback change) {
    setState(() {
      change();
      _entries = const [];
      _engagement = const {};
      _fromSaved = false;
      _loadError = null;
    });
    _loadInitial();
  }

  void _setActivity(String value) {
    if (value == _activityFilter) return;
    _refilter(() => _activityFilter = value);
  }

  void _setAuthor(String value) {
    if (value == _authorFilter) return;
    _refilter(() => _authorFilter = value);
  }

  String _authorName(AppLocalizations l10n, String id) {
    for (final f in _followees) {
      if (f.id == id) return f.displayName ?? l10n.feedRunnerFallback;
    }
    return l10n.feedRunnerFallback;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final rows = _rows();
    return HubTabBody(
      title: l10n.feedTitle,
      filters: _followsSomeone ? _filterBar(l10n) : null,
      // Over an empty feed only: with rows it is the list's own first line,
      // which can appear without pushing them down under the reader.
      banner: rows.isEmpty && _badgesFailedShown
          ? Padding(
              padding: const EdgeInsets.fromLTRB(
                  AppInsets.gutter, AppSpace.sm, AppInsets.gutter, 0),
              child: _badgesFailedLine(l10n),
            )
          : null,
      onRefresh: _loadInitial,
      body: contentColumn(
        context,
        AsyncView<List<FeedRow<ActivityFeedEntry>>>(
          loading: _loading,
          error: _loadError,
          data: rows,
          isEmpty: (rows) => rows.isEmpty,
          loadingState: LoadingState.list(label: l10n.commonLoading, rows: 3),
          errorBuilder: (_, _) =>
              AppErrorState(message: l10n.feedLoadError, onRetry: _loadInitial),
          // A signed-out viewer's following feed is empty by definition, and
          // the "follow other runners" copy invites an action they can't
          // take. Only the EMPTY state gates — entries still render signed
          // out when there are any.
          empty: widget.api.userId == null
              ? SignInRequiredState(
                  api: widget.api,
                  message: l10n.feedSignedOutMessage,
                  onSignedIn: _loadInitial,
                )
              : _buildEmpty(l10n),
          builder: (_, rows) => _list(theme, l10n, rows),
        ),
      ),
    );
  }

  bool get _badgesFailedShown => _badgeAwardsFailed && _showHighlights;

  Widget _badgesFailedLine(AppLocalizations l10n) => AppErrorState.inline(
        message: l10n.feedBadgesLoadFailed,
        onRetry: () => _topUpBadgeAwards(restart: true),
      );

  /// What a failed read says over the rows it left on screen. Only the icon
  /// changes while a retry runs, so the line never changes height.
  Widget _staleLine(AppLocalizations l10n, Object error) =>
      AppErrorState.inline(
        key: const ValueKey('feed-stale'),
        message: staleRefreshMessage(l10n, error),
        icon: _loading ? Icons.sync : Icons.cloud_off,
        onRetry: () {
          if (!_loading) _loadInitial();
        },
      );

  Widget _list(ThemeData theme, AppLocalizations l10n,
      List<FeedRow<ActivityFeedEntry>> rows) {
    final moreToLoad = _moreToLoad;
    // The window caption leads the list, so it scrolls away with it.
    final heads = <(String, Widget)>[
      (
        'caption',
        Text(
          l10n.feedLast14Days,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
      if (_loadError case final error?) ('stale', _staleLine(l10n, error)),
      if (_badgesFailedShown) ('badges-failed', _badgesFailedLine(l10n)),
    ];
    return Listener(
      onPointerDown: (_) => _fingers++,
      onPointerUp: (_) => _fingerUp(),
      onPointerCancel: (_) => _fingerUp(),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) {
          _scrolled = n.metrics.extentBefore > 0;
          if (n.metrics.pixels >= n.metrics.maxScrollExtent - 200 &&
              !_loadingMore &&
              moreToLoad) {
            _loadMore();
          }
          return false;
        },
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(AppInsets.gutter, 0,
                  AppInsets.gutter, listEndClearance(context)),
              sliver: HeldSliverList(
                ids: [
                  for (final (id, _) in heads) id,
                  for (final row in rows) _rowId(row),
                  if (moreToLoad) 'more',
                ],
                heads: heads.length,
                compact: {for (final id in _noMap.keys) 'post-$id'},
                touched: () => _fingers > 0,
                itemBuilder: (_, index) {
                  if (index < heads.length) {
                    return Padding(
                      padding: EdgeInsets.only(
                        top: index == 0 ? AppSpace.sm : 0,
                        bottom: AppSpace.xs,
                      ),
                      child: heads[index].$2,
                    );
                  }
                  final i = index - heads.length;
                  final last = i == rows.length - (moreToLoad ? 0 : 1);
                  return Padding(
                    padding: EdgeInsets.only(bottom: last ? 0 : AppSpace.sm),
                    child: i < rows.length
                        ? _row(rows[i])
                        : _loadMoreRow(l10n),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _rowId(FeedRow<ActivityFeedEntry> row) => switch (row) {
        FeedHighlightRow<ActivityFeedEntry>(:final highlight) =>
          'badge-${highlight.key}',
        FeedEntryRow<ActivityFeedEntry>(:final entry) => 'post-${entry.id}',
      };

  Widget _loadMoreRow(AppLocalizations l10n) => Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.smPlus),
          child: _loadingMore
              ? const CircularProgressIndicator()
              : TextButton(
                  onPressed: _loadMore,
                  child: Text(l10n.feedLoadMore),
                ),
        ),
      );

  Widget _row(FeedRow<ActivityFeedEntry> row) {
    if (row is FeedHighlightRow<ActivityFeedEntry>) {
      final h = row.highlight;
      return _HighlightCard(
        key: ValueKey('feed-highlight-${h.key}'),
        highlight: h,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            settings: ScreenName.profile.settings,
            builder: (_) => ProfileScreen(
              api: widget.api,
              userId: h.authorId,
              initialTab: ProfileTab.badges,
            ),
          ),
        ),
      );
    }
    final entry = (row as FeedEntryRow<ActivityFeedEntry>).entry;
    void openAuthor() => Navigator.push(
          context,
          MaterialPageRoute(
            settings: ScreenName.profile.settings,
            builder: (_) => ProfileScreen(
              api: widget.api,
              userId: entry.author.id,
            ),
          ),
        );
    if (entry is LiftFeedEntry) {
      return _LiftEntryCard(
        key: ValueKey(entry.id),
        entry: entry,
        onAuthorTap: openAuthor,
      );
    }
    final run = entry as RunFeedEntry;
    return _EntryCard(
      key: ValueKey(run.run.id),
      api: widget.api,
      entry: FeedEntry(run: run.run, author: run.author),
      initialEngagement: _engagement[run.run.id],
      noMap: _noMap.containsKey(run.run.id),
      askForMap: !_fromSaved && _noMap[run.run.id] != _mapTry,
      onMapSettled: (drawn) => _mapSettled(run.run.id, drawn),
      onAuthorTap: openAuthor,
      onCardTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          settings: ScreenName.publicRun.settings,
          builder: (_) => PublicRunScreen(
            api: widget.api,
            runId: run.run.id,
          ),
        ),
      ),
    );
  }

  /// The activity kinds as the quick chips (a SegmentedButton can't fit six
  /// icon+label segments on a phone), and who the activity is from in the
  /// Filters sheet, shown as a removable chip while it is on.
  FilterBar _filterBar(AppLocalizations l10n) {
    final author = _authorFilter == 'all'
        ? null
        : _authorName(l10n, _authorFilter);
    final active = [
      if (author != null)
        ActiveFilter(
          label: author,
          onRemove: () => _setAuthor('all'),
          removeTooltip: l10n.filterBarRemoveFilter(author),
        ),
    ];
    return FilterBar(
      key: const ValueKey('feed-filter-bar'),
      chips: [
        for (final a in _activities)
          buildChoiceChip<String>(
            context,
            ChoiceChipOption(
              value: a.value,
              label: _activityLabel(l10n, a.value),
              icon: a.icon,
            ),
            _activityFilter,
            _setActivity,
          ),
      ],
      activeFilters: active,
      filtersLabel: l10n.filterBarFilters,
      filtersSemanticLabel:
          active.isEmpty ? null : l10n.filterBarFiltersCount(active.length),
      activeFilterCount: active.length,
      onOpenFilters: _openFilters,
    );
  }

  Future<void> _openFilters() {
    final l10n = AppLocalizations.of(context);
    return showFilterSheet(
      context: context,
      title: l10n.filterBarFilters,
      doneLabel: l10n.filterBarDone,
      builder: (sheetContext, setSheet) {
        final theme = Theme.of(sheetContext);
        Widget choice(String value, String label) => wrappingChoiceChip(
              label: label,
              selected: _authorFilter == value,
              onSelected: (_) {
                _setAuthor(value);
                setSheet(() {});
              },
            );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.feedFilterAuthor, style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpace.sm),
            // semantics-children: a group name, read once before the controls inside it
            Semantics(
              container: true,
              label: l10n.feedFilterAuthor,
              child: Wrap(
                spacing: AppSpace.sm,
                children: [
                  choice('all', l10n.feedEveryoneYouFollow),
                  for (final f in _followees)
                    choice(f.id, f.displayName ?? l10n.feedRunnerFallback),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildEmpty(AppLocalizations l10n) {
    final hasFollows = _followeeIds.isNotEmpty;
    final filtered = _activityFilter != 'all' || _authorFilter != 'all';
    final state = EmptyState(
      icon: Icons.groups_outlined,
      illustration: hasFollows ? null : grisnirWaitingOrNull(),
      title: !hasFollows
          ? l10n.feedEmptyTitle
          : filtered
              ? l10n.feedNoMatchesTitle
              : l10n.feedNoActivityTitle,
      body: !hasFollows
          ? l10n.feedEmptyBody
          : filtered
              ? l10n.feedNoMatchesBody
              : l10n.feedNoActivityBody,
      ctaLabel: filtered ? l10n.feedClearFilters : l10n.feedFindPeople,
      ctaIcon: filtered ? Icons.filter_alt_off : Icons.person_search,
      onCta: filtered
          ? () => _refilter(() {
                _authorFilter = 'all';
                _activityFilter = 'all';
              })
          : () => openSocialSurface(
                context,
                SocialTab.people,
                fallbackName: ScreenName.people,
                fallback: () => PeopleScreen(api: widget.api),
              ),
    );
    if (hasFollows) return state;
    return SingleChildScrollView(
      child: Column(
        children: [
          state,
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            child: NearYouSection(
              api: widget.api,
              knownPlace: widget.nearYouPlace,
            ),
          ),
        ],
      ),
    );
  }
}

/// A highlight row: who earned what, when, and the badge. One tap target
/// opening the person's badges.
class _HighlightCard extends StatelessWidget {
  final FeedHighlight highlight;
  final VoidCallback onTap;

  const _HighlightCard(
      {super.key, required this.highlight, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final lead = highlight.awards.first;
    final name = lead.authorName ?? l10n.badgesARunner;
    final count = highlight.awards.length;
    String label(BadgeAwardEntry a) =>
        badgeLabelFor(l10n, a.badge.badgeKey, a.badge.tier);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return ListCard.flush(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              children: [
                IdentityAvatar(
                  seed: lead.authorId,
                  name: lead.authorName,
                  size: 32,
                  imageUrl: lead.authorAvatarUrl,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n.badgesFeedEarned(count, name, label(lead)),
                        style: theme.textTheme.bodyMedium,
                      ),
                      if (count > 1)
                        Text(
                          highlight.awards.map(label).join(' · '),
                          style: muted,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      Text(
                        fmtRelative(highlight.at,
                            localeToTag(Localizations.localeOf(context))),
                        style: muted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Icon(
                  badgeIconData(
                      tierFor(lead.badge.badgeKey, lead.badge.tier)?.icon ??
                          'military_tech'),
                  size: 24,
                  color: badgeTierColor(lead.badge.tier),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActivityOption {
  final String value;
  final IconData icon;
  const _ActivityOption(this.value, this.icon);
}

class _EntryCard extends StatelessWidget {
  final ApiClient api;
  final FeedEntry entry;

  /// The map is known not to load, so there is no place for it. When it is
  /// asked for again that is out of sight.
  final bool noMap;

  /// Off while the post is the phone's saved copy, whose map waits for the
  /// read to say it is still there, and once this try has failed.
  final bool askForMap;
  final ValueChanged<bool> onMapSettled;
  final EngagementSummary? initialEngagement;
  final VoidCallback onAuthorTap;
  final VoidCallback onCardTap;

  const _EntryCard({
    super.key,
    required this.api,
    required this.entry,
    required this.initialEngagement,
    required this.noMap,
    required this.askForMap,
    required this.onMapSettled,
    required this.onAuthorTap,
    required this.onCardTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final activity = ActivityType.fromName(entry.run.activityType);
    final hasMap = entry.run.trackUrl?.isNotEmpty ?? false;
    final map = !hasMap || !askForMap
        ? null
        : RunTrackPreview(
            runId: entry.run.id,
            trackUrl: entry.run.trackUrl,
            api: api,
            ownerUserId: entry.author.id,
            onSettled: onMapSettled,
            askAgain: noMap,
          );
    return ListCard.flush(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header — author row
          InkWell(
            onTap: onAuthorTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  IdentityAvatar(
                    seed: entry.author.id,
                    name: entry.author.displayName,
                    size: 32,
                    imageUrl: entry.author.avatarUrl,
                  ),
                  const SizedBox(width: 10),
                  // The time sits under the name rather than beside it: at
                  // 2x text on a 320 dp phone the two side by side ran 71 dp
                  // past the card (issue #1374).
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.author.displayName ??
                              AppLocalizations.of(context).feedRunnerFallback,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          fmtRelative(entry.run.startedAt,
                              localeToTag(Localizations.localeOf(context))),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          // Track thumbnail — banner-style preview of the run shape so
          // the card's most distinctive signal sits above the fold.
          // The thumbnail opens the run, as the stats row below does; the
          // stats row is the one a screen reader stops on, named by what it
          // reads, so this one is not a second unnamed "button" (#1374
          // A11Y-12).
          if (noMap && map != null) Offstage(child: map),
          if (hasMap && !noMap) ...[
            ExcludeSemantics(
              key: const Key('feedCardTrackThumb'),
              child: InkWell(
                onTap: onCardTap,
                child: Container(
                  height: 120,
                  color: theme.colorScheme.surfaceContainerHighest,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: map,
                ),
              ),
            ),
            const Divider(height: 1),
          ],
          // Stats — distance / time / pace; tap opens PublicRunScreen.
          InkWell(
            onTap: onCardTap,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
              // Expanded, not spaceAround: an intrinsically-sized cell has no
              // bound for its FittedBox to scale against, so a long value
              // overflowed the card instead of shrinking.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _ActivityHeading(
                    icon: activity.icon,
                    title: activityTypeLabel(l10n, activity),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: _Stat(
                          label: AppLocalizations.of(context).runStatDistance,
                          value: formatDistanceForPref(entry.run.distanceM),
                        ),
                      ),
                      Expanded(
                        child: _Stat(
                          label: AppLocalizations.of(context).runStatTime,
                          value:
                              formatEffortTime(entry.run.durationS.toDouble()),
                        ),
                      ),
                      Expanded(
                        child: _Stat(
                          label: activity.usesSpeed
                              ? l10n.runStatSpeed
                              : l10n.runStatPace,
                          value: _fmtPace(activity, entry.run.distanceM,
                              entry.run.durationS),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          // Kudos / comment chips. Stateful so toggling kudos rebuilds
          // only this footer instead of the parent FeedScreen and every
          // other visible card.
          _EngagementFooter(
            api: api,
            runId: entry.run.id,
            initialEngagement: initialEngagement,
            onCommentTap: onCardTap,
          ),
        ],
      ),
    );
  }

  /// Pace, or speed for a ride, as the page the card opens shows it.
  static String _fmtPace(ActivityType activity, double metres, int durationS) {
    if (metres <= 0 || durationS <= 0) return '—';
    final secPerKm = durationS / (metres / 1000);
    return activity.usesSpeed
        ? '${UnitFormat.speed(secPerKm, activeDistanceUnit)} '
            '${UnitFormat.speedLabel(activeDistanceUnit)}'
        : formatPaceForPref(secPerKm);
  }
}

/// What a feed card is of: an icon and its name, the same line on a run card
/// and a lift card.
class _ActivityHeading extends StatelessWidget {
  final IconData icon;
  final String title;

  const _ActivityHeading({required this.icon, required this.title});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Icon(icon, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _EngagementFooter extends StatefulWidget {
  final ApiClient api;
  final String runId;
  final EngagementSummary? initialEngagement;
  final VoidCallback? onCommentTap;

  const _EngagementFooter({
    required this.api,
    required this.runId,
    required this.initialEngagement,
    this.onCommentTap,
  });

  @override
  State<_EngagementFooter> createState() => _EngagementFooterState();
}

class _EngagementFooterState extends State<_EngagementFooter> {
  // Start-aligned so the icon holds its place whether or not a count has
  // arrived beside it.
  static final _countButtonStyle =
      TextButton.styleFrom(alignment: AlignmentDirectional.centerStart);

  // Null until the counts are known: the card shows no number rather than a
  // 0 that the read then corrects.
  EngagementSummary? _eng;

  /// What the heart shows while a tap made without counts is being sent.
  bool? _sending;
  bool _busy = false;

  final _cache = EngagementCache.instance;

  /// Sets [_eng] and shares it, so the run's own page and this card agree.
  set _engagement(EngagementSummary eng) {
    _eng = eng;
    _cache.put(widget.api.userId, widget.runId, eng);
  }

  @override
  void initState() {
    super.initState();
    // A change made on the run's own page since the feed loaded is newer
    // than the feed's copy (issue #1374 NS-9).
    _eng = _cache.of(widget.api.userId, widget.runId) ??
        widget.initialEngagement;
    _cache.addListener(_onCache);
  }

  @override
  void dispose() {
    _cache.removeListener(_onCache);
    super.dispose();
  }

  void _onCache() {
    if (_busy || !mounted) return;
    setState(() => _eng = _cache.of(widget.api.userId, widget.runId) ?? _eng);
  }

  @override
  void didUpdateWidget(_EngagementFooter old) {
    super.didUpdateWidget(old);
    // Pick up a fresher engagement value pushed by the parent (e.g. when
    // the feed reloads) — but only if the user hasn't toggled locally
    // since, in which case our optimistic state is the truth.
    final fresh = widget.initialEngagement;
    if (!_busy && fresh != null && fresh != old.initialEngagement) {
      // The feed shares what it reads first, so the cache has the same counts,
      // with any kudos given from here while they were being read.
      _eng = _cache.of(widget.api.userId, widget.runId) ?? fresh;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final prev = _eng;
    if (prev == null) return _toggleUncounted();
    setState(() {
      _busy = true;
      _engagement = EngagementSummary(
        kudosCount: prev.viewerHasKudos
            ? (prev.kudosCount - 1).clamp(0, 1 << 30)
            : prev.kudosCount + 1,
        viewerHasKudos: !prev.viewerHasKudos,
        commentCount: prev.commentCount,
      );
    });
    try {
      final changed = prev.viewerHasKudos
          ? await widget.api.rescindKudos(widget.runId)
          : await widget.api.giveKudos(widget.runId);
      // A no-op (the server already matched the new state — kudos given
      // / removed from another tab against a stale local flag) means the
      // optimistic +/-1 was wrong: the flag is right but the count drifted.
      // Undo the count delta while keeping the corrected flag.
      if (!changed && mounted) {
        setState(() => _engagement = EngagementSummary(
              kudosCount: prev.kudosCount,
              viewerHasKudos: !prev.viewerHasKudos,
              commentCount: prev.commentCount,
            ));
      }
    } catch (e) {
      debugPrint('feed kudos update failed: $e');
      if (!mounted) return;
      setState(() => _engagement = prev);
      showTopBanner(
          context, AppLocalizations.of(context).feedKudosUpdateFailed(friendlyError(AppLocalizations.of(context), e)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// A tap while the counts are unknown. Giving kudos twice is one kudos on
  /// the server, so a heart nothing is known about is always a give; only
  /// kudos known to be there is taken back. The number stays hidden until it
  /// is known.
  Future<void> _toggleUncounted() async {
    final viewer = widget.api.userId;
    final give = !(_cache.ownKudos(viewer, widget.runId) ?? false);
    setState(() {
      _busy = true;
      _sending = give;
    });
    Object? error;
    try {
      final changed = give
          ? await widget.api.giveKudos(widget.runId)
          : await widget.api.rescindKudos(widget.runId);
      // Kept even when the card has scrolled away, but not for an account
      // that has signed out since.
      if (widget.api.userId == viewer) {
        _cache.putOwnKudos(viewer, widget.runId, given: give, changed: changed);
      }
    } catch (e) {
      debugPrint('feed kudos update failed: $e');
      error = e;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _sending = null;
      _eng = _cache.of(viewer, widget.runId);
    });
    if (error != null) {
      final l10n = AppLocalizations.of(context);
      showTopBanner(
          context, l10n.feedKudosUpdateFailed(friendlyError(l10n, error)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final eng = _eng;
    final hasKudos = _sending ??
        eng?.viewerHasKudos ??
        _cache.ownKudos(widget.api.userId, widget.runId) ??
        false;
    return Padding(
      // 4 plus the text button's own 12 puts the heart on the card's 16.
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      child: Row(
        children: [
          Semantics(
            excludeSemantics: true,
            onTap: _busy ? null : _toggle,
            value: eng == null ? null : '${eng.kudosCount}',
            button: true,
            label: hasKudos
                ? AppLocalizations.of(context).kudosRemoveLabel
                : AppLocalizations.of(context).kudosGiveLabel,
            child: TextButton.icon(
              style: _countButtonStyle,
              onPressed: _busy ? null : _toggle,
              icon: Icon(
                hasKudos
                    ? Icons.favorite
                    : Icons.favorite_border,
                color: hasKudos
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
                size: 18,
              ),
              label: Text(
                eng == null ? '' : '${eng.kudosCount}',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
          Semantics(
            excludeSemantics: true,
            onTap: widget.onCommentTap,
            value: eng == null ? null : '${eng.commentCount}',
            button: true,
            label: AppLocalizations.of(context).kudosViewCommentsLabel,
            child: TextButton.icon(
              style: _countButtonStyle,
              onPressed: widget.onCommentTap,
              icon: Icon(
                Icons.chat_bubble_outline,
                size: 18,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              label: Text(
                eng == null ? '' : '${eng.commentCount}',
                style: theme.textTheme.bodyMedium,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A public gym workout rendered as a "lift card" — title + set count +
/// total volume, distinct from a run card. Mirrors web's lift-card branch
/// in SocialFeed. No kudos / comments footer (engagement is run-only).
class _LiftEntryCard extends StatelessWidget {
  final LiftFeedEntry entry;
  final VoidCallback onAuthorTap;

  const _LiftEntryCard({
    super.key,
    required this.entry,
    required this.onAuthorTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final title = entry.title?.trim();
    return ListCard.flush(
      margin: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onAuthorTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
              child: Row(
                children: [
                  IdentityAvatar(
                    seed: entry.author.id,
                    name: entry.author.displayName,
                    size: 32,
                    imageUrl: entry.author.avatarUrl,
                  ),
                  const SizedBox(width: 10),
                  // Stacked for the same reason as the run card's header.
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.author.displayName ?? l10n.feedRunnerFallback,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          fmtRelative(entry.startedAt,
                              localeToTag(Localizations.localeOf(context))),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _ActivityHeading(
                  icon: Icons.fitness_center,
                  title: (title == null || title.isEmpty)
                      ? l10n.feedLiftUntitled
                      : title,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _Stat(
                      label: l10n.feedLiftSetsLabel,
                      value: '${entry.setCount}',
                    ),
                    if (entry.volumeKg > 0) ...[
                      const SizedBox(width: 32),
                      _Stat(
                        label: l10n.feedLiftVolume,
                        value: WeightFormat.format(
                            entry.volumeKg, activeWeightUnit),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  const _Stat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // An ultra's value ("104:32:11", "386.24") is far wider than a 5K's,
        // so scale it down to the cell rather than overflow the card.
        // Mirrors _StatBig on run_detail_screen.
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 2),
        Text(
          label.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 0.6,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

