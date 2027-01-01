import 'dart:async';

import 'package:core_models/core_models.dart'
    show DistanceUnit, ParkCourseListing, Waypoint;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart' as ph;
import 'package:ui_kit/ui_kit.dart';

import '../background_location_nudge.dart';
import '../backend_timeout.dart';
import '../battery_optimisation_hint.dart';
import '../course_walk_left.dart';
import '../event_course_run_offer.dart' show eventCourseOfferedOnIdleRun;
import '../gate_crossing.dart' show Gate;
import '../l10n/gen/app_localizations.dart';
import '../live_course_timing.dart'
    show CourseInStartBox, CourseToFinish, CourseToStart, courseApproach;
import '../map_tile_readiness.dart';
import '../nearby_courses.dart';
import '../pre_run_status.dart';
import '../preferences.dart' show UnitFormat;
import '../run_stats.dart' show haversineMetres;
import '../glance_courses.dart' show GlanceCourseSource;
import '../screen_names.dart';
import '../screens/help_screen.dart' show openGuide;
import '../screens/run_glance_map_screen.dart';
import 'live_run_map.dart';
import 'map_attribution.dart' show mapAttributionHeight;

/// How often the page re-reads location services and permissions while it
/// shows. Quick settings and the permission prompt do not always pause the
/// app, so a resume alone would miss a toggle.
const Duration kPreRunRecheckInterval = Duration(seconds: 5);

/// The idle Run page below its setup row: everything that decides whether the
/// next run gets a route, said before START rather than discovered after it.
///
/// A sliver, because the area it fills is "whatever the page has left": the
/// map preview takes the rest of the viewport, and a blocked state centres
/// its message there. Above it sits what costs the run something without
/// stopping it: approximate location on a line of its own, because it costs
/// the track, and one line counting the rest (Physical activity,
/// notifications, "Allow all the time", battery optimisation), which opens a
/// sheet with each one's fix and "Don't remind me". Under those, while GPS is
/// searching, "Running indoors?" makes the next run an indoor one; it never
/// takes a warning's place, because Physical activity off is what an indoor
/// run loses its distance to. Then, next to the map it draws on, a course
/// the runner can choose with one tap (#1661, #1627), or, with one chosen
/// and no tiles, that the map could not load.
///
/// Layering (run_recording.md § Layering): this is L2 and L4 around an L1
/// question. Every platform call is caught on its own, an unreadable answer is
/// never reported as a block, and the map's failure is said in the map area
/// with recording called out as unaffected. START makes its own checks and
/// does not wait on anything here.
///
/// The page listens for fixes only while it shows ([shown] true and the app in
/// the foreground) and stops the moment either changes, or the page leaves
/// idle and this sliver is disposed. RunRecorder opens its own stream at the
/// countdown.
/// The idle map frames the runner and a followed course's start together
/// up to this far apart; further off, the chip alone says how far.
const double kPreRunStartInViewM = 5000;

class PreRunStatusSliver extends StatefulWidget {
  const PreRunStatusSliver({
    super.key,
    this.probe = const PlatformPreRunProbe(),
    this.shown,
    this.fixesAllowed,
    required this.unit,
    this.plannedRoute,
    this.offlinePackRouteId,
    this.courseBoxes,
    this.courseWalkIn,
    this.glanceCourses,
    this.nearbyCourses,
    this.groupRunCourse,
    this.onRunCourse,
    this.dismissedLimits = const {},
    this.onLimitDismissed,
    this.indoorArmed = false,
    this.indoorFromBelt = false,
    this.indoorCountsSteps = true,
    this.onIndoorChanged,
    this.onFixAction,
    this.bottomPadding = 0,
    this.minStageHeight = 200,
    this.clock = DateTime.now,
  });

  final PreRunProbe probe;

  /// Whether the Run page is the shell page on screen. Null outside the shell.
  final ValueListenable<bool>? shown;

  /// False while a recorder exists. geolocator shares one position stream
  /// per process with whoever opened it first, so the page lets go before
  /// the recorder opens its own (`_newRecorder` in run_screen.dart).
  final ValueListenable<bool>? fixesAllowed;

  final DistanceUnit unit;
  final List<Waypoint>? plannedRoute;
  final String? offlinePackRouteId;

  /// The followed park course's start and finish boxes, so the runner can
  /// see the green box to start in before pressing Start.
  final ({Gate start, Gate finish})? courseBoxes;

  /// The followed course's stored walk to its start line, drawn in place of
  /// the straight pointer to the start box.
  final List<({double lat, double lng})>? courseWalkIn;

  /// The park courses near the runner for the Look around map (issue
  /// #1630); null opens it without them.
  final GlanceCourseSource? glanceCourses;

  /// Reads the courses starting near the runner, for the course row a page
  /// with no route chosen offers (#1661); null offers none.
  final NearbyCourseRead? nearbyCourses;

  /// Reads the course of a group run the runner is going to and could be
  /// starting now (#1627), once each time the page comes on screen; null
  /// offers none.
  final GroupRunCourseRead? groupRunCourse;

  /// Run this course: attaches the course the row or its picker named.
  final Future<void> Function(ParkCourseListing course)? onRunCourse;

  /// The limits the runner asked not to be reminded of on this device.
  final Set<PreRunExtra> dismissedLimits;

  /// Stores "Don't remind me" for a limit, and clears it once the limit is
  /// seen fixed, so a later regression is said again.
  final Future<void> Function(PreRunExtra extra, bool dismissed)?
      onLimitDismissed;

  /// The runner said the next run is indoors (#1662). The line saying so
  /// stays, with its Undo, whatever GPS does afterwards.
  final bool indoorArmed;

  /// An armed indoor run takes its distance from a paired treadmill belt
  /// instead of the step counter.
  final bool indoorFromBelt;

  /// False for an activity with no stride (cycling): its indoor run is time
  /// only, so no step distance is promised and no permission is asked for.
  final bool indoorCountsSteps;

  /// Arms or undoes the indoor run; null offers neither.
  final ValueChanged<bool>? onIndoorChanged;

  /// One of this page's own fix actions was tapped (a prompt or a settings
  /// page is about to open), so the host can tell that trip out of the app
  /// from the runner leaving.
  final VoidCallback? onFixAction;

  /// Space under the stage for whatever floats over the bottom of the page.
  final double bottomPadding;

  /// The stage never gets shorter than this, so a page whose setup cards fill
  /// the view still scrolls to a usable map.
  final double minStageHeight;

  @visibleForTesting
  final DateTime Function() clock;

  @override
  State<PreRunStatusSliver> createState() => _PreRunStatusSliverState();
}

class _PreRunStatusSliverState extends State<PreRunStatusSliver>
    with WidgetsBindingObserver {
  bool? _servicesOn;
  LocationPermission? _permission;
  bool? _precise;
  bool _preciseAsked = false;
  final Map<PreRunExtra, ph.PermissionStatus?> _extras = {};

  Position? _fix;
  DateTime? _fixAt;
  Position? _lastKnown;

  StreamSubscription<Position>? _positions;
  Timer? _recheck;
  bool _running = false;
  bool _foreground = true;
  int _refreshGeneration = 0;

  /// The courses the last nearby read returned, wherever they start inside
  /// its box; a fix picks the ones it stands at.
  List<NearbyCourseStart> _courseStarts = const [];
  ({double lat, double lng})? _coursesReadAt;
  DateTime? _coursesReadTime;
  bool _coursesReadOk = false;
  bool _coursesReading = false;

  /// Run it is loading its course: the row shows it and takes no more taps.
  bool _courseLoading = false;
  ({NearbyCourseStart course, String title, DateTime startsAt})? _groupRun;
  bool _groupRunReading = false;

  List<({double lat, double lng})>? _walkLeftFor;
  CourseWalkLeft? _walkLeft;

  BasemapHealth _tiles = BasemapHealth();
  int _mapGeneration = 0;

  /// What the glance shows, for the full-screen map opened from it.
  final ValueNotifier<RunGlanceView?> _glance = ValueNotifier(null);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    widget.shown?.addListener(_syncRunning);
    widget.fixesAllowed?.addListener(_syncRunning);
    _tiles.addListener(_onTiles);
    _syncRunning();
  }

  @override
  void didUpdateWidget(covariant PreRunStatusSliver oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.shown, oldWidget.shown) ||
        !identical(widget.fixesAllowed, oldWidget.fixesAllowed)) {
      oldWidget.shown?.removeListener(_syncRunning);
      oldWidget.fixesAllowed?.removeListener(_syncRunning);
      widget.shown?.addListener(_syncRunning);
      widget.fixesAllowed?.addListener(_syncRunning);
      _syncRunning();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // `inactive` is the permission prompt and the notification shade: the
    // page is still in view, so only a real departure stops it.
    switch (state) {
      case AppLifecycleState.resumed:
        _foreground = true;
        _syncRunning();
        // Back from a settings page or a prompt: say what changed at once.
        if (_running) unawaited(_refresh());
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _foreground = false;
        _syncRunning();
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.shown?.removeListener(_syncRunning);
    widget.fixesAllowed?.removeListener(_syncRunning);
    _stop();
    _tiles.removeListener(_onTiles);
    _tiles.dispose();
    _glance.dispose();
    super.dispose();
  }

  void _syncRunning() {
    final want = _foreground &&
        (widget.shown?.value ?? true) &&
        (widget.fixesAllowed?.value ?? true);
    if (want == _running) return;
    if (want) {
      _running = true;
      _recheck = Timer.periodic(kPreRunRecheckInterval, (_) => _refresh());
      unawaited(_refresh());
      unawaited(_readGroupRun());
    } else {
      _stop();
    }
  }

  void _stop() {
    _running = false;
    _recheck?.cancel();
    _recheck = null;
    _closePositions();
  }

  void _closePositions() {
    final sub = _positions;
    _positions = null;
    if (sub != null) unawaited(sub.cancel().catchError((Object _) {}));
  }

  /// Each read is caught on its own: a platform that cannot answer one
  /// question still answers the rest, and an unanswered one reads as unknown.
  Future<T?> _read<T>(String what, Future<T?> Function() call) async {
    try {
      return await call();
    } catch (e) {
      debugPrint('pre-run $what check failed: $e');
      return null;
    }
  }

  Future<void> _refresh() async {
    final generation = ++_refreshGeneration;
    final servicesOn =
        await _read('location services', widget.probe.locationServiceEnabled);
    final permission =
        await _read('location permission', widget.probe.locationPermission);
    final usable = servicesOn != false &&
        permission != LocationPermission.denied &&
        permission != LocationPermission.deniedForever;
    final precise =
        usable ? await _read('precise location', widget.probe.preciseLocation) : null;
    final extras = <PreRunExtra, ph.PermissionStatus?>{
      for (final extra in PreRunExtra.values)
        extra: await _read('${extra.name} permission',
            () => widget.probe.extraStatus(extra)),
    };
    if (!mounted || !_running || generation != _refreshGeneration) return;
    setState(() {
      _servicesOn = servicesOn;
      _permission = permission;
      _precise = precise;
      _extras
        ..clear()
        ..addAll(extras);
    });
    if (usable) {
      _openPositions();
    } else {
      _closePositions();
    }
    if (shouldRearmBackgroundLocationNudge(
      alwaysGranted: extras[PreRunExtra.backgroundLocation] ==
          ph.PermissionStatus.granted,
      alreadyDismissed:
          widget.dismissedLimits.contains(PreRunExtra.backgroundLocation),
    )) {
      await _setDismissed(PreRunExtra.backgroundLocation, false);
    }
  }

  /// L4: a preference that cannot be written leaves the line as it was.
  Future<void> _setDismissed(PreRunExtra extra, bool dismissed) async {
    try {
      await widget.onLimitDismissed?.call(extra, dismissed);
    } catch (e) {
      debugPrint('pre-run ${extra.name} reminder preference failed: $e');
    }
  }

  /// What [extra] needs before it stops limiting the run, or null when it
  /// limits nothing or the runner asked not to be reminded.
  PreRunRemedy? _limitRemedy(PreRunExtra extra, PreRunGps gps) {
    final status = _extras[extra];
    final remedy = preRunRemedy(extra, status);
    final dismissed = widget.dismissedLimits.contains(extra);
    final shown = switch (extra) {
      PreRunExtra.activityRecognition ||
      PreRunExtra.notifications =>
        !dismissed,
      PreRunExtra.backgroundLocation => shouldNudgeBackgroundLocation(
          isAndroid: status != null,
          foregroundGranted: preRunWantsFixes(gps) && _permission != null,
          alwaysGranted: remedy == null,
          alreadyDismissed: dismissed,
        ),
      PreRunExtra.batteryOptimisation => shouldShowBatteryOptHint(
          isAndroid: status != null,
          alreadyShown: dismissed,
        ),
    };
    return shown ? remedy : null;
  }

  Future<void> _openLimits(
      List<({PreRunExtra extra, PreRunRemedy remedy})> limits) async {
    try {
      final l10n = AppLocalizations.of(context);
      final choice =
          await showModalBottomSheet<({PreRunExtra extra, PreRunRemedy? fix})>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => SheetScaffold(
          title: Text(l10n.runPreRunLimits(limits.length)),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final limit in limits)
                Padding(
                  key: ValueKey('pre-run-limit-${limit.extra.name}'),
                  padding: const EdgeInsets.only(top: AppSpace.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AppMenuRow(
                        icon: Icon(_limitIcon(limit.extra)),
                        label: _limitTitle(l10n, limit.extra),
                        description: _limitBody(l10n, limit.extra),
                      ),
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          children: [
                            if (limit.extra == PreRunExtra.backgroundLocation)
                              TextButton(
                                onPressed: () =>
                                    openGuide(ctx, 'location-permission'),
                                child: Text(l10n.infoTipReadGuide),
                              ),
                            TextButton(
                              onPressed: () => Navigator.of(ctx)
                                  .pop((extra: limit.extra, fix: null)),
                              child: Text(l10n.runPreRunDontRemind),
                            ),
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(
                                  (extra: limit.extra, fix: limit.remedy)),
                              child: Text(limit.remedy == PreRunRemedy.request
                                  ? l10n.runPreRunAllow
                                  : l10n.runOpenSettings),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      if (choice == null || !mounted) return;
      final fix = choice.fix;
      if (fix == null) {
        await _setDismissed(choice.extra, true);
      } else {
        await _fixExtra(choice.extra, fix);
      }
    } catch (e) {
      debugPrint('pre-run limits sheet failed: $e');
    }
  }

  /// The choice is made first and stands whatever the prompt answers.
  Future<void> _armIndoor(ValueChanged<bool> setIndoor) async {
    setIndoor(true);
    if (widget.indoorFromBelt || !widget.indoorCountsSteps) return;
    await requestActivityForStepDistance(widget.probe);
    if (mounted && _running) await _refresh();
  }

  IconData _limitIcon(PreRunExtra extra) => switch (extra) {
        PreRunExtra.activityRecognition => Icons.directions_walk,
        PreRunExtra.notifications => Icons.notifications_off_outlined,
        PreRunExtra.backgroundLocation => Icons.share_location,
        PreRunExtra.batteryOptimisation => Icons.battery_saver,
      };

  String _limitTitle(AppLocalizations l10n, PreRunExtra extra) =>
      switch (extra) {
        PreRunExtra.activityRecognition => l10n.runPreRunActivityTitle,
        PreRunExtra.notifications => l10n.runPreRunNotificationsTitle,
        PreRunExtra.backgroundLocation => l10n.runBackgroundLocationNudgeTitle,
        PreRunExtra.batteryOptimisation => l10n.runBatteryOptHintTitle,
      };

  String _limitBody(AppLocalizations l10n, PreRunExtra extra) =>
      switch (extra) {
        PreRunExtra.activityRecognition => l10n.runPreRunActivityOff,
        PreRunExtra.notifications => l10n.runNotificationsOffHint,
        PreRunExtra.backgroundLocation => l10n.runBackgroundLocationNudgeBody,
        PreRunExtra.batteryOptimisation => l10n.runBatteryOptHintBody,
      };

  void _openPositions() {
    if (_positions != null) return;
    try {
      _positions = widget.probe.positions().listen(
        (p) {
          if (!mounted) return;
          setState(() {
            _fix = p;
            _fixAt = widget.clock();
          });
          _lookForCourses(p);
        },
        // Services switched off, a revoked grant, a platform without the
        // plugin: drop the stream and let the next recheck say why.
        onError: (Object e) {
          debugPrint('pre-run position stream failed: $e');
          _positions = null;
        },
        cancelOnError: true,
      );
    } catch (e) {
      debugPrint('pre-run position stream failed to open: $e');
      _positions = null;
    }
    if (_lastKnown == null) unawaited(_readLastKnown());
  }

  Future<void> _readLastKnown() async {
    final last = await _read('last known position', widget.probe.lastKnownPosition);
    if (last != null && mounted) setState(() => _lastKnown = last);
  }

  /// Being near a start line, or going to a group run, is not choosing a
  /// course (#1661, #1627): the row is offered only while nothing is chosen.
  bool get _nothingChosen =>
      widget.onRunCourse != null &&
      widget.plannedRoute == null &&
      widget.courseBoxes == null;

  bool get _offersCourses => widget.nearbyCourses != null && _nothingChosen;

  /// L4: a failed read leaves the page without the group run's course and
  /// nothing else.
  Future<void> _readGroupRun() async {
    final read = widget.groupRunCourse;
    if (read == null || _groupRunReading) return;
    _groupRunReading = true;
    try {
      final found = await read();
      final starts =
          found == null ? null : nearbyCourseStarts([found.listing]);
      final next = found == null || starts == null || starts.isEmpty
          ? null
          : (
              course: starts.single,
              title: found.eventTitle,
              startsAt: found.startsAt,
            );
      if (mounted) setState(() => _groupRun = next);
    } catch (e) {
      debugPrint('pre-run group run course read failed: $e');
    } finally {
      _groupRunReading = false;
    }
  }

  /// The held group run course while its window is still open.
  ({NearbyCourseStart course, String title, DateTime startsAt})?
      get _groupRunOffered {
    final held = _groupRun;
    if (held == null || !_nothingChosen) return null;
    return eventCourseOfferedOnIdleRun(
      start: held.startsAt,
      courseStatus: held.course.listing.course.status,
      now: widget.clock(),
    )
        ? held
        : null;
  }

  /// Reads the courses near a current fix: once, again after
  /// [kPreRunCourseRereadM] of movement, and after a failure once
  /// [kPreRunCourseRetry] has passed. Never per fix.
  void _lookForCourses(Position p) {
    final read = widget.nearbyCourses;
    if (read == null || !_offersCourses || _coursesReading) return;
    if (_gps == PreRunGps.searching) return;
    final at = _coursesReadAt;
    final when = _coursesReadTime;
    final moved = at == null ||
        haversineMetres(at.lat, at.lng, p.latitude, p.longitude) >=
            kPreRunCourseRereadM;
    final retry = !_coursesReadOk &&
        when != null &&
        widget.clock().difference(when) >= kPreRunCourseRetry;
    if (moved || retry) unawaited(_readCourses(read, p.latitude, p.longitude));
  }

  /// L4: a failed read leaves the page, and the starts already held, as
  /// they were.
  Future<void> _readCourses(
      NearbyCourseRead read, double lat, double lng) async {
    _coursesReading = true;
    _coursesReadAt = (lat: lat, lng: lng);
    _coursesReadTime = widget.clock();
    _coursesReadOk = false;
    try {
      // Bounded, so a request that never answers still frees the next read.
      final starts = nearbyCourseStarts(
          await read(lat, lng).timeout(kBackendLoadTimeout));
      _coursesReadOk = true;
      if (mounted) setState(() => _courseStarts = starts);
    } catch (e) {
      debugPrint('pre-run nearby course read failed: $e');
    } finally {
      _coursesReading = false;
    }
  }

  Future<void> _runCourse(NearbyCourseStart course) async {
    if (_courseLoading) return;
    setState(() => _courseLoading = true);
    try {
      await widget.onRunCourse?.call(course.listing);
    } catch (e) {
      debugPrint('pre-run course attach failed: $e');
    } finally {
      if (mounted) setState(() => _courseLoading = false);
    }
  }

  Future<void> _pickCourse(List<PreRunCourseOffer> offers) async {
    if (_courseLoading) return;
    try {
      final l10n = AppLocalizations.of(context);
      final picked = await showModalBottomSheet<NearbyCourseStart>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (ctx) => SheetScaffold(
          padding: EdgeInsets.zero,
          title: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
            child: Text(offers.any((o) => o.groupRun != null)
                ? l10n.runCourseOffersTitle
                : l10n.runNearbyCoursesTitle),
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final n in offers)
                InkWell(
                  key: ValueKey('pre-run-nearby-course-${n.course.id}'),
                  onTap: () => Navigator.of(ctx).pop(n.course),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.md, vertical: AppSpace.sm),
                      child: AppMenuRow(
                        icon: const Icon(Icons.flag_outlined),
                        label: n.course.name,
                        description: [
                          UnitFormat.distance(n.course.distanceM, widget.unit),
                          if (n.course.laps case final laps? when laps > 1)
                            l10n.parksCourseLaps(laps),
                          if (n.groupRun case final groupRun?)
                            groupRun
                          else if (n.distanceM case final away?)
                            l10n.glanceCourseAway(
                                UnitFormat.shortDistance(away, widget.unit)),
                        ].join(' · '),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
      if (picked != null && mounted) await _runCourse(picked);
    } catch (e) {
      debugPrint('pre-run course picker failed: $e');
    }
  }

  void _onTiles() {
    if (mounted) setState(() {});
  }

  void _retryMap() {
    setState(() {
      _tiles.removeListener(_onTiles);
      _tiles.dispose();
      _tiles = BasemapHealth()..addListener(_onTiles);
      _mapGeneration++;
    });
  }

  Future<void> _act(String what, Future<void> Function() call) async {
    try {
      widget.onFixAction?.call();
      await call();
    } catch (e) {
      debugPrint('pre-run $what failed: $e');
    }
    if (mounted && _running) await _refresh();
  }

  /// The system's upgrade prompt first; once it has been raised, the row
  /// offers Settings, which is all that is left if it was refused.
  Future<void> _requestPrecise() {
    setState(() => _preciseAsked = true);
    return _act('precise location request', widget.probe.requestPreciseLocation);
  }

  Future<void> _requestLocation() => _act('location request', () async {
        await widget.probe.requestLocationPermission();
      });

  Future<void> _fixExtra(PreRunExtra extra, PreRunRemedy remedy) =>
      _act('${extra.name} remedy', () async {
        if (remedy == PreRunRemedy.request) {
          final status = await widget.probe.requestExtra(extra);
          // Android stops showing the prompt after a second refusal; the
          // next tap has to go to the app's settings instead.
          if (status.isPermanentlyDenied) return;
        } else if (extra == PreRunExtra.batteryOptimisation) {
          await widget.probe.openBatterySettings();
        } else {
          await widget.probe.openAppSettings();
        }
      });

  PreRunGps get _gps {
    final at = _fixAt;
    return resolvePreRunGps(
      servicesOn: _servicesOn,
      permission: _permission,
      accuracyM: _fix?.accuracy,
      fixAge: at == null ? null : widget.clock().difference(at),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final gps = _gps;
    final limits = [
      for (final extra in PreRunExtra.values)
        if (_limitRemedy(extra, gps) case final remedy?)
          (extra: extra, remedy: remedy),
    ];
    final stepsRemedy = widget.indoorFromBelt || !widget.indoorCountsSteps
        ? null
        : preRunRemedy(PreRunExtra.activityRecognition,
            _extras[PreRunExtra.activityRecognition]);
    final askPrecise = widget.probe.promptsForPrecise && !_preciseAsked;
    final position = preRunWantsFixes(gps) ? _fix ?? _lastKnown : null;
    final offers = position == null
        ? const <PreRunCourseOffer>[]
        : _courseOffers(gps, position);
    final warnings = <Widget>[
      if (preRunWantsFixes(gps) && _precise == false)
        _Warning(
          key: const ValueKey('pre-run-approximate'),
          icon: Icons.location_searching,
          text: l10n.runPreciseLocationOff,
          action: askPrecise ? l10n.runPreRunAllow : l10n.runOpenSettings,
          onAction: askPrecise
              ? _requestPrecise
              : () => _act('app settings', widget.probe.openAppSettings),
        ),
      if (limits.isNotEmpty)
        ListCard.row(
          key: const ValueKey('pre-run-limits'),
          margin: const EdgeInsets.only(bottom: AppSpace.sm),
          dense: true,
          leading: const Icon(Icons.warning_amber_rounded),
          title: l10n.runPreRunLimits(limits.length),
          titleMaxLines: 4,
          chevron: true,
          onTap: () => _openLimits(limits),
        ),
      if (widget.onIndoorChanged case final setIndoor?)
        if (widget.indoorArmed)
          Semantics(
            container: true,
            liveRegion: true,
            child: ListCard.row(
              key: const ValueKey('pre-run-indoors-armed'),
              margin: const EdgeInsets.only(bottom: AppSpace.sm),
              dense: true,
              leading: const Icon(Icons.roofing),
              title: widget.indoorFromBelt
                  ? l10n.runPreRunIndoorsArmedBelt
                  : !widget.indoorCountsSteps
                      ? l10n.runPreRunIndoorsArmedTimeOnly
                      : stepsRemedy != null
                          ? l10n.runPreRunIndoorsArmedNoSteps
                          : l10n.runPreRunIndoorsArmed,
              titleMaxLines: 6,
              actions: [
                if (stepsRemedy != null)
                  TextButton(
                    onPressed: () => _fixExtra(
                        PreRunExtra.activityRecognition, stepsRemedy),
                    child: Text(stepsRemedy == PreRunRemedy.request
                        ? l10n.runPreRunAllow
                        : l10n.runOpenSettings),
                  ),
                TextButton(
                  onPressed: () => setIndoor(false),
                  child: Text(l10n.runPreRunIndoorsUndo),
                ),
              ],
            ),
          )
        else if (gps == PreRunGps.searching)
          ListCard.row(
            key: const ValueKey('pre-run-indoors'),
            margin: const EdgeInsets.only(bottom: AppSpace.sm),
            dense: true,
            leading: const Icon(Icons.roofing),
            title: l10n.runPreRunIndoorsLink,
            titleMaxLines: 4,
            onTap: () => _armIndoor(setIndoor),
          ),
      if (offers.isNotEmpty)
        _CourseOfferRow(
          offers: offers,
          unit: widget.unit,
          loading: _courseLoading,
          onTap: offers.length == 1
              ? () => _runCourse(offers.single.course)
              : () => _pickCourse(offers),
        ),
      if (position != null && _tiles.unavailable && _hasLineToDraw)
        _MapFailedRow(onRetry: _retryMap),
    ];
    return SliverMainAxisGroup(
      slivers: [
        if (warnings.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: warnings,
            ),
          ),
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: EdgeInsets.only(bottom: widget.bottomPadding),
            child: _stage(context, l10n, gps, position, offers),
          ),
        ),
      ],
    );
  }

  /// A chosen route or course is worth the map with no tiles under it: its
  /// line, the runner and the way to the start still draw.
  bool get _hasLineToDraw =>
      (widget.plannedRoute?.length ?? 0) > 1 || widget.courseBoxes != null;

  /// The message that takes the map's place, when it would be blank.
  bool get _mapReplaced => _tiles.unavailable && !_hasLineToDraw;

  bool _isCurrent(PreRunGps gps) => _fix != null && gps != PreRunGps.searching;

  List<PreRunCourseOffer> _courseOffers(PreRunGps gps, Position position) {
    final groupRun = _groupRunOffered;
    return preRunCourseOffers(
      groupRunCourse: groupRun?.course,
      groupRun: groupRun?.title,
      nearby: _offersCourses && _isCurrent(gps)
          ? coursesStartingAt(
              _courseStarts, position.latitude, position.longitude)
          : const [],
    );
  }

  Widget _stage(BuildContext context, AppLocalizations l10n, PreRunGps gps,
      Position? position, List<PreRunCourseOffer> offers) {
    if (position != null) {
      return _StageHeight(
        minHeight: widget.minStageHeight,
        // The map is positioned, so only what stands on it is measured: the
        // status, and the message or the seat of the round button under it.
        foot: _mapReplaced
            ? null
            : (width) =>
                AppSpace.sm +
                48 +
                LiveRunMap.controlStackBase(context, width),
        child: _mapStage(context, l10n, gps, position, offers),
      );
    }
    final Widget message = switch (gps) {
      PreRunGps.servicesOff => _Message(
          key: const ValueKey('pre-run-services-off'),
          icon: Icons.location_off,
          title: l10n.runPreRunLocationOffTitle,
          body: l10n.runPreRunLocationOffBody,
          action: l10n.runPreRunTurnOnLocation,
          onAction: () =>
              _act('location settings', widget.probe.openLocationSettings),
        ),
      PreRunGps.permissionNeeded => _Message(
          key: const ValueKey('pre-run-permission'),
          icon: Icons.location_disabled,
          title: l10n.runPreRunPermissionTitle,
          body: l10n.runPreRunPermissionBody,
          action: l10n.runPreRunAllowLocation,
          onAction: _requestLocation,
        ),
      PreRunGps.permissionBlocked => _Message(
          key: const ValueKey('pre-run-permission-blocked'),
          icon: Icons.location_disabled,
          title: l10n.runPreRunPermissionBlockedTitle,
          body: l10n.runPreRunPermissionBlockedBody,
          action: l10n.runOpenSettings,
          onAction: () => _act('app settings', widget.probe.openAppSettings),
        ),
      _ when widget.indoorArmed => _Message(
          key: const ValueKey('pre-run-indoor'),
          icon: Icons.roofing,
          title: l10n.runPreRunIndoorsChip,
        ),
      _ => _Message(
          key: const ValueKey('pre-run-searching'),
          icon: Icons.gps_not_fixed,
          title: l10n.runPreRunSearching,
          body: l10n.runPreRunSearchingHint,
        ),
    };
    return _StageHeight(
      minHeight: widget.minStageHeight,
      child: _StageFrame(child: Center(child: message)),
    );
  }

  void _publishGlance(RunGlanceView view) {
    if (_glance.value == view) return;
    // After the frame: the opened map listens from another route, which
    // cannot be marked dirty while this one builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _glance.value = view;
    });
  }

  void _lookAround(RunGlanceView view) {
    // Opening the larger map is an extra: a failure leaves the Run page, and
    // its Start, as they were.
    try {
      _glance.value = view;
      Navigator.of(context).push(MaterialPageRoute<void>(
        settings: ScreenName.runGlanceMap.settings,
        builder: (_) => RunGlanceMapScreen(
          view: _glance,
          plannedRoute: widget.plannedRoute,
          offlinePackRouteId: widget.offlinePackRouteId,
          courseBoxes: widget.courseBoxes,
          courseWalkIn: widget.courseWalkIn,
          courses: widget.glanceCourses,
        ),
      ));
    } catch (e) {
      debugPrint('PreRunStatusSliver look around failed: $e');
    }
  }

  /// The metres the course chip says: along the stored walk within reach of
  /// it. L4: a walk that cannot be measured reads as the straight line.
  double _toStartM(CourseToStart at) {
    try {
      final walk = widget.courseWalkIn;
      if (!listEquals(walk, _walkLeftFor)) {
        _walkLeftFor = walk;
        _walkLeft = CourseWalkLeft.of(walk);
      }
      return _walkLeft?.toStartM(at) ?? at.metres;
    } catch (e) {
      debugPrint('pre-run course walk distance failed: $e');
      return at.metres;
    }
  }

  Widget _mapStage(BuildContext context, AppLocalizations l10n, PreRunGps gps,
      Position position, List<PreRunCourseOffer> offers) {
    final accuracy = _fix?.accuracy;
    final distance =
        accuracy == null ? null : UnitFormat.elevation(accuracy, widget.unit);
    final (label, a11y, icon) = switch (gps) {
      // The GPS status is not this run's: the line above says what is.
      _ when widget.indoorArmed => (
          l10n.runPreRunIndoorsChip,
          null,
          Icons.roofing,
        ),
      PreRunGps.ready when distance != null => (
          l10n.runPreRunGpsReady(distance),
          l10n.runPreRunGpsReadyA11y(distance),
          Icons.gps_fixed,
        ),
      PreRunGps.weak when distance != null => (
          l10n.runPreRunGpsWeak(distance),
          l10n.runPreRunGpsWeakA11y(distance),
          Icons.gps_not_fixed,
        ),
      _ => (l10n.runPreRunSearchingCanStart, null, Icons.gps_not_fixed),
    };
    final current = _isCurrent(gps);
    // The visible "±" is read as an accuracy sentence instead.
    final chip = MapOverlayChip(label: label, leading: Icon(icon, size: 14));
    final boxes = widget.courseBoxes;
    final approach = boxes == null || !current
        ? null
        : courseApproach(
            boxes.start, boxes.finish, position.latitude, position.longitude);
    final courseLabel = switch (approach) {
      final CourseToStart at => l10n.runCourseToStart(
          UnitFormat.shortDistance(_toStartM(at), widget.unit)),
      CourseInStartBox() => l10n.runCourseInStartBox,
      CourseToFinish() || null => null,
    };
    final startInView =
        approach is CourseToStart && approach.metres <= kPreRunStartInViewM;
    final RunGlanceView view = (
      lat: position.latitude,
      lng: position.longitude,
      current: current,
      weak: gps == PreRunGps.weak,
      keepInView:
          startInView ? (lat: boxes!.start.lat, lng: boxes.start.lng) : null,
    );
    _publishGlance(view);
    final status = Column(
      key: const ValueKey('pre-run-gps-chip'),
      mainAxisSize: MainAxisSize.min,
      children: [
        a11y == null
            ? Semantics(container: true, child: chip)
            : Semantics(
                container: true,
                label: a11y,
                excludeSemantics: true,
                child: chip,
              ),
        if (courseLabel != null) ...[
          const SizedBox(height: AppSpace.xs),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Semantics(
              container: true,
              child: MapOverlayChip(
                key: const ValueKey('pre-run-course-chip'),
                label: courseLabel,
                leading: const Icon(Icons.flag_outlined, size: 14),
              ),
            ),
          ),
        ],
      ],
    );
    final replaced = _mapReplaced;
    return _StageFrame(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            // Kept while the message shows: a tile that loads on a later fix
            // brings the map back, where the runner left it.
            child: Offstage(
              offstage: replaced,
              child: LiveRunMap(
                key: ValueKey('pre-run-map-$_mapGeneration'),
                track: const [],
                currentPosition:
                    Waypoint(lat: position.latitude, lng: position.longitude),
                plannedRoute: widget.plannedRoute,
                showRouteEnds: true,
                routeArrows: true,
                offlinePackRouteId: widget.offlinePackRouteId,
                courseBoxes: boxes,
                offeredCourseBoxes: [
                  for (final o in offers)
                    (start: o.course.start, finish: o.course.finish),
                ],
                courseWalkIn: widget.courseWalkIn,
                keepInView: startInView
                    ? Waypoint(lat: boxes!.start.lat, lng: boxes.start.lng)
                    : null,
                interactive: false,
                tileHealth: _tiles,
                coarsePosition: !current,
                weakPosition: gps == PreRunGps.weak,
              ),
            ),
          ),
          if (!replaced) Positioned.fill(child: _lookAroundLayer(l10n, view)),
          Padding(
            padding: const EdgeInsets.only(
                top: AppSpace.smPlus,
                left: AppSpace.smPlus,
                right: AppSpace.smPlus),
            child: Column(
              children: [
                status,
                if (replaced)
                  Expanded(
                    child: Center(
                      child: _Message(
                        key: const ValueKey('pre-run-map-failed'),
                        icon: Icons.map_outlined,
                        title: l10n.runPreRunMapFailedTitle,
                        body: l10n.runPreRunMapFailedBody,
                        action: l10n.runPreRunMapRetry,
                        onAction: _retryMap,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The two ways to the full-screen map: a tap anywhere above the credit
  /// line, whose links must stay tappable, and the round button in the seat
  /// every map's control stack has. The tap layer is over the map because
  /// flutter_map's own tap recogniser beats a detector wrapped around it.
  Widget _lookAroundLayer(AppLocalizations l10n, RunGlanceView view) =>
      LayoutBuilder(
        builder: (context, map) => Stack(
          children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: mapAttributionHeight(context, map.maxWidth),
              child: GestureDetector(
                key: const ValueKey('pre-run-map-tap'),
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () => _lookAround(view),
              ),
            ),
            Positioned(
              right: MapControlSeat.end,
              bottom: LiveRunMap.controlStackBase(context, map.maxWidth),
              child: MapRoundButton(
                key: const ValueKey('pre-run-look-around'),
                icon: Icons.open_in_full,
                label: l10n.parksMapLookAround,
                onPressed: () => _lookAround(view),
              ),
            ),
          ],
        ),
      );
}

/// The course the runner can choose with one tap, above the map: its name
/// with how far its start is or the group run it belongs to, and Run it; or
/// how many there are to choose from.
class _CourseOfferRow extends StatelessWidget {
  const _CourseOfferRow({
    required this.offers,
    required this.unit,
    required this.loading,
    required this.onTap,
  });

  /// The picked course is loading: a spinner, and no tap is taken.
  final bool loading;
  final List<PreRunCourseOffer> offers;
  final DistanceUnit unit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final one = offers.length == 1 ? offers.single : null;
    final groupRun = one?.groupRun;
    final distance = switch (one?.distanceM) {
      final away? => UnitFormat.shortDistance(away, unit),
      null => null,
    };
    final (String title, String? line, String a11y) = one == null
        ? (
            l10n.runNearbyCoursesCount(offers.length),
            null,
            offers.any((o) => o.groupRun != null)
                ? l10n.runCourseOffersA11y(offers.length)
                : l10n.runNearbyCoursesA11y(offers.length),
          )
        : groupRun != null
            ? (
                one.course.name,
                groupRun,
                l10n.runGroupRunCourseA11y(one.course.name, groupRun),
              )
            : (
                one.course.name,
                l10n.runNearbyCourseStart(distance!),
                l10n.runNearbyCourseA11y(one.course.name, distance),
              );
    final onPressed = loading ? null : onTap;
    final Widget action = ExcludeSemantics(
      child: one == null
          ? IconButton(
              onPressed: onPressed,
              icon: const Icon(Icons.chevron_right),
            )
          : TextButton(
              onPressed: onPressed,
              child: Text(l10n.runNearbyCourseRun),
            ),
    );
    // Beside the name at large text it leaves the name a word a line.
    final under =
        one != null && MediaQuery.textScalerOf(context).scale(1) > 1.5;
    // One button to a screen reader: the row, whose label says what Run it
    // does.
    //
    // By touch only Run it takes the one course: this row appears where
    // "Running indoors?" was the moment GPS locks, and a thumb on its way there
    // must not attach a course. The list several courses open is harmless.
    final label = loading ? l10n.commonLoading : a11y;
    final row = ListCard.row(
      key: const ValueKey('pre-run-nearby-chip'),
      margin: const EdgeInsets.only(bottom: AppSpace.sm),
      dense: true,
      enabled: !loading,
      onTap: one == null ? onTap : null,
      semanticLabel: one == null ? label : null,
      leading: loading
          ? const SizedBox.square(
              key: ValueKey('pre-run-nearby-loading'),
              dimension: 24,
              child: Padding(
                padding: EdgeInsets.all(AppSpace.xxs),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Icon(Icons.flag_outlined,
              color: Theme.of(context).colorScheme.primary),
      title: title,
      titleMaxLines: 8,
      subtitle: line,
      subtitleMaxLines: 4,
      trailing: under ? null : action,
      actions: [if (under) action],
    );
    if (one == null) {
      return MergeSemantics(
          child: Semantics(liveRegion: loading, child: row));
    }
    return Semantics(
      container: true,
      button: true,
      enabled: !loading,
      liveRegion: loading,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: row,
    );
  }
}

/// The map has no tiles but still draws the chosen route or course: said
/// above it, because a labelled button may not float over a map.
class _MapFailedRow extends StatelessWidget {
  const _MapFailedRow({required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final retry =
        TextButton(onPressed: onRetry, child: Text(l10n.runPreRunMapRetry));
    // Beside the text at large text it leaves the line a word a line.
    final under = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    return ListCard.row(
      key: const ValueKey('pre-run-map-failed-row'),
      margin: const EdgeInsets.only(bottom: AppSpace.sm),
      dense: true,
      leading: const Icon(Icons.map_outlined),
      title: l10n.runPreRunMapFailedTitle,
      titleMaxLines: 4,
      subtitle: l10n.runPreRunMapFailedBody,
      subtitleMaxLines: 4,
      trailing: under ? null : retry,
      actions: [if (under) retry],
    );
  }
}

/// The rounded area the map or a message fills.
class _StageFrame extends StatelessWidget {
  const _StageFrame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: scheme.surfaceContainerHighest,
        child: child,
      ),
    );
  }
}

/// A centred message in the stage: what is wrong, what it costs, and the one
/// thing that fixes it.
class _Message extends StatelessWidget {
  const _Message({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.action,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String? body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 40, color: muted),
          const SizedBox(height: AppSpace.smPlus),
          Semantics(
            header: true,
            child: Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
          if (body case final body?) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ],
          if (action != null) ...[
            const SizedBox(height: AppSpace.md),
            FilledButton.tonal(onPressed: onAction, child: Text(action!)),
          ],
        ],
      ),
    );
  }
}

/// A loss the run can still start with, and the tap that undoes it.
class _Warning extends StatelessWidget {
  const _Warning({
    super.key,
    required this.icon,
    required this.text,
    required this.action,
    required this.onAction,
  });

  final IconData icon;
  final String text;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return ListCard.row(
      margin: const EdgeInsets.only(bottom: AppSpace.sm),
      dense: true,
      leading: Icon(icon),
      title: text,
      titleMaxLines: 6,
      actions: [TextButton(onPressed: onAction, child: Text(action))],
    );
  }
}

/// Answers [SliverFillRemaining]'s height question for the stage.
///
/// The sliver sizes its child to the larger of the space left and the child's
/// intrinsic height. A message measures fine, so [measureChild] lets it grow
/// past [minHeight] at large text. The map cannot be measured (flutter_map
/// lays out through a `LayoutBuilder`, which throws on an intrinsic query),
/// so it is positioned in its stack, which leaves it out of the answer, and
/// [foot] adds what is positioned over it, for the width it is laid out in.
class _StageHeight extends SingleChildRenderObjectWidget {
  const _StageHeight({
    required this.minHeight,
    this.foot,
    required super.child,
  });

  final double minHeight;
  final double Function(double width)? foot;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderStageHeight(minHeight, foot);

  @override
  void updateRenderObject(
      BuildContext context, _RenderStageHeight renderObject) {
    renderObject
      ..minHeight = minHeight
      ..foot = foot;
  }
}

class _RenderStageHeight extends RenderProxyBox {
  _RenderStageHeight(this._minHeight, this._foot);

  double _minHeight;
  set minHeight(double v) {
    if (v == _minHeight) return;
    _minHeight = v;
    markNeedsLayout();
  }

  double Function(double width)? _foot;
  set foot(double Function(double width)? v) {
    if (v == _foot) return;
    _foot = v;
    markNeedsLayout();
  }

  double _height(double width) {
    final child = this.child;
    if (child == null) return _minHeight;
    final measured =
        child.getMaxIntrinsicHeight(width) + (_foot?.call(width) ?? 0);
    return measured > _minHeight ? measured : _minHeight;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _height(width);

  @override
  double computeMaxIntrinsicHeight(double width) => _height(width);
}
