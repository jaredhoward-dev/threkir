// `openEventPath` is the one place an event link on the phone turns into a
// screen (issue #1623, decisions § 2982): a club event's path opens the club
// event page, the stable-id path opens the posted group run page, and any
// other path opens nothing.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/event_nav.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screen_names.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/screens/group_run_screen.dart';
import '../lib/social_service.dart';

class _Social extends SocialService {
  @override
  Future<({String slug, String kind, String name})?> fetchEventClubRef(
          String eventId) async =>
      null;
}

class _Pushes extends NavigatorObserver {
  final names = <String?>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) names.add(route.settings.name);
  }
}

Future<_Pushes> _open(WidgetTester tester, String path) async {
  final pushes = _Pushes();
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    navigatorObservers: [pushes],
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => openEventPath(context, path, social: _Social()),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  return pushes;
}

void main() {
  testWidgets('a club event path opens the club event page', (tester) async {
    final pushes = await _open(tester, '/clubs/run%20club/events/e1');
    final page =
        tester.widget<EventDetailScreen>(find.byType(EventDetailScreen));
    expect(page.clubSlug, 'run club');
    expect(page.eventId, 'e1');
    expect(find.byType(GroupRunScreen), findsNothing);
    expect(pushes.names, [ScreenName.eventDetail.settings.name]);
  });

  testWidgets('a stable-id path opens the group run page', (tester) async {
    final pushes = await _open(tester, '/events/e1');
    final page = tester.widget<GroupRunScreen>(find.byType(GroupRunScreen));
    expect(page.eventId, 'e1');
    expect(find.byType(EventDetailScreen), findsNothing);
    expect(pushes.names, [ScreenName.groupRun.settings.name]);
  });

  for (final path in [
    '/routes/r1',
    '/events/',
    'events/e1',
    '/events/e1/edit',
    '/clubs/rrr/events/',
    '/clubs/rrr/events/e1/extra',
    '',
  ]) {
    testWidgets('"$path" opens nothing', (tester) async {
      final pushes = await _open(tester, path);
      expect(pushes.names, isEmpty);
      expect(find.byType(EventDetailScreen), findsNothing);
      expect(find.byType(GroupRunScreen), findsNothing);
      expect(find.text('open'), findsOneWidget);
    });
  }
}
