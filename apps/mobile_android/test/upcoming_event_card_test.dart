import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:core_models/core_models.dart' hide Route;
import '../lib/event_park_course.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/screens/group_run_screen.dart';
import '../lib/social_service.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/top_banner.dart';
import '../lib/widgets/upcoming_event_card.dart';

EventView _event({
  String title = 'Saturday 5k',
  String? meetLabel,
  DateTime? nextInstanceStart,
  EventParkCourse? parkCourse,
}) {
  final when = nextInstanceStart ?? DateTime.now().add(const Duration(hours: 5));
  final row = EventRow(
    raceStartMode: 'host_go',
    id: 'e1',
    clubId: 'c1',
    title: title,
    startsAt: when,
    authorId: 'user1',
    category: 'run',
    isPublic: true,
    meetLabel: meetLabel,
  );
  return EventView(
    row: row,
    byday: null,
    attendeeCount: 10,
    viewerRsvp: 'going',
    nextInstanceStart: when,
    parkCourse: parkCourse,
  );
}

Future<void> _pump(
  WidgetTester tester,
  EventView event, {
  VoidCallback? onTap,
  ThemeData? theme,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: UpcomingEventCard(event: event, onTap: onTap),
      ),
    ),
  );
}

class _ClubsSocial extends SocialService {
  final reads = <Completer<({String slug, String kind, String name})?>>[];

  @override
  Future<({String slug, String kind, String name})?> fetchEventClubRef(
      String eventId) {
    final c = Completer<({String slug, String kind, String name})?>();
    reads.add(c);
    return c.future;
  }
}

/// Resolves every event to [ref]; the posted run's own page then finds the
/// run gone and reads nothing more.
class _RefSocial extends SocialService {
  _RefSocial(this.ref);

  final ({String slug, String kind, String name}) ref;

  @override
  Future<({String slug, String kind, String name})?> fetchEventClubRef(
          String eventId) async =>
      ref;

  @override
  Future<EventView?> fetchEventById(String eventId) async => null;

  @override
  Future<({double lat, double lng})?> fetchEventMeetPoint(
          String eventId) async =>
      null;
}

Future<void> _pumpOpener(
    WidgetTester tester, SocialService social, EventView event) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => UpcomingEventCard(
            event: event,
            onTap: () => openUpcomingEvent(context, social, event),
          ),
        ),
      ),
    ),
  );
}

void main() {
  // Issue #1374 (NS-11, NS-12 class): the card read the runner's clubs before
  // opening the event, so a double tap read twice and could open two details,
  // and a club it could not find left the tap doing nothing.
  group('openUpcomingEvent', () {
    testWidgets('a second tap during the clubs read is dropped',
        (tester) async {
      final social = _ClubsSocial();
      final event = _event();
      await _pumpOpener(tester, social, event);
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.pump();
      expect(social.reads, hasLength(1));
      social.reads.single.complete(null);
      await tester.pump();
      await tester.pump(kTopBannerMaxDuration + const Duration(seconds: 1));
    });

    testWidgets('a club it cannot find says so, and Retry reads again',
        (tester) async {
      final social = _ClubsSocial();
      final event = _event();
      await _pumpOpener(tester, social, event);
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.pump();
      social.reads.single.complete(null);
      await tester.pump();
      await tester.pump();
      expect(find.text("Couldn't open this event."), findsOneWidget);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      expect(social.reads, hasLength(2));
      social.reads.last.complete(null);
      await tester.pump();
      await tester.pump(kTopBannerMaxDuration + const Duration(seconds: 1));
    });
  });

  // Issue #1623: a posted group run is an event of a hidden host club, so
  // the card opens its own page, and a club event still opens the club's.
  group('openUpcomingEvent hand-off', () {
    // The opener's single flight is held while the page it pushed is open,
    // so each case goes back from the page to free it for the next.
    Future<void> back(WidgetTester tester) async {
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('a posted run opens its own page', (tester) async {
      final social =
          _RefSocial((slug: 'host-0123456789ab', kind: 'host', name: 'Sam'));
      await _pumpOpener(tester, social, _event());
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
          tester.widget<GroupRunScreen>(find.byType(GroupRunScreen)).eventId,
          'e1');
      expect(find.byType(EventDetailScreen), findsNothing);
      await back(tester);
    });

    testWidgets('a club event opens the club event page', (tester) async {
      final social = _RefSocial((slug: 'rrr', kind: 'club', name: 'RRR'));
      await _pumpOpener(tester, social, _event());
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final page =
          tester.widget<EventDetailScreen>(find.byType(EventDetailScreen));
      expect(page.clubSlug, 'rrr');
      expect(page.eventId, 'e1');
      expect(find.byType(GroupRunScreen), findsNothing);
      await back(tester);
    });
  });

  group('UpcomingEventCard', () {
    testWidgets('renders the event title', (tester) async {
      await _pump(tester, _event(title: 'Parkrun Saturday'));
      expect(find.text('Parkrun Saturday'), findsOneWidget);
    });

    testWidgets('renders the RSVP label', (tester) async {
      await _pump(tester, _event());
      expect(find.textContaining("RSVP'D"), findsOneWidget);
    });

    testWidgets('renders meet location label when provided', (tester) async {
      await _pump(tester, _event(meetLabel: 'Bandstand, Hyde Park'));
      expect(find.text('Bandstand, Hyde Park'), findsOneWidget);
    });

    testWidgets('names the park course the event runs (issue #1627)',
        (tester) async {
      await _pump(
          tester,
          _event(
              parkCourse: parseEventParkCourse(const {
            'id': 'pc1',
            'slug': 'lake-loop',
            'status': 'open',
            'season_reopens_on': null,
            'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
            'parks': {
              'name': 'Pocahontas State Park',
              'slug': 'pocahontas',
              'region_code': 'US-VA',
            },
          })));
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      await _pump(tester, _event());
      expect(find.byKey(const ValueKey('upcoming-event-course')), findsNothing);
    });

    testWidgets('omits meet location when meetLabel is null', (tester) async {
      await _pump(tester, _event(meetLabel: null));
      expect(find.byIcon(Icons.place), findsNothing);
    });

    testWidgets('date-only schedule row survives a narrow width without '
        'overflowing', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                child: UpcomingEventCard(event: _event(meetLabel: null)),
              ),
            ),
          ),
        ),
      );
      // With no meet label the date is the only schedule-row text; at 200
      // it must ellipsize instead of throwing a RenderFlex overflow (the
      // harness fails the test on one).
      expect(find.byIcon(Icons.schedule), findsOneWidget);
    });

    testWidgets('long title + meet label survive a narrow width without '
        'overflowing', (tester) async {
      const longTitle =
          'Jahresabschluss-Vereinsmeisterschaft mit anschliessendem '
          'gemeinsamem Fruehstueckslauf am Flussufer';
      const longMeet =
          'Treffpunkt am Haupteingang des Stadtparks neben dem grossen '
          'Brunnen gegenueber der Strassenbahnhaltestelle';
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: UpcomingEventCard(
                  event: _event(title: longTitle, meetLabel: longMeet),
                ),
              ),
            ),
          ),
        ),
      );
      // Title and meet label must ellipsize; a RenderFlex overflow fails
      // the test via the harness.
      expect(find.text(longTitle), findsOneWidget);
      expect(find.text(longMeet), findsOneWidget);
    });

    testWidgets('calls onTap when tapped', (tester) async {
      var taps = 0;
      await _pump(tester, _event(), onTap: () => taps++);
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.pump();
      expect(taps, 1);
    });

    testWidgets('null onTap does not crash on tap', (tester) async {
      await _pump(tester, _event());
      await tester.tap(find.byType(UpcomingEventCard));
      await tester.pump();
      // No exception — InkWell with a null onTap is inert.
      expect(tester.takeException(), isNull);
    });
  });

  group('UpcomingEventCard — relative-time badge', () {
    testWidgets('an imminent event (<=1 min out) reads "Starting now"',
        (tester) async {
      await _pump(
        tester,
        _event(
          nextInstanceStart: DateTime.now().add(const Duration(seconds: 30)),
        ),
      );
      expect(find.textContaining('Starting now'), findsOneWidget);
    });

    testWidgets('a few-minutes-out event reads "In N min"', (tester) async {
      await _pump(
        tester,
        _event(
          // +30 s buffer so the elapsed-during-test ms can't drop the
          // whole-minute count below 20 (inMinutes truncates).
          nextInstanceStart:
              DateTime.now().add(const Duration(minutes: 20, seconds: 30)),
        ),
      );
      expect(find.textContaining('In 20 min'), findsOneWidget);
    });

    testWidgets('exactly one hour out reads "In 1 hour"', (tester) async {
      await _pump(
        tester,
        _event(
          // A small buffer so the boundary lands cleanly on the 1h bucket.
          nextInstanceStart:
              DateTime.now().add(const Duration(hours: 1, seconds: 30)),
        ),
      );
      expect(find.textContaining('In 1 hour'), findsOneWidget);
    });

    testWidgets('several hours out reads "In N hours"', (tester) async {
      await _pump(
        tester,
        _event(
          nextInstanceStart:
              DateTime.now().add(const Duration(hours: 6, minutes: 1)),
        ),
      );
      expect(find.textContaining('In 6 hours'), findsOneWidget);
    });

    testWidgets('between 24h and 48h reads "Tomorrow"', (tester) async {
      await _pump(
        tester,
        _event(
          nextInstanceStart:
              DateTime.now().add(const Duration(hours: 30)),
        ),
      );
      expect(find.textContaining('Tomorrow'), findsOneWidget);
    });

    testWidgets('more than 48h out reads "In N days"', (tester) async {
      await _pump(
        tester,
        _event(
          nextInstanceStart:
              DateTime.now().add(const Duration(days: 3, hours: 1)),
        ),
      );
      expect(find.textContaining('In 3 days'), findsOneWidget);
    });
  });
}
