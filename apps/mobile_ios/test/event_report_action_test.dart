import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/social_service.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';

ClubView _club() => ClubView(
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
  viewerRole: null,
  viewerStatus: null,
  joinPolicy: 'open',
);

class _ReportSocial extends SocialService {
  _ReportSocial({required this.viewerId});

  final String? viewerId;

  @override
  String? get currentUserId => viewerId;
  @override
  Future<ClubView?> fetchClubBySlug(String slug) async => _club();
  @override
  Future<bool> canReadEvent(String eventId) async => true;

  @override
  Future<EventView?> fetchEventById(String eventId) async {
    final startsAt = DateTime.now().toUtc().add(const Duration(days: 7));
    return EventView(
      row: EventRow(
        raceStartMode: 'host_go',
        id: 'e1',
        clubId: 'club-1',
        title: 'Saturday Long Run',
        description: null,
        meetLabel: null,
        startsAt: startsAt,
        durationMin: null,
        authorId: 'host',
        category: 'run',
        recurrenceFreq: null,
        timezone: 'UTC',
        isPublic: true,
      ),
      byday: null,
      attendeeCount: 0,
      viewerRsvp: null,
      nextInstanceStart: startsAt,
    );
  }

  @override
  Future<Set<DateTime>> fetchCancelledInstances(String eventId) async =>
      const {};
  @override
  Future<List<AttendeeView>> fetchAttendees(
    String eventId,
    DateTime instance,
  ) async => const [];
  @override
  Future<List<EventResultView>> fetchEventResults(
    String eventId,
    DateTime instance,
  ) async => const [];
  @override
  Future<RaceSessionRow?> fetchRaceSession(
    String eventId,
    DateTime instance,
  ) async => null;
  @override
  Future<({double lat, double lng})?> fetchEventMeetPoint(
    String eventId,
  ) async => null;
  @override
  RealtimeChannel subscribeToEvent(
    String eventId,
    String clubId,
    void Function() onChange,
  ) => Supabase.instance.client.channel('test-$eventId');
}

class _FakeApiClient extends ApiClient {
  String? capturedTargetKind;
  String? capturedTargetId;
  String? capturedReason;

  @override
  Future<String> submitReport({
    required String targetKind,
    required String targetId,
    required String reason,
    String? notes,
  }) async {
    capturedTargetKind = targetKind;
    capturedTargetId = targetId;
    capturedReason = reason;
    return 'rep-1';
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

Future<void> _pump(
  WidgetTester tester, {
  required String? viewerId,
  required ApiClient api,
}) async {
  await tester.binding.setSurfaceSize(const Size(400, 1200));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: EventDetailScreen(
        social: _ReportSocial(viewerId: viewerId),
        clubSlug: 'club-1',
        eventId: 'e1',
        api: api,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openOverflow(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_ensureSupabase);

  group('EventDetailScreen: report this event', () {
    realtimeWidgetTest('a signed-in viewer who is not the host files an '
        'event report from the overflow menu', (tester) async {
      final api = _FakeApiClient();
      await _pump(tester, viewerId: 'u-viewer', api: api);

      await _openOverflow(tester);
      await tester.tap(find.widgetWithText(PopupMenuItem<int>, 'Report event'));
      await tester.pumpAndSettle();

      expect(find.byType(RadioListTile<String>), findsNWidgets(5));
      await tester.tap(find.text('Inappropriate content'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Submit report'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(api.capturedTargetKind, 'event');
      expect(api.capturedTargetId, 'e1');
      expect(api.capturedReason, 'inappropriate');

      // showTopBanner leaves a dismissal timer pending.
      await tester.pump(const Duration(seconds: 10));
    });

    realtimeWidgetTest('the host gets no Report action on their own event', (
      tester,
    ) async {
      await _pump(tester, viewerId: 'host', api: _FakeApiClient());

      expect(find.byTooltip('More'), findsNothing);
      expect(find.text('Report event'), findsNothing);
    });

    realtimeWidgetTest('a signed-out viewer gets no Report action', (
      tester,
    ) async {
      await _pump(tester, viewerId: null, api: _FakeApiClient());

      expect(find.byTooltip('More'), findsNothing);
      expect(find.text('Report event'), findsNothing);
    });
  });
}
