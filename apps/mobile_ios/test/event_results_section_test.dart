import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemChannels;
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppMenuButton;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/social_service.dart';
import '../lib/widgets/section_scroll_view.dart';
import 'worst_case_layout.dart';

EventResultView _result({
  required String? userId,
  String finisherStatus = 'finished',
  bool organiserApproved = false,
}) =>
    EventResultView(
      id: 'r-${userId ?? 'bib'}',
      userId: userId,
      displayName: 'Me',
      runId: null,
      durationS: 1500,
      distanceM: 5000,
      rank: 1,
      finisherStatus: finisherStatus,
      organiserApproved: organiserApproved,
      ageGradePct: null,
      note: null,
      createdAt: DateTime(2026, 1, 1),
    );

Future<void> _pump(
  WidgetTester tester, {
  required List<EventResultView> results,
  required String? myUserId,
  required bool submitting,
  required VoidCallback onRemove,
  required VoidCallback onSubmit,
}) {
  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: SectionScrollView(children: [
          EventResultsSection(
            results: results,
            myUserId: myUserId,
            submitting: submitting,
            onSubmit: onSubmit,
            onRemove: onRemove,
            eventTitle: 'Riverside 10K',
            clubName: 'Richmond Run Club',
            certificateDate: DateTime(2026, 6, 12),
          ),
        ]),
      ),
    ),
  );
}

void main() {
  group('EventResultsSection — remove my result', () {
    testWidgets('shows Remove mine when the viewer has a result', (tester) async {
      await _pump(
        tester,
        results: [_result(userId: 'u1')],
        myUserId: 'u1',
        submitting: false,
        onRemove: () {},
        onSubmit: () {},
      );
      expect(find.text('Remove mine'), findsOneWidget);
      expect(find.text('Submit my time'), findsNothing);
    });

    testWidgets('shows Submit my time when the viewer has no result',
        (tester) async {
      await _pump(
        tester,
        results: [_result(userId: 'someone-else')],
        myUserId: 'u1',
        submitting: false,
        onRemove: () {},
        onSubmit: () {},
      );
      expect(find.text('Submit my time'), findsOneWidget);
      expect(find.text('Remove mine'), findsNothing);
    });

    testWidgets('Remove mine asks to confirm; Cancel does not fire onRemove',
        (tester) async {
      var removed = false;
      await _pump(
        tester,
        results: [_result(userId: 'u1')],
        myUserId: 'u1',
        submitting: false,
        onRemove: () => removed = true,
        onSubmit: () {},
      );

      await tester.tap(find.text('Remove mine'));
      await tester.pumpAndSettle();
      expect(find.text('Remove your result?'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(removed, isFalse);
    });

    testWidgets('Remove mine → confirm fires onRemove', (tester) async {
      var removed = false;
      await _pump(
        tester,
        results: [_result(userId: 'u1')],
        myUserId: 'u1',
        submitting: false,
        onRemove: () => removed = true,
        onSubmit: () {},
      );

      await tester.tap(find.text('Remove mine'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove result'));
      await tester.pumpAndSettle();
      expect(removed, isTrue);
    });

    testWidgets('Remove mine is disabled while a removal is in flight',
        (tester) async {
      var removed = false;
      await _pump(
        tester,
        results: [_result(userId: 'u1')],
        myUserId: 'u1',
        submitting: true,
        onRemove: () => removed = true,
        onSubmit: () {},
      );

      final button = tester.widget<TextButton>(
        find.ancestor(
          of: find.text('Remove mine'),
          matching: find.byType(TextButton),
        ),
      );
      expect(button.onPressed, isNull);

      await tester.tap(find.text('Remove mine'));
      await tester.pumpAndSettle();
      expect(find.text('Remove your result?'), findsNothing);
      expect(removed, isFalse);
    });
  });

  group('EventResultsSection — finisher certificate', () {
    Finder certButton() =>
        find.byIcon(Icons.workspace_premium_outlined);

    testWidgets('shows the certificate action for an approved finisher',
        (tester) async {
      await _pump(
        tester,
        results: [
          _result(
            userId: 'u1',
            finisherStatus: 'finished',
            organiserApproved: true,
          )
        ],
        myUserId: 'u1',
        submitting: false,
        onRemove: () {},
        onSubmit: () {},
      );
      expect(certButton(), findsOneWidget);
    });

    testWidgets('hides the certificate action until the result is approved',
        (tester) async {
      await _pump(
        tester,
        results: [
          _result(
            userId: 'someone-else',
            finisherStatus: 'finished',
            organiserApproved: false,
          )
        ],
        myUserId: 'u1',
        submitting: false,
        onRemove: () {},
        onSubmit: () {},
      );
      expect(certButton(), findsNothing);
    });

    testWidgets('hides the certificate action for a DNF', (tester) async {
      await _pump(
        tester,
        results: [
          _result(
            userId: 'someone-else',
            finisherStatus: 'dnf',
            organiserApproved: true,
          )
        ],
        myUserId: 'u1',
        submitting: false,
        onRemove: () {},
        onSubmit: () {},
      );
      expect(certButton(), findsNothing);
    });
  });

  group('EventResultsSection — live-race courses and timing (decisions § 1843)',
      () {
    const fiveK = EventCourseView(
        id: 'c-5k',
        eventId: 'e',
        routeId: null,
        name: '5K loop',
        distanceM: 5000,
        sortOrder: 0);
    const tenK = EventCourseView(
        id: 'c-10k',
        eventId: 'e',
        routeId: null,
        name: '10K',
        distanceM: 10000,
        sortOrder: 1);

    EventResultView timed(String user, String? course,
            {int duration = 1504,
            int? gun = 1504,
            int? chip = 1490,
            String? method = 'auto'}) =>
        EventResultView(
          id: 'r-$user',
          userId: user,
          displayName: user,
          runId: null,
          durationS: duration,
          distanceM: 5000,
          rank: 1,
          finisherStatus: 'finished',
          organiserApproved: false,
          ageGradePct: null,
          note: null,
          createdAt: DateTime(2026, 1, 1),
          courseId: course,
          gunTimeS: gun,
          chipTimeS: chip,
          finishMethod: method,
        );

    Future<void> pumpTimed(WidgetTester tester, List<EventResultView> results,
        List<EventCourseView> courses) {
      return tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SectionScrollView(children: [
            EventResultsSection(
              results: results,
              myUserId: null,
              submitting: false,
              onSubmit: () {},
              onRemove: () {},
              eventTitle: 'Club race',
              clubName: null,
              certificateDate: DateTime(2026, 6, 12),
              courses: courses,
            ),
          ]),
        ),
      ));
    }

    test('groupResultsByCourse follows the course order and keeps strays last',
        () {
      final groups = groupResultsByCourse([
        timed('a', 'c-10k'),
        timed('b', 'c-5k'),
        timed('c', null),
        timed('d', 'c-10k'),
        timed('e', 'c-gone'),
      ], const [fiveK, tenK]);
      expect(groups.map((g) => g.course?.id), ['c-5k', 'c-10k', null]);
      expect(groups[1].results.map((r) => r.userId), ['a', 'd']);
      expect(groups[2].results.map((r) => r.userId), ['c', 'e']);
    });

    test('a course with no results is dropped', () {
      final groups = groupResultsByCourse([timed('a', 'c-5k')], const [fiveK, tenK]);
      expect(groups.map((g) => g.course?.id), ['c-5k']);
    });

    testWidgets('several courses render one heading each', (tester) async {
      await pumpTimed(tester, [timed('a', 'c-5k'), timed('b', 'c-10k')],
          const [fiveK, tenK]);
      expect(find.text('5K loop'), findsOneWidget);
      expect(find.text('10K'), findsOneWidget);
    });

    testWidgets('a single course renders no headings', (tester) async {
      await pumpTimed(tester, [timed('a', 'c-5k')], const [fiveK]);
      expect(find.text('5K loop'), findsNothing);
    });

    testWidgets('a raced result shows gun time and chip time', (tester) async {
      await pumpTimed(tester, [timed('a', 'c-5k')], const []);
      expect(find.text('25:04'), findsOneWidget);
      expect(find.text('Chip 24:50'), findsOneWidget);
    });

    testWidgets('a device finish wears no badge, as on web (§ 1862)',
        (tester) async {
      // The badge flags a time the finish rule did not measure; an
      // unbadged time is a measured one.
      await pumpTimed(tester, [timed('a', 'c-5k', method: 'auto')], const []);
      expect(find.text('Auto'), findsNothing);
      expect(find.text('Manual'), findsNothing);
      expect(find.text('Host'), findsNothing);
    });

    testWidgets('a hand-submitted result shows neither chip nor method',
        (tester) async {
      await pumpTimed(tester,
          [timed('a', null, gun: null, chip: null, method: null)], const []);
      expect(find.textContaining('Chip'), findsNothing);
      expect(find.text('Auto'), findsNothing);
      expect(find.text('Manual'), findsNothing);
    });

    testWidgets('manual and host results carry their own badge',
        (tester) async {
      await pumpTimed(tester,
          [timed('a', null, method: 'manual'), timed('b', null, method: 'host')],
          const []);
      expect(find.text('Manual'), findsOneWidget);
      expect(find.text('Host'), findsOneWidget);
    });
  });

  group('EventResultsSection — pending results and race-director moderation',
      () {
    EventResultView row(String? user,
            {bool approved = false, int rank = 1, String? name}) =>
        EventResultView(
          id: 'r-${user ?? 'bib'}',
          userId: user,
          displayName: name ?? user ?? 'Bib 42',
          runId: null,
          durationS: 1500,
          distanceM: 5000,
          rank: rank,
          finisherStatus: 'finished',
          organiserApproved: approved,
          ageGradePct: null,
          note: null,
          createdAt: DateTime(2026, 1, 1),
          gunTimeS: 1500,
        );

    Future<List<String>> pumpModerated(
      WidgetTester tester,
      List<EventResultView> results, {
      String? me,
      bool director = true,
      bool busy = false,
    }) async {
      final calls = <String>[];
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SectionScrollView(children: [
            EventResultsSection(
              results: results,
              myUserId: me,
              submitting: false,
              onSubmit: () {},
              onRemove: () {},
              eventTitle: 'Club race',
              clubName: null,
              certificateDate: DateTime(2026, 6, 12),
              moderation: director
                  ? ResultModeration(
                      busy: busy,
                      onApprove: (r, a) =>
                          calls.add('${a ? 'approve' : 'unverify'}:${r.id}'),
                      onEdit: (r) => calls.add('edit:${r.id}'),
                    )
                  : null,
            ),
          ]),
        ),
      ));
      return calls;
    }

    Finder menuFor(String name) =>
        find.byTooltip('Result actions for $name');

    testWidgets('a pending result holds no place and says so', (tester) async {
      await pumpModerated(tester, [row('a', rank: 1)], director: false);
      expect(find.text('Pending'), findsOneWidget);
      expect(find.text('…'), findsOneWidget);
      expect(find.text('1'), findsNothing);
    });

    testWidgets('an approved result shows its place and no pending mark',
        (tester) async {
      await pumpModerated(tester, [row('a', approved: true, rank: 3)],
          director: false);
      expect(find.text('Pending'), findsNothing);
      expect(find.text('3'), findsOneWidget);
    });

    testWidgets('a racer who is not a director gets no actions', (tester) async {
      await pumpModerated(tester, [row('a')], director: false);
      expect(menuFor('a'), findsNothing);
    });

    testWidgets('a director approves a pending account result', (tester) async {
      final calls = await pumpModerated(tester, [row('a')]);
      await tester.tap(menuFor('a'));
      await tester.pumpAndSettle();
      expect(find.text('Unverify'), findsNothing);
      await tester.tap(find.text('Approve'));
      await tester.pumpAndSettle();
      expect(calls, ['approve:r-a']);
    });

    testWidgets('a director unverifies an approved bib-only result',
        (tester) async {
      final calls = await pumpModerated(tester, [row(null, approved: true)]);
      await tester.tap(menuFor('Bib 42'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unverify'));
      await tester.pumpAndSettle();
      expect(calls, ['unverify:r-bib']);
    });

    testWidgets("a director's own approved result offers edit, not unverify",
        (tester) async {
      final calls =
          await pumpModerated(tester, [row('me', approved: true)], me: 'me');
      await tester.tap(menuFor('me'));
      await tester.pumpAndSettle();
      expect(find.text('Unverify'), findsNothing);
      expect(find.text('Approve'), findsNothing);
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      expect(calls, ['edit:r-me']);
    });

    testWidgets('the actions are disabled while a write is in flight',
        (tester) async {
      await pumpModerated(tester, [row('a')], busy: true);
      final menu =
          tester.widget<AppMenuButton>(find.byType(AppMenuButton));
      expect(menu.enabled, isFalse);
    });

    test('resultApprovalAction matches the web results card', () {
      expect(resultApprovalAction(row('a'), myUserId: 'me'), isTrue);
      expect(resultApprovalAction(row('me'), myUserId: 'me'), isTrue,
          reason: 'a director approves their own pending result');
      expect(
          resultApprovalAction(row('a', approved: true), myUserId: 'me'), isFalse);
      expect(
          resultApprovalAction(row('me', approved: true), myUserId: 'me'), isNull);
      expect(resultApprovalAction(row(null, approved: true), myUserId: null),
          isFalse);
    });
  });

  group('EventResultsSection, a field of thousands (decisions § 3521)', () {
    EventResultView finisher(int place, {String? course}) => EventResultView(
          id: 'r-$place',
          userId: 'u-$place',
          displayName: 'Runner $place',
          runId: null,
          durationS: 1500 + place,
          distanceM: 5000,
          rank: place,
          finisherStatus: 'finished',
          organiserApproved: true,
          ageGradePct: null,
          note: null,
          createdAt: DateTime(2026, 1, 1),
          courseId: course,
        );

    Future<List<String>> pumpField(
      WidgetTester tester,
      List<EventResultView> results, {
      String? me,
      List<EventCourseView> courses = const [],
    }) async {
      final calls = <String>[];
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SectionScrollView(children: [
            EventResultsSection(
              results: results,
              myUserId: me,
              submitting: false,
              onSubmit: () {},
              onRemove: () {},
              eventTitle: 'Club race',
              clubName: null,
              certificateDate: DateTime(2026, 6, 12),
              courses: courses,
              moderation: ResultModeration(
                busy: false,
                onApprove: (r, a) =>
                    calls.add('${a ? 'approve' : 'unverify'}:${r.id}'),
                onEdit: (r) => calls.add('edit:${r.id}'),
              ),
            ),
            const Text('After the results'),
          ]),
        ),
      ));
      return calls;
    }

    final own = find.byKey(const Key('event-own-result'));
    List<EventResultView> field(int n) =>
        [for (var i = 1; i <= n; i++) finisher(i)];

    testWidgets('only the rows near the screen are built', (tester) async {
      await pumpField(tester, field(5000));
      expect(find.text('Runner 1'), findsOneWidget);
      expect(
          find
              .textContaining(RegExp(r'^Runner \d+$'), skipOffstage: false)
              .evaluate()
              .length,
          lessThan(60));
    });

    testWidgets('scrolling reaches the last row, its actions and what follows',
        (tester) async {
      final calls = await pumpField(tester, field(300));
      // The page, not the search field, which scrolls its own text.
      await tester.scrollUntilVisible(find.text('After the results'), 500,
          maxScrolls: 200, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      expect(find.text('Runner 300'), findsOneWidget);
      await tester.tap(find.byTooltip('Result actions for Runner 300'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unverify'));
      await tester.pumpAndSettle();
      expect(calls, ['unverify:r-300']);
    });

    testWidgets("the viewer's row far down is also drawn above the list",
        (tester) async {
      await pumpField(tester, field(3000), me: 'u-2412');
      expect(own, findsOneWidget);
      for (final said in ['Runner 2412', '2412', '(you)']) {
        expect(find.descendant(of: own, matching: find.text(said)),
            findsOneWidget,
            reason: said);
      }
    });

    testWidgets('a viewer within the first hundred is drawn once',
        (tester) async {
      await pumpField(tester, field(3000), me: 'u-100');
      expect(own, findsNothing);
      await pumpField(tester, field(3000), me: 'u-101');
      expect(own, findsOneWidget);
    });

    testWidgets('rows of the courses above count', (tester) async {
      EventCourseView course(String id, int order) => EventCourseView(
          id: id,
          eventId: 'e',
          routeId: null,
          name: id,
          distanceM: 5000,
          sortOrder: order);
      await pumpField(
        tester,
        [
          for (var i = 1; i <= 120; i++) finisher(i, course: 'first'),
          finisher(121, course: 'second'),
        ],
        me: 'u-121',
        courses: [course('first', 0), course('second', 1)],
      );
      expect(own, findsOneWidget);
    });

    group('has a search, as web has (decisions § 3539)', () {
      final search = find.byKey(const Key('event-results-search'));
      final none = find.byKey(const Key('event-results-no-match'));

      Future<void> type(WidgetTester tester, String query) async {
        await tester.enterText(search, query);
        await tester.pump();
      }

      Future<List<String>> heard(WidgetTester tester) async {
        final said = <String>[];
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility, (m) async {
          if (m is Map && m['type'] == 'announce') {
            said.add((m['data'] as Map)['message'] as String);
          }
          return null;
        });
        addTearDown(() => messenger.setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility, null));
        return said;
      }

      testWidgets('past a hundred results and not before', (tester) async {
        await pumpField(tester, field(100));
        expect(search, findsNothing);
        await pumpField(tester, field(101));
        expect(search, findsOneWidget);
      });

      testWidgets('that finds a runner far down by name, at their true place',
          (tester) async {
        await pumpField(tester, [
          ...field(3000),
          EventResultView(
            id: 'r-zoe',
            userId: 'u-zoe',
            displayName: 'Zoë Müller',
            runId: null,
            durationS: 9000,
            distanceM: 5000,
            rank: 3001,
            finisherStatus: 'finished',
            organiserApproved: true,
            ageGradePct: null,
            note: null,
            createdAt: DateTime(2026, 1, 1),
          ),
        ]);
        await type(tester, ' zoe mu ');
        expect(find.text('Zoë Müller'), findsOneWidget);
        expect(find.text('3001'), findsOneWidget);
        expect(find.text('Runner 1'), findsNothing);
        await tester.tap(find.byTooltip('Clear search'));
        await tester.pump();
        expect(find.text('Runner 1'), findsOneWidget);
      });

      testWidgets('that reads only the name the row shows',
          (tester) async {
        EventResultView nameless() => EventResultView(
              id: 'r-nameless',
              userId: 'secret-handle',
              displayName: null,
              runId: null,
              durationS: 9000,
              distanceM: 5000,
              rank: 101,
              finisherStatus: 'finished',
              organiserApproved: true,
              ageGradePct: null,
              note: null,
              createdAt: DateTime(2026, 1, 1),
            );
        await pumpField(tester, [...field(100), nameless()]);
        await type(tester, 'secret');
        expect(none, findsOneWidget);
        expect(find.text('No runners match "secret"'), findsOneWidget);
      });

      testWidgets("that hides the viewer's own row when it does not match",
          (tester) async {
        await pumpField(tester, field(3000), me: 'u-2412');
        await type(tester, 'runner 17');
        expect(own, findsNothing);
        await type(tester, 'runner 2412');
        expect(own, findsNothing);
        expect(find.text('Runner 2412'), findsOneWidget);
        await type(tester, 'runner 2');
        expect(own, findsOneWidget,
            reason: 'still past the first hundred of those that match');
      });

      testWidgets('that drops the heading of a course with no match',
          (tester) async {
        EventCourseView course(String id, int order) => EventCourseView(
            id: id,
            eventId: 'e',
            routeId: null,
            name: id,
            distanceM: 5000,
            sortOrder: order);
        await pumpField(
          tester,
          [
            for (var i = 1; i <= 120; i++) finisher(i, course: 'first'),
            finisher(121, course: 'second'),
          ],
          courses: [course('first', 0), course('second', 1)],
        );
        await type(tester, 'runner 121');
        expect(find.text('first'), findsNothing);
        expect(find.text('second'), findsOneWidget);
      });

      testWidgets('that says how many it found once typing stops, and nothing '
          'for a refresh', (tester) async {
        final said = await heard(tester);
        await pumpField(tester, field(3000));
        await type(tester, 'runner 24');
        await type(tester, 'runner 2412');
        expect(said, isEmpty);
        await tester.pump(const Duration(milliseconds: 600));
        expect(said, ['1 runner found']);

        await pumpField(tester, field(2411));
        await tester.pump(const Duration(milliseconds: 600));
        expect(none, findsOneWidget, reason: 'the search outlives a refresh');
        await pumpField(tester, field(20));
        await tester.pump(const Duration(milliseconds: 600));
        expect(search, findsOneWidget,
            reason: 'a search that is on can be cleared on a short list');
        expect(said, hasLength(1));

        await type(tester, 'nobody');
        await tester.pump(const Duration(milliseconds: 600));
        expect(said.last, 'No runners match "nobody"');
      });

      worstCaseTestWidgets('A searched field of results',
          (tester, locale) async {
        await tester.pumpWidget(worstCaseApp(
          locale: locale,
          home: Scaffold(
            body: SectionScrollView(
              padding: const EdgeInsets.all(16),
              children: [
                EventResultsSection(
                  results: field(300),
                  myUserId: 'u-250',
                  submitting: false,
                  onSubmit: () {},
                  onRemove: () {},
                  eventTitle: 'Club race',
                  clubName: null,
                  certificateDate: DateTime(2026, 6, 12),
                ),
              ],
            ),
          ),
        ));
        await tester.pump();
        expectNoOverflow(tester, 'the whole field');
        final box = tester.getRect(search);
        expect(box.left, greaterThanOrEqualTo(0));
        expect(box.right, lessThanOrEqualTo(320));
        expect(box.height, greaterThanOrEqualTo(48));
        await type(tester, 'nobody at all by this name');
        expect(none, findsOneWidget);
      });
    });
  });

  group('ResultEditDialog', () {
    EventResultView finisher() => EventResultView(
          id: 'r-1',
          userId: 'u1',
          displayName: 'Sam',
          runId: null,
          durationS: 2500,
          distanceM: 10000,
          rank: 1,
          finisherStatus: 'finished',
          organiserApproved: true,
          ageGradePct: null,
          note: null,
          createdAt: DateTime(2026, 1, 1),
        );

    ResultEdit? edited;
    var closed = false;

    Future<void> open(WidgetTester tester) async {
      edited = null;
      closed = false;
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                edited = await showDialog<ResultEdit>(
                  context: context,
                  builder: (_) =>
                      ResultEditDialog(result: finisher(), name: 'Sam'),
                );
                closed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('a new time and status come back as typed', (tester) async {
      await open(tester);
      expect(find.text('Edit result: Sam'), findsOneWidget);
      expect(find.text('41:40'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '45:00');
      await tester.tap(find.text('Save result'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(edited, (durationS: 2700, finisherStatus: 'finished'));
    });

    testWidgets('a finished result needs a valid time', (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), '40:90');
      await tester.tap(find.text('Save result'));
      await tester.pumpAndSettle();
      expect(find.text('Enter a finish time like 42:10 or 1:02:03.'),
          findsOneWidget);
      expect(closed, isFalse);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(closed, isTrue);
      expect(edited, isNull);
    });

    testWidgets("a DNF with no time keeps the row's time", (tester) async {
      await open(tester);
      await tester.enterText(find.byType(TextField), '');
      await tester.tap(find.text('Finished'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('DNF').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save result'));
      await tester.pumpAndSettle();
      expect(edited, (durationS: 2500, finisherStatus: 'dnf'));
    });
  });

  group('parseResultTimeS (web parseDurationToSeconds)', () {
    test('reads h:mm:ss, m:ss and plain seconds', () {
      expect(parseResultTimeS('1:02:03'), 3723);
      expect(parseResultTimeS(' 42:10 '), 2530);
      expect(parseResultTimeS('95'), 95);
      expect(parseResultTimeS('90:05'), 5405,
          reason: 'the leading field is unbounded');
    });

    test('refuses malformed times', () {
      for (final bad in ['', ':', '::', '1:', '40:90', '1:60:00', '1:2:3:4',
          '+5', '1e3', '0x10', 'abc']) {
        expect(parseResultTimeS(bad), isNull, reason: bad);
      }
    });
  });
}
