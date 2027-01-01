import 'dart:async';

import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show ClientException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/event_host_cancel.dart';
import '../lib/l10n/date_format.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/social_service.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';

ClubView _club(String role) => ClubView(
      row: ClubRow(kind: 'club', 
        shadowHidden: false,
        id: 'club-1',
        slug: 'club-1',
        name: 'Club',
        description: null,
        locationLabel: null,
        isPublic: true,
        joinPolicy: 'open',
        ownerId: 'owner-1',
        createdAt: DateTime(2026, 1, 1),
        memberCount: 1,
        isVerified: false,
        requiresActivityWaiver: false,
      ),
      memberCount: 1,
      viewerRole: role,
      viewerStatus: 'active',
      joinPolicy: 'open',
    );

/// A class event whose host-cancel calls are captured rather than sent.
class _CancelSocial extends SocialService {
  _CancelSocial({
    required this.startsAt,
    this.role = 'owner',
    this.freq,
    this.until,
    this.cancelled = const {},
    this.attendees = const [],
    this.refunds,
    this.refuseWith,
    this.returned,
  });

  final DateTime startsAt;
  final String role;
  final String? freq;
  final DateTime? until;
  Set<DateTime> cancelled;
  final List<AttendeeView> attendees;
  final OccurrenceRefundSummary? refunds;
  final String? refuseWith;
  final ReturnedPayment? returned;
  bool offline = false;
  Object? cancelFails;
  Completer<void>? holdReinstate;
  Completer<void>? holdFunction;
  List<RefundableOrder> orders = const [];
  bool ordersFail = false;
  bool datesFail = false;
  int orderReads = 0;
  final List<DateTime> refundRetries = [];
  Object? retryFails;
  Completer<void>? holdRetry;
  List<RefundableOrder>? ordersAfterRetry;

  @override
  Future<List<RefundableOrder>> fetchRefundOrders(String eventId) async {
    orderReads++;
    return ordersFail ? throw Exception('offline') : orders;
  }

  @override
  Future<OccurrenceRefundSummary> retryOccurrenceRefunds(
      String eventId, DateTime instance) async {
    refundRetries.add(instance);
    orders = ordersAfterRetry ?? orders;
    await holdRetry?.future;
    if (retryFails case final err?) throw err;
    return refunds!;
  }

  final List<DateTime> occurrenceCancels = [];
  int seriesCancels = 0;
  final List<DateTime> reinstates = [];

  @override
  String? get currentUserId => 'u-viewer';
  @override
  Future<ClubView?> fetchClubBySlug(String slug) async =>
      offline ? throw Exception('offline') : _club(role);
  @override
  Future<bool> canReadEvent(String eventId) async => !eventGone;
  bool eventGone = false;

  @override
  Future<EventView?> fetchEventById(String eventId) async => eventGone
      ? null
      : EventView(
        row: EventRow(
          raceStartMode: 'host_go',
          id: 'e1',
          clubId: 'club-1',
          title: 'Reformer',
          startsAt: startsAt,
          authorId: 'host',
          category: 'class',
          recurrenceFreq: freq,
          recurrenceUntil: until,
          timezone: 'UTC',
          isPublic: true,
        ),
        byday: null,
        attendeeCount: 0,
        viewerRsvp: null,
        nextInstanceStart: startsAt,
      );
  @override
  Future<Set<DateTime>?> fetchCancelledInstances(String eventId) async =>
      datesFail ? null : cancelled;
  @override
  Future<List<AttendeeView>> fetchAttendees(
          String eventId, DateTime instance) async =>
      attendeesFail ? throw Exception('offline') : attendees;
  bool attendeesFail = false;
  @override
  Future<List<EventResultView>> fetchEventResults(
          String eventId, DateTime instance) async =>
      const [];
  @override
  Future<RaceSessionRow?> fetchRaceSession(
          String eventId, DateTime instance) async =>
      null;
  @override
  Future<({double lat, double lng})?> fetchEventMeetPoint(
          String eventId) async =>
      null;
  @override
  Future<ReturnedPayment?> fetchMyReturnedPayment(
          String eventId, DateTime instance) async =>
      returned;
  @override
  RealtimeChannel subscribeToEvent(
          String eventId, void Function(EventPageChange) onChange) =>
      Supabase.instance.client.channel('test-$eventId');

  @override
  Future<OccurrenceRefundSummary?> cancelEventOccurrence(
    String eventId,
    DateTime instance, {
    String? reason,
  }) async {
    occurrenceCancels.add(instance);
    await holdFunction?.future;
    if (cancelFails case final err?) throw err;
    if (refuseWith != null) throw EventCancelRefused(refuseWith!);
    cancelled = {...cancelled, instance.toUtc()};
    return refunds;
  }

  @override
  Future<OccurrenceRefundSummary> cancelEventSeries(
    String eventId, {
    String? reason,
  }) async {
    seriesCancels++;
    if (cancelFails case final err?) throw err;
    if (refuseWith != null) throw EventCancelRefused(refuseWith!);
    return refunds ??
        const OccurrenceRefundSummary(
          complete: true,
          initiated: 0,
          alreadyRefunded: 0,
          released: 0,
          failed: 0,
          failedOrderIds: [],
        );
  }

  @override
  Future<void> reinstateEventOccurrence(
      String eventId, DateTime instance) async {
    reinstates.add(instance);
    await holdReinstate?.future;
    cancelled = {...cancelled}..remove(instance.toUtc());
  }
}

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_ensureSupabase);

  Future<void> pump(WidgetTester tester, _CancelSocial social) async {
    await tester.binding.setSurfaceSize(const Size(600, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: EventDetailScreen(
          social: social,
          clubSlug: 'club-1',
          eventId: 'e1',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  DateTime aheadBy(int days) {
    final now = DateTime.now().toUtc();
    return DateTime.utc(
        now.year, now.month, now.day + days, now.hour, now.minute, now.second);
  }

  Future<void> reveal(WidgetTester tester, Finder target) => tester
      .scrollUntilVisible(target, 300, scrollable: find.byType(Scrollable).first);

  // The two cancels are rows of the app bar menu, which stays put however far
  // the page has scrolled. Timed pumps, since a write may be held open.
  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Future<void> pick(WidgetTester tester, String key) async {
    await openMenu(tester);
    await tester.tap(find.byKey(Key(key)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  Finder rowLabel(String key, String label) => find.descendant(
      of: find.byKey(Key(key)), matching: find.text(label));

  Future<void> confirm(WidgetTester tester) async {
    expect(find.byKey(const Key('cancel-paid-note')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cancel-confirm')));
    await tester.pumpAndSettle();
  }

  group('EventDetailScreen — Edit event (issue #1627)', () {
    realtimeWidgetTest('an organiser opens the edit form filled from the event',
        (tester) async {
      await pump(tester, _CancelSocial(startsAt: aheadBy(7)));
      await tester.tap(find.byTooltip('Edit event'));
      await tester.pumpAndSettle();
      expect(find.text('Save changes'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Reformer'), findsOneWidget);
    });

    realtimeWidgetTest('a plain member is offered no Edit event',
        (tester) async {
      await pump(tester, _CancelSocial(startsAt: aheadBy(7), role: 'member'));
      expect(find.byTooltip('Edit event'), findsNothing);
      expect(find.byKey(const Key('event-edit')), findsNothing);
    });
  });

  group('EventDetailScreen — host cancel', () {
    realtimeWidgetTest('a plain member is offered no cancel controls',
        (tester) async {
      await pump(tester, _CancelSocial(startsAt: aheadBy(7), role: 'member'));
      await openMenu(tester);
      expect(find.byKey(const Key('cancel-occurrence')), findsNothing);
      expect(find.byKey(const Key('cancel-series')), findsNothing);
    });

    realtimeWidgetTest(
        'cancelling is a row of the menu for an organiser, never a button on '
        'the page', (tester) async {
      await pump(tester, _CancelSocial(startsAt: aheadBy(7), freq: 'weekly'));
      expect(find.byKey(const Key('cancel-occurrence')), findsNothing);
      expect(find.byKey(const Key('cancel-series')), findsNothing);
      expect(find.text('Cancel this occurrence'), findsNothing);
      expect(find.text('Cancel the whole series'), findsNothing);

      await openMenu(tester);
      expect(
          tester.widget(find.byKey(const Key('cancel-occurrence'))),
          isA<PopupMenuItem<int>>());
      expect(tester.widget(find.byKey(const Key('cancel-series'))),
          isA<PopupMenuItem<int>>());
      expect(rowLabel('cancel-occurrence', 'Cancel this occurrence'),
          findsOneWidget);
      expect(
          rowLabel('cancel-series', 'Cancel the whole series'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Cancel this occurrence'),
          findsNothing);
      expect(find.widgetWithText(OutlinedButton, 'Cancel the whole series'),
          findsNothing);
    });

    realtimeWidgetTest(
        'the cancel question scrolls as one piece on a short phone at 2x '
        '(decisions § 3371)', (tester) async {
      await pump(tester, _CancelSocial(startsAt: aheadBy(7)));
      await pick(tester, 'cancel-occurrence');
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const phone = Size(320, 568);
      await tester.binding.setSurfaceSize(phone);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final dialog = find.byType(AlertDialog);
      // The page behind has rows of its own that do not fit this size; only
      // the dialog is measured here.
      while (tester.takeException() != null) {}
      final overflowing = <String>[];
      void visit(RenderObject r) {
        if (r is RenderFlex && r.toStringShort().contains('OVERFLOWING')) {
          overflowing.add(r.toStringShort());
        }
        r.visitChildren(visit);
      }

      visit(tester.renderObject(dialog));
      expect(overflowing, isEmpty);
      final screen = Offset.zero & phone;
      for (final action in tester.widget<AlertDialog>(dialog).actions!) {
        final rect = tester.getRect(find.byWidget(action));
        expect(
            screen.contains(rect.topLeft) && screen.contains(rect.bottomRight),
            isTrue,
            reason: 'a button is off the screen at $rect');
      }
      final views = find.descendant(
          of: dialog, matching: find.byType(SingleChildScrollView));
      expect(views, findsOneWidget);
      expect(tester.getSize(views).height, greaterThan(40));
      final reason =
          find.descendant(of: dialog, matching: find.byType(TextField));
      await tester.ensureVisible(reason);
      await tester.pump();
      expect(tester.getRect(reason).bottom,
          lessThanOrEqualTo(tester.getRect(views).bottom + 0.5));
    });

    realtimeWidgetTest(
        'a one-off event is cancelled as its own occurrence, with no series '
        'control', (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start);
      await pump(tester, social);
      await openMenu(tester);
      expect(find.byKey(const Key('cancel-series')), findsNothing);
      expect(rowLabel('cancel-occurrence', 'Cancel event'), findsOneWidget);

      await tester.tap(find.byKey(const Key('cancel-occurrence')));
      await tester.pumpAndSettle();
      await confirm(tester);

      expect(social.occurrenceCancels, [start]);
      expect(find.text('Cancelled.'), findsOneWidget);
      expect(find.text('This event was cancelled.'), findsOneWidget);
    });

    realtimeWidgetTest('a cancelled one-off event can be reinstated',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start});
      await pump(tester, social);
      expect(find.text('This event was cancelled.'), findsOneWidget);
      await reveal(tester, find.byKey(const Key('reinstate-occurrence')));
      await tester.tap(find.byKey(const Key('reinstate-occurrence')));
      await tester.pumpAndSettle();
      expect(social.reinstates, [start]);
      expect(find.text('This event was cancelled.'), findsNothing);
    });

    realtimeWidgetTest(
        'a cancel whose only payment was returned by hand starts no refund and '
        'says so (decisions § 3491)', (tester) async {
      final social = _CancelSocial(
        startsAt: aheadBy(7),
        refunds: const OccurrenceRefundSummary(
          complete: true,
          initiated: 0,
          alreadyRefunded: 0,
          returnedByHand: 1,
          released: 0,
          failed: 0,
          failedOrderIds: [],
        ),
      );
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(
          find.text(
              'Cancelled. 1 registrant was already paid back another way.'),
          findsOneWidget);
    });

    realtimeWidgetTest(
        'a series offers both cancels, and the series cancel reports its refunds',
        (tester) async {
      final social = _CancelSocial(
        startsAt: aheadBy(7),
        freq: 'weekly',
        refunds: const OccurrenceRefundSummary(
          complete: true,
          initiated: 2,
          alreadyRefunded: 0,
          released: 0,
          failed: 0,
          failedOrderIds: [],
        ),
      );
      await pump(tester, social);
      await openMenu(tester);
      expect(rowLabel('cancel-occurrence', 'Cancel this occurrence'),
          findsOneWidget);

      await tester.tap(find.byKey(const Key('cancel-series')));
      await tester.pumpAndSettle();
      await confirm(tester);

      expect(social.seriesCancels, 1);
      expect(find.text('Cancelled. 2 registrants are being refunded in full.'),
          findsOneWidget);
    });

    realtimeWidgetTest(
        'a paid cancel the server cannot refund says so and changes nothing',
        (tester) async {
      final social = _CancelSocial(
          startsAt: aheadBy(7), refuseWith: 'stripe_not_configured');
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await tester.pumpAndSettle();
      await confirm(tester);

      expect(social.occurrenceCancels, hasLength(1));
      expect(find.textContaining("payments aren't available right now"),
          findsOneWidget);
      expect(find.text('This event was cancelled.'), findsNothing);
    });

    realtimeWidgetTest('backing out of the confirmation cancels nothing',
        (tester) async {
      final social = _CancelSocial(startsAt: aheadBy(7));
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep it'));
      await tester.pumpAndSettle();
      expect(social.occurrenceCancels, isEmpty);
    });

    realtimeWidgetTest('a series its host cancelled says so', (tester) async {
      final start = aheadBy(-30);
      await pump(
        tester,
        _CancelSocial(
          startsAt: start,
          freq: 'weekly',
          until: aheadBy(-2),
          cancelled: {aheadBy(5)},
          role: 'member',
        ),
      );
      expect(find.byKey(const Key('series-cancelled')), findsOneWidget);
      expect(find.text('This series was cancelled.'), findsOneWidget);
    });

    realtimeWidgetTest(
        'an occurrence past a cancelled series\' end offers no reinstate',
        (tester) async {
      final past = aheadBy(5);
      await pump(
        tester,
        _CancelSocial(
          startsAt: past,
          freq: 'weekly',
          until: aheadBy(-2),
          cancelled: {past},
        ),
      );
      expect(find.byKey(const Key('reinstate-occurrence')), findsNothing);
    });
  });

  group('EventDetailScreen — a write whose answer or reload is lost '
      '(decisions § 3456)', () {
    Future<void> press(WidgetTester tester, String key) async {
      await reveal(tester, find.byKey(Key(key)));
      await tester.tap(find.byKey(Key(key)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> yes(WidgetTester tester) async {
      await tester.tap(find.byKey(const Key('cancel-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    Future<void> clearBanners(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    }

    for (final series in [false, true]) {
      realtimeWidgetTest(
          'refunds left incomplete stay readable, and the cancel stays drawn, '
          'when the reload fails (series: $series)', (tester) async {
        final social = _CancelSocial(
          startsAt: aheadBy(7),
          freq: series ? 'weekly' : null,
          refunds: const OccurrenceRefundSummary(
            complete: false,
            initiated: 1,
            alreadyRefunded: 0,
            released: 0,
            failed: 2,
            failedOrderIds: ['o1', 'o2'],
          ),
        );
        await pump(tester, social);
        final l10n = lookupAppLocalizations(const Locale('en'));
        await pick(tester, series ? 'cancel-series' : 'cancel-occurrence');
        social.offline = true;
        await yes(tester);
        expect(find.text(l10n.eventCancelRefundsIncomplete(2)), findsOneWidget);
        expect(find.text(l10n.eventLoadError), findsNothing);
        expect(find.byKey(const Key('event-rsvp-going')), findsNothing);
        expect(find.byKey(const Key('reinstate-occurrence')),
            series ? findsNothing : findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
        expect(find.text(l10n.eventCancelRefundsIncomplete(2)), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.text(l10n.eventLoadError), findsOneWidget);
        await openMenu(tester);
        expect(find.byKey(const Key('cancel-occurrence')), findsNothing);
        expect(find.byKey(const Key('cancel-series')), findsNothing);
        await clearBanners(tester);
      });
    }

    realtimeWidgetTest('a reinstate that landed is drawn when the reload fails',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start});
      await pump(tester, social);
      social.offline = true;
      await press(tester, 'reinstate-occurrence');
      expect(find.text('This event was cancelled.'), findsNothing);
      expect(find.byKey(const Key('event-rsvp-going')), findsOneWidget);
      await clearBanners(tester);
    });

    realtimeWidgetTest('a reinstate nobody answers can be pressed again',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start})
        ..holdReinstate = Completer<void>();
      await pump(tester, social);
      await press(tester, 'reinstate-occurrence');
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(
          tester
              .widget<ButtonStyleButton>(
                  find.byKey(const Key('reinstate-occurrence')))
              .onPressed,
          isNotNull);
      await clearBanners(tester);
    });

    realtimeWidgetTest('a cancel nobody answers says it may have gone through',
        (tester) async {
      final social = _CancelSocial(startsAt: aheadBy(7))
        ..cancelFails = TimeoutException('no answer');
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await yes(tester);
      expect(find.textContaining('may have gone through'), findsOneWidget);
      await openMenu(tester);
      expect(find.byKey(const Key('cancel-occurrence')), findsOneWidget);
      await clearBanners(tester);
    });

    for (final series in [false, true]) {
      realtimeWidgetTest(
          'a connection that drops during a ${series ? 'series' : 'date'} '
          'cancel may have delivered it', (tester) async {
        final social = _CancelSocial(
            startsAt: aheadBy(7), freq: series ? 'weekly' : null)
          ..cancelFails = ClientException(
              'Connection closed before full header was received');
        await pump(tester, social);
        await pick(tester, series ? 'cancel-series' : 'cancel-occurrence');
        await yes(tester);
        expect(find.textContaining('may have gone through'), findsOneWidget);
        await clearBanners(tester);

        social.cancelFails =
            ClientException('SocketException: Failed host lookup');
        await pick(tester, series ? 'cancel-series' : 'cancel-occurrence');
        await yes(tester);
        expect(
            find.text(lookupAppLocalizations(const Locale('en'))
                .eventCancelFailed),
            findsOneWidget);
        await clearBanners(tester);
      });
    }

    realtimeWidgetTest('a cancel the server failed part-way may have gone '
        'through, one it refused has not', (tester) async {
      final l10n = lookupAppLocalizations(const Locale('en'));
      final social = _CancelSocial(startsAt: aheadBy(7))
        ..cancelFails = const EventCancelRefused('cancel_failed');
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      social.cancelled = {aheadBy(7).toUtc()};
      await yes(tester);
      expect(find.textContaining('may have gone through'), findsOneWidget);
      expect(find.text(l10n.eventCancelFailed), findsNothing);
      await clearBanners(tester);

      social
        ..cancelled = {}
        ..cancelFails = const EventCancelRefused('stripe_not_configured');
      await tester.pumpWidget(const SizedBox());
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await yes(tester);
      expect(find.text(l10n.eventCancelNotConfigured), findsOneWidget);
      await clearBanners(tester);
    });

    realtimeWidgetTest('a date that cannot be read waits for an incomplete '
        'refund to be read', (tester) async {
      final social = _CancelSocial(
        startsAt: aheadBy(7),
        freq: 'weekly',
        refunds: const OccurrenceRefundSummary(
          complete: false,
          initiated: 1,
          alreadyRefunded: 0,
          released: 0,
          failed: 2,
          failedOrderIds: ['o1', 'o2'],
        ),
      );
      await pump(tester, social);
      final l10n = lookupAppLocalizations(const Locale('en'));
      await pick(tester, 'cancel-occurrence');
      await yes(tester);
      expect(find.text(l10n.eventCancelRefundsIncomplete(2)), findsOneWidget);
      social.attendeesFail = true;
      await tester.ensureVisible(find.byType(ChoiceChip).at(1));
      await tester.tap(find.byType(ChoiceChip).at(1));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventCancelRefundsIncomplete(2)), findsOneWidget);
      expect(find.text(l10n.eventDateLoadError), findsNothing);
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.eventDateLoadError), findsOneWidget);
      await clearBanners(tester);
    });

    realtimeWidgetTest('a cancel that refunds is waited for', (tester) async {
      final social = _CancelSocial(startsAt: aheadBy(7))
        ..holdFunction = Completer<void>();
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await yes(tester);
      await tester.pump(const Duration(seconds: 40));
      expect(find.textContaining('may have gone through'), findsNothing);
      await openMenu(tester);
      expect(
          tester
              .widget<PopupMenuItem<int>>(
                  find.byKey(const Key('cancel-occurrence')))
              .enabled,
          isFalse);
      await tester.tapAt(const Offset(20, 2300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      social.holdFunction!.complete();
      await tester.pump();
      await clearBanners(tester);
      expect(find.text('This event was cancelled.'), findsOneWidget);
    });
  });

  group('EventDetailScreen — refunds of a paid date (decisions § 3462)', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final list = find.byKey(const Key('event-refunds'));
    final failed = find.byKey(const Key('event-refunds-error'));
    const summary = OccurrenceRefundSummary(
      complete: true,
      initiated: 2,
      alreadyRefunded: 0,
      released: 0,
      failed: 0,
      failedOrderIds: [],
    );
    RefundableOrder order(DateTime at, String status,
            {bool owed = false,
            bool sent = false,
            bool dropped = false,
            bool settled = false,
            bool second = false}) =>
        RefundableOrder(
            instanceStart: at,
            status: status,
            refundOwed: owed,
            refundInitiated: sent,
            dateDropped: dropped,
            settled: settled,
            second: second);
    final question = find.byType(AlertDialog);
    Finder refundNow(DateTime at) =>
        find.byKey(Key('event-refund-now-${at.toIso8601String()}'));
    bool enabled(WidgetTester tester, Finder button) =>
        tester.widget<ButtonStyleButton>(button).onPressed != null;
    Future<void> settle(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 7));
      await tester.pump(const Duration(seconds: 7));
      await tester.pumpAndSettle();
    }

    realtimeWidgetTest('a cancelled date lists each kind and offers Refund now',
        (tester) async {
      final start = aheadBy(7);
      await pump(
        tester,
        _CancelSocial(startsAt: start, cancelled: {start})
          ..orders = [
            order(start, 'paid'),
            order(start, 'pending'),
            order(start, 'paid', owed: true, sent: true),
            order(start, 'refund_failed'),
            order(start, 'refunded'),
          ],
      );
      expect(find.text(l10n.eventRefundsOwed(2)), findsOneWidget);
      expect(find.text(l10n.eventRefundsInFlight(1)), findsOneWidget);
      expect(find.text(l10n.eventRefundsReturned(1)), findsOneWidget);
      expect(find.text(l10n.eventRefundsDone(1)), findsOneWidget);
      expect(find.text(l10n.eventRefundsAuto), findsNothing);
      expect(refundNow(start), findsOneWidget);
    });

    realtimeWidgetTest(
        'a date off the schedule offers Refund now, and one still on does not '
        '(decisions § 3468)', (tester) async {
      final on = aheadBy(7);
      final gone = aheadBy(9);
      await pump(
        tester,
        _CancelSocial(startsAt: on, freq: 'weekly')
          ..orders = [
            order(on, 'paid', owed: true),
            order(on, 'paid'),
            order(gone, 'paid', dropped: true),
          ],
      );
      expect(find.text(l10n.eventRefundsOwed(1)), findsOneWidget);
      expect(find.text(l10n.eventRefundsAuto), findsOneWidget);
      expect(find.text(l10n.eventRefundsDropped(1)), findsOneWidget);
      expect(refundNow(on), findsNothing);
      expect(refundNow(gone), findsOneWidget);
    });

    realtimeWidgetTest(
        'a second payment is counted by itself, with nothing to press '
        '(decisions § 3537)', (tester) async {
      final off = aheadBy(7);
      await pump(
        tester,
        _CancelSocial(startsAt: off, cancelled: {off})
          ..orders = [
            order(off, 'refunded'),
            order(off, 'paid', owed: true, second: true),
          ],
      );
      expect(find.text(l10n.eventRefundsSecond(1)), findsOneWidget);
      expect(find.text(l10n.eventRefundsAuto), findsOneWidget);
      expect(find.text(l10n.eventRefundsOwed(1)), findsNothing);
      expect(refundNow(off), findsNothing);
    });

    realtimeWidgetTest(
        'a payment settled by hand is said to be, with nothing to refund '
        '(decisions § 3503)', (tester) async {
      final off = aheadBy(7);
      final gone = aheadBy(9);
      await pump(
        tester,
        _CancelSocial(startsAt: off, freq: 'weekly', cancelled: {off})
          ..orders = [
            order(off, 'paid', settled: true),
            order(gone, 'paid', dropped: true, settled: true),
          ],
      );
      expect(find.text(l10n.eventRefundsSettled(1)), findsNWidgets(2));
      expect(find.text(l10n.eventRefundsOwed(1)), findsNothing);
      expect(find.text(l10n.eventRefundsDropped(1)), findsNothing);
      expect(refundNow(off), findsNothing);
      expect(refundNow(gone), findsNothing);
    });

    for (final (role, sees) in [
      ('owner', true),
      ('admin', true),
      ('event_organiser', true),
      ('race_director', false),
      ('member', false),
    ]) {
      realtimeWidgetTest('$role ${sees ? 'sees' : 'neither sees nor reads'} them',
          (tester) async {
        final start = aheadBy(7);
        final social =
            _CancelSocial(startsAt: start, role: role, cancelled: {start})
              ..orders = [order(start, 'paid')];
        await pump(tester, social);
        expect(list, sees ? findsOneWidget : findsNothing);
        expect(social.orderReads, sees ? 1 : 0);
      });
    }

    realtimeWidgetTest('an event nobody paid for says nothing of refunds',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start});
      await pump(tester, social);
      expect(social.orderReads, 1);
      expect(list, findsNothing);
    });

    realtimeWidgetTest('a failed read says so, and Retry reads them',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start})
        ..orders = [order(start, 'paid')]
        ..ordersFail = true;
      await pump(tester, social);
      expect(failed, findsOneWidget);
      expect(find.text(l10n.eventRefundsLoadFailed), findsOneWidget);
      social.ordersFail = false;
      await tester.tap(find.descendant(
          of: failed, matching: find.text(l10n.errorStateRetry)));
      await tester.pumpAndSettle();
      expect(failed, findsNothing);
      expect(find.text(l10n.eventRefundsOwed(1)), findsOneWidget);
    });

    realtimeWidgetTest('payments with no word of which dates are off are not '
        'counted as fine', (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start})
        ..orders = [order(start, 'paid')]
        ..datesFail = true;
      await pump(tester, social);
      expect(failed, findsOneWidget);
      social.datesFail = false;
      await tester.tap(find.descendant(
          of: failed, matching: find.text(l10n.errorStateRetry)));
      await tester.pumpAndSettle();
      expect(failed, findsNothing);
      expect(refundNow(start), findsOneWidget);
    });

    realtimeWidgetTest('Refund now sends one run for that date and redraws it',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(
          startsAt: start, cancelled: {start}, refunds: summary)
        ..orders = [order(start, 'paid'), order(start, 'paid')]
        ..ordersAfterRetry = [
          order(start, 'paid', sent: true),
          order(start, 'paid', sent: true),
        ]
        ..holdRetry = Completer<void>();
      await pump(tester, social);
      await reveal(tester, refundNow(start));
      await tester.tap(refundNow(start));
      await tester.pump();
      expect(question, findsNothing);
      expect(find.text(l10n.eventRefundsRetrying), findsOneWidget);
      expect(enabled(tester, refundNow(start)), isFalse);
      expect(
          enabled(tester, find.byKey(const Key('reinstate-occurrence'))),
          isFalse);
      await tester.tap(refundNow(start), warnIfMissed: false);
      social.holdRetry!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.eventRefundsStarted(2)), findsOneWidget);
      await tester.pumpAndSettle();
      expect(social.refundRetries, [start]);
      expect(social.occurrenceCancels, isEmpty);
      expect(find.text(l10n.eventRefundsInFlight(2)), findsOneWidget);
      expect(refundNow(start), findsNothing);
      await settle(tester);
    });

    for (final offline in [false, true]) {
      realtimeWidgetTest(
          'a date put back since the page read it is drawn as on, and nothing '
          'was refunded${offline ? ', though the page cannot be read again' : ''}',
          (tester) async {
        final start = aheadBy(7);
        final social = _CancelSocial(startsAt: start, cancelled: {start})
          ..orders = [order(start, 'paid')]
          ..retryFails = const EventCancelRefused('date_still_on', status: 409);
        await pump(tester, social);
        await reveal(tester, refundNow(start));
        social
          ..cancelled = const {}
          ..offline = offline;
        await tester.tap(refundNow(start));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(l10n.eventRefundsDateBackOn), findsOneWidget);
        await settle(tester);
        expect(social.refundRetries, [start]);
        expect(social.occurrenceCancels, isEmpty);
        expect(refundNow(start), findsNothing);
        expect(find.byKey(const Key('reinstate-occurrence')), findsNothing);
        await openMenu(tester);
        expect(find.byKey(const Key('cancel-occurrence')), findsOneWidget);
      });
    }

    realtimeWidgetTest(
        'a date off the schedule asks first, naming it and who paid, and '
        'backing out sends nothing (decisions § 3468)', (tester) async {
      final gone = aheadBy(9);
      final social =
          _CancelSocial(startsAt: aheadBy(7), freq: 'weekly', refunds: summary)
            ..orders = [
              order(gone, 'paid', dropped: true),
              order(gone, 'paid', dropped: true),
              order(gone, 'refunded', dropped: true),
            ];
      await pump(tester, social);
      await reveal(tester, refundNow(gone));
      await tester.tap(refundNow(gone));
      await tester.pumpAndSettle();
      expect(
          find.descendant(
              of: question,
              matching: find.text(l10n.eventRefundsConfirmTitle(
                  2, formatDowDateShort(gone, 'en')))),
          findsOneWidget);
      expect(find.text(l10n.eventRefundsConfirmBody), findsOneWidget);
      await tester.tap(find.descendant(
          of: question, matching: find.text(l10n.commonCancel)));
      await tester.pumpAndSettle();
      expect(question, findsNothing);
      expect(social.refundRetries, isEmpty);
      expect(enabled(tester, refundNow(gone)), isTrue);
    });

    realtimeWidgetTest(
        'a date put back while its refunds went out says so, and does not send '
        'the host back to the button (decisions § 3468)', (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(
        startsAt: start,
        cancelled: {start},
        refunds: const OccurrenceRefundSummary(
          complete: false,
          initiated: 1,
          alreadyRefunded: 0,
          released: 0,
          failed: 2,
          failedOrderIds: ['b', 'c'],
          dateBackOn: true,
        ),
      )..orders = [order(start, 'paid', owed: true)];
      await pump(tester, social);
      await reveal(tester, refundNow(start));
      await tester.tap(refundNow(start));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text(l10n.eventRefundsStopped(2)), findsOneWidget);
      expect(find.text(l10n.eventRefundsIncomplete(2)), findsNothing);
      await settle(tester);
    });

    realtimeWidgetTest(
        'Refund now goes off once the event is found to be gone '
        '(decisions § 3474)', (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start})
        ..orders = [order(start, 'paid', owed: true)]
        ..retryFails = const EventCancelRefused('refund_failed');
      await pump(tester, social);
      await reveal(tester, refundNow(start));
      social.eventGone = true;
      await tester.tap(refundNow(start));
      await settle(tester);
      expect(social.refundRetries, [start]);
      expect(enabled(tester, refundNow(start)), isFalse);
    });

    realtimeWidgetTest(
        'refunding a date off the schedule does not draw it as cancelled',
        (tester) async {
      final gone = aheadBy(9);
      final social = _CancelSocial(
        startsAt: aheadBy(7),
        freq: 'weekly',
        refunds: const OccurrenceRefundSummary(
          complete: false,
          initiated: 0,
          alreadyRefunded: 0,
          released: 0,
          failed: 1,
          failedOrderIds: ['o1'],
        ),
      )..orders = [order(gone, 'paid', dropped: true)];
      await pump(tester, social);
      await reveal(tester, refundNow(gone));
      social.offline = true;
      await tester.tap(refundNow(gone));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: question, matching: find.text(l10n.eventRefundsRetry)));
      await settle(tester);
      expect(question, findsNothing);
      expect(social.refundRetries, [gone]);
      expect(find.text(l10n.eventRefundsDropped(1)), findsOneWidget);
      expect(find.text(l10n.eventRefundsOwed(1)), findsNothing);
      expect(enabled(tester, refundNow(gone)), isTrue);
    });

    for (final (sent, byHand, says) in [
      (
        1,
        2,
        '1 registrant is being refunded in full. '
            '2 registrants were already paid back another way.'
      ),
      (0, 1, '1 registrant was already paid back another way.'),
    ]) {
      realtimeWidgetTest(
          'Refund now says apart who had been paid back by hand: $sent sent, '
          '$byHand by hand (decisions § 3491)', (tester) async {
        final start = aheadBy(7);
        final social = _CancelSocial(
          startsAt: start,
          cancelled: {start},
          refunds: OccurrenceRefundSummary(
            complete: true,
            initiated: sent,
            alreadyRefunded: 0,
            returnedByHand: byHand,
            released: 0,
            failed: 0,
            failedOrderIds: const [],
          ),
        )..orders = [order(start, 'paid', owed: true)];
        await pump(tester, social);
        await reveal(tester, refundNow(start));
        await tester.tap(refundNow(start));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(says), findsOneWidget);
        await settle(tester);
      });
    }

    realtimeWidgetTest('Refund now that leaves some says how many',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(
        startsAt: start,
        cancelled: {start},
        refunds: const OccurrenceRefundSummary(
          complete: false,
          initiated: 1,
          alreadyRefunded: 0,
          released: 0,
          failed: 1,
          failedOrderIds: ['o1'],
        ),
      )..orders = [order(start, 'paid')];
      await pump(tester, social);
      await reveal(tester, refundNow(start));
      await tester.tap(refundNow(start));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.eventRefundsIncomplete(1)), findsOneWidget);
      expect(enabled(tester, refundNow(start)), isTrue);
      await settle(tester);
    });

    realtimeWidgetTest('a Refund now nobody answers may have gone through, and '
        'the list is read again', (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, cancelled: {start})
        ..orders = [order(start, 'paid')]
        ..holdRetry = Completer<void>();
      await pump(tester, social);
      await reveal(tester, refundNow(start));
      await tester.tap(refundNow(start));
      await tester.pump();
      await tester.pump(const Duration(seconds: 149));
      expect(find.text(l10n.eventWriteNoAnswer), findsNothing);
      final reads = social.orderReads;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(l10n.eventWriteNoAnswer), findsOneWidget);
      expect(social.orderReads, reads + 1);
      expect(enabled(tester, refundNow(start)), isTrue);
      await settle(tester);
    });

    for (final (code, status, says) in [
      ('stripe_not_configured', 503, l10n.eventRefundsUnavailable),
      ('not_event_organiser', 403, l10n.eventRefundsNotOrganiser),
      ('invalid_scope', 400, l10n.eventRefundsFailed),
      ('refund_failed', 500, l10n.eventRefundsFailed),
      ('cancel_failed', 500, l10n.eventWriteNoAnswer),
    ]) {
      realtimeWidgetTest('a Refund now answered $code says so in its own words '
          'and keeps the list', (tester) async {
        final start = aheadBy(7);
        final social = _CancelSocial(startsAt: start, cancelled: {start})
          ..orders = [order(start, 'paid')]
          ..retryFails = EventCancelRefused(code, status: status);
        await pump(tester, social);
        await reveal(tester, refundNow(start));
        await tester.tap(refundNow(start));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text(says), findsOneWidget);
        expect(find.text(l10n.eventRefundsOwed(1)), findsOneWidget);
        expect(social.occurrenceCancels, isEmpty);
        await settle(tester);
      });
    }

    realtimeWidgetTest('a cancel whose answer is lost still shows what is owed',
        (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start)
        ..orders = [order(start, 'paid')]
        ..cancelFails = ClientException(
            'Connection closed before full header was received');
      await pump(tester, social);
      expect(list, findsNothing);
      await pick(tester, 'cancel-occurrence');
      await tester.pumpAndSettle();
      social.cancelled = {start};
      await confirm(tester);
      await settle(tester);
      expect(find.text(l10n.eventRefundsOwed(1)), findsOneWidget);
      expect(refundNow(start), findsOneWidget);
    });

    realtimeWidgetTest('a cancel that landed counts no order read before it, '
        'and a page that cannot be read again says so', (tester) async {
      final start = aheadBy(7);
      final social = _CancelSocial(startsAt: start, refunds: summary)
        ..orders = [order(start, 'paid')];
      await pump(tester, social);
      await pick(tester, 'cancel-occurrence');
      await tester.pumpAndSettle();
      social
        ..offline = true
        ..ordersFail = true;
      await confirm(tester);
      expect(find.text(l10n.eventRefundsOwed(1)), findsNothing);
      expect(failed, findsOneWidget);
      await settle(tester);
    });
  });

  group('EventDetailScreen — waitlist offer', () {
    realtimeWidgetTest(
        'a held seat shows its deadline and a claim that opens the web',
        (tester) async {
      await pump(
        tester,
        _CancelSocial(
          startsAt: aheadBy(7),
          role: 'member',
          attendees: [
            AttendeeView(
              userId: 'u-viewer',
              status: 'waitlisted',
              offerExpiresAt: DateTime.now().add(const Duration(hours: 6)),
            ),
          ],
        ),
      );
      expect(find.byKey(const Key('waitlist-offer')), findsOneWidget);
      expect(find.textContaining('until'), findsWidgets);
      expect(find.byKey(const Key('waitlist-claim')), findsOneWidget);
    });

    realtimeWidgetTest('a lapsed offer, or a plain waitlist place, holds nothing',
        (tester) async {
      await pump(
        tester,
        _CancelSocial(
          startsAt: aheadBy(7),
          role: 'member',
          attendees: [
            AttendeeView(
              userId: 'u-viewer',
              status: 'waitlisted',
              offerExpiresAt:
                  DateTime.now().subtract(const Duration(minutes: 1)),
            ),
            const AttendeeView(userId: 'u-other', status: 'waitlisted'),
          ],
        ),
      );
      expect(find.byKey(const Key('waitlist-offer')), findsNothing);
    });

    test('the claim link is the event page on the web', () {
      expect(eventWebUrl('studio one', 'e1', webBase: 'https://preview.test/'),
          'https://preview.test/clubs/studio%20one/events/e1');
      expect(eventWebUrl('s', 'e1', webBase: ''),
          'https://threkir.com/clubs/s/events/e1');
    });
  });

  group('EventDetailScreen — a payment that came back (decisions § 3422)', () {
    for (final (reason, says) in [
      ('full', 'The event was full when you paid'),
      ('called_off', 'This event was called off'),
      ('already_paid', 'You had already paid for this event'),
    ]) {
      realtimeWidgetTest('$reason says why and how much', (tester) async {
        await pump(
          tester,
          _CancelSocial(
            startsAt: aheadBy(7),
            role: 'member',
            returned: (reason: reason, amountCents: 2200, currency: 'usd'),
          ),
        );
        final note = find.byKey(const Key('returned-payment'));
        expect(find.descendant(of: note, matching: find.textContaining(says)),
            findsOneWidget);
        expect(
            find.descendant(of: note, matching: find.textContaining(r'$22.00')),
            findsOneWidget);
      });
    }

    realtimeWidgetTest('a currency without cents is not divided by a hundred',
        (tester) async {
      await pump(
        tester,
        _CancelSocial(
          startsAt: aheadBy(7),
          returned: (reason: 'full', amountCents: 2200, currency: 'jpy'),
        ),
      );
      expect(find.textContaining('¥2,200'), findsOneWidget);
    });

    realtimeWidgetTest('nothing came back, nothing is said', (tester) async {
      await pump(tester, _CancelSocial(startsAt: aheadBy(7)));
      expect(find.byKey(const Key('returned-payment')), findsNothing);
    });
  });
}
