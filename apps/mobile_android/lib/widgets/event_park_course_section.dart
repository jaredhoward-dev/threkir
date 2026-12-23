import 'package:api_client/api_client.dart' show ApiClient;
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../event_park_course.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../preferences.dart';
import '../screen_names.dart';
import '../screens/park_courses_screen.dart';
import '../social_service.dart';
import 'top_banner.dart';

/// Opens the course screen for the course an event names. The embed carries
/// the course's id and names only, so the course and its park are read whole
/// first, as every other id-only link to a course does.
Future<void> openEventParkCourse(
  BuildContext context, {
  required ApiClient api,
  required EventParkCourse course,
}) async {
  final l10n = AppLocalizations.of(context);
  final navigator = Navigator.of(context);
  try {
    final found = await api.fetchParkCourseById(course.id);
    if (found == null) {
      if (context.mounted) showTopBanner(context, l10n.eventCourseOpenFailed);
      return;
    }
    await navigator.push(MaterialPageRoute<void>(
      settings: ScreenName.parkCourse.settings,
      builder: (_) => ParkCourseScreen(
        api: api,
        listing: found.park,
        course: found.course,
      ),
    ));
  } catch (e) {
    debugPrint('openEventParkCourse failed: $e');
    if (context.mounted) showTopBanner(context, l10n.eventCourseOpenFailed);
  }
}

/// The event page's park course block (issue #1627): the course it runs as a
/// link, the course's length when the event gives no distance, a line while
/// the course is closed, and the course times set at one occurrence.
class EventParkCourseSection extends StatefulWidget {
  const EventParkCourseSection({
    super.key,
    required this.social,
    required this.event,
    required this.instance,
    required this.onOpenCourse,
  });

  final SocialService social;
  final EventView event;

  /// The occurrence whose course times are listed.
  final DateTime instance;
  final VoidCallback onOpenCourse;

  @override
  State<EventParkCourseSection> createState() => _EventParkCourseSectionState();
}

class _EventParkCourseSectionState extends State<EventParkCourseSection> {
  List<EventCourseTimeView>? _times;
  bool _timesFailed = false;
  double? _lengthM;
  int _read = 0;

  @override
  void initState() {
    super.initState();
    _loadTimes();
    _loadLength();
  }

  @override
  void didUpdateWidget(EventParkCourseSection old) {
    super.didUpdateWidget(old);
    if (old.event.row.id != widget.event.row.id ||
        !old.instance.isAtSameMomentAs(widget.instance)) {
      _loadTimes();
    }
  }

  Future<void> _loadTimes() async {
    final read = ++_read;
    setState(() {
      _times = null;
      _timesFailed = false;
    });
    try {
      final times = await widget.social
          .fetchEventCourseTimes(widget.event.row.id, widget.instance);
      if (!mounted || read != _read) return;
      setState(() => _times = times);
    } catch (e) {
      debugPrint('fetchEventCourseTimes failed: $e');
      if (!mounted || read != _read) return;
      setState(() => _timesFailed = true);
    }
  }

  Future<void> _loadLength() async {
    final own = widget.event.row.distanceM;
    if (own != null) return;
    try {
      final metres =
          await widget.social.fetchEventCourseLengthM(widget.event.row.id, own);
      if (!mounted) return;
      setState(() => _lengthM = metres);
    } catch (e) {
      debugPrint('fetchEventCourseLengthM failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final course = widget.event.parkCourse;
    if (course == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final muted = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final own = widget.event.row.distanceM;
    final length =
        eventCourseDistanceM(own, _lengthM) ?? eventCourseDistanceM(own, course.distanceM);
    final closure = eventCourseClosure(
        status: course.status, seasonReopensOn: course.seasonReopensOn);
    final times = _times;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: AppSpace.md),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('event-course-link'),
            style: TextButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(48, 48),
              alignment: AlignmentDirectional.centerStart,
            ),
            onPressed: widget.onOpenCourse,
            icon: const Icon(Icons.route_outlined, size: 18),
            label: Text(l10n.eventCourseRuns(course.name)),
          ),
        ),
        Text(course.parkName, key: const ValueKey('event-course-park'), style: muted),
        if (length != null) ...[
          const SizedBox(height: AppSpace.xxs),
          Text(
            l10n.eventCourseDistance(formatDistanceForPref(length)),
            key: const ValueKey('event-course-distance'),
            style: muted,
          ),
        ],
        if (closure != null) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            switch (closure) {
              EventCourseClosure(kind: EventCourseClosureKind.closed) =>
                l10n.eventCourseClosed,
              EventCourseClosure(reopens: final day?) =>
                l10n.eventCourseSeasonalReopens(formatDateMed(day, tag)),
              _ => l10n.eventCourseSeasonal,
            },
            key: const ValueKey('event-course-closure'),
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.error),
          ),
        ],
        SectionHeader(label: l10n.eventCourseTimesTitle),
        if (_timesFailed)
          Row(
            key: const ValueKey('event-course-times-failed'),
            children: [
              Expanded(child: Text(l10n.eventCourseTimesFailed, style: muted)),
              TextButton(
                key: const ValueKey('event-course-times-retry'),
                onPressed: _loadTimes,
                child: Text(l10n.errorStateRetry),
              ),
            ],
          )
        else if (times == null)
          Semantics(
            label: l10n.commonLoading,
            child: const Padding(
              key: ValueKey('event-course-times-loading'),
              padding: EdgeInsets.symmetric(vertical: AppSpace.sm),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          )
        else if (times.isEmpty)
          Text(l10n.eventCourseTimesEmpty,
              key: const ValueKey('event-course-times-empty'), style: muted)
        else
          for (final (i, t) in times.indexed)
            Padding(
              key: ValueKey('event-course-time-${t.time.effortId}'),
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Text('${i + 1}', style: muted),
                  ),
                  Expanded(
                    child: Text(
                      t.name ?? l10n.eventCourseTimesRunner,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Text(
                    formatEffortTime(t.time.seconds),
                    style: theme.textTheme.bodyLarge?.copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
      ],
    );
  }
}
