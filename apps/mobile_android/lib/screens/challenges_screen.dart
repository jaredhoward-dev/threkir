import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' show ParkCollection;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppInsets, AppSearchField, AppSemanticColors, AppSpace, AsyncView, EmptyState, FilterBar, HubMenuItem, HubTabBody, ListCard, LoadingState, SectionHeader;

import '../backend_timeout.dart';
import '../catalogue_browse.dart' show fold;
import '../challenge_list.dart';
import '../fab_clearance.dart';
import '../l10n/gen/app_localizations.dart';
import '../social_service.dart';
import '../widgets/challenge_form_sheet.dart';
import '../widgets/challenge_progress_bar.dart';
import '../widgets/error_state.dart';
import '../widgets/official_badge.dart';
import '../widgets/top_banner.dart';
import 'challenge_detail_screen.dart';
import '../screen_names.dart';

/// The Social hub's Challenges tab: the challenges the runner joined, with
/// their progress, and the public ones to join. A ui_kit `HubTabBody`, so
/// "Create challenge" is a row behind the hub's ⋮, or behind the ⋮ of the
/// small titled app bar it gets pushed on its own (decisions § 3607).
class ChallengesScreen extends StatefulWidget {
  final SocialService social;
  final ApiClient? api;
  const ChallengesScreen({super.key, required this.social, this.api});

  @override
  State<ChallengesScreen> createState() => _ChallengesScreenState();
}

class _ChallengesScreenState extends State<ChallengesScreen> {
  List<ChallengeView>? _all;
  bool _failed = false;

  /// The park collections the listed challenges are limited to, read only when
  /// one of them has a collection whose name is not held.
  Map<String, ParkCollection> _collections = const {};
  bool _collectionsReading = false;
  bool _collectionsFailed = false;

  /// Stamped when the list lands so every row grades its window against one
  /// instant, instead of each rebuild sampling a slightly different clock.
  DateTime _loadedAt = DateTime.now();

  /// Narrows both sections by title, over the challenges already loaded.
  final _searchCtl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtl.dispose();
    super.dispose();
  }

  bool _matches(ChallengeView c) {
    final q = fold(_query.trim());
    return q.isEmpty || fold(c.title).contains(q);
  }

  void _clearSearch() => setState(() {
        _searchCtl.clear();
        _query = '';
      });

  /// The list can grow (every public challenge plus the runner's own), so
  /// the tab has a search like the other Social tabs (issue #1374).
  FilterBar _filterBar(AppLocalizations l10n) => FilterBar(
        key: const ValueKey('challenges-filter-bar'),
        search: AppSearchField(
          controller: _searchCtl,
          hint: l10n.challengesSearchHint,
          clearTooltip: l10n.commonClearSearch,
          onChanged: (v) => setState(() => _query = v),
        ),
      );

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final rows = await widget.social.fetchChallenges();
      if (!mounted) return;
      setState(() {
        _all = rows;
        _failed = false;
        _loadedAt = DateTime.now();
      });
      _loadCollections();
    } catch (_) {
      if (!mounted) return;
      // A failed reload keeps the list on screen and says so; only a list
      // that never loaded is replaced by the error state.
      final hadRows = _all?.isNotEmpty ?? false;
      setState(() {
        _all ??= const [];
        _failed = true;
      });
      if (hadRows) {
        showTopBanner(
            context, AppLocalizations.of(context).challengesLoadFailed);
      }
    }
  }

  bool get _collectionNameMissing => (_all ?? const []).any((c) =>
      (c.joined || c.isPublic) &&
      c.parkCollectionId != null &&
      !_collections.containsKey(c.parkCollectionId));

  /// L4 auxiliary: the list stands without the names, so a failed read is said
  /// above it and blocks nothing. A collection missing from a list that was
  /// read has been retired, and its challenge keeps the metric's name.
  Future<void> _loadCollections() async {
    if (_collectionsReading || !_collectionNameMissing) return;
    _collectionsReading = true;
    if (_collectionsFailed) setState(() => _collectionsFailed = false);
    try {
      final rows = await (widget.api ?? ApiClient())
          .fetchParkCollections()
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() => _collections = {for (final r in rows) r.id: r});
    } catch (e) {
      debugPrint('challenge list: collection load failed: $e');
      if (mounted) setState(() => _collectionsFailed = true);
    } finally {
      _collectionsReading = false;
    }
  }

  String _rowLabel(AppLocalizations l10n, ChallengeView c) =>
      _collections[c.parkCollectionId]?.title ??
      challengeMetricLabel(l10n, c.metric);

  Future<void> _open(ChallengeView c) => _openById(c.id);

  Future<void> _openById(String id) async {
    await Navigator.of(context).push(MaterialPageRoute(
      settings: ScreenName.challengeDetail.settings,
      builder: (_) => ChallengeDetailScreen(social: widget.social, challengeId: id),
    ));
    if (!mounted) return;
    _load();
  }

  Future<void> _create() async {
    final id = await showChallengeFormSheet(context, social: widget.social);
    if (id == null || !mounted) return;
    await _openById(id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final listed = _all?.where((c) => c.joined || c.isPublic).toList();
    return HubTabBody(
      title: l10n.challengesTitle,
      menu: [
        HubMenuItem(
          itemKey: const ValueKey('challenges-create'),
          label: l10n.challengesCreate,
          description: l10n.challengesCreateHint,
          icon: Icons.add,
          onSelected: _create,
        ),
      ],
      filters: (listed?.isNotEmpty ?? false) ? _filterBar(l10n) : null,
      onRefresh: _load,
      body: AsyncView<List<ChallengeView>>(
        loading: _all == null,
        error: _failed ? l10n.challengesLoadFailed : null,
        data: _all,
        isEmpty: (all) => !all.any((c) => c.joined || c.isPublic),
        loadingState: LoadingState.list(label: l10n.commonLoading),
        errorBuilder: (_, _) =>
            AppErrorState(message: l10n.challengesLoadFailed, onRetry: _load),
        empty: EmptyState(
          icon: Icons.emoji_events_outlined,
          title: l10n.challengesEmpty,
          body: l10n.challengesBrowseEmpty,
          ctaLabel: l10n.challengesCreate,
          ctaIcon: Icons.add,
          onCta: _create,
        ),
        builder: (context, all) {
          final shown = all.where(_matches);
          if (!shown.any((c) => c.joined || c.isPublic)) {
            return EmptyState(
              key: const ValueKey('challenges-no-match'),
              icon: Icons.search_off,
              title: l10n.challengesNoMatch,
              ctaLabel: l10n.commonClearSearch,
              ctaIcon: Icons.clear,
              onCta: _clearSearch,
            );
          }
          return ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(AppInsets.gutter, AppSpace.smPlus,
                AppInsets.gutter, listEndClearance(context)),
            children: [
              if (_collectionsFailed && _collectionNameMissing) ...[
                AppErrorState.inline(
                  key: const ValueKey('challenges-collections-error'),
                  message: l10n.challengesCollectionNamesUnread,
                  onRetry: _loadCollections,
                ),
                const SizedBox(height: AppSpace.sm),
              ],
              _section(
                context,
                l10n.challengesMyChallenges,
                shown.where((c) => c.joined).toList(),
                l10n.challengesEmpty,
                showProgress: true,
              ),
              const SizedBox(height: AppInsets.sectionGap),
              _section(
                context,
                l10n.challengesBrowse,
                shown.where((c) => !c.joined && c.isPublic).toList(),
                l10n.challengesBrowseEmpty,
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _section(BuildContext context, String title, List<ChallengeView> rows, String emptyMsg,
      {bool showProgress = false}) {
    final l10n = AppLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(label: title),
        const SizedBox(height: AppSpace.sm),
        if (rows.isEmpty)
          // One section of two is empty while the other has rows, so this
          // is a row under its heading, not a whole-surface empty state.
          EmptyState.inline(icon: Icons.emoji_events_outlined, title: emptyMsg)
        else
          ...rows.map((c) => ListCard.row(
                title: c.title,
                badge: c.isOfficial ? const OfficialBadge() : null,
                subtitle:
                    '${_rowLabel(l10n, c)} · ${l10n.challengesParticipants(c.participantCount)}',
                meta: showProgress ? _progress(context, c) : null,
                chevron: true,
                onTap: () => _open(c),
              )),
      ],
    );
  }

  /// A joined row's own progress. The value is whatever
  /// `my_active_challenges` reported; a challenge outside that RPC's
  /// live-plus-7-day window has no value at all, and says so — drawing an empty
  /// bar there would state a zero nobody measured.
  Widget _progress(BuildContext context, ChallengeView c) {
    final l10n = AppLocalizations.of(context);
    final hint = TextStyle(color: Theme.of(context).hintColor);
    final progress = myProgressView(
      myValue: c.myValue,
      startsAt: c.startsAt,
      now: _loadedAt,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (progress.state == MyProgressState.unknown)
          Text(l10n.challengesProgressUnavailable, style: hint)
        else
          ChallengeProgressBar(
            metric: c.metric,
            value: progress.value,
            goal: c.goalValue,
            startsAt: c.startsAt,
            endsAt: c.endsAt,
          ),
        if (c.myRank != null || c.completedAt != null) ...[
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.smPlus,
            children: [
              if (c.myRank != null)
                Text(l10n.challengesLeaderboardRank(c.myRank!),
                    style: TextStyle(
                        color: AppSemanticColors.of(context).primaryText,
                        fontWeight: FontWeight.w600)),
              if (c.completedAt != null)
                Text(l10n.challengesBadgeEarned,
                    style: TextStyle(
                        color: AppSemanticColors.of(context).primaryText)),
            ],
          ),
        ],
      ],
    );
  }
}
