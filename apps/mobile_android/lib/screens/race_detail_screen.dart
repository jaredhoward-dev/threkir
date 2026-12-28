import 'dart:async';

import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show ListCard, AppInsets;
import 'package:url_launcher/url_launcher.dart';
import 'package:ui_kit/ui_kit.dart'
    show DetailHero, DetailMeta, DetailPage, HeroCta, SectionHeader;

import '../backend_timeout.dart';
import '../course_drive.dart' show DriveMarkerInput, DrivePoint;
import '../course_drive_flag.dart';
import '../l10n/date_format.dart' show formatIsoDay, formatIsoInstantDay;
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart' show activeLocaleTag;
import '../preferences.dart'
    show
        activeDistanceUnit,
        formatDistanceForPref,
        formatEffortTime,
        formatElevationForPref;
import '../pro_sellable.dart' show fetchAiPlanAvailable;
import '../race_plan_prefill.dart';
import '../race_plan_preset.dart';
import '../race_predictor.dart' show predictRaceLadder;
import '../provenance.dart';
import '../race_service.dart';
import '../route_surface_label.dart';
import '../share_sheet.dart';
import '../training.dart' show toIsoDate;
import '../training_service.dart';
import '../undo_queue.dart';
import '../web_base_url.dart';
import '../widgets/char_limit_counter.dart';
import '../widgets/error_state.dart';
import '../widgets/course_alerts_section.dart';
import '../widgets/provenance_badge.dart';
import '../widgets/single_flight.dart';
import '../widgets/top_banner.dart';
import '../widgets/loading_skeletons.dart';
import '../widgets/undo_bar.dart';
import 'course_drive_screen.dart';
import 'plan_new_screen.dart';
import 'races_screen.dart' show showRaceImportSheet;
import '../screen_names.dart';
import '../entity_link.dart' show openRunLink;

/// Who listed a race. Provider names are brands and stay untranslated;
/// `manual` (or anything unknown) is a hand-added listing, credited to the
/// verified club that claimed it when there is one (decisions § 2381).
/// Mirrors web's `raceSourceLabel`.
const _providerNames = {
  'runsignup': 'RunSignUp',
  'ultrasignup': 'UltraSignup',
  'chronotrack': 'ChronoTrack',
  'raceresult': 'RaceResult',
};

@visibleForTesting
String raceSourceLabel(AppLocalizations l, String provider,
    [String? organiserName]) {
  final name = _providerNames[provider];
  if (name != null) return l.racesSourceProvider(name);
  return organiserName == null
      ? l.racesSourceManual
      : l.racesSourceClub(organiserName);
}

/// Where a linked course came from. Mirrors web's `raceCourseSourceLabel`.
@visibleForTesting
String? raceCourseSourceLabel(
    AppLocalizations l, String? source, String? organiserName) {
  if (source == null || organiserName == null) return null;
  return source == 'official'
      ? l.raceCourseSourceOfficial(organiserName)
      : l.raceCourseSourceTraced(organiserName);
}

/// Public share URL for a race — the `/share/race/{id}` page. Mirrors web's
/// `buildRaceShareCanonical`.
String raceShareUrl(String listingId, {String? webBase}) {
  return '${resolveWebBaseUrl(override: webBase)}/share/race/$listingId';
}

/// The race detail screen (race_calendar.md), the twin of web's
/// `/races/[id]`. Opened from a calendar card's name: the race's facts, who
/// lists it, train / race page / results / share, the import from race day
/// on, and the runner's own runs linked to it. A verified club's admin can
/// claim the race, link or remove its course and review suggested courses,
/// and any runner can suggest one (decisions § 2381). Runners' photos
/// stay on web — the phone has no reader for `race_listing_photos` yet.
class RaceDetailScreen extends StatefulWidget {
  final RaceService service;
  final String listingId;

  /// Test-only DI seam for the plan wizard the train action opens.
  final TrainingService? training;

  /// Test-only DI seam for whether the AI plan assistant is live.
  final Future<bool> Function()? loadAiPlanAvailable;

  const RaceDetailScreen({
    super.key,
    required this.service,
    required this.listingId,
    this.training,
    this.loadAiPlanAvailable,
  });

  @override
  State<RaceDetailScreen> createState() => _RaceDetailScreenState();
}

class _RaceDetailScreenState extends State<RaceDetailScreen> {
  final _courseFlight = SingleFlight();
  RaceListingView? _race;
  bool _loading = true;
  bool _loadFailed = false;
  List<RaceListingRun>? _runs;
  bool _runsFailed = false;
  /// The runner's plans, null until a read has answered: what the train
  /// action offers rests on them.
  List<RacePlanOwnPlan>? _ownPlans;
  bool _plansFailed = false;
  int _plansSeq = 0;
  RacePlanEffort? _recentEffort;

  /// The AI description is sent as soon as the wizard opens with it, so the
  /// action waits until this read has answered or failed.
  bool _effortSettled = false;
  bool _effortFailed = false;
  // Fail-closed: the AI action stays hidden until the deploy says the
  // assistant is live.
  bool _aiPlan = false;
  /// Null until a read has answered: the claim and course controls rest on it.
  List<OrganiserClub>? _myClubs;
  bool _clubsFailed = false;
  int _clubsSeq = 0;
  String? _mySuggestionRouteId;

  /// Sending a suggestion replaces the one still waiting, so none is offered
  /// before this read has said whether there is one.
  bool _mySuggestionRead = false;
  bool _mySuggestionFailed = false;
  int _mySuggestionSeq = 0;
  List<RaceCourseSuggestion> _suggestions = const [];
  bool _suggestionsFailed = false;
  int _suggestionsSeq = 0;
  bool _busy = false;

  late final TrainingService _training = widget.training ?? TrainingService();

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _openCourseDrive(String title, String routeId) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: ScreenName.courseDrive.settings,
      builder: (_) => CourseDriveScreen(
        title: title,
        load: () async {
          final c = await widget.service.fetchCourseForDrive(routeId);
          return CourseDriveCourse(
            line: [
              for (final w in c.line)
                DrivePoint(w.lat, w.lng, ele: w.elevationMetres),
            ],
            markers: [
              for (final m in c.markers)
                DriveMarkerInput(
                  kind: m.kind,
                  label: m.label,
                  lat: m.lat,
                  lng: m.lng,
                  positionM: m.positionM,
                  meta: m.meta,
                ),
            ],
          );
        },
      ),
    ));
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    RaceListingView? race;
    var failed = false;
    try {
      race = await widget.service.fetchRaceListing(widget.listingId);
    } catch (e) {
      debugPrint('RaceDetailScreen: listing load failed: $e');
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _race = race;
      _loadFailed = failed;
      _loading = false;
    });
    if (race != null) {
      unawaited(_loadPlanContext());
      unawaited(_loadCourseContext());
      await _loadRuns();
    }
  }

  // Auxiliary: none of these breaks the screen, and each failure is said in
  // the course tools with its own Retry (decisions § 3466).
  Future<void> _loadCourseContext() async {
    if (!widget.service.isSignedIn) return;
    await Future.wait([_loadClubs(), _loadMySuggestion(), _loadSuggestions()]);
  }

  Future<void> _loadClubs() async {
    final seq = ++_clubsSeq;
    if (_clubsFailed) setState(() => _clubsFailed = false);
    try {
      final clubs = await widget.service
          .fetchMyOrganiserClubs()
          .timeout(kBackendLoadTimeout);
      if (!mounted || seq != _clubsSeq) return;
      setState(() => _myClubs = clubs);
    } catch (e) {
      debugPrint('RaceDetailScreen: organiser clubs read failed: $e');
      if (!mounted || seq != _clubsSeq) return;
      setState(() => _clubsFailed = true);
    }
  }

  // The queue's own error waits for the clubs, which say whether the runner
  // reviews this race at all, so one Retry asks for both.
  Future<void> _retryClubs() => Future.wait([
        _loadClubs(),
        if (_suggestionsFailed) _loadSuggestions(),
      ]);

  Future<void> _loadMySuggestion() async {
    final seq = ++_mySuggestionSeq;
    if (_mySuggestionFailed) setState(() => _mySuggestionFailed = false);
    try {
      final routeId = await widget.service
          .fetchMyRaceCourseSuggestionRouteId(widget.listingId)
          .timeout(kBackendLoadTimeout);
      if (!mounted || seq != _mySuggestionSeq) return;
      setState(() {
        _mySuggestionRouteId = routeId;
        _mySuggestionRead = true;
      });
    } catch (e) {
      debugPrint('RaceDetailScreen: own suggestion read failed: $e');
      if (!mounted || seq != _mySuggestionSeq) return;
      setState(() => _mySuggestionFailed = true);
    }
  }

  // Empty for anyone who is not a reviewer. A queue already shown stands when
  // a later read of it fails.
  Future<void> _loadSuggestions() async {
    final seq = ++_suggestionsSeq;
    if (_suggestionsFailed) setState(() => _suggestionsFailed = false);
    try {
      final rows = await widget.service
          .fetchRaceCourseSuggestionsForReview(widget.listingId)
          .timeout(kBackendLoadTimeout);
      if (!mounted || seq != _suggestionsSeq) return;
      setState(() => _suggestions = rows);
    } catch (e) {
      debugPrint('RaceDetailScreen: suggestion queue read failed: $e');
      if (!mounted || seq != _suggestionsSeq) return;
      setState(() => _suggestionsFailed = true);
    }
  }

  // Re-reads the listing after a claim or course change without the loading
  // skeleton, so the screen stays put.
  Future<void> _refreshRace() async {
    try {
      final race = await widget.service.fetchRaceListing(widget.listingId);
      if (mounted && race != null) setState(() => _race = race);
    } catch (e) {
      debugPrint('RaceDetailScreen: listing refresh failed: $e');
    }
  }

  Future<void> _runCourseAction(
      Future<void> Function() action, String done, String failed) async {
    if (_busy) return;
    setState(() => _busy = true);
    var ok = false;
    try {
      await action();
      ok = true;
    } catch (e) {
      debugPrint('RaceDetailScreen: course action failed: $e');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    showTopBanner(context, ok ? done : failed);
    if (ok) await _refreshRace();
  }

  Future<void> _claim(RaceListingView race) async {
    final l = AppLocalizations.of(context);
    final clubs = _myClubs;
    if (clubs == null || clubs.isEmpty) return;
    var clubId = clubs.first.id;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          scrollable: true,
          title: Text(l.raceCourseClaimTitle),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.raceCourseClaimBody),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const Key('race-course-claim-club'),
                initialValue: clubId,
                isExpanded: true,
                decoration: InputDecoration(labelText: l.raceCourseClaimClub),
                items: [
                  for (final c in clubs)
                    DropdownMenuItem(
                        value: c.id,
                        child: Text(c.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setLocal(() => clubId = v ?? clubId),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(l.commonCancel)),
            FilledButton(
              key: const Key('race-course-claim-confirm'),
              onPressed: () => Navigator.pop(ctx, clubId),
              child: Text(l.raceCourseClaimConfirm),
            ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _runCourseAction(
      () => widget.service.claimRaceListing(race.id, picked),
      l.raceCourseClaimed,
      l.raceCourseClaimFailed,
    );
  }

  /// Links, changes or removes the course; with [approving], approves that
  /// suggestion by linking the club's own copy of it (web's link dialog).
  Future<void> _link(RaceListingView race,
      {RaceCourseSuggestion? approving}) async {
    final l = AppLocalizations.of(context);
    final clubId = race.organiserClubId;
    if (clubId == null) return;
    final current = race.course?.routeId;
    final choice = await showDialog<_LinkChoice>(
      context: context,
      builder: (_) => _LinkCourseDialog(
        loadRoutes: () => widget.service.fetchClubPublicRoutes(clubId),
        preferredRouteId: approving != null && approving.routeClubId == clubId
            ? approving.routeId
            : current,
        source: race.course?.source ?? 'official',
        approvingRouteName: approving?.routeName,
        canRemove: approving == null && current != null,
      ),
    );
    if (choice == null || !mounted) return;
    final (routeId: chosen, :source) = choice;
    if (chosen == null) {
      _unlink(race);
      return;
    }
    if (approving != null) {
      await _runCourseAction(
        () => widget.service.reviewRaceCourseSuggestion(approving.id, true,
            routeId: chosen, source: source),
        l.raceCourseReviewApproved,
        l.raceCourseReviewFailed,
      );
      await _loadSuggestions();
      return;
    }
    await _runCourseAction(
      () => widget.service.linkRaceCourse(race.id, chosen, source),
      l.raceCourseLinked,
      l.raceCourseLinkFailed,
    );
  }

  // Removing the course is held for the undo window rather than confirmed:
  // linking it again would not restore it, because a relink stamps a new
  // checked date (conventions.md § Destructive actions). Web's `unlink`.
  void _unlink(RaceListingView race) {
    final l = AppLocalizations.of(context);
    final service = widget.service;
    final before = _race;
    setState(() => _race = race.withoutCourse());
    deferDestructive(
      context,
      DeferredDestruction(
        message: l.raceCourseUnlinked,
        commit: () async {
          await service.linkRaceCourse(race.id, null, null);
          if (mounted) await _refreshRace();
        },
        restore: () {
          if (mounted) setState(() => _race = before);
        },
        onCommitError: (e) {
          debugPrint('RaceDetailScreen: course removal failed: $e');
          if (mounted) showTopBanner(context, l.raceCourseLinkFailed);
        },
      ),
    );
  }

  // A rejected suggestion cannot be put back into the queue, so the reject is
  // held for the undo window too. Web's `reject`.
  void _reject(RaceCourseSuggestion suggestion) {
    final l = AppLocalizations.of(context);
    final service = widget.service;
    final before = _suggestions;
    setState(() => _suggestions =
        _suggestions.where((s) => s.id != suggestion.id).toList());
    deferDestructive(
      context,
      DeferredDestruction(
        message: l.raceCourseReviewRejected,
        commit: () => service.reviewRaceCourseSuggestion(suggestion.id, false),
        restore: () {
          if (mounted) setState(() => _suggestions = before);
        },
        onCommitError: (e) {
          debugPrint('RaceDetailScreen: suggestion reject failed: $e');
          if (mounted) showTopBanner(context, l.raceCourseReviewFailed);
        },
      ),
    );
  }

  Future<void> _markChecked(RaceListingView race) async {
    final l = AppLocalizations.of(context);
    final routeId = race.course?.routeId;
    if (routeId == null) return;
    await _runCourseAction(
      () => widget.service
          .linkRaceCourse(race.id, routeId, race.course?.source ?? 'official'),
      l.raceCourseCheckedDone,
      l.raceCourseLinkFailed,
    );
  }

  Future<void> _suggest(RaceListingView race) async {
    final l = AppLocalizations.of(context);
    final picked = await showDialog<({String routeId, String note})>(
      context: context,
      builder: (_) => _SuggestCourseDialog(
        loadRoutes: widget.service.fetchMyPublicRoutes,
        preferredRouteId: _mySuggestionRouteId,
      ),
    );
    if (picked == null || !mounted) return;
    final chosen = picked.routeId;
    final text = picked.note;
    if (_busy) return;
    setState(() => _busy = true);
    var sent = false;
    try {
      await widget.service.suggestRaceCourse(race.id, chosen, text);
      sent = true;
    } catch (e) {
      debugPrint('RaceDetailScreen: suggestion failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (sent) _mySuggestionRouteId = chosen;
    });
    showTopBanner(
        context, sent ? l.raceCourseSuggested : l.raceCourseSuggestFailed);
  }

  Widget _courseTools(
      BuildContext context, AppLocalizations l, RaceListingView race) {
    final access = raceCourseAccess(
      signedIn: widget.service.isSignedIn,
      organiserClubId: race.organiserClubId,
      myOrganiserClubs: _myClubs ?? const [],
    );
    if (!access.canClaim &&
        !access.canManage &&
        !access.canSuggest &&
        _suggestions.isEmpty) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final hasCourse = race.course?.routeId != null;
    return Column(
      key: const Key('race-course-tools'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        Text(l.raceCourseToolsHeading, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (access.canClaim)
              OutlinedButton(
                key: const Key('race-course-claim'),
                onPressed: _busy ? null : () => _claim(race),
                child: Text(l.raceCourseClaim),
              ),
            if (access.canManage)
              OutlinedButton(
                key: const Key('race-course-link'),
                onPressed: _busy ? null : () => _courseFlight.openOnce(() => _link(race)),
                child: Text(hasCourse
                    ? l.raceCourseChangeCourse
                    : l.raceCourseLinkCourse),
              ),
            if (access.canManage && hasCourse)
              OutlinedButton(
                key: const Key('race-course-mark-checked'),
                onPressed: _busy ? null : () => _markChecked(race),
                child: Text(l.raceCourseMarkChecked),
              ),
            if (access.canSuggest)
              OutlinedButton(
                key: const Key('race-course-suggest'),
                onPressed: _busy || !_mySuggestionRead
                    ? null
                    : () => _courseFlight.openOnce(() => _suggest(race)),
                child: Text(l.raceCourseSuggest),
              ),
          ],
        ),
        if (_clubsFailed)
          AppErrorState.inline(
            key: const Key('race-course-clubs-error'),
            message: l.routeDetailClubsLoadFailed,
            onRetry: _retryClubs,
          ),
        if (access.canSuggest && _mySuggestionFailed)
          AppErrorState.inline(
            key: const Key('race-course-own-suggestion-error'),
            message: l.raceCourseOwnSuggestionLoadFailed,
            onRetry: _loadMySuggestion,
          ),
        if ((access.canClaim || access.canManage) && _suggestionsFailed)
          AppErrorState.inline(
            key: const Key('race-course-queue-error'),
            message: l.raceCourseQueueLoadFailed,
            onRetry: _loadSuggestions,
          ),
        if (access.canSuggest && _mySuggestionRouteId != null)
          Padding(
            key: const Key('race-course-suggest-pending'),
            padding: const EdgeInsets.only(top: 8),
            child:
                Text(l.raceCourseSuggestPending, style: theme.textTheme.bodySmall),
          ),
        if (_suggestions.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(l.raceCourseReviewHeading, style: theme.textTheme.titleSmall),
          if (_myClubs != null && !access.canManage)
            Padding(
              key: const Key('race-course-review-claim-first'),
              padding: const EdgeInsets.only(top: 4),
              child: Text(l.raceCourseReviewClaimFirst,
                  style: theme.textTheme.bodySmall),
            ),
          for (final s in _suggestions)
            Padding(
              key: ValueKey('race-course-suggestion-${s.id}'),
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.routeName, style: theme.textTheme.bodyLarge),
                  if (s.note != null && s.note!.isNotEmpty)
                    Text(s.note!, style: theme.textTheme.bodySmall),
                  if (access.canManage)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton(
                            key: const Key('race-course-approve'),
                            onPressed: _busy
                                ? null
                                : () => _courseFlight
                                    .openOnce(() => _link(race, approving: s)),
                            child: Text(l.raceCourseReviewApprove),
                          ),
                          OutlinedButton(
                            key: const Key('race-course-reject'),
                            onPressed: _busy ? null : () => _reject(s),
                            child: Text(l.raceCourseReviewReject),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  // Plans that could not be read are said in the train actions' place: a
  // plain "Build a plan" would tell a runner who has one that they do not
  // (decisions § 3452).
  Future<void> _loadPlans() async {
    final seq = ++_plansSeq;
    if (_plansFailed) setState(() => _plansFailed = false);
    try {
      final plans =
          await _training.fetchMyPlans().timeout(kBackendLoadTimeout);
      if (!mounted || seq != _plansSeq) return;
      setState(() => _ownPlans = [
            for (final p in plans)
              RacePlanOwnPlan(
                id: p.id,
                name: p.name,
                status: p.status,
                endDateIso: toIsoDate(p.endDate),
                goalDistanceM: p.goalDistanceM,
                goalTimeSeconds: p.goalTimeSeconds,
              ),
          ]);
    } catch (e) {
      debugPrint('RaceDetailScreen: plan read failed: $e');
      if (!mounted || seq != _plansSeq || _ownPlans != null) return;
      setState(() => _plansFailed = true);
    }
  }

  Future<void> _loadPlanContext() async {
    await _loadPlans();
    var ai = false;
    try {
      ai = await (widget.loadAiPlanAvailable ?? fetchAiPlanAvailable)();
    } catch (e) {
      debugPrint('RaceDetailScreen: AI plan capability lookup failed: $e');
    }
    if (!mounted || !ai) return;
    setState(() => _aiPlan = true);
    await _loadRecentEffort();
  }

  Future<void> _loadRecentEffort() async {
    setState(() {
      _effortSettled = false;
      _effortFailed = false;
    });
    RacePlanEffort? effort;
    var failed = false;
    try {
      final history =
          await _training.fetchPlanRunHistory().timeout(kBackendLoadTimeout);
      final anchor =
          history == null ? null : predictRaceLadder(history.efforts)?.anchor;
      if (anchor != null) {
        effort = RacePlanEffort(
          distanceM: anchor.distanceM,
          durationS: anchor.durationS,
          ageDays: anchor.ageDays,
        );
      }
    } catch (e) {
      debugPrint('RaceDetailScreen: recent-effort read failed: $e');
      failed = true;
    }
    if (!mounted) return;
    setState(() {
      _recentEffort = effort;
      _effortFailed = failed;
      _effortSettled = true;
    });
  }

  Future<void> _loadRuns() async {
    setState(() => _runsFailed = false);
    try {
      final runs = await widget.service.fetchMyRunsAtRace(widget.listingId);
      if (!mounted) return;
      setState(() => _runs = runs);
    } catch (e) {
      debugPrint('RaceDetailScreen: runs load failed: $e');
      if (!mounted) return;
      setState(() {
        _runs = null;
        _runsFailed = true;
      });
    }
  }

  Future<void> _trainFor(
    RaceListingView race, {
    String? notBeforeIso,
    String? describe,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.planNew.settings,
        builder: (_) => PlanNewScreen(
          training: _training,
          raceDateIso: race.raceDate,
          raceName: race.name,
          raceDistanceM: race.distanceM,
          raceListingId: race.id,
          notBeforeIso: notBeforeIso,
          initialDescription: describe,
          loadAiPlanAvailable: widget.loadAiPlanAvailable,
        ),
      ),
    );
  }

  Future<void> _import(RaceListingView race) async {
    final done = await showRaceImportSheet(
      context,
      service: widget.service,
      race: race,
    );
    if (done == true && mounted) {
      showTopBanner(context, AppLocalizations.of(context).racesImported);
      await _loadRuns();
    }
  }

  Future<void> _share(BuildContext context, RaceListingView race) async {
    try {
      await shareTextFrom(context, text: raceShareUrl(race.id), subject: race.name);
    } catch (e) {
      debugPrint('RaceDetailScreen: share failed: $e');
    }
  }

  Future<void> _launch(String url) async {
    final uri = Uri.tryParse(url);
    var ok = false;
    if (uri != null) {
      try {
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          ok = true;
        } else {
          debugPrint('RaceDetailScreen: no handler available for $url');
        }
      } catch (e) {
        debugPrint('RaceDetailScreen: launch failed for $url: $e');
      }
    }
    if (!ok && mounted) {
      showTopBanner(context, AppLocalizations.of(context).racesCouldNotOpenLink);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final race = _race;
    return DetailPage(
      title: race?.name ?? l.racesTitle,
      pinned: [
        if (race != null)
          Builder(
            builder: (btnContext) => IconButton(
              key: const Key('race-detail-share'),
              icon: const Icon(Icons.share_outlined),
              tooltip: l.racesDetailShare,
              onPressed: () => _share(btnContext, race),
            ),
          ),
      ],
      body: _loading
          ? SectionedDetailSkeleton(
              label: l.commonLoading,
              statCells: 3,
              hasAction: true,
              rows: 3,
            )
          : _loadFailed
              ? AppErrorState(message: l.racesDetailLoadFailed, onRetry: _load)
              : race == null
                  ? _message(l.racesDetailNotFound)
                  : _body(context, l, race),
    );
  }

  // The screen shows race dates as their ISO day (`race.raceDate`), so the
  // course dates follow suit.
  static String _isoDay(String timestamp) =>
      timestamp.length >= 10 ? timestamp.substring(0, 10) : timestamp;

  Widget _message(String text) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(text, textAlign: TextAlign.center),
        ),
      );

  Widget _body(BuildContext context, AppLocalizations l, RaceListingView race) {
    final theme = Theme.of(context);
    final today = toIsoDate(DateTime.now());
    // A result exists only from race day on; before that the screen says when
    // the import opens rather than offer one that can only come back empty.
    final canImport = race.raceDate.compareTo(today) <= 0;
    final trainable = racePlanPreset(
      raceDateIso: race.raceDate,
      distanceM: race.distanceM,
      todayIso: today,
    ).ok;
    final ownPlans = _ownPlans ?? const <RacePlanOwnPlan>[];
    final canTrainFor = trainable && !_plansFailed;
    final planRace = RacePlanRace(
      name: race.name,
      raceDateIso: race.raceDate,
      distanceM: race.distanceM,
    );
    // A plan ending before this race: the new plan queues behind it rather
    // than replacing or trimming it (decisions § 2008, § 2154).
    final chain = canTrainFor ? racePlanChain(ownPlans, planRace, today) : null;
    final course = race.course;
    final describe = canTrainFor && _aiPlan
        ? racePlanDescribe(
            race: planRace,
            goalTimeS: racePlanGoalTimeS(ownPlans, race.raceDate),
            recentEffort: _recentEffort,
            course: course == null
                ? null
                : RacePlanCourse(
                    ascentM: course.ascentM,
                    surface: (course.surface ?? '').isEmpty
                        ? null
                        : routeSurfaceLabel(l, course.surface!),
                  ),
            unit: activeDistanceUnit,
            l10n: l,
            localeTag: activeLocaleTag,
          )
        : null;
    final courseParts = <String>[
      if (course != null) ...[
        if ((course.distanceM ?? 0) > 0)
          formatDistanceForPref(course.distanceM!),
        if ((course.ascentM ?? 0) > 0)
          l.racesCourseGain(formatElevationForPref(course.ascentM)),
        if ((course.surface ?? '').isNotEmpty)
          routeSurfaceLabel(l, course.surface!),
      ],
    ];
    // The sentence names the club as the course's source, so it is shown
    // only while that club still vouches for it (decisions § 2406).
    final courseSource = course == null || !race.organiserIsOfficial
        ? null
        : raceCourseSourceLabel(l, course.source, race.organiserClubName);
    final listingProvenance = raceListingProvenance(
      organiserIsOfficial: race.organiserIsOfficial,
      provider: race.provider,
      isVerified: race.isVerified,
    );
    final courseProvenance = raceCourseProvenance(
      hasCourse: course != null,
      organiserIsOfficial: race.organiserIsOfficial,
      courseSource: course?.source,
    );
    // The page's one primary action: queue a plan behind the current one,
    // else build one, else (race day on) import the result.
    final HeroCta? primary = chain != null
        ? HeroCta(
            key: const Key('race-detail-add-to-season'),
            label: l.racesAddToSeason,
            onPressed: () => _trainFor(race, notBeforeIso: chain.notBeforeIso),
          )
        : canTrainFor
            ? HeroCta(
                key: const Key('race-detail-train'),
                label: l.racesBuildPlan,
                onPressed: _ownPlans == null ? null : () => _trainFor(race),
              )
            : canImport
                ? HeroCta(
                    label: l.racesImportResult,
                    onPressed: () => _import(race),
                  )
                : null;
    final secondary = <Widget>[
      if (canTrainFor && chain != null)
        OutlinedButton(
          key: const Key('race-detail-train'),
          onPressed: () => _trainFor(race),
          child: Text(l.racesBuildPlan),
        ),
      if (describe != null)
        OutlinedButton(
          key: const Key('race-detail-tailor-ai'),
          onPressed: _ownPlans == null || !_effortSettled
              ? null
              : () => _trainFor(race,
                  notBeforeIso: chain?.notBeforeIso, describe: describe),
          child: Text(l.racesTailorWithAi),
        ),
      if (race.entryUrl != null)
        OutlinedButton(
          onPressed: () => _launch(race.entryUrl!),
          child: Text(l.racesRacePage),
        ),
      if (race.resultsUrl != null)
        OutlinedButton(
          onPressed: () => _launch(race.resultsUrl!),
          child: Text(l.racesViewResults),
        ),
      if (canImport && (chain != null || canTrainFor))
        OutlinedButton(
          onPressed: () => _import(race),
          child: Text(l.racesImportResult),
        ),
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        DetailHero(
          title: race.name,
          padding: const EdgeInsets.only(top: 16),
          meta: [
            DetailMeta(icon: Icons.event, text: formatIsoDay(race.raceDate, activeLocaleTag)),
            if (race.distanceM != null)
              DetailMeta(
                icon: Icons.straighten,
                text: formatDistanceForPref(race.distanceM!.toDouble()),
              ),
            if (race.locationLabel != null)
              DetailMeta(
                  icon: Icons.place, text: race.locationLabel!),
          ],
          badges: [
            KeyedSubtree(
              key: const Key('race-detail-provenance'),
              child: ProvenanceBadge(provenance: listingProvenance),
            ),
          ],
          children: [
            const SizedBox(height: 4),
            Text(
              raceSourceLabel(l, race.provider, race.organiserClubName),
              key: const Key('race-detail-source'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (!race.isVerified)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child:
                    Text(l.racesUnverified, style: theme.textTheme.labelSmall),
              ),
          ],
          cta: primary,
        ),
        if (trainable && _plansFailed)
          AppErrorState.inline(
            key: const Key('race-detail-plans-error'),
            message: l.plansLoadError,
            onRetry: _loadPlans,
          ),
        if (secondary.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: secondary),
        ],
        if (describe != null && _effortFailed)
          AppErrorState.inline(
            key: const Key('race-detail-effort-error'),
            message: l.racesTailorRunsFailed,
            onRetry: _loadRecentEffort,
          ),
        if (chain != null)
          Padding(
            key: const Key('race-detail-season-hint'),
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l.racesAddToSeasonHint(
                  chain.planName,
                  formatIsoDay(chain.planEndIso, activeLocaleTag),
                  '${chain.recoveryDays}'),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (!canImport)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              l.racesDetailImportAfterRace(
                  formatIsoDay(race.raceDate, activeLocaleTag)),
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (courseParts.isNotEmpty) ...[
          const SizedBox(height: 24),
          Column(
            key: const Key('race-detail-course'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader.title(label: l.racesCourseHeading),
              const SizedBox(height: 4),
              Text(courseParts.join(' · '), style: theme.textTheme.bodyMedium),
              if (courseProvenance != null) ...[
                const SizedBox(height: 4),
                KeyedSubtree(
                  key: const Key('race-detail-course-provenance'),
                  child: ProvenanceBadge(provenance: courseProvenance),
                ),
              ],
              if (courseSource != null) ...[
                const SizedBox(height: 4),
                Text(
                  [
                    courseSource,
                    if (course?.checkedAt != null)
                      l.raceCourseChecked(_isoDay(course!.checkedAt!)),
                  ].join(' · '),
                  key: const Key('race-detail-course-source'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              if (course?.updatedAt != null) ...[
                const SizedBox(height: 4),
                Text(
                  l.raceCourseUpdated(_isoDay(course!.updatedAt!)),
                  key: const Key('race-detail-course-updated'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
              if (courseDriveGate && course?.routeId != null) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  key: const Key('race-detail-drive-course'),
                  icon: const Icon(Icons.directions_car_outlined),
                  label: Text(l.courseDriveTitle),
                  onPressed: () => _openCourseDrive(race.name, course!.routeId!),
                ),
              ],
            ],
          ),
        ],
        _courseTools(context, l, race),
        CourseAlertsSection.race(
          key: ValueKey('course-alerts-${race.id}'),
          service: widget.service,
          listingId: race.id,
          clubId: race.organiserIsOfficial ? race.organiserClubId : null,
          organiserClubs: _myClubs ?? const [],
        ),
        const SizedBox(height: 24),
        SectionHeader.title(label: l.racesDetailYourRuns),
        const SizedBox(height: 8),
        if (_runsFailed)
          Row(
            children: [
              Expanded(child: Text(l.racesDetailRunsFailed)),
              TextButton(onPressed: _loadRuns, child: Text(l.errorStateRetry)),
            ],
          )
        else if (_runs == null)
          Text(l.runHeatmapLoading, style: theme.textTheme.bodySmall)
        else if (_runs!.isEmpty)
          Text(l.racesDetailNoRuns, style: theme.textTheme.bodySmall)
        else
          for (final r in _runs!)
            ListCard.row(
              margin: const EdgeInsets.only(bottom: AppInsets.itemGap),
              dense: true,
              chevron: true,
              onTap: () => openRunLink(r.id),
              title: formatIsoInstantDay(r.startedAt, activeLocaleTag),
              subtitle: '${formatDistanceForPref(r.distanceM)} · '
                  '${r.chipTime != null ? '${l.racesChipTime} ${r.chipTime}' : formatEffortTime(r.durationS.toDouble())}',
            ),
      ],
    );
  }
}

/// What the link dialog answered: the route to link, or none to remove the
/// course.
typedef _LinkChoice = ({String? routeId, String source});

/// The routes a course dialog offers, read once it is open and given
/// [kBackendLoadTimeout].
mixin _CourseRoutes<T extends StatefulWidget> on State<T> {
  /// Null until a read has answered: an empty list tells the reader there are
  /// no public routes.
  List<CourseRouteOption>? _routes;
  bool _routesFailed = false;
  String? _routeId;

  Future<List<CourseRouteOption>> readRoutes();
  String? get preferredRouteId;

  @override
  void initState() {
    super.initState();
    _loadRoutes();
  }

  Future<void> _loadRoutes() async {
    if (_routesFailed) setState(() => _routesFailed = false);
    try {
      final routes = await readRoutes().timeout(kBackendLoadTimeout);
      if (!mounted) return;
      final preferred = preferredRouteId;
      setState(() {
        _routes = routes;
        _routeId = routes.any((r) => r.id == preferred)
            ? preferred
            : (routes.isEmpty ? null : routes.first.id);
      });
    } catch (e) {
      debugPrint('RaceDetailScreen: course routes read failed: $e');
      if (mounted) setState(() => _routesFailed = true);
    }
  }

  /// The route picker with [more] under it, or what stands in for them:
  /// loading, no routes, or a failed read with Retry. [name] starts each key.
  List<Widget> routeFields(
    AppLocalizations l, {
    required String name,
    required String label,
    required String failed,
    required String none,
    required List<Widget> more,
  }) {
    final routes = _routes;
    if (_routesFailed) {
      return [
        AppErrorState.inline(
          key: Key('$name-load-error'),
          message: failed,
          onRetry: _loadRoutes,
        ),
      ];
    }
    if (routes == null) {
      return [Text(l.commonLoading, key: Key('$name-loading'))];
    }
    if (routes.isEmpty) return [Text(none, key: Key('$name-empty'))];
    return [
      DropdownButtonFormField<String>(
        key: Key('$name-route'),
        initialValue: _routeId,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final r in routes)
            DropdownMenuItem(
                value: r.id,
                child: Text(r.name, overflow: TextOverflow.ellipsis)),
        ],
        onChanged: (v) => setState(() => _routeId = v),
      ),
      ...more,
    ];
  }
}

/// Links or changes the course, or approves a suggestion (web's link dialog).
class _LinkCourseDialog extends StatefulWidget {
  final Future<List<CourseRouteOption>> Function() loadRoutes;
  final String? preferredRouteId;
  final String source;

  /// The suggested route's name when approving a suggestion.
  final String? approvingRouteName;
  final bool canRemove;

  const _LinkCourseDialog({
    required this.loadRoutes,
    required this.preferredRouteId,
    required this.source,
    required this.approvingRouteName,
    required this.canRemove,
  });

  @override
  State<_LinkCourseDialog> createState() => _LinkCourseDialogState();
}

class _LinkCourseDialogState extends State<_LinkCourseDialog>
    with _CourseRoutes {
  late String _source = widget.source;

  @override
  Future<List<CourseRouteOption>> readRoutes() => widget.loadRoutes();

  @override
  String? get preferredRouteId => widget.preferredRouteId;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final approving = widget.approvingRouteName;
    final chosen = _routeId;
    return AlertDialog(
      scrollable: true,
      title: Text(approving != null
          ? l.raceCourseReviewApproveTitle
          : l.raceCourseLinkTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (approving != null) ...[
            Text(l.raceCourseReviewApproveBody(approving)),
            const SizedBox(height: 12),
          ],
          ...routeFields(
            l,
            name: 'race-course-link',
            label: l.raceCourseLinkRoute,
            failed: l.raceCourseRoutesLoadFailed,
            none: l.raceCourseLinkNoRoutes,
            more: [
              const SizedBox(height: 12),
              Text(l.raceCourseLinkSourceLabel),
              RadioGroup<String>(
                groupValue: _source,
                onChanged: (v) => setState(() => _source = v ?? _source),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RadioListTile<String>(
                      value: 'official',
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.raceCourseSourceOptionOfficial),
                    ),
                    RadioListTile<String>(
                      key: const Key('race-course-source-traced'),
                      value: 'traced',
                      contentPadding: EdgeInsets.zero,
                      title: Text(l.raceCourseSourceOptionTraced),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      actions: [
        if (widget.canRemove)
          TextButton(
            key: const Key('race-course-unlink'),
            onPressed: () => Navigator.pop<_LinkChoice>(
                context, (routeId: null, source: _source)),
            child: Text(l.raceCourseUnlink),
          ),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.commonCancel)),
        if (chosen != null)
          FilledButton(
            key: const Key('race-course-link-confirm'),
            onPressed: () => Navigator.pop<_LinkChoice>(
                context, (routeId: chosen, source: _source)),
            child: Text(approving != null
                ? l.raceCourseReviewApprove
                : l.raceCourseLinkConfirm),
          ),
      ],
    );
  }
}

/// The "Suggest a course" dialog. Its own State owns the note controller, so
/// the controller outlives the dialog's exit animation.
class _SuggestCourseDialog extends StatefulWidget {
  final Future<List<CourseRouteOption>> Function() loadRoutes;
  final String? preferredRouteId;

  const _SuggestCourseDialog({
    required this.loadRoutes,
    required this.preferredRouteId,
  });

  @override
  State<_SuggestCourseDialog> createState() => _SuggestCourseDialogState();
}

class _SuggestCourseDialogState extends State<_SuggestCourseDialog>
    with _CourseRoutes {
  final _note = TextEditingController();

  @override
  Future<List<CourseRouteOption>> readRoutes() => widget.loadRoutes();

  @override
  String? get preferredRouteId => widget.preferredRouteId;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final chosen = _routeId;
    return AlertDialog(
      scrollable: true,
      title: Text(l.raceCourseSuggestTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.raceCourseSuggestBody),
          const SizedBox(height: 12),
          ...routeFields(
            l,
            name: 'race-course-suggest',
            label: l.raceCourseSuggestRoute,
            failed: l.routesLoadErrorRetry,
            none: l.raceCourseSuggestNoRoutes,
            more: [
              TextField(
                key: const Key('race-course-suggest-note'),
                controller: _note,
                buildCounter: charLimitCounter(_note, 500),
                maxLines: 3,
                minLines: 1,
                decoration: InputDecoration(labelText: l.raceCourseSuggestNote),
              ),
            ],
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.commonCancel)),
        if (chosen != null)
          FilledButton(
            key: const Key('race-course-suggest-confirm'),
            onPressed: () {
              if (refuseTooLong(context, [_note])) return;
              Navigator.pop(context, (routeId: chosen, note: _note.text));
            },
            child: Text(l.raceCourseSuggestConfirm),
          ),
      ],
    );
  }
}
