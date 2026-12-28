// ignore_for_file: avoid_relative_lib_imports
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/race_service.dart';
import '../lib/widgets/course_alerts_section.dart';
import 'worst_case_layout.dart';

class _AlertsService extends RaceService {
  _AlertsService(this.alerts);

  final List<CourseAlertView> alerts;
  final Set<String> failing = {};
  bool signedIn = true;
  int clubsCalls = 0;
  List<OrganiserClub> clubs = const [
    OrganiserClub(id: 'club-1', name: 'Moab Trail Club')
  ];

  @override
  bool get isSignedIn => signedIn;

  @override
  bool get isReady => true;

  @override
  Future<List<CourseAlertView>> fetchCourseAlerts(
          {String? listingId, String? routeId, int limit = 20}) async {
    if (failing.contains('alerts')) throw Exception('offline');
    return alerts;
  }

  @override
  Future<List<OrganiserClub>> fetchMyOrganiserClubs() async {
    clubsCalls++;
    if (failing.contains('clubs')) throw Exception('offline');
    return clubs;
  }
}

void main() {
  worstCaseTestWidgets('the course alert cards', (tester, locale) async {
    final service = _AlertsService(const [
      CourseAlertView(
        id: 'alert-0',
        clubId: 'club-1',
        listingId: null,
        routeId: 'route-1',
        kind: 'closure',
        message: 'The river path is closed between mile 4 and the bridge; '
            'follow the marshals onto the road.',
        createdAt: '2036-10-01T09:00:00Z',
      ),
    ]);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            CourseAlertsSection.route(
              service: service,
              routeId: 'route-1',
              clubId: 'club-1',
            ),
          ],
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const Key('course-alert-alert-0')), findsOneWidget);
    expect(find.byKey(const Key('course-alert-remove-alert-0')), findsOneWidget);
    await walkScrollable(tester, primaryScrollable(), 'Course alerts');
  });

  group('a route whose viewer\'s clubs could not be read (decisions § 3472)',
      () {
    const section = Key('course-alerts');
    const clubsError = Key('course-alerts-clubs-error');
    const alertsError = Key('course-alerts-error');
    const post = Key('course-alert-post');

    Future<void> show(WidgetTester tester, _AlertsService service,
        {String? clubId = 'club-1'}) async {
      await tester.pumpWidget(worstCaseApp(
        locale: const Locale('en'),
        home: Scaffold(
          body: ListView(children: [
            CourseAlertsSection.route(
                service: service, routeId: 'route-1', clubId: clubId),
          ]),
        ),
      ));
      await tester.pump();
      await tester.pump();
    }

    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
    }

    testWidgets('says so, claims nothing about posting, and Retry brings the '
        'form', (tester) async {
      final service = _AlertsService(const [])..failing.add('clubs');
      await show(tester, service);
      expect(find.byKey(clubsError), findsOneWidget);
      expect(find.text("Couldn't load your clubs."), findsOneWidget);
      expect(find.byKey(const Key('course-alerts-empty')), findsNothing);
      expect(find.byKey(post), findsNothing);

      service.failing.clear();
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.byKey(clubsError), findsNothing);
      expect(find.byKey(post), findsOneWidget);
    });

    testWidgets('a runner who runs no club sees nothing once Retry has read',
        (tester) async {
      final service = _AlertsService(const [])
        ..clubs = const []
        ..failing.add('clubs');
      await show(tester, service);
      service.failing.clear();
      await tester.tap(find.text('Retry'));
      await settle(tester);
      expect(find.byKey(section), findsNothing);
    });

    testWidgets('nothing is read or said when no club could post, or signed '
        'out', (tester) async {
      final service = _AlertsService(const [])..failing.add('clubs');
      await show(tester, service, clubId: null);
      expect(find.byKey(section), findsNothing);

      await tester.pumpWidget(const SizedBox());
      service.signedIn = false;
      await show(tester, service);
      expect(find.byKey(section), findsNothing);
      expect(service.clubsCalls, 0);
    });

    testWidgets('with the alerts unread too, one Retry reads both',
        (tester) async {
      final service = _AlertsService(const [])
        ..failing.addAll(['alerts', 'clubs']);
      await show(tester, service);
      expect(find.byKey(alertsError), findsOneWidget);
      expect(find.byKey(clubsError), findsNothing);

      service.failing.clear();
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.byKey(alertsError), findsNothing);
      expect(find.byKey(post), findsOneWidget);
    });
  });
}
