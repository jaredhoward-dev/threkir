import 'package:api_client/api_client.dart' show ApiClient;
import 'package:flutter/material.dart';

import 'screen_names.dart';
import 'screens/event_detail_screen.dart';
import 'screens/group_run_screen.dart';
import 'social_service.dart';

final _clubEvent = RegExp(r'^/clubs/([^/]+)/events/([^/]+)$');
final _stableEvent = RegExp(r'^/events/([^/]+)$');

/// Opens the page an `eventPath` (`group_run.dart`) names: a club event's
/// page for `/clubs/<slug>/events/<id>`, and the stable-id page for
/// `/events/<id>`, which shows a posted group run itself and forwards a club
/// event to its club's page (issue #1623, decisions § 2982). Every event
/// link on the phone goes through here, so a posted run is never opened as
/// a club event. A path that names neither opens nothing.
Future<void> openEventPath(
  BuildContext context,
  String path, {
  required SocialService social,
  ApiClient? api,
}) {
  final club = _clubEvent.firstMatch(path);
  final stable = _stableEvent.firstMatch(path);
  final ScreenName name;
  final Widget screen;
  if (club != null) {
    name = ScreenName.eventDetail;
    screen = EventDetailScreen(
        social: social,
        clubSlug: Uri.decodeComponent(club[1]!),
        eventId: club[2]!,
        api: api);
  } else if (stable != null) {
    name = ScreenName.groupRun;
    screen = GroupRunScreen(social: social, eventId: stable[1]!, api: api);
  } else {
    return Future.value();
  }
  return Navigator.of(context).push(MaterialPageRoute<void>(
    settings: name.settings,
    builder: (_) => screen,
  ));
}
