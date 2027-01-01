import 'dart:async';

import 'package:core_models/core_models.dart' show DistanceUnit, Waypoint;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppBarAction,
        AppInsets,
        AppMenuButton,
        AppSpace,
        MapBarTitle,
        MapBrowseSheet,
        MapChromeInsets,
        MapFirstPage,
        MapFirstSheet,
        MapSheetController,
        reduceMotion;

import '../gate_crossing.dart' show Gate;
import '../glance_courses.dart';
import '../heatmap_clustering.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/list_format.dart';
import '../map_browse.dart' show MapLayerId;
import '../preferences.dart';
import '../route_surface_label.dart';
import '../run_stats.dart' show haversineMetres;
import '../widgets/explore_map_chrome.dart' show ExploreSelectedCard;
import '../widgets/live_run_map.dart';
import '../widgets/map_pin_dot.dart';
import '../widgets/run_side_panel.dart' show mapSheetSideWidth;

/// What the idle Run page's glance is showing: the runner's place, whether
/// it is a current fix and a weak one, and the course start it holds in view.
typedef RunGlanceView = ({
  double lat,
  double lng,
  bool current,
  bool weak,
  ({double lat, double lng})? keepInView,
});

/// The idle Run page's glance on a map the runner can pan and zoom (issue
/// #1558), opened by the glance's Look around chip or a tap on it: the same
/// place, planned route and course boxes, with the shared control stack
/// (Re-centre and the zoom pair) and the map held north-up. The Run page
/// keeps reading fixes underneath and this map follows them through [view].
/// Back returns to the Run page with nothing changed.
///
/// Given [courses], it also shows the park courses starting near the runner
/// (issue #1630): their starts as Explore's Park courses pins, a sheet that
/// peeks "N courses near you" and opens to the list, nearest first, and a
/// picked course's card whose Run this course loads it into the recorder and
/// returns to the Run page. The menu holds Show course markers and Open in
/// Explore. The read is the one live timing makes, over a wider box; while it
/// runs the sheet says so, and a failed one offers Retry there and leaves the
/// map as it is without courses.
class RunGlanceMapScreen extends StatefulWidget {
  const RunGlanceMapScreen({
    super.key,
    required this.view,
    this.plannedRoute,
    this.offlinePackRouteId,
    this.courseBoxes,
    this.courseWalkIn,
    this.courses,
  });

  final ValueListenable<RunGlanceView?> view;
  final List<Waypoint>? plannedRoute;
  final String? offlinePackRouteId;
  final ({Gate start, Gate finish})? courseBoxes;
  final List<({double lat, double lng})>? courseWalkIn;
  final GlanceCourseSource? courses;

  @override
  State<RunGlanceMapScreen> createState() => _RunGlanceMapScreenState();
}

class _RunGlanceMapScreenState extends State<RunGlanceMapScreen> {
  final MapSheetController _sheet = MapSheetController();

  /// Null until the first read lands; a failed first read leaves it null and
  /// sets [_failed].
  List<GlanceCourse>? _courses;
  bool _failed = false;
  Map<String, double> _bests = const {};
  ({double lat, double lng})? _readAt;
  bool _reading = false;
  int _load = 0;

  GlanceCourse? _picked;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    widget.view.addListener(_onView);
    widget.courses?.preferences.addListener(_onPreferences);
    _onView();
  }

  @override
  void dispose() {
    widget.view.removeListener(_onView);
    widget.courses?.preferences.removeListener(_onPreferences);
    _sheet.dispose();
    super.dispose();
  }

  void _onPreferences() {
    if (mounted) setState(() {});
  }

  /// Reads the courses near the runner on the first place, and again once
  /// they have moved [kGlanceCourseRereadM] from where it last read.
  void _onView() {
    final v = widget.view.value;
    if (widget.courses == null || v == null || _reading) return;
    final at = _readAt;
    if (at != null &&
        haversineMetres(at.lat, at.lng, v.lat, v.lng) < kGlanceCourseRereadM) {
      return;
    }
    unawaited(_read(v.lat, v.lng));
  }

  /// L4: every failure is logged and leaves the map, the runner's place and
  /// whatever courses an earlier read found as they were.
  Future<void> _read(double lat, double lng) async {
    final source = widget.courses;
    if (source == null) return;
    final load = ++_load;
    _reading = true;
    _readAt = (lat: lat, lng: lng);
    try {
      final near = glanceCoursesNear(await source.near(lat, lng), lat, lng);
      if (!mounted || load != _load) return;
      setState(() {
        _failed = false;
        _courses = near;
        final picked = _picked;
        if (picked != null && !near.any((c) => c.id == picked.id)) {
          _picked = null;
        }
      });
      await _readBests(source, near, load);
    } catch (e) {
      debugPrint('look around: nearby courses read failed: $e');
      if (mounted && load == _load && _courses == null) {
        setState(() => _failed = true);
      }
    } finally {
      if (load == _load) _reading = false;
    }
  }

  Future<void> _readBests(
    GlanceCourseSource source,
    List<GlanceCourse> near,
    int load,
  ) async {
    final bests = source.bests;
    if (bests == null || near.isEmpty) return;
    try {
      final read = await bests([for (final c in near) c.listing.segment.id]);
      if (!mounted || load != _load) return;
      setState(() => _bests = read);
    } catch (e) {
      debugPrint('look around: course bests read failed: $e');
    }
  }

  double? _best(GlanceCourse c) => _bests[c.listing.segment.id];

  void _retry() {
    final v = widget.view.value;
    if (v == null || _reading) return;
    setState(() => _failed = false);
    unawaited(_read(v.lat, v.lng));
  }

  /// The credit and the system bar at the foot of a map beside the sheet: at
  /// large text the credit takes two lines, and hid the runner framed there.
  static double _creditFoot(BuildContext map) =>
      MapChromeInsets.of(map).bottom +
      LiveRunMap.controlStackBase(map, MediaQuery.sizeOf(map).width / 2);

  // Raised before the pick is drawn, so the map frames the course above the
  // height the sheet is going to.
  void _raise() => unawaited(_sheet.raiseTo(MapBrowseSheet.listSize,
      reduceMotion: reduceMotion(context)));

  void _pick(GlanceCourse course) {
    _raise();
    setState(() => _picked = course);
  }

  void _showList() {
    _raise();
    setState(() => _picked = null);
  }

  void _closeCard() {
    setState(() => _picked = null);
    unawaited(_sheet.settle(reduceMotion: reduceMotion(context)));
  }

  Future<void> _run(GlanceCourseSource source, GlanceCourse course) async {
    if (_running) return;
    setState(() => _running = true);
    try {
      await source.run(context, course.listing);
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  /// "5.00 km · 40 m ↑ · Trail", as Explore's rows read. Every space inside a
  /// fact is non-breaking, so a raised text scale wraps between facts.
  String _stats(AppLocalizations l10n, DistanceUnit unit, GlanceCourse c) {
    String glued(String s) => s.replaceAll(' ', ' ');
    final s = c.listing.segment;
    final climb = s.elevationM;
    return [
      glued(UnitFormat.distance(s.distanceM, unit)),
      if (climb != null && climb > 0)
        glued('${UnitFormat.elevation(climb, unit)} ↑'),
      if (s.surface.isNotEmpty) routeSurfaceLabel(l10n, s.surface),
    ].join(' · ');
  }

  String _away(AppLocalizations l10n, DistanceUnit unit, GlanceCourse c) =>
      l10n.glanceCourseAway(
        UnitFormat.distance(c.distanceM, unit).replaceAll(' ', ' '),
      );

  /// The collapsed sheet, two lines in every state, so nothing moves when
  /// the courses land.
  Widget _peek(
    BuildContext context,
    AppLocalizations l10n,
    DistanceUnit unit,
  ) {
    final theme = Theme.of(context);
    final courses = _courses;
    final radius = UnitFormat.distance(kGlanceCourseRadiusM, unit);
    final open = courses != null && courses.isNotEmpty;
    final text = Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppInsets.gutter),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            courses != null
                ? l10n.glanceCoursesCount(courses.length)
                : _failed
                ? l10n.parksLoadFailed
                : l10n.parksLoading,
            key: const ValueKey('glance-courses-count'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            courses != null && courses.isEmpty
                ? l10n.glanceCoursesNoneHint
                : l10n.glanceCoursesWithin(radius),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    if (_failed && courses == null) {
      return Row(
        children: [
          Expanded(child: text),
          TextButton(
            key: const ValueKey('glance-courses-retry'),
            onPressed: _retry,
            child: Text(l10n.errorStateRetry),
          ),
          const SizedBox(width: AppSpace.sm),
        ],
      );
    }
    // Beside the map the list is already open under the count.
    return Builder(
      builder: (context) {
        final opens = open && !_sheet.beside;
        return Semantics(
          button: opens,
          child: InkWell(
            key: const ValueKey('glance-courses-peek'),
            onTap: opens ? _showList : null,
            child: text,
          ),
        );
      },
    );
  }

  List<Widget> _listSlivers(
    BuildContext context,
    AppLocalizations l10n,
    DistanceUnit unit,
    List<GlanceCourse> courses,
  ) {
    final theme = Theme.of(context);
    final dark = currentBasemapIsDark(context);
    return [
      SliverList.list(
        children: [
          for (final c in courses)
            ListTile(
              key: ValueKey('glance-course-row-${c.id}'),
              leading: MapLayerDot(
                colour: mapLayerColour(
                  theme.colorScheme,
                  MapLayerId.parks,
                  dark: dark,
                ),
              ),
              title: Text(c.name, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                [
                  '${_away(l10n, unit, c)} · ${_stats(l10n, unit, c)}',
                  if (_best(c) case final best?)
                    l10n.glanceCourseYourBest(formatEffortTime(best)),
                ].join('\n'),
              ),
              isThreeLine: _best(c) != null,
              onTap: () => _pick(c),
            ),
        ],
      ),
    ];
  }

  List<Widget> _cardSlivers(
    BuildContext context,
    AppLocalizations l10n,
    DistanceUnit unit,
    GlanceCourseSource source,
    GlanceCourse c,
  ) {
    final best = _best(c);
    final openCourse = source.openCourse;
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppInsets.gutter,
            0,
            AppInsets.gutter,
            AppSpace.md,
          ),
          child: ExploreSelectedCard(
            key: ValueKey('glance-course-card-${c.id}'),
            name: c.name,
            done: best != null,
            detail: [
              _away(l10n, unit, c),
              if (best != null)
                l10n.glanceCourseYourBest(formatEffortTime(best)),
            ].join(' · '),
            stats: _stats(l10n, unit, c),
            onOpen: openCourse == null
                ? null
                : () => openCourse(context, c.listing),
            onClose: _closeCard,
            actions: [
              FilledButton.icon(
                key: const ValueKey('glance-course-run'),
                onPressed: _running || c.listing.course.routeId == null
                    ? null
                    : () => _run(source, c),
                icon: _running
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.directions_run),
                label: Text(l10n.parksRunThisCourse),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final source = widget.courses;
    final courses = _courses;
    final unit = source?.preferences.unit ?? DistanceUnit.km;
    final markersOn = source?.preferences.glanceCourseMarkers ?? false;
    final picked = _picked;
    final pins = source != null && markersOn && courses != null
        ? courses
        : const <GlanceCourse>[];
    return PopScope(
      canPop: picked == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _closeCard();
      },
      child: MapFirstPage(
        appBar: AppBar(
          title: MapBarTitle(l10n.exploreYourPlace),
          actions: [
            if (source != null)
              AppMenuButton(
                key: const ValueKey('glance-menu'),
                tooltip: l10n.glanceMapMenu,
                actions: [
                  AppBarAction(
                    key: const ValueKey('glance-menu-markers'),
                    icon: Icon(
                      markersOn
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                    ),
                    label: l10n.glanceCourseMarkersShow,
                    description: markersOn
                        ? l10n.glanceCourseMarkersOn
                        : l10n.glanceCourseMarkersOff,
                    onPressed: () => unawaited(
                      source.preferences.setGlanceCourseMarkers(!markersOn),
                    ),
                  ),
                  AppBarAction(
                    key: const ValueKey('glance-menu-explore'),
                    icon: const Icon(Icons.travel_explore),
                    label: l10n.glanceOpenInExplore,
                    description: l10n.glanceOpenInExploreHint,
                    onPressed: () => source.openExplore(context),
                  ),
                ],
              ),
          ],
        ),
        map: ValueListenableBuilder<RunGlanceView?>(
          valueListenable: widget.view,
          builder: (context, v, _) {
            if (v == null) return const SizedBox.expand();
            // A picked course's start is framed with the runner; with none
            // picked, the nearest course's, so its pin is on the map, unless
            // the Run page already frames the planned course's start.
            final framed =
                picked ??
                (v.keepInView == null && pins.isNotEmpty ? pins.first : null);
            final keep = framed == null
                ? v.keepInView
                : (lat: framed.lat, lng: framed.lng);
            return LiveRunMap(
              key: const ValueKey('run-glance-full-map'),
              track: const [],
              currentPosition: Waypoint(lat: v.lat, lng: v.lng),
              plannedRoute: widget.plannedRoute,
              showRouteEnds: true,
              routeArrows: true,
              offlinePackRouteId: widget.offlinePackRouteId,
              courseBoxes: widget.courseBoxes,
              courseWalkIn: widget.courseWalkIn,
              keepInView: keep == null
                  ? null
                  : Waypoint(lat: keep.lat, lng: keep.lng),
              controlStack: true,
              coveredBottom: () =>
                  _sheet.beside ? _creditFoot(context) : _sheet.coveredPx,
              coarsePosition: !v.current,
              weakPosition: v.weak,
              pinLayers: [
                if (pins.isNotEmpty)
                  GlanceCoursePins(
                    courses: pins,
                    picked: picked?.id,
                    done: {
                      for (final c in pins)
                        if (_best(c) != null) c.id,
                    },
                    onPick: _pick,
                    onCluster: (_) => _showList(),
                  ),
              ],
            );
          },
        ),
        // From the first frame: a sheet arriving with the courses pushed the
        // controls up under the reader's thumb.
        sheet: source == null
            ? null
            : MapFirstSheet(
                peek: picked == null ? _peek(context, l10n, unit) : null,
                controller: _sheet,
                sideWidth: mapSheetSideWidth,
                initialSize: MapBrowseSheet.peekSize,
                minSize: MapBrowseSheet.peekSize,
                maxSize: MapBrowseSheet.fullSize,
                snapSizes: const [MapBrowseSheet.listSize],
                slivers: picked == null
                    ? _listSlivers(context, l10n, unit, courses ?? const [])
                    : _cardSlivers(context, l10n, unit, source, picked),
              ),
      ),
    );
  }
}

/// The course starts near the runner as Explore's Park courses pins, a
/// flutter_map layer: grouped as Explore groups them, a done tick where the
/// runner has a time, the picked one larger and the rest faded.
class GlanceCoursePins extends StatelessWidget {
  const GlanceCoursePins({
    super.key,
    required this.courses,
    required this.onPick,
    required this.onCluster,
    this.picked,
    this.done = const {},
  });

  final List<GlanceCourse> courses;
  final String? picked;
  final Set<String> done;
  final ValueChanged<GlanceCourse> onPick;
  final ValueChanged<List<GlanceCourse>> onCluster;

  /// Explore's grouping radius.
  static const double clusterRadiusPx = 44;

  @override
  Widget build(BuildContext context) {
    // L3: pins that cannot be drawn cost their layer, never the map.
    try {
      return _layer(context);
    } catch (e) {
      debugPrint('look around: course pins failed: $e');
      return const SizedBox.shrink();
    }
  }

  Widget _layer(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final dark = currentBasemapIsDark(context);
    final colour = mapLayerColour(
      theme.colorScheme,
      MapLayerId.parks,
      dark: dark,
    );
    final camera = MapCamera.of(context);
    return MarkerLayer(
      key: const ValueKey('glance-course-pins'),
      markers: [
        for (final c in clusterPins<GlanceCourse>(
          items: courses,
          latOf: (i) => i.lat,
          lngOf: (i) => i.lng,
          project: (lat, lng) {
            final o = camera.latLngToScreenOffset(LatLng(lat, lng));
            return (x: o.dx, y: o.dy);
          },
          radiusPx: clusterRadiusPx,
        ))
          Marker(
            point: LatLng(c.lat, c.lng),
            width: 48,
            height: 48,
            child: c.isCluster
                ? Semantics(
                    excludeSemantics: true,
                    button: true,
                    label: l10n.parksCourseCount(c.count),
                    onTap: () => onCluster(c.items),
                    child: GestureDetector(
                      key: ValueKey('glance-course-cluster-${c.first.id}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => onCluster(c.items),
                      child: Opacity(
                        opacity: picked != null ? 0.4 : 1,
                        child: MapPinDot(
                          size: 32,
                          color: colour,
                          child: FittedBox(
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Text(
                                '${c.count}',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: theme.colorScheme.onPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                : _pin(context, l10n, theme, colour, c.first),
          ),
      ],
    );
  }

  Widget _pin(
    BuildContext context,
    AppLocalizations l10n,
    ThemeData theme,
    Color colour,
    GlanceCourse course,
  ) {
    final isPicked = course.id == picked;
    final isDone = done.contains(course.id);
    final tick = isDone
        ? Icon(
            Icons.check,
            key: ValueKey('glance-course-pin-done-${course.id}'),
            size: isPicked ? 18 : 14,
            color: theme.colorScheme.onTertiary,
          )
        : null;
    // semantics-children: the child draws no text, and keeps its own tap
    return Semantics(
      button: true,
      selected: isPicked,
      label: isDone
          ? formatList(l10n, [
              course.name,
              l10n.collectionsUnitDone,
            ], kind: ListKind.plain)
          : course.name,
      child: GestureDetector(
        key: ValueKey('glance-course-pin-${course.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onPick(course),
        child: isPicked
            ? MapPinDot(
                size: 28,
                color: theme.colorScheme.tertiary,
                child: tick,
              )
            : Opacity(
                opacity: picked != null ? 0.4 : 1,
                child: MapPinDot(
                  size: isDone ? 24 : 20,
                  color: colour,
                  child: tick,
                ),
              ),
      ),
    );
  }
}
