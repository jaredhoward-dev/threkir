import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:ui_kit/ui_kit.dart'
    show AppSpace, EmptyState, ListCard, ListSkeleton, SectionHeader, wrappingChip;

import '../any_time_courses.dart';
import '../backend_timeout.dart';
import '../l10n/gen/app_localizations.dart';
import '../last_browse_fix.dart';
import '../park_collections.dart' show tickedParkIds;
import '../park_course_distance.dart' show courseLapsChip, courseShapeShown;
import '../park_courses.dart' show regionName;
import '../park_map.dart' show parseCoursePreview;
import '../preferences.dart'
    show
        Preferences,
        activePreferences,
        compactDistanceForPref,
        formatEffortTime;
import '../quiet_location.dart';
import '../screens/park_courses_screen.dart';
import '../map_browse.dart' show MapLayerId;
import '../screens/explore_screen.dart' show ExploreScreen;
import '../watch_park_courses.dart' show WatchParkCourses;
import '../screen_names.dart';
import 'collections_strip.dart';

/// How many parks (and searched courses) the section lists in the All view;
/// the Courses view, behind the heading's See all, pages every one by 20.
/// Mirrors `ANY_TIME_LIMIT` on web `/races`.
const int kRunAnyTimeLimit = 8;

/// The "Run any time" half of Races & courses (issue #1352): the parks whose
/// courses a runner can go and do on any day, nearest first once the phone
/// already knows where it is, each opening its park page of courses. A course
/// is listed on its own only when the search finds it by its own name
/// (decisions § 2550). Whenever any park is listed, the heading's Map opens
/// Explore on its Park courses and Races layers, narrowed by the same search,
/// in the All view and the Courses view alike (decisions § 2613, § 2965).
///
/// It loads on its own, so a failed race search never hides it and a failed
/// course read never hides the races above it. This season's records, shown
/// on a searched course, are a second, auxiliary read that only a signed-in
/// runner can make: when it fails the courses still list, without records.
class RunAnyTimeSection extends StatefulWidget {
  final ApiClient api;

  /// Test seam; production reads the quiet browse fix, which never prompts.
  final Stream<Position> Function()? positions;

  /// How many parks, and searched courses, to list; null is the Courses
  /// view, which pages every one by [coursesPageSize] behind a Load more
  /// footer ([anyTimeWindow], issue #1628).
  final int? limit;

  /// Opens the Courses view, offered in the heading beside Map. Null offers
  /// no See all, as in the Courses view itself.
  final VoidCallback? onSeeAll;

  /// The tab's search, already debounced. Every course is loaded, so it is
  /// matched here on the list rather than asked of the server
  /// ([anyTimeSearchHits]: parks by name and place, courses by their own
  /// name).
  final String query;

  /// Empties the search, offered when nothing matches it. Null offers no
  /// way out but the field itself.
  final VoidCallback? onClearQuery;

  /// The tab's course filters (issue #1556), applied to every course before
  /// the search and the order ([courseMatchesFilters]).
  final CourseFilters filters;

  /// Turns every course filter off, offered when they leave nothing.
  final VoidCallback? onClearFilters;

  const RunAnyTimeSection({
    super.key,
    required this.api,
    this.positions,
    this.limit = kRunAnyTimeLimit,
    this.onSeeAll,
    this.query = '',
    this.onClearQuery,
    this.filters = CourseFilters.none,
    this.onClearFilters,
  });

  @override
  State<RunAnyTimeSection> createState() => _RunAnyTimeSectionState();
}

typedef _Entry = ({ParkListing park, ParkCourseSummary course});
typedef _Park = ({ParkListing park, List<ParkCourseSummary> courses});

/// What the section lists: the parks and searched courses after [limit] or
/// the Courses view's window, and how many its Load more adds (0: none).
typedef _Listing = ({
  List<OrderedPark<_Park>> parks,
  List<OrderedCourse<_Entry>> courses,
  int more,
});

class _RunAnyTimeSectionState extends State<RunAnyTimeSection> {
  List<_Entry> _courses = const [];

  /// Each course's start by course id, the first point of its stored preview
  /// (decisions § 2706), read once per load rather than per build.
  Map<String, ({double lat, double lng})> _starts = const {};
  bool _loading = true;
  bool _failed = false;
  Map<String, ParkCourseRecord> _records = const {};
  bool _recordsFailed = false;

  /// Until the records answer, a course says nothing about its record rather
  /// than "No time yet", which would be untrue of a course that has one.
  /// Mirrors `recordsLoaded` on web `/races`.
  bool _recordsLoaded = false;

  /// The reader's collection ticks, read once for the collections strip
  /// (decisions § 2939, § 2945). Auxiliary: signed out there is nothing to
  /// read; while the read is out or after it failed it stays null and the
  /// strip shows its titles alone.
  List<ParkCollectionTickRow>? _ticks;

  /// The parks the reader has done (`park_ticks()`, decisions § 2986), for
  /// the park cards' checks, in a collection or not. Its own read, so a
  /// failed one leaves the cards unchecked and the strip as it is.
  Set<String> _ticked = const {};
  ({double lat, double lng})? _origin;

  /// How many parks and searched courses the Courses view has revealed. The
  /// state outlives a pushed park page and a tab switch (the hub keeps the
  /// tab alive), so coming back keeps it; a new search or filter starts
  /// again at the first page.
  int _revealed = coursesPageSize;
  StreamSubscription<Position>? _fixes;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _recallOrigin();
    _loadCourses();
    _loadRecords();
    _loadTicks();
    _readOrigin();
    _lifecycle = AppLifecycleListener(onResume: _readOrigin);
  }

  /// The quiet fix ends with nothing when location or its permission is off,
  /// and this section outlives that: the tab stays built while the runner
  /// turns location on in the shade or in Settings. So it is read again each
  /// time the app comes back, which is also when they may have travelled.
  void _readOrigin() {
    unawaited(_fixes?.cancel());
    try {
      _fixes = (widget.positions ?? quietPositionFixes)().listen(
        (p) {
          if (mounted) {
            setState(() => _origin = (lat: p.latitude, lng: p.longitude));
          }
        },
        onError: (Object e) => debugPrint('run any time: no fix: $e'),
      );
    } catch (e) {
      debugPrint('run any time: location unavailable: $e');
    }
  }

  @override
  void didUpdateWidget(RunAnyTimeSection old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query || old.filters != widget.filters) {
      _revealed = coursesPageSize;
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _fixes?.cancel();
    super.dispose();
  }

  /// A fix can take seconds or never come (permission withheld, location
  /// off, no provider), and the OS's last-known position is gone after a
  /// restart. So the last browse fix this phone read orders the list from
  /// the start, until a fix lands and takes over (decisions § 2914).
  Future<void> _recallOrigin() async {
    final last = await loadLastBrowseFix();
    if (last == null || !mounted || _origin != null) return;
    setState(() => _origin = (lat: last.lat, lng: last.lng));
  }

  Future<void> _loadCourses() async {
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final (parks, courses) = await (
        widget.api.fetchParks(),
        widget.api.fetchAllParkCourses(),
      ).wait.timeout(kBackendLoadTimeout);
      // The whole catalogue: a course on the wrist that was pulled or closed
      // since leaves it, and one still listed is read whole and restated.
      unawaited(WatchParkCourses().catalogueRead(
        courses,
        load: (id) async => (await widget.api
                .fetchParkCourseById(id)
                .timeout(kBackendLoadTimeout))
            ?.course,
      ));
      final byId = {for (final p in parks) p.park.id: p};
      if (!mounted) return;
      setState(() {
        _courses = [
          for (final c in courses)
            if (byId[c.parkId] case final park?)
              (park: park, course: c),
        ];
        _starts = {
          for (final c in courses)
            if (parseCoursePreview(c.preview)?.line.first case final p?)
              c.id: (lat: p.lat, lng: p.lng),
        };
        _loading = false;
      });
    } catch (e) {
      debugPrint('run any time: park courses read failed: $e');
      if (!mounted) return;
      setState(() {
        _failed = true;
        _loading = false;
      });
    }
  }

  Future<void> _loadRecords() async {
    // The board behind the records refuses an anonymous caller, so a
    // signed-out runner gets the courses without the line rather than a
    // failure they can do nothing about.
    if (widget.api.userId == null) return;
    setState(() => _recordsFailed = false);
    try {
      final records = await widget.api
          .fetchParkCourseRecords()
          .timeout(kBackendLoadTimeout);
      if (mounted) {
        setState(() {
          _records = records;
          _recordsLoaded = true;
        });
      }
    } catch (e) {
      debugPrint('run any time: course records read failed: $e');
      if (mounted) setState(() => _recordsFailed = true);
    }
  }

  Future<void> _loadTicks() async {
    if (widget.api.userId == null) {
      _ticks = const [];
      return;
    }
    await Future.wait([_loadCollectionTicks(), _loadParkTicks()]);
  }

  Future<void> _loadCollectionTicks() async {
    try {
      final ticks = await widget.api
          .fetchParkCollectionTicks()
          .timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() => _ticks = ticks);
    } catch (e) {
      // L4: the strip shows its titles alone.
      debugPrint('run any time: collection ticks read failed: $e');
    }
  }

  Future<void> _loadParkTicks() async {
    try {
      final ticks =
          await widget.api.fetchParkTicks().timeout(kBackendLoadTimeout);
      if (!mounted) return;
      setState(() => _ticked = tickedParkIds(ticks));
    } catch (e) {
      // L4: the parks list as they would without it.
      debugPrint('run any time: park ticks read failed: $e');
    }
  }

  AnyTimeCourseKey _key(_Entry e) => AnyTimeCourseKey(
        regionCode: e.park.park.regionCode,
        parkName: e.park.park.name,
        courseName: e.course.name,
        slug: e.course.slug,
        distanceM: e.course.distanceM,
        status: e.course.status,
        start: _starts[e.course.id],
      );

  /// A list row holds the course's preview, not its line, so the course
  /// screen reads the course whole for itself (decisions § 2706).
  void _open(_Entry e) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.parkCourse.settings,
          builder: (_) => ParkCourseScreen.byId(
            api: widget.api,
            listing: e.park,
            courseId: e.course.id,
            name: e.course.name,
          ),
        ),
      );

  void _openPark(ParkListing park) => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.park.settings,
          builder: (_) => ParkScreen(api: widget.api, listing: park),
        ),
      );

  void _openMap() => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.explore.settings,
          builder: (_) => ExploreScreen(
            apiClient: widget.api,
            preferences: activePreferences ?? Preferences(),
            initialLayers: const [MapLayerId.parks, MapLayerId.races],
            initialQuery: widget.query,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final listing = _loading || _failed ? null : _listing();
    // A sliver, not a Column: the Courses view lists every park, each card a
    // live tile map, and a Column mounted all of them at once, which ran a
    // phone out of memory (PR #1517). A sliver list builds only the rows near
    // the viewport.
    return SliverMainAxisGroup(
      key: const Key('races-any-time'),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
            child: SectionHeader.title(
              label: l10n.racesSectionAnyTime,
              // The way to the parks map, whenever there is a park to put on
              // it: a cut list and a whole one alike (decisions § 2613).
              trailing: listing != null && _courses.isNotEmpty
                  ? Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.onSeeAll case final onSeeAll?)
                          TextButton(
                            key: const Key('races-any-time-see-all'),
                            onPressed: onSeeAll,
                            child: Text(l10n.racesAnyTimeSeeAll),
                          ),
                        TextButton.icon(
                          key: const Key('races-any-time-map'),
                          onPressed: _openMap,
                          icon: const Icon(Icons.map_outlined),
                          label: Text(
                            l10n.racesAnyTimeMap,
                            semanticsLabel: l10n.parksMapLabel,
                          ),
                        ),
                      ],
                    )
                  : null,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: CollectionsStrip(api: widget.api, ticks: _ticks),
        ),
        SliverList(
          delegate: SliverChildListDelegate(_body(l10n, theme, listing)),
        ),
      ],
    );
  }

  AnyTimeParkKey _parkKey(_Park p) {
    final park = p.park.park;
    final lat = park.centroidLat;
    final lng = park.centroidLng;
    return AnyTimeParkKey(
      regionCode: park.regionCode,
      parkName: park.name,
      slug: park.slug,
      allClosed: p.courses.every((c) => c.status == 'closed'),
      starts: [for (final c in p.courses) ?_starts[c.id]],
      location: lat != null && lng != null ? (lat: lat, lng: lng) : null,
    );
  }

  /// The parks the search keeps (every one when there is none) and the
  /// courses it finds by their own name, each in order and cut to [limit].
  _Listing _listing() {
    final filters = widget.filters;
    final kept = courseFilterCount(filters) == 0
        ? _courses
        : [
            for (final e in _courses)
              if (courseMatchesFilters(
                CourseFacets(
                  distanceM: e.course.distanceM,
                  surface: e.course.surface,
                  shape: e.course.courseShape,
                  status: e.course.status,
                ),
                filters,
              ))
                e,
          ];
    final hits = anyTimeSearchHits(
      kept,
      (e) => AnyTimeSearchView(
        parkId: e.park.park.id,
        courseName: e.course.name,
        parkName: e.park.park.name,
        regionCode: e.park.park.regionCode,
      ),
      parkSearchTerms(widget.query),
    );
    final byPark = <String, _Park>{};
    for (final e in kept) {
      byPark
          .putIfAbsent(e.park.park.id, () => (park: e.park, courses: []))
          .courses
          .add(e.course);
    }
    final parks = orderAnyTimeParks(
      [for (final id in hits.parkIds) ?byPark[id]],
      _parkKey,
      _origin,
    );
    final courses = orderAnyTimeCourses(hits.courses, _key, _origin);
    final limit = widget.limit;
    if (limit != null) {
      return (
        parks: parks.take(limit).toList(),
        courses: courses.take(limit).toList(),
        more: 0,
      );
    }
    final window = anyTimeWindow(parks.length, courses.length, _revealed);
    return (
      parks: parks.take(window.parks).toList(),
      courses: courses.take(window.courses).toList(),
      more: window.more,
    );
  }

  List<Widget> _body(
      AppLocalizations l10n, ThemeData theme, _Listing? listing) {
    if (_loading) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ListSkeleton.section(label: l10n.parksLoading, rows: 3),
        ),
      ];
    }
    if (_failed) {
      return [
        _InlineFailure(
          key: const Key('races-any-time-error'),
          message: l10n.parksLoadFailed,
          retry: l10n.parksRetry,
          onRetry: _loadCourses,
        ),
      ];
    }
    final parks = listing!.parks;
    final ordered = listing.courses;
    final empty = parks.isEmpty && ordered.isEmpty;
    if (empty && courseFilterCount(widget.filters) > 0) {
      return [
        EmptyState(
          key: const Key('races-any-time-no-filter-match'),
          icon: Icons.filter_alt_off,
          title: l10n.racesAnyTimeNoFilterMatch,
          ctaLabel: widget.onClearFilters == null
              ? null
              : l10n.racesClearCourseFilters,
          ctaIcon: Icons.close,
          onCta: widget.onClearFilters,
        ),
      ];
    }
    if (empty && widget.query.trim().isNotEmpty) {
      return [
        EmptyState(
          key: const Key('races-any-time-no-match'),
          icon: Icons.search_off,
          title: l10n.racesAnyTimeNoMatch(widget.query.trim()),
          ctaLabel: widget.onClearQuery == null ? null : l10n.commonClearSearch,
          ctaIcon: Icons.close,
          onCta: widget.onClearQuery,
        ),
      ];
    }
    if (empty) {
      return [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(l10n.parksEmpty, key: const Key('races-any-time-empty')),
        ),
      ];
    }
    final signedIn = widget.api.userId != null;
    return [
      // A sub-heading only when a search lists courses beside the parks.
      if (parks.isNotEmpty && ordered.isNotEmpty)
        _SubHeading(l10n.racesAnyTimeParks),
      for (final row in parks)
        Padding(
          key: ValueKey('races-any-time-park-${row.park.park.park.id}'),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ParkCard(
                listing: row.park.park,
                courses: row.park.courses,
                done: _ticked.contains(row.park.park.park.id),
                onTap: () => _openPark(row.park.park),
              ),
              if (row.awayM case final away?)
                Padding(
                  padding: const EdgeInsets.only(top: 2, left: 4),
                  child: Text(
                    l10n.racesAnyTimeAway(compactDistanceForPref(away)),
                    key: ValueKey(
                        'races-any-time-park-away-${row.park.park.park.id}'),
                    style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
      if (ordered.isNotEmpty) _SubHeading(l10n.racesShowCourses),
      if (_recordsFailed && ordered.isNotEmpty)
        _InlineFailure(
          key: const Key('races-any-time-records-failed'),
          message: l10n.racesAnyTimeFastestFailed,
          retry: l10n.parksRetry,
          onRetry: _loadRecords,
        ),
      for (final row in ordered)
        _CourseCard(
          entry: row.course,
          awayM: row.awayM,
          record: _records[row.course.course.id],
          showRecord: signedIn && _recordsLoaded,
          onTap: () => _open(row.course),
          onOpenPark: () => _openPark(row.course.park),
        ),
      if (listing.more > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Center(
            child: OutlinedButton(
              key: const Key('races-any-time-load-more'),
              onPressed: () => setState(() => _revealed =
                  parks.length + ordered.length + coursesPageSize),
              child: Text(l10n.racesAnyTimeLoadMore(listing.more)),
            ),
          ),
        ),
    ];
  }
}

class _CourseCard extends StatelessWidget {
  final _Entry entry;
  final double? awayM;
  final ParkCourseRecord? record;
  final bool showRecord;
  final VoidCallback onTap;
  final VoidCallback onOpenPark;

  const _CourseCard({
    required this.entry,
    required this.awayM,
    required this.record,
    required this.showRecord,
    required this.onTap,
    required this.onOpenPark,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final park = entry.park.park;
    final course = entry.course;
    final laps = courseLapsChip(course.laps);
    final pills = [
      if (laps != null)
        courseFactPill(
          context,
          l10n.parksCourseLaps(laps),
          key: ValueKey('races-any-time-laps-${course.id}'),
        ),
      if (courseShapeShown(course.courseShape))
        courseFactPill(context, courseShapeLabel(l10n, course.courseShape)),
    ];
    final meta = [
      courseDistanceForPref(course.distanceM),
      if (awayM case final away?)
        l10n.racesAnyTimeAway(compactDistanceForPref(away)),
    ].join(' · ');
    final r = record;
    final recordLine = !showRecord
        ? null
        : r == null
            ? l10n.racesAnyTimeNoTimeYet
            : r.displayName != null && r.displayName!.trim().isNotEmpty
                ? l10n.racesAnyTimeFastestBy('${r.season}',
                    formatEffortTime(r.timeSeconds), r.displayName!)
                : l10n.racesAnyTimeFastest(
                    '${r.season}', formatEffortTime(r.timeSeconds));
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    // The content form, not ListCard.row: the park name is a link of its own
    // inside the card, which a row would merge into the card's label.
    return ListCard(
      key: ValueKey('races-any-time-course-${course.id}'),
      margin: ListCard.listMargin,
      dense: true,
      onTap: onTap,
      child: Row(
        children: [
          Icon(Icons.park_outlined, color: theme.colorScheme.onSurfaceVariant),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.name,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w600),
                ),
                ParkNameLink(
                  key: ValueKey('races-any-time-park-link-${course.id}'),
                  label: '${park.name}, ${regionName(park.regionCode)}',
                  onTap: onOpenPark,
                ),
                Text(meta, style: muted),
                if (pills.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpace.xs),
                    child: Wrap(spacing: 6, runSpacing: 4, children: pills),
                  ),
                if (recordLine != null) Text(recordLine),
              ],
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          if (course.status == 'open')
            Icon(
              Icons.chevron_right,
              color: theme.colorScheme.onSurfaceVariant,
            )
          else
            Flexible(
              child: wrappingChip(context,
                  label: courseStatusLabel(l10n, course.status)),
            ),
        ],
      ),
    );
  }
}

class _SubHeading extends StatelessWidget {
  final String label;

  const _SubHeading(this.label);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Semantics(
          header: true,
          child: Text(label, style: Theme.of(context).textTheme.titleSmall),
        ),
      );
}

class _InlineFailure extends StatelessWidget {
  final String message;
  final String retry;
  final VoidCallback onRetry;

  const _InlineFailure({
    super.key,
    required this.message,
    required this.retry,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 8,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(message, style: theme.textTheme.bodyMedium),
          ),
          OutlinedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(retry),
          ),
        ],
      ),
    );
  }
}
