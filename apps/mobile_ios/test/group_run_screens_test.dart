// A group run posted without a club (issue #1623, decisions § 2982): the
// posting form's public-place gate and its refusal sentences, the run's own
// page for its host and for a stranger, and the Near you rows and entry
// point. Web twin: apps/web/tests-e2e/social/group-runs.spec.ts.
import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart' hide Route;
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_map/flutter_map.dart' show FlutterMap;
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:ui_kit/ui_kit.dart' show IdentityAvatar;

import '../lib/race_results_poll.dart';
import '../lib/known_place.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart' show formatDistanceForPref;
import '../lib/screens/group_run_form_screen.dart';
import '../lib/screens/group_run_pin_screen.dart';
import '../lib/screens/group_run_screen.dart';
import '../lib/event_park_course.dart';
import '../lib/event_park_course_picker.dart';
import '../lib/social_service.dart';
import '../lib/widgets/near_you_section.dart';
import '../lib/widgets/unverified_tag.dart';
import 'screen_rules.dart';

typedef _Ref = ({String slug, String kind, String name});

class _Social extends SocialService {
  _Social({
    this.flag = false,
    this.viewer,
    this.ref,
    this.event,
    this.point,
    this.postError,
  });

  bool flag;
  String? viewer;
  _Ref? ref;
  EventView? event;
  ({double lat, double lng})? point;
  Object? postError;
  final posted = <Map<String, Object?>>[];
  final updated = <Map<String, Object?>>[];

  @override
  String? get currentUserId => viewer;

  @override
  Future<bool> fetchClublessGroupRunsEnabled() async => flag;

  @override
  Future<_Ref?> fetchEventClubRef(String eventId) async => ref;

  @override
  Future<EventView?> fetchEventById(String eventId) async {
    await eventHold?.future;
    return eventReadFails ? throw StateError('event unreadable') : _countRead();
  }

  Completer<void>? eventHold;

  EventView? _countRead() {
    eventReads++;
    return event;
  }

  bool eventReadFails = false;

  /// What Retry beside an unread count or answer brings; null changes nothing.
  EventView? reread;
  int rereads = 0;
  int eventReads = 0;
  int cleared = 0;

  @override
  Future<EventView> rereadEventAnswers(EventView e) async {
    rereads++;
    return reread ?? e;
  }

  /// What the check on the way back answers; null makes it throw.
  bool? there = true;

  @override
  Future<bool> canReadEvent(String eventId) async {
    looks++;
    return there ?? (throw StateError('event unreadable'));
  }

  int looks = 0;

  Object? deleteError;

  @override
  Future<void> deleteEvent(String id) async {
    if (deleteError case final e?) throw e;
  }

  /// What the read of the already-started occurrence answers.
  bool goingStarted = false;
  bool goingStartedFails = false;

  @override
  Future<bool> fetchViewerGoingTo(String eventId, DateTime instance) async {
    if (goingStartedFails) throw StateError('cancellations unreadable');
    return goingStarted;
  }

  /// What the check at the I'm going press answers; null makes it throw.
  bool? calledOffAtPress = false;
  final going = <DateTime>[];

  /// The run stops being readable once the RSVP is gone, as it does for a
  /// runner the host has blocked (decisions § 3367).
  bool goneOnceCleared = false;

  @override
  Future<void> clearRsvp(String eventId, DateTime instance) async {
    cleared++;
    final refusal = rsvpRefusal;
    if (refusal != null) throw refusal;
    if (goneOnceCleared) event = null;
  }

  /// What the server answers an RSVP with; null accepts it.
  Object? rsvpRefusal;

  @override
  Future<bool> isOccurrenceCalledOff(String eventId, DateTime instance) async =>
      calledOffAtPress ?? (throw StateError('cancellations unreadable'));

  @override
  Future<String?> rsvpEvent(String eventId, String status, DateTime instance,
      {String? courseId}) async {
    final refusal = rsvpRefusal;
    if (refusal != null) throw refusal;
    going.add(instance);
    return status;
  }

  @override
  Future<List<EventCourseTime>> fetchEventCourseTimes(
    String eventId,
    DateTime instance,
  ) {
    final held = heldCourseTimes;
    if (held != null) {
      final read = Completer<List<EventCourseTime>>();
      held.add(read);
      return read.future;
    }
    return courseTimesFail
        ? Future.error(StateError('times unreadable'))
        : Future.value(courseTimes);
  }

  /// When set, each read of the course times waits here to be answered.
  List<Completer<List<EventCourseTime>>>? heldCourseTimes;
  bool courseTimesFail = false;
  List<EventCourseTime> courseTimes = const [];

  @override
  Future<({double lat, double lng})?> fetchEventMeetPoint(
          String eventId) async =>
      point;

  @override
  Future<String> postGroupRun({
    required String title,
    required String weekday,
    required String time,
    required String cadence,
    required String timezone,
    required String place,
    required double lat,
    required double lng,
    required bool publicPlaceAck,
    double? distanceM,
    double? paceSecPerKm,
    String? parkCourseId,
  }) async {
    posted.add({
      'title': title,
      'weekday': weekday,
      'time': time,
      'cadence': cadence,
      'timezone': timezone,
      'ack': publicPlaceAck,
      'parkCourseId': parkCourseId,
    });
    if (postError case final e?) throw e;
    return 'e-new';
  }

  @override
  Future<List<ParkCourseOption>> searchParkCoursesForEvent(String query) async =>
      const [
        ParkCourseOption(
          id: 'pc1',
          name: 'Lake Loop',
          parkName: 'Pocahontas State Park',
          distanceM: 5000,
          status: 'open',
        ),
      ];

  @override
  Future<ParkCourseOption?> fetchParkCourseOption(String id) async =>
      const ParkCourseOption(
        id: 'pc1',
        name: 'Lake Loop',
        parkName: 'Pocahontas State Park',
        distanceM: 5000,
        status: 'open',
      );

  @override
  Future<void> updateGroupRun(
    String id, {
    required String title,
    required String place,
    required double lat,
    required double lng,
    required String? parkCourseId,
    double? distanceM,
    double? paceSecPerKm,
    DateTime? startsAt,
    String? weekday,
  }) async {
    updated.add({
      'id': id,
      'title': title,
      'startsAt': startsAt,
      'parkCourseId': parkCourseId,
    });
  }
}

EventView _run({
  String authorId = 'host-1',
  String? viewerRsvp,
  EventParkCourse? parkCourse,
  DateTime? oneOffAt,
  bool live = true,
  bool cancellationsKnown = true,
}) =>
    EventView(
      row: EventRow(
        raceStartMode: 'host_go',
        id: 'e1',
        clubId: 'hc1',
        title: 'Tuesday 5k',
        startsAt: oneOffAt ?? DateTime.utc(2026, 12, 15, 23, 30),
        timezone: 'America/New_York',
        recurrenceFreq: oneOffAt == null ? 'weekly' : null,
        authorId: authorId,
        category: 'run',
        isPublic: true,
        meetLabel: 'Park gates',
      ),
      byday: null,
      attendeeCount: 2,
      viewerRsvp: viewerRsvp,
      nextInstanceStart: oneOffAt ?? DateTime.utc(2026, 12, 15, 23, 30),
      hasLiveOccurrence: live,
      cancellationsKnown: cancellationsKnown,
      parkCourse: parkCourse,
    );

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

/// Opens the posting form from a button, as the Clubs tab and Near you do.
Future<void> _openForm(WidgetTester tester, _Social social,
    {GroupRunExisting? existing}) async {
  await tester.pumpWidget(_app(Builder(
    builder: (context) => Scaffold(
      body: TextButton(
        onPressed: () => showGroupRunForm(
          context,
          social: social,
          existing: existing,
          deviceTimeZone: () async => 'America/New_York',
          pinRoute: (_, __) => MaterialPageRoute<LatLng?>(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () =>
                    Navigator.of(ctx).pop(const LatLng(37.55, -77.45)),
                child: const Text('drop pin'),
              ),
            ),
          ),
        ),
        child: const Text('open'),
      ),
    ),
  )));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// Fills every field the post needs except the public-place tick.
Future<void> _fill(WidgetTester tester) async {
  await tester.enterText(
      find.byKey(const ValueKey('group-run-title')), 'Tuesday 5k');
  await tester.tap(find.byKey(const ValueKey('group-run-weekday')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Tuesday').last);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('group-run-time')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
  await tester.enterText(
      find.byKey(const ValueKey('group-run-place')), 'Park gates');
  await tester.ensureVisible(find.byKey(const ValueKey('group-run-pin')));
  await tester.tap(find.byKey(const ValueKey('group-run-pin')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('drop pin'));
  await tester.pumpAndSettle();
}

FilledButton _submit(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(const ValueKey('group-run-submit')));

void main() {
  // The meeting point's static map reads MAPTILER_KEY.
  setUpAll(() => dotenv.loadFromString(isOptional: true));

  group('posting form', () {
    testWidgets('Post waits for the public-place tick', (tester) async {
      final social = _Social();
      await _openForm(tester, social);
      await _fill(tester);
      expect(find.text('Pin dropped on the map'), findsOneWidget);
      expect(_submit(tester).onPressed, isNull);
      expect(
          tester
              .widget<Text>(
                  find.byKey(const ValueKey('group-run-meet-public-hint')))
              .data,
          'Anyone can see this meeting point, signed in or not.');

      await tester.ensureVisible(find.byKey(const ValueKey('group-run-ack')));
      await tester.tap(find.byKey(const ValueKey('group-run-ack')));
      await tester.pump();
      expect(_submit(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('group-run-submit')));
      await tester.pumpAndSettle();
      expect(social.posted.single, {
        'title': 'Tuesday 5k',
        'weekday': 'TU',
        'time': '18:30',
        'cadence': 'weekly',
        'timezone': 'America/New_York',
        'ack': true,
        'parkCourseId': null,
      });
      // Posted: the form closed.
      expect(find.byKey(const ValueKey('group-run-title')), findsNothing);
    });

    testWidgets('the posting limit refusal reads as its sentence',
        (tester) async {
      final social = _Social(
        postError: const PostgrestException(
            message: 'group_run_limit_reached', code: 'P0001'),
      );
      await _openForm(tester, social);
      await _fill(tester);
      await tester.ensureVisible(find.byKey(const ValueKey('group-run-ack')));
      await tester.tap(find.byKey(const ValueKey('group-run-ack')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('group-run-submit')));
      await tester.pumpAndSettle();

      expect(
        find.text('You already have 3 posted runs, the most at a time. '
            'Delete one to post another.'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('group-run-title')), findsOneWidget);
    });

    testWidgets('a park course picked in the form goes with the post, and a '
        'course that is not live is refused beside the field (issue #1627)',
        (tester) async {
      final social = _Social(
        postError: const PostgrestException(
            message: 'event_park_course_not_live', code: '23514'),
      );
      await _openForm(tester, social);
      await _fill(tester);
      final search = find.byKey(const Key('event-park-course-search'));
      await tester.ensureVisible(search);
      await tester.enterText(search, 'lake');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.ensureVisible(
          find.byKey(const ValueKey('event-park-course-option-pc1')));
      await tester.tap(find.byKey(const ValueKey('event-park-course-option-pc1')));
      await tester.pump();
      expect(find.byKey(const Key('event-park-course-permit')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const ValueKey('group-run-ack')));
      await tester.tap(find.byKey(const ValueKey('group-run-ack')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('group-run-submit')));
      await tester.pumpAndSettle();

      expect(social.posted.single['parkCourseId'], 'pc1');
      expect(find.byKey(const Key('event-park-course-refusal')), findsOneWidget);
      expect(find.byKey(const ValueKey('group-run-title')), findsOneWidget,
          reason: 'a refused post keeps the form open');
    });

    testWidgets('a missing pin is named once Post is pressed', (tester) async {
      final social = _Social();
      await _openForm(tester, social);
      await tester.enterText(
          find.byKey(const ValueKey('group-run-title')), 'Tuesday 5k');
      await tester.ensureVisible(find.byKey(const ValueKey('group-run-ack')));
      await tester.tap(find.byKey(const ValueKey('group-run-ack')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('group-run-submit')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('group-run-pin-error')), findsOneWidget);
      expect(social.posted, isEmpty);
    });

    testWidgets('the host edit needs no tick and saves through the update',
        (tester) async {
      final social = _Social();
      await _openForm(
        tester,
        social,
        existing: GroupRunExisting(
          id: 'e1',
          title: 'Tuesday 5k',
          startsAt: DateTime.utc(2026, 12, 15, 23, 30),
          timezone: 'America/New_York',
          recurrenceFreq: 'weekly',
          place: 'Park gates',
          lat: 37.55,
          lng: -77.45,
        ),
      );
      expect(find.byKey(const ValueKey('group-run-ack')), findsNothing);
      expect(
          find.text('Anyone can see this meeting point, signed in or not.'),
          findsOneWidget);
      expect(_submit(tester).onPressed, isNotNull);
      await tester.enterText(
          find.byKey(const ValueKey('group-run-title')), 'Tuesday 10k');
      await tester.tap(find.byKey(const ValueKey('group-run-submit')));
      await tester.pumpAndSettle();

      // The day and time did not move, so the start keeps every RSVP.
      expect(social.updated.single, {
        'id': 'e1',
        'title': 'Tuesday 10k',
        'startsAt': null,
        'parkCourseId': null,
      });
    });
  });

  group('the run page', () {
    _Social page({required String? viewer}) => _Social(
          viewer: viewer,
          ref: (slug: 'host-0123456789ab', kind: 'host', name: 'Sam'),
          event: _run(),
          point: (lat: 37.55, lng: -77.45),
        );

    testWidgets('a stranger sees Unverified, the host, the public meeting '
        'point, I\'m going and Report', (tester) async {
      final social = page(viewer: 'stranger-1');
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      expect(find.byType(UnverifiedTag), findsOneWidget);
      expect(find.text('Posted by a runner, not a club'), findsOneWidget);
      expect(find.text('Hosted by Sam'), findsOneWidget);
      expect(find.text('The host made this meeting point public'),
          findsOneWidget);
      expect(find.byKey(const ValueKey('group-run-going')), findsOneWidget);

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Report event'), findsOneWidget);
      expect(find.text('Edit run'), findsNothing);
      expect(find.text('Delete run'), findsNothing);
    });

    group('a going count and answer that could not be read', () {
      final row = find.byKey(const ValueKey('group-run-going-unread'));
      final count = find.byKey(const ValueKey('group-run-going-count'));
      final going = find.byKey(const ValueKey('group-run-going'));
      EventView unread() => _run().withAnswers(
          goingCount: null, viewerRsvp: null, viewerRsvpKnown: false);

      Future<_Social> open(WidgetTester tester) async {
        final social = page(viewer: 'stranger-1')..event = unread();
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pumpAndSettle();
        return social;
      }

      testWidgets('the page opens with no number, says so, and sends nothing',
          (tester) async {
        final social = await open(tester);

        expect(find.byKey(const ValueKey('group-run-load-error')), findsNothing);
        expect(find.text('Hosted by Sam'), findsOneWidget);
        expect(row, findsOneWidget);
        expect(find.text("Couldn't check who's going."), findsOneWidget);
        expect(count, findsNothing);
        expect(find.textContaining('0 going'), findsNothing);

        await tester.tap(going, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(social.going, isEmpty);
        expect(social.cleared, 0);
      });

      testWidgets('an unread count alone leaves the answer and its button',
          (tester) async {
        final social = page(viewer: 'stranger-1')
          ..event = _run().withAnswers(
              goingCount: null, viewerRsvp: null, viewerRsvpKnown: true);
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        expect(count, findsNothing);

        await tester.tap(going);
        await tester.pumpAndSettle();
        expect(social.going, hasLength(1));
      });

      testWidgets('Retry reads only those, and draws what it brings',
          (tester) async {
        final social = await open(tester);
        final pageReads = social.eventReads;
        social.reread = _run().withAnswers(
            goingCount: 3, viewerRsvp: 'going', viewerRsvpKnown: true);

        await tester
            .tap(find.descendant(of: row, matching: find.text('Retry')));
        await tester.pumpAndSettle();

        expect(social.rereads, 1);
        expect(social.eventReads, pageReads);
        expect(row, findsNothing);
        expect(find.text('3 going'), findsOneWidget);
        expect(
          find.descendant(of: going, matching: find.byIcon(Icons.check_circle)),
          findsOneWidget,
        );
      });

      testWidgets('a Retry that fails again keeps the row', (tester) async {
        final social = await open(tester);

        await tester
            .tap(find.descendant(of: row, matching: find.text('Retry')));
        await tester.pumpAndSettle();

        expect(social.rereads, 1);
        expect(row, findsOneWidget);
        expect(count, findsNothing);
        await tester.tap(going, warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(social.going, isEmpty);
      });
    });

    group('called-off dates that could not be read', () {
      final row = find.byKey(const ValueKey('group-run-dates-unread'));

      testWidgets('the page says so under the date, and Retry reads it again',
          (tester) async {
        final social = page(viewer: 'stranger-1')
          ..event = _run(cancellationsKnown: false);
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pumpAndSettle();
        expect(row, findsOneWidget);
        expect(find.text("Couldn't check whether any date was called off."),
            findsOneWidget);

        social.event = _run();
        final reads = social.eventReads;
        await tester
            .tap(find.descendant(of: row, matching: find.text('Retry')));
        await tester.pumpAndSettle();
        expect(social.eventReads, reads + 1);
        expect(row, findsNothing);
      });

      testWidgets('read dates say nothing', (tester) async {
        final social = page(viewer: 'stranger-1');
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pumpAndSettle();
        expect(row, findsNothing);
      });

      testWidgets('a run that never answers is the load error at the page '
          'limit, not a skeleton for good', (tester) async {
        final social = page(viewer: 'stranger-1')
          ..eventHold = Completer<void>();
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pump(const Duration(seconds: 16));
        await tester.pump();
        expect(find.byKey(const ValueKey('group-run-load-error')),
            findsOneWidget);
      });
    });

    group('straight after an answer lands', () {
      final unreadRow = find.byKey(const ValueKey('group-run-going-unread'));
      final going = find.byKey(const ValueKey('group-run-going'));
      final sent = find.descendant(
          of: going, matching: find.byIcon(Icons.check_circle));

      Future<_Social> open(WidgetTester tester) async {
        final social = page(viewer: 'stranger-1');
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pumpAndSettle();
        return social;
      }

      testWidgets('an answer the read after it cannot learn is drawn as sent, '
          'and the read adds the count', (tester) async {
        final social = await open(tester);
        social.event = _run().withAnswers(
            goingCount: 2, viewerRsvp: null, viewerRsvpKnown: false);
        await tester.tap(going);
        await tester.pumpAndSettle();

        expect(social.going, hasLength(1));
        expect(sent, findsOneWidget);
        expect(unreadRow, findsNothing);
        expect(find.text('2 going'), findsOneWidget);

        await tester.tap(going);
        await tester.pumpAndSettle();
        expect(social.cleared, 1);
      });

      testWidgets('a read after it that fails keeps the answer, with the '
          'count unread and no failed-RSVP banner', (tester) async {
        final social = await open(tester);
        social.eventReadFails = true;
        await tester.tap(going);
        await tester.pumpAndSettle();

        expect(social.going, hasLength(1));
        expect(sent, findsOneWidget);
        expect(unreadRow, findsOneWidget);
        expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
        expect(find.textContaining('0 going'), findsNothing);
      });
    });

    testWidgets('the host gets Edit and Delete, not Report', (tester) async {
      final social = page(viewer: 'host-1');
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.text('Edit run'), findsOneWidget);
      expect(find.text('Delete run'), findsOneWidget);
      expect(find.text('Report event'), findsNothing);
    });

    for (final (refusal, shown) in [
      (
        const PostgrestException(
            message: 'paid_event_has_orders', code: 'P0001'),
        "This run has taken payments, so it can't be deleted: "
            'its payment records are kept.',
      ),
      (StateError('offline'), "Couldn't delete the run."),
    ]) {
      testWidgets('a delete that fails says "$shown"', (tester) async {
        final social = page(viewer: 'host-1')..deleteError = refusal;
        await tester.pumpWidget(_app(
            GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('More'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Delete run'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(TextButton, 'Delete run'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.text(shown), findsOneWidget);
        expect(find.byType(GroupRunScreen), findsOneWidget);
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
      });
    }

    EventParkCourse course(String status) => parseEventParkCourse({
          'id': 'pc1',
          'slug': 'lake-loop-5k',
          'status': status,
          'season_reopens_on': null,
          'global_segments': {'name': 'Lake Loop 5 km', 'distance_m': 5000},
          'parks': {
            'name': 'Pocahontas State Park',
            'slug': 'pocahontas',
            'region_code': 'US-VA',
          },
        })!;

    final runButton = find.byKey(const Key('event-park-course-run'));

    Future<void> pumpRun(
      WidgetTester tester, {
      required String status,
      String? viewerRsvp,
      Duration startsIn = const Duration(days: 2),
      bool live = true,
      bool cancellationsKnown = true,
      bool goingStarted = false,
      bool goingStartedFails = false,
      bool courseTimesFail = false,
    }) async {
      final social = page(viewer: 'stranger-1')
        ..courseTimesFail = courseTimesFail
        ..goingStarted = goingStarted
        ..goingStartedFails = goingStartedFails
        ..event = _run(
          viewerRsvp: viewerRsvp,
          parkCourse: course(status),
          oneOffAt: DateTime.now().toUtc().add(startsIn),
          live: live,
          cancellationsKnown: cancellationsKnown,
        );
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();
    }

    testWidgets('a run on a park course names it and offers Run this course '
        'to a runner who is going', (tester) async {
      await pumpRun(tester, status: 'open', viewerRsvp: 'going');
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(find.text('Course distance ${formatDistanceForPref(5000)}'),
          findsOneWidget);
      expect(find.byKey(const Key('event-course-times-empty')), findsOneWidget);
      expect(find.byKey(const Key('event-park-course-run')), findsOneWidget);
    });

    testWidgets("I'm going is the one filled button until the reader answers; "
        'the page\'s actions are rows of the bar\'s menu (issue #1631 rules 5 '
        'and 6)', (tester) async {
      await pumpRun(tester, status: 'open');
      expect(filledPrimaries(tester).map((b) => b.key),
          [const ValueKey('group-run-going')]);
      expect(runButton, findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byWidgetPredicate((w) =>
              w is FilledButton ||
              w is OutlinedButton ||
              w is TextButton ||
              w is ElevatedButton),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('group-run-report')), findsNothing);
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-run-report')), findsOneWidget);
    });

    testWidgets('once going, Run this course is the one filled button (rule 6)',
        (tester) async {
      await pumpRun(tester, status: 'open', viewerRsvp: 'going');
      expect(filledPrimaries(tester).map((b) => b.key),
          [const Key('event-park-course-run')]);
    });

    testWidgets("on a repeating run that has started, Run this course is "
        "filled and I'm going, for the next one, is outlined (rule 6)",
        (tester) async {
      await pumpRun(tester,
          status: 'open',
          startsIn: const Duration(minutes: -10),
          goingStarted: true);
      expect(find.byKey(const ValueKey('group-run-going')), findsOneWidget);
      expect(filledPrimaries(tester).map((b) => b.key),
          [const Key('event-park-course-run')]);
    });

    testWidgets("a closed course offers no run, so I'm going stays filled "
        '(rule 6)', (tester) async {
      await pumpRun(tester,
          status: 'closed',
          startsIn: const Duration(minutes: -10),
          goingStarted: true);
      expect(runButton, findsNothing);
      expect(filledPrimaries(tester).map((b) => b.key),
          [const ValueKey('group-run-going')]);
    });

    testWidgets('cancellations that could not be read keep the run on the '
        'page and leave the run action off', (tester) async {
      await pumpRun(tester,
          status: 'open', viewerRsvp: 'going', cancellationsKnown: false);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-run-going')), findsOneWidget);
      expect(runButton, findsNothing);
    });

    testWidgets("I'm going checks for a cancellation the page could not read "
        'before it is sent', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = page(viewer: 'stranger-1')
        ..event = _run(cancellationsKnown: false)
        ..calledOffAtPress = null;
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();
      final button = find.text(l10n.groupRunImGoing);

      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.going, isEmpty);
      expect(find.textContaining("Couldn't update your RSVP"), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();

      social.calledOffAtPress = false;
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(social.going, hasLength(1));
    });

    testWidgets("I'm going on a called-off run sends nothing and says so, over "
        'the reloaded page', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = page(viewer: 'stranger-1')
        ..event = _run(cancellationsKnown: false)
        ..calledOffAtPress = true;
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      social.event = _run(live: false);
      await tester.tap(find.text(l10n.groupRunImGoing));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.going, isEmpty);
      expect(find.text(l10n.groupRunEnded), findsOneWidget);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('the server refusing a run called off since says called off '
        '(decisions § 3176)', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = page(viewer: 'stranger-1')
        ..event = _run()
        ..rsvpRefusal = const PostgrestException(
            message: 'event_occurrence_called_off', code: 'P0001');
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      social.event = _run(live: false);
      await tester.tap(find.text(l10n.groupRunImGoing));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.going, isEmpty);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a paid place is kept by the server, and the page says where to '
        'cancel (decisions § 3488)', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = page(viewer: 'stranger-1')
        ..event = _run(viewerRsvp: 'going')
        ..rsvpRefusal = const PostgrestException(
            message: 'event_place_paid', code: 'P0001');
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      final going = find.byKey(const ValueKey('group-run-going'));
      await tester.ensureVisible(going);
      await tester.tap(going);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventPaidCancelOnWeb), findsOneWidget);
      expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      expect(
          find.descendant(
              of: going, matching: find.byIcon(Icons.check_circle)),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a date the host moved the run off says so (decisions § 3386)',
        (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = page(viewer: 'stranger-1')
        ..event = _run()
        ..rsvpRefusal = const PostgrestException(
            message: 'event_occurrence_not_found', code: 'P0001');
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      social.eventReadFails = true;
      await tester.tap(find.text(l10n.groupRunImGoing));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.going, isEmpty);
      expect(find.text(l10n.eventOccurrenceMoved), findsOneWidget);
      expect(find.text(l10n.eventOccurrenceCancelled), findsNothing);
      expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a reload that fails does not replace the called-off banner', (
      tester,
    ) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = page(viewer: 'stranger-1')
        ..event = _run(cancellationsKnown: false)
        ..calledOffAtPress = true;
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'e1', api: ApiClient())));
      await tester.pumpAndSettle();

      social.eventReadFails = true;
      await tester.tap(find.text(l10n.groupRunImGoing));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(social.going, isEmpty);
      expect(find.text(l10n.eventOccurrenceCancelled), findsOneWidget);
      expect(find.textContaining("Couldn't update your RSVP"), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a failed read of the course times says so and keeps the '
        'course on the page', (tester) async {
      await pumpRun(tester, status: 'open', courseTimesFail: true);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(find.byKey(const Key('event-course-times-failed')), findsOneWidget);
      expect(find.byKey(const Key('event-course-times-empty')), findsNothing);
    });

    testWidgets('Retry on a failed read of the course times reads them again '
        'and lists each runner with their photo', (tester) async {
      final social = page(viewer: 'stranger-1')
        ..courseTimesFail = true
        ..courseTimes = [
          EventCourseTime(
            effortId: 'e1',
            runId: 'run-e1',
            userId: 'u1',
            startedAt: DateTime.utc(2027, 3, 6, 8),
            seconds: 1320,
          ),
          EventCourseTime(
            effortId: 'e2',
            runId: 'run-e2',
            userId: 'abcd1234-0000-0000-0000-000000000000',
            startedAt: DateTime.utc(2027, 3, 6, 8),
            seconds: 1500,
          ),
        ]
        ..event = _run(
          parkCourse: course('open'),
          oneOffAt: DateTime.now().toUtc().add(const Duration(days: 2)),
        );
      await tester.pumpWidget(_app(
          GroupRunScreen(social: social, eventId: 'e1', api: _ProfilesApi())));
      await tester.pumpAndSettle();
      final failed = find.byKey(const Key('event-course-times-failed'));
      expect(failed, findsOneWidget);

      social.courseTimesFail = false;
      await tester.ensureVisible(failed);
      await tester.tap(
          find.descendant(of: failed, matching: find.text('Retry')));
      await tester.pumpAndSettle();
      expect(failed, findsNothing);
      expect(find.text('Ana Runner'), findsOneWidget);
      IdentityAvatar avatar(String effort) => tester.widget<IdentityAvatar>(
            find.descendant(
              of: find.byKey(ValueKey('event-course-time-$effort')),
              matching: find.byType(IdentityAvatar),
            ),
          );
      expect(avatar('e1').imageUrl, 'https://cdn.example/ana.jpg');
      expect(avatar('e2').imageUrl, isNull);
    });

    testWidgets('an older read of the course times that lands after a newer '
        'one does not replace it', (tester) async {
      EventCourseTime time(String effort) => EventCourseTime(
            effortId: effort,
            runId: 'run-$effort',
            userId: 'u1',
            startedAt: DateTime.utc(2027, 3, 6, 8),
            seconds: 1320,
          );
      final held = <Completer<List<EventCourseTime>>>[];
      final social = page(viewer: 'stranger-1')
        ..heldCourseTimes = held
        ..event = _run(
          parkCourse: course('open'),
          oneOffAt: DateTime.now().toUtc().add(const Duration(days: 2)),
        );
      await tester.pumpWidget(_app(
          GroupRunScreen(social: social, eventId: 'e1', api: _ProfilesApi())));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(held, hasLength(1));

      Future<void> comeBack() async {
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      social.there = false;
      await comeBack();
      social.there = true;
      await comeBack();
      expect(held, hasLength(2),
          reason: 'a run that is readable again is read again');

      held[1].complete([time('newer')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      const newer = ValueKey('event-course-time-newer');
      expect(find.byKey(newer), findsOneWidget);

      held[0].complete([time('older')]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byKey(newer), findsOneWidget);
      expect(find.byKey(const ValueKey('event-course-time-older')),
          findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('a runner who is not going sees the course without the run '
        'action', (tester) async {
      await pumpRun(tester, status: 'open');
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(find.byKey(const Key('event-park-course-run')), findsNothing);
    });

    testWidgets('a closed course says so and is not offered to run', (
      tester,
    ) async {
      await pumpRun(tester, status: 'closed', viewerRsvp: 'going');
      expect(find.byKey(const Key('event-park-course-closure')), findsOneWidget);
      expect(find.byKey(const Key('event-park-course-run')), findsNothing);
    });

    // A finished one-off keeps its start as the fallback "next" occurrence,
    // with the runner's old answer on it.
    testWidgets('a one-off that finished long ago does not offer the run', (
      tester,
    ) async {
      await pumpRun(tester,
          status: 'open',
          viewerRsvp: 'going',
          startsIn: const Duration(days: -30),
          live: false,
          goingStarted: true);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(runButton, findsNothing);
    });

    testWidgets('ten minutes after the start the run is still offered to a '
        'runner who is going', (tester) async {
      await pumpRun(tester,
          status: 'open',
          viewerRsvp: 'going',
          startsIn: const Duration(minutes: -10),
          live: false,
          goingStarted: true);
      expect(runButton, findsOneWidget);
    });

    testWidgets('ten minutes after the start a runner who was not going is '
        'not offered the run', (tester) async {
      await pumpRun(tester,
          status: 'open',
          startsIn: const Duration(minutes: -10),
          live: false);
      expect(runButton, findsNothing);
    });

    testWidgets('ten minutes after the start, a going read that fails (its '
        'cancellations could not be read) leaves the run off', (tester) async {
      await pumpRun(tester,
          status: 'open',
          viewerRsvp: 'going',
          startsIn: const Duration(minutes: -10),
          live: false,
          goingStarted: true,
          goingStartedFails: true);
      expect(find.text('Runs Lake Loop 5 km'), findsOneWidget);
      expect(runButton, findsNothing);
    });

    testWidgets('once the window after the start has closed the run is not '
        'offered', (tester) async {
      await pumpRun(tester,
          status: 'open',
          viewerRsvp: 'going',
          startsIn: const Duration(hours: -2, minutes: -1),
          live: false,
          goingStarted: true);
      expect(runButton, findsNothing);
    });

    testWidgets('dropping out of a run that is then no longer readable says so',
        (tester) async {
      final social = _Social(
        viewer: 'stranger-1',
        ref: (slug: 'host-0123456789ab', kind: 'host', name: 'Sam'),
        event: _run(viewerRsvp: 'going'),
        point: (lat: 37.55, lng: -77.45),
      )..goneOnceCleared = true;
      await tester
          .pumpWidget(_app(GroupRunScreen(social: social, eventId: 'e1')));
      await tester.pumpAndSettle();
      final going = find.byKey(const ValueKey('group-run-going'));
      await tester.ensureVisible(going);
      await tester.tap(going);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('group-run-gone')), findsOneWidget);
      expect(find.byKey(const ValueKey('group-run-missing')), findsNothing);
      expect(tester.widget<ButtonStyleButton>(going).onPressed, isNull);
      expect(
          find.descendant(
              of: going, matching: find.byIcon(Icons.check_circle)),
          findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a run deleted while its page was open keeps the page, turns '
        'its writes off, and comes back when it can be read again',
        (tester) async {
      final run = _run();
      final social = _Social(
        viewer: 'stranger-1',
        ref: (slug: 'host-0123456789ab', kind: 'host', name: 'Sam'),
        event: run,
        point: (lat: 37.55, lng: -77.45),
      );
      await tester
          .pumpWidget(_app(GroupRunScreen(social: social, eventId: 'e1')));
      await tester.pumpAndSettle();
      final gone = find.byKey(const ValueKey('group-run-gone'));
      final going = find.byKey(const ValueKey('group-run-going'));
      Future<void> comeBack() async {
        for (final state in const [
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
        await tester.pumpAndSettle();
      }

      social.there = null;
      await comeBack();
      expect(gone, findsNothing);
      expect(tester.widget<ButtonStyleButton>(going).onPressed, isNotNull);

      social
        ..there = false
        ..event = null;
      await comeBack();
      expect(gone, findsOneWidget);
      expect(find.byKey(const ValueKey('group-run-meet-label')), findsOneWidget);
      expect(tester.widget<ButtonStyleButton>(going).onPressed, isNull);

      social
        ..there = true
        ..event = run;
      await comeBack();
      expect(gone, findsNothing);
      expect(tester.widget<ButtonStyleButton>(going).onPressed, isNotNull);
    });

    testWidgets('a run nobody touches is asked for while it is on top',
        (tester) async {
      RaceResultsPoll.clock = tester.binding.clock.now;
      addTearDown(() => RaceResultsPoll.clock = DateTime.now);
      final social = _Social(
        viewer: 'stranger-1',
        ref: (slug: 'host-0123456789ab', kind: 'host', name: 'Sam'),
        event: _run(),
        point: (lat: 37.55, lng: -77.45),
      );
      await tester
          .pumpWidget(_app(GroupRunScreen(social: social, eventId: 'e1')));
      await tester.pumpAndSettle();
      final gone = find.byKey(const ValueKey('group-run-gone'));
      expect(social.looks, 0);

      social.there = null;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(minutes: 1));
      }
      expect(social.looks, inInclusiveRange(5, 8));
      expect(gone, findsNothing);

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(navigator.push(
          MaterialPageRoute<void>(builder: (_) => const SizedBox())));
      await tester.pumpAndSettle();
      final asked = social.looks;
      await tester.pump(const Duration(minutes: 30));
      expect(social.looks, asked);

      social.there = false;
      navigator.pop();
      await tester.pumpAndSettle();
      expect(social.looks, asked + 1);
      expect(gone, findsOneWidget);
      expect(find.byKey(const ValueKey('group-run-meet-label')), findsOneWidget);
    });

    testWidgets('a run the reader cannot see says so', (tester) async {
      final social = _Social(viewer: 'stranger-1');
      await tester.pumpWidget(
          _app(GroupRunScreen(social: social, eventId: 'gone')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('group-run-missing')), findsOneWidget);
    });
  });

  group('Near you', () {
    Future<void> pumpNear(WidgetTester tester, _Social social,
        List<HappeningNearRow> rows) async {
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: NearYouSection(
            key: ObjectKey(social),
            api: ApiClient(),
            social: social,
            knownPlace: () async =>
                (place: (lat: 37.5, lng: -77.5), source: KnownPlaceSource.fix),
            fetch: (_) async => rows,
          ),
        ),
      )));
      await tester.pumpAndSettle();
    }

    testWidgets('a posted run reads Unverified and hosted by its runner',
        (tester) async {
      await pumpNear(tester, _Social(), [
        HappeningNearRow(
          kind: 'event',
          id: 'e1',
          name: 'Tuesday 5k',
          distanceM: 900,
          details: const {'club_name': 'Sam', 'host_run': true},
        ),
        const HappeningNearRow(
          kind: 'event',
          id: 'e2',
          name: 'Club run',
          distanceM: 1200,
          details: {'club_name': 'Riverside', 'club_slug': 'riverside'},
        ),
      ]);

      final run = find.byKey(const ValueKey('near-you-row-event-e1'));
      expect(find.descendant(of: run, matching: find.byType(UnverifiedTag)),
          findsOneWidget);
      expect(
          find.descendant(
              of: run, matching: find.textContaining('Hosted by Sam')),
          findsOneWidget);
      final club = find.byKey(const ValueKey('near-you-row-event-e2'));
      expect(find.descendant(of: club, matching: find.byType(UnverifiedTag)),
          findsNothing);
    });

    testWidgets('the fallback offers Post a group run only while posting is '
        'open', (tester) async {
      const fallback = [
        HappeningNearRow(kind: 'fallback', fallback: true),
      ];
      await pumpNear(tester, _Social(), fallback);
      expect(find.byKey(const ValueKey('near-you-post-group-run')),
          findsNothing);

      await pumpNear(tester, _Social(flag: true), fallback);
      expect(find.byKey(const ValueKey('near-you-post-group-run')),
          findsOneWidget);
    });
  });

  group('the pin picker', () {
    Future<void> pumpPin(WidgetTester tester,
        {Size size = const Size(360, 780), double textScale = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 48);
      tester.view.viewPadding = const FakeViewPadding(bottom: 48);
      addTearDown(tester.view.reset);
      LatLng? picked;
      await tester.pumpWidget(_app(Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: TextButton(
              onPressed: () async {
                picked = await Navigator.of(context).push<LatLng?>(
                    MaterialPageRoute<LatLng?>(
                        builder: (_) => GroupRunPinScreen(
                            knownPlace: () async => null)));
                if (picked != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('picked ${picked!.latitude}')));
                }
              },
              child: const Text('open'),
            ),
          ),
        ),
      )));
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    FilledButton use(WidgetTester tester) => tester.widget<FilledButton>(
        find.byKey(const ValueKey('group-run-pin-use')));

    testWidgets('Use this pin waits for a pin, and a tap on the map drops it',
        (tester) async {
      await pumpPin(tester);
      expect(use(tester).onPressed, isNull);
      expect(find.byKey(const ValueKey('group-run-pin-marker')), findsNothing);

      await tester.tap(find.byType(FlutterMap));
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('group-run-pin-marker')), findsOneWidget);
      expect(use(tester).onPressed, isNotNull);

      await tester.tap(find.byKey(const ValueKey('group-run-pin-use')));
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('picked '), findsWidgets);
    });

    testWidgets('320 dp, 2x text, 3-button bar: Use this pin clears the bar',
        (tester) async {
      const size = Size(320, 640);
      await pumpPin(tester, size: size, textScale: 2);
      final rect =
          tester.getRect(find.byKey(const ValueKey('group-run-pin-use')));
      expect(rect.bottom, lessThanOrEqualTo(size.height - 48));
      expect(tester.takeException(), isNull);
    });
  });
}

/// Answers the profile read the course times name their runners through: one
/// runner with a name and a photo, the other unknown to the reader.
class _ProfilesApi extends ApiClient {
  @override
  Future<Map<String, ({String? name, String? avatarUrl})>> fetchGroupProfiles(
    List<String> userIds,
  ) async =>
      {
        'u1': (name: 'Ana Runner', avatarUrl: 'https://cdn.example/ana.jpg'),
      };
}
