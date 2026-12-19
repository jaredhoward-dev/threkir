import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSpace, DetailMeta, ListCard;

import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../backend_timeout.dart';
import '../event_nav.dart';
import '../group_run.dart' show eventPath;
import '../social_service.dart';
import 'single_flight.dart';
import 'top_banner.dart';

/// How far ahead Home's Today block looks for the runner's next club event
/// (decisions § 2285). The Run tab keeps `fetchNextRsvpedEvent`'s own 48 h
/// default, where the card stands in for the last run just before the event.
const kHomeEventWindow = Duration(days: 7);

final _eventFlight = SingleFlight();

/// Opens [event]'s page. An event row carries its club's id, not the slug
/// the club event page needs, so the slug and the club's kind are read by
/// the event's id: a posted group run (its club is a host club, decisions
/// § 2982) opens its own page, and its host club is not one of the runner's
/// clubs. An event that cannot be resolved (the read failed, or it is gone)
/// says so with Retry rather than opening a broken screen or doing nothing.
/// A second tap while the read is in flight is dropped.
Future<void> openUpcomingEvent(
        BuildContext context, SocialService social, EventView event) =>
    _eventFlight.openOnce(() async {
  ({String slug, String kind, String name})? ref;
  try {
    ref = await social
        .fetchEventClubRef(event.row.id)
        .timeout(kBackendLoadTimeout);
  } catch (e) {
    debugPrint('fetchEventClubRef failed: $e');
  }
  if (!context.mounted) return;
  if (ref == null) {
    final l10n = AppLocalizations.of(context);
    showTopBanner(
      context,
      l10n.upcomingEventOpenFailed,
      duration: kTopBannerMaxDuration,
      actionLabel: l10n.errorStateRetry,
      onAction: () {
        if (context.mounted) openUpcomingEvent(context, social, event);
      },
    );
    return;
  }
  await openEventPath(
    context,
    eventPath(event.row.id, slug: ref.slug, kind: ref.kind),
    social: social,
  );
});

/// Small tappable card for the runner's next `going` club event: on the Run
/// tab's idle state within 48 hours, where it replaces the last-run card so
/// the imminent commitment gets priority, and in Home's Today block within
/// [kHomeEventWindow].
class UpcomingEventCard extends StatelessWidget {
  final EventView event;
  final VoidCallback? onTap;
  const UpcomingEventCard({super.key, required this.event, this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final when = event.nextInstanceStart;
    final relative = _relativeFromNow(l10n, when);

    return ListCard.row(
      onTap: onTap,
      chevron: onTap != null,
      leading: Icon(Icons.event, color: theme.colorScheme.primary),
      title: event.row.title,
      titleMaxLines: 1,
      subtitle: l10n.upcomingEventBadge(relative),
      meta: Wrap(
        spacing: AppSpace.smPlus,
        runSpacing: AppSpace.xxs,
        children: [
          DetailMeta(
            icon: Icons.schedule,
            text: fmtEventDate(
                when, localeToTag(Localizations.localeOf(context))),
          ),
          if (event.row.meetLabel case final label?)
            DetailMeta(icon: Icons.place, text: label),
          if (event.parkCourse case final course?)
            DetailMeta(
              key: const ValueKey('upcoming-event-course'),
              icon: Icons.park_outlined,
              text: l10n.eventCourseRuns(course.name),
            ),
        ],
      ),
    );
  }

  static String _relativeFromNow(AppLocalizations l10n, DateTime when) {
    final diff = when.difference(DateTime.now());
    if (diff.inMinutes < 60) {
      return diff.inMinutes <= 1
          ? l10n.upcomingEventStartingNow
          : l10n.upcomingEventInMinutes(diff.inMinutes);
    }
    if (diff.inHours < 24) {
      return l10n.upcomingEventInHours(diff.inHours);
    }
    if (diff.inHours < 48) return l10n.upcomingEventTomorrow;
    return l10n.upcomingEventInDays(diff.inDays);
  }
}
