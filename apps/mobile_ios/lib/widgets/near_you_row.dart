import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show DateFormat;

import '../l10n/gen/app_localizations.dart';
import '../preferences.dart';
import '../race_service.dart';
import '../recurrence.dart' show wallTimeInZoneOrLocal;
import '../screen_names.dart';
import '../screens/club_detail_screen.dart';
import '../screens/event_detail_screen.dart';
import '../screens/park_courses_screen.dart';
import '../screens/public_route_screen.dart';
import '../screens/race_detail_screen.dart';
import '../social_service.dart';
import '../training_service.dart';
import 'top_banner.dart';

/// The round kind mark that leads a `happening_near` row, shared by the Near
/// you section and Home's "This week near you" row.
class NearYouKindBadge extends StatelessWidget {
  const NearYouKindBadge({super.key, required this.kind});

  final String kind;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (icon, fill, ink) = switch (kind) {
      'event' => (Icons.event, scheme.primaryContainer, scheme.onPrimaryContainer),
      'club' => (
          Icons.groups_outlined,
          scheme.secondaryContainer,
          scheme.onSecondaryContainer
        ),
      'race' => (Icons.flag_outlined, scheme.tertiaryContainer, scheme.onTertiaryContainer),
      'park_course' => (Icons.park_outlined, scheme.primary, scheme.onPrimary),
      _ => (Icons.route, scheme.surfaceContainerHighest, scheme.onSurface),
    };
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
      child: ExcludeSemantics(child: Icon(icon, size: 20, color: ink)),
    );
  }
}

/// The line under a `happening_near` row's title: what it is, when, how long
/// and how far away, joined by dots. [tag] is the locale tag dates format in.
String nearYouMeta(AppLocalizations l10n, String tag, HappeningNearRow row) {
  final d = row.details;
  final length = d['distance_m'] as num?;
  final away = row.distanceM;
  final parts = <String?>[
    ...switch (row.kind) {
      'event' => [
          d['club_name'] as String?,
          if (row.startsAt case final at?)
            DateFormat.E(tag)
                .add_jm()
                .format(wallTimeInZoneOrLocal(at, d['timezone'] as String?)),
        ],
      'club' => [
          l10n.nearYouKindClub,
          if (d['member_count'] case final num n)
            l10n.clubsMemberCount(n.toInt()),
        ],
      'race' => [
          l10n.nearYouKindRace,
          if (DateTime.tryParse('${d['race_date'] ?? ''}') case final day?)
            DateFormat.yMMMd(tag).format(day),
          if (length != null && length > 0) compactDistanceForPref(length),
        ],
      'park_course' => [l10n.nearYouKindParkCourse, l10n.nearYouRunAnyTime],
      _ => [
          l10n.nearYouKindRoute,
          if (length != null && length > 0) compactDistanceForPref(length),
        ],
    },
    if (away != null) l10n.discoverDistanceAway(compactDistanceForPref(away)),
  ];
  return [
    for (final p in parts)
      if (p != null && p.isNotEmpty) p,
  ].join(' · ');
}

Future<void> _push(BuildContext context, ScreenName name, Widget screen) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: name.settings,
      builder: (_) => screen,
    ));

Future<void> openNearYouClub(
  BuildContext context,
  String slug, {
  required ApiClient api,
  required SocialService social,
  TrainingService? training,
}) =>
    _push(
      context,
      ScreenName.clubDetail,
      ClubDetailScreen(
        social: social,
        training: training ?? TrainingService(),
        apiClient: api,
        slug: slug,
      ),
    );

/// Opens the screen a `happening_near` row stands for. A row that cannot be
/// opened (no id, no club to route an event through) does nothing; a park
/// course that cannot be resolved says so.
Future<void> openNearYouRow(
  BuildContext context,
  HappeningNearRow row, {
  required ApiClient api,
  required SocialService social,
  TrainingService? training,
}) async {
  final id = row.id;
  if (id == null) return;
  final d = row.details;
  switch (row.kind) {
    case 'event':
      final club = (d['club_slug'] ?? d['club_id']) as String?;
      if (club == null) return;
      await _push(
        context,
        ScreenName.eventDetail,
        EventDetailScreen(
            social: social, clubSlug: club, eventId: id, api: api),
      );
    case 'club':
      final slug = d['slug'] as String?;
      if (slug == null) return;
      await openNearYouClub(context, slug,
          api: api, social: social, training: training);
    case 'race':
      await _push(
        context,
        ScreenName.raceDetail,
        RaceDetailScreen(
          service: RaceService(api: api),
          listingId: id,
          training: training,
        ),
      );
    case 'park_course':
      final l10n = AppLocalizations.of(context);
      ({ParkListing park, ParkCourseListing course})? found;
      try {
        found = await api.fetchParkCourseById(id);
      } catch (e) {
        debugPrint('near you: park course resolve failed: $e');
      }
      if (!context.mounted) return;
      final hit = found;
      if (hit == null) {
        showTopBanner(context, l10n.runDetailParkCourseOpenFailed);
        return;
      }
      await _push(
        context,
        ScreenName.parkCourse,
        ParkCourseScreen(api: api, listing: hit.park, course: hit.course),
      );
    case 'route':
      await _push(context, ScreenName.publicRoute,
          PublicRouteScreen(api: api, routeId: id));
  }
}
