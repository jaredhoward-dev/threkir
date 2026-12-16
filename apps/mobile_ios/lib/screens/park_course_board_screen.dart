import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../a11y_announce.dart';
import '../adaptive_width.dart';
import '../backend_timeout.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../park_courses.dart';
import '../preferences.dart';
import '../screen_names.dart';
import '../widgets/board_flag_dialog.dart';
import '../widgets/error_state.dart';
import '../widgets/head_to_head_card.dart' show showHeadToHeadSheet;
import '../widgets/help_button.dart';
import '../widgets/old_match_note.dart';
import '../widgets/sign_in_required_state.dart';
import '../widgets/top_banner.dart';
import '../widgets/verified_effort_badge.dart';
import 'park_courses_screen.dart';

enum ParkBoardKind { fastest, completions }

/// The most rows a board lists; a runner placed past them gets their own
/// place on a line under the list.
const int _kBoardRows = 50;

/// A park course's fastest and most-completions boards for a month, this year
/// or all time, opened from the course page's leaderboard card, from a
/// month-close notice and from a run's course chip (decisions § 3003). Web
/// keeps the same boards on the course page, where its card jumps to them.
class ParkCourseBoardScreen extends StatefulWidget {
  final ApiClient? api;
  final ParkListing listing;
  final ParkCourseListing course;

  /// Opened from the course's own page, so the course link goes back there
  /// rather than stacking a second copy of it.
  final bool fromCourse;

  /// The period to open on, as a month-close notice opens on its month; null
  /// opens on this year. Web carries it as `?period=`.
  final BoardPeriod? initialPeriod;

  const ParkCourseBoardScreen({
    super.key,
    required this.api,
    required this.listing,
    required this.course,
    this.fromCourse = false,
    this.initialPeriod,
  });

  @override
  State<ParkCourseBoardScreen> createState() => _ParkCourseBoardScreenState();
}

class _ParkCourseBoardScreenState extends State<ParkCourseBoardScreen> {
  ParkBoardKind _kind = ParkBoardKind.fastest;
  late BoardPeriod _period =
      widget.initialPeriod ?? BoardPeriod.year(widget.listing.season);
  String? _gender;
  String? _ageBand;
  List<GlobalSegmentLeaderboardEntry>? _fastest;
  List<GlobalSegmentCompletionsEntry>? _completions;
  bool _boardFailed = false;

  /// Whether nobody has a time on this course at all, in any season. Null
  /// until known. While true the board is an invitation and its controls stay
  /// hidden, since there is nothing for them to sort or filter.
  bool? _neverRun;

  ParkNow get _parkNow =>
      (season: widget.listing.season, month: widget.listing.month);

  bool get _defaultSelection =>
      _kind == ParkBoardKind.fastest &&
      _period.kind == BoardPeriodKind.year &&
      _gender == null &&
      _ageBand == null;

  void _setPeriod(BoardPeriod next) {
    setState(() => _period = next);
    _refreshBoard();
  }

  ({int rank, double seconds, bool verified})? _myPlace;

  @override
  void initState() {
    super.initState();
    _refreshBoard();
  }

  /// Bumped by every board read; a read that lands after a newer one began
  /// is dropped, so a slow board never shows under a newer pick.
  int _boardRead = 0;

  /// Whether a board has already loaded on this screen. The kind, the period
  /// and the filters each clear the list to "Loading…" and refill it in
  /// place, so every board after the first says how many it shows (WCAG
  /// 4.1.3, web's `park-board-status`); the first is part of the screen.
  bool _boardShown = false;

  void _settleBoard(int n) {
    if (_boardShown) {
      announceForAccessibility(
          context, AppLocalizations.of(context).parksBoardStatus(n));
    }
    _boardShown = true;
  }

  Future<void> _refreshBoard() async {
    final api = widget.api;
    if (api == null || api.userId == null) return;
    final read = ++_boardRead;
    setState(() {
      _fastest = null;
      _completions = null;
      _myPlace = null;
      _boardFailed = false;
    });
    final segmentId = widget.course.segment.id;
    final args = boardPeriodArgs(_period);
    try {
      if (_kind == ParkBoardKind.fastest) {
        final board = await api
            .fetchGlobalSegmentLeaderboard(
              segmentId,
              gender: _gender,
              ageBand: _ageBand,
              season: args.season,
              month: args.month,
              limit: _kBoardRows,
            )
            .timeout(kBackendLoadTimeout);
        if (!mounted || read != _boardRead) return;
        setState(() {
          _fastest = board;
          if (board.isNotEmpty) _neverRun = false;
        });
        _settleBoard(board.length);
        if (board.length >= _kBoardRows &&
            !board.any((e) => e.effort.userId == api.userId)) {
          unawaited(_readMyPlace(read));
        }
        if (board.isEmpty && _defaultSelection && _neverRun == null) {
          await _checkNeverRun();
        }
      } else {
        final board = await api
            .fetchGlobalSegmentCompletions(
              segmentId,
              season: args.season,
              month: args.month,
            )
            .timeout(kBackendLoadTimeout);
        if (!mounted || read != _boardRead) return;
        setState(() => _completions = board);
        _settleBoard(board.length);
      }
    } catch (_) {
      if (!mounted || read != _boardRead) return;
      setState(() => _boardFailed = true);
    }
  }

  /// An empty board this season can still have times from earlier ones; the
  /// all-time completions board says whether anyone has ever run the course.
  /// A failed check keeps the controls, which still work.
  Future<void> _checkNeverRun() async {
    final api = widget.api;
    if (api == null) return;
    try {
      final all = await api
          .fetchGlobalSegmentCompletions(
            widget.course.segment.id,
            season: null,
            limit: 1,
          )
          .timeout(kBackendLoadTimeout);
      if (mounted) setState(() => _neverRun = all.isEmpty);
    } catch (e) {
      debugPrint('park course: all-time check failed: $e');
      if (mounted) setState(() => _neverRun = false);
    }
  }

  /// The runner's own place when the rows listed stop short of it. The board
  /// stands without it, so a failed read only leaves the line out.
  Future<void> _readMyPlace(int read) async {
    final args = boardPeriodArgs(_period);
    try {
      final standing = await widget.api!
          .fetchGlobalSegmentBoardStanding(
            widget.course.segment.id,
            gender: _gender,
            ageBand: _ageBand,
            season: args.season,
            month: args.month,
          )
          .timeout(kBackendLoadTimeout);
      if (!mounted || read != _boardRead) return;
      setState(() => _myPlace = standing.mine);
    } catch (e) {
      debugPrint('park course board: my place read failed: $e');
    }
  }

  void _openCourse() {
    if (widget.fromCourse) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.parkCourse.settings,
        builder: (_) => ParkCourseScreen(
          api: widget.api,
          listing: widget.listing,
          course: widget.course,
        ),
      ),
    );
  }

  void _setGender(String? v) {
    setState(() => _gender = v);
    _refreshBoard();
  }

  void _setAgeBand(String? v) {
    setState(() => _ageBand = v);
    _refreshBoard();
  }

  void _clearFilters() {
    if (_gender == null && _ageBand == null) return;
    setState(() {
      _gender = null;
      _ageBand = null;
    });
    _refreshBoard();
  }

  List<(String?, String)> _genders(AppLocalizations l10n) => [
        (null, l10n.segmentsPanelAllGenders),
        ('male', l10n.segmentsPanelGenderMen),
        ('female', l10n.segmentsPanelGenderWomen),
      ];

  Future<void> _openFilters() {
    final l10n = AppLocalizations.of(context);
    return showFilterSheet(
      context: context,
      title: l10n.filterBarFilters,
      doneLabel: l10n.filterBarDone,
      resetLabel: l10n.segmentsPanelResetFilters,
      onReset: _clearFilters,
      builder: (_, setSheet) {
        List<Widget> chips(
          List<(String?, String)> options,
          String? selected,
          ValueChanged<String?> onPick,
        ) =>
            [
              for (final (value, label) in options)
                ChoiceChip(
                  label: Text(label),
                  selected: value == selected,
                  onSelected: (_) {
                    onPick(value);
                    setSheet(() {});
                  },
                ),
            ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilterSheetGroup(
              title: l10n.setupGenderLabel,
              chips: chips(_genders(l10n), _gender, _setGender),
            ),
            FilterSheetGroup(
              title: l10n.racesAgeGroup,
              chips: chips(
                [
                  (null, l10n.segmentsPanelAllAges),
                  for (final b in kSegmentAgeBands) (b, b),
                ],
                _ageBand,
                _setAgeBand,
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final name = widget.course.segment.name;
    return PushedPage(
      title: l10n.segmentCatalogueLeaderboard,
      pinned: const [
        HelpButton(routes: ['/parks/[region]/[park]/[course]']),
      ],
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          contentColumn(
            context,
            Semantics(
              explicitChildNodes: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageHeader(title: l10n.segmentCatalogueLeaderboard),
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: DetailParentChip(
                        key: const Key('park-board-course-link'),
                        icon: Icons.route,
                        label: name,
                        onPressed: _openCourse,
                      ),
                    ),
                  ),
                  ..._buildBoards(context, l10n),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _gutter(Widget child) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
        child: child,
      );

  List<Widget> _buildBoards(BuildContext context, AppLocalizations l10n) {
    final api = widget.api;
    if (api == null || api.userId == null) {
      return [
        SizedBox(
          height: 220,
          child: SignInRequiredState(
            api: api,
            message: l10n.parksSignInForBoards,
            onSignedIn: _refreshBoard,
          ),
        ),
      ];
    }
    final theme = Theme.of(context);
    if (_neverRun == true && !_boardFailed) {
      return [
        EmptyState(
          key: const Key('park-board-invitation'),
          icon: Icons.emoji_events_outlined,
          title: l10n.parksBoardEmptyTitle,
        ),
      ];
    }
    final settledEmptyDefault = _defaultSelection &&
        !_boardFailed &&
        _fastest != null &&
        _fastest!.isEmpty &&
        _neverRun == null;
    if (settledEmptyDefault) {
      return [
        _gutter(Text(
          l10n.segmentsPanelLeaderboardLoading,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        )),
      ];
    }
    final fastest = _kind == ParkBoardKind.fastest;
    ActiveFilter active(String label, VoidCallback onRemove) => ActiveFilter(
          label: label,
          onRemove: onRemove,
          removeTooltip: l10n.filterBarRemoveFilter(label),
        );
    // The completions board takes neither filter, so none shows over it.
    final filters = [
      if (fastest && _gender != null)
        active(
          _genders(l10n).firstWhere((g) => g.$1 == _gender).$2,
          () => _setGender(null),
        ),
      if (fastest && _ageBand != null)
        active(_ageBand!, () => _setAgeBand(null)),
    ];
    final period = _period.kind;
    void pickPeriod(BoardPeriodKind kind) => _setPeriod(switch (kind) {
          BoardPeriodKind.month =>
            BoardPeriod.month(widget.listing.season, widget.listing.month),
          BoardPeriodKind.year => BoardPeriod.year(widget.listing.season),
          BoardPeriodKind.all => const BoardPeriod.all(),
        });
    return [
      FilterBar(
        key: const Key('park-board-controls'),
        views: ViewSwitch<ParkBoardKind>(
          key: const Key('park-board-kind'),
          label: l10n.parksBoardKindLabel,
          options: [
            ChoiceChipOption(
              value: ParkBoardKind.fastest,
              label: l10n.parksBoardFastest,
            ),
            ChoiceChipOption(
              value: ParkBoardKind.completions,
              label: l10n.parksBoardCompletions,
            ),
          ],
          selected: _kind,
          onChanged: (k) {
            setState(() => _kind = k);
            _refreshBoard();
          },
        ),
        chipsLabel: l10n.parksBoardSeasonLabel,
        chips: [
          for (final (kind, label) in [
            (BoardPeriodKind.month, l10n.parksPeriodThisMonth),
            (
              BoardPeriodKind.year,
              l10n.parksSeasonThisYear(widget.listing.season)
            ),
            (BoardPeriodKind.all, l10n.parksSeasonAllTime),
          ])
            buildChoiceChip(
              context,
              ChoiceChipOption(value: kind, label: label),
              period,
              pickPeriod,
            ),
        ],
        activeFilters: filters,
        filtersLabel: fastest ? l10n.filterBarFilters : null,
        filtersSemanticLabel:
            filters.isEmpty ? null : l10n.filterBarFiltersCount(filters.length),
        activeFilterCount: filters.length,
        onOpenFilters: fastest ? _openFilters : null,
        trailing: [
          IconButton(
            key: const Key('park-board-compare'),
            tooltip: l10n.headToHeadCompare,
            icon: const Icon(Icons.people_outline),
            onPressed: () => showHeadToHeadSheet(
              context,
              api: api,
              kind: 'global_segment',
              targetId: widget.course.segment.id,
            ),
          ),
        ],
      ),
      if (period == BoardPeriodKind.month)
        _BoardMonthNav(
          key: const Key('park-board-month-nav'),
          period: _period,
          previous: stepBoardMonth(_period, -1, _parkNow),
          next: stepBoardMonth(_period, 1, _parkNow),
          onChanged: _setPeriod,
        ),
      _gutter(Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 4),
          if (fastest && !_boardFailed)
            OldMatchNote(api: api, segment: widget.course.segment),
          ..._boardBody(theme, l10n, api.userId),
        ],
      )),
    ];
  }

  Future<void> _flagEntry(GlobalSegmentLeaderboardEntry e) async {
    final api = widget.api;
    if (api == null) return;
    final l10n = AppLocalizations.of(context);
    final sent = await showBoardFlagDialog(
      context,
      runnerName: e.athlete.displayName ?? l10n.segmentsPanelRunnerFallback,
      timeLabel: formatEffortTime(e.effort.timeSeconds),
      submit: (note) =>
          api.flagSegmentEffort(effortId: e.effort.id, notes: note),
    );
    if (sent && mounted) showTopBanner(context, l10n.boardFlagSent);
  }

  List<Widget> _boardBody(
    ThemeData theme,
    AppLocalizations l10n,
    String? viewerId,
  ) {
    if (_boardFailed) {
      return [
        AppErrorState(message: l10n.parksBoardFailed, onRetry: _refreshBoard),
      ];
    }
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    if (_kind == ParkBoardKind.fastest) {
      final board = _fastest;
      if (board == null) {
        return [Text(l10n.segmentsPanelLeaderboardLoading, style: muted)];
      }
      // The course has times; filters that leave none say so, rather than
      // "run it and yours is the first". The way out is here too, since on a
      // narrow phone the active filter's chip is past the bar's edge.
      if (board.isEmpty && (_gender != null || _ageBand != null)) {
        return [
          Text(
            l10n.segmentsPanelLeaderboardEmptyFiltered,
            key: const Key('park-board-empty-filtered'),
            style: muted,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const Key('park-board-clear-filters'),
              onPressed: _clearFilters,
              child: Text(l10n.segmentsPanelResetFilters),
            ),
          ),
        ];
      }
      if (board.isEmpty) return [Text(l10n.parksNoEfforts, style: muted)];
      return [
        for (final e in board)
          _ParkBoardRow(
            rank: e.rank,
            athlete: e.athlete,
            value: formatEffortTime(e.effort.timeSeconds),
            isViewer: e.effort.userId == viewerId,
            verified: e.verified,
            onFlag: canFlagEntry(e.effort.userId, viewerId)
                ? () => _flagEntry(e)
                : null,
          ),
        if (_myPlace case final mine?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ListCard(
              key: const Key('park-board-my-place'),
              dense: true,
              margin: EdgeInsets.zero,
              selected: true,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.parksBoardMyPlace(
                          '${mine.rank}', formatEffortTime(mine.seconds)),
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  if (mine.verified) const VerifiedEffortBadge(),
                ],
              ),
            ),
          ),
      ];
    }
    final board = _completions;
    if (board == null) {
      return [Text(l10n.segmentsPanelLeaderboardLoading, style: muted)];
    }
    if (board.isEmpty) return [Text(l10n.parksNoEfforts, style: muted)];
    return [
      for (final e in board)
        _ParkBoardRow(
          rank: e.rank,
          athlete: e.athlete,
          value: l10n.parksCompletionDays(e.completions),
          isViewer: e.athlete.id == viewerId,
        ),
    ];
  }
}

/// The month a park course board shows, with arrows to the month before and
/// after; an arrow with no month to go to (past the park's current month, or
/// before the boards' first season) is disabled. Mirrors web's month row.
class _BoardMonthNav extends StatelessWidget {
  final BoardPeriod period;
  final BoardPeriod? previous;
  final BoardPeriod? next;
  final ValueChanged<BoardPeriod> onChanged;

  const _BoardMonthNav({
    super.key,
    required this.period,
    required this.previous,
    required this.next,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final label = formatMonthYear(DateTime(period.season!, period.month!), tag);
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: [
          IconButton(
            key: const Key('park-board-month-prev'),
            tooltip: l10n.parksPeriodPrevMonth,
            onPressed: previous == null ? null : () => onChanged(previous!),
            icon: const Icon(Icons.chevron_left),
          ),
          Expanded(
            child: Semantics(
              liveRegion: true,
              child: Text(
                label,
                key: const Key('park-board-month-label'),
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall,
              ),
            ),
          ),
          IconButton(
            key: const Key('park-board-month-next'),
            tooltip: l10n.parksPeriodNextMonth,
            onPressed: next == null ? null : () => onChanged(next!),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    );
  }
}

class _ParkBoardRow extends StatelessWidget {
  final int rank;
  final PublicProfile athlete;
  final String value;
  final bool isViewer;
  final VoidCallback? onFlag;

  /// The server's verified flag (decisions § 2639); only the fastest board
  /// passes it, a completions count has no single recording to verify.
  final bool verified;

  const _ParkBoardRow({
    required this.rank,
    required this.athlete,
    required this.value,
    required this.isViewer,
    this.onFlag,
    this.verified = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: isViewer
            ? theme.colorScheme.primaryContainer.withValues(alpha: 0.5)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          TextLane(
            width: 32,
            child: Text(
              '#$rank',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          IdentityAvatar(
            seed: athlete.id,
            name: athlete.displayName,
            size: 24,
            imageUrl: athlete.avatarUrl,
          ),
          const SizedBox(width: 8),
          // The "You" marker sits under the name, not beside it: inline at
          // 320 dp and 2x it and the time left the name no width at all.
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  athlete.displayName ?? l10n.segmentsPanelRunnerFallback,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: isViewer ? FontWeight.w700 : null,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isViewer)
                  Text(
                    l10n.navYou,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          if (verified) const VerifiedEffortBadge(),
          if (onFlag != null)
            IconButton(
              key: const Key('board-flag-open'),
              icon: const Icon(Icons.flag_outlined, size: 20),
              tooltip: l10n.boardFlagAction,
              onPressed: onFlag,
            ),
        ],
      ),
    );
  }
}
