import 'dart:async';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart' show ParkCollection;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ui_kit/ui_kit.dart'
    show EmptyState, HubPrimaryActions, HubTabScope, ProgressBar;

import '../lib/fab_clearance.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/challenges_screen.dart';
import '../lib/social_service.dart';
import '../lib/widgets/error_state.dart';

class _FakeSocial extends SocialService {
  final List<ChallengeView> _challenges;
  _FakeSocial(this._challenges);

  @override
  Future<List<ChallengeView>> fetchChallenges() async => _challenges;
}

class _ThrowingSocial extends SocialService {
  @override
  Future<List<ChallengeView>> fetchChallenges() async =>
      throw Exception('backend down');
}

class _CollectionsApi extends ApiClient {
  int reads = 0;
  bool fails = false;
  Completer<void>? gate;

  @override
  Future<List<ParkCollection>> fetchParkCollections() async {
    reads++;
    final fail = fails;
    await gate?.future;
    if (fail) throw Exception('offline');
    return const [
      ParkCollection(id: 'col-1', title: 'National parks', slug: 'national-parks'),
    ];
  }
}

ChallengeView _ch({
  required String id,
  required String title,
  bool joined = false,
  bool isPublic = true,
  int participantCount = 0,
  num? myValue,
  int? myRank,
  DateTime? completedAt,
  bool future = false,
  String metric = 'distance',
  String? parkCollectionId,
}) {
  final now = DateTime.now();
  return ChallengeView(
    id: id,
    creatorId: 'creator',
    clubId: null,
    title: title,
    description: null,
    metric: metric,
    scope: 'individual',
    goalValue: 100000,
    activityType: null,
    startsAt: future
        ? now.add(const Duration(days: 7))
        : now.subtract(const Duration(days: 1)),
    endsAt: now.add(const Duration(days: 30)),
    isPublic: isPublic,
    joined: joined,
    myValue: myValue,
    myRank: myRank,
    participantCount: participantCount,
    completedAt: completedAt,
    parkCollectionId: parkCollectionId,
  );
}

Widget _app(SocialService social, {ApiClient? api}) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: ChallengesScreen(social: social, api: api)),
    );

/// Standalone mount: no hub is listening, so the tab body draws its own small
/// app bar, whose ⋮ holds the Create challenge row it hands the hub when it is
/// a hub tab.
Widget _standalone(SocialService social) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ChallengesScreen(social: social),
    );

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('hub-menu')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('renders my-challenges + browse sections with rows', (tester) async {
    final social = _FakeSocial([
      _ch(id: 'a', title: 'June 100k', joined: true, participantCount: 3),
      _ch(id: 'b', title: 'Public 50k', joined: false, participantCount: 8),
    ]);
    await tester.pumpWidget(_app(social));
    await tester.pump();

    // Section eyebrows are ui_kit SectionHeaders, which uppercase.
    expect(find.text('MY CHALLENGES'), findsOneWidget);
    expect(find.text('BROWSE'), findsOneWidget);
    expect(find.text('June 100k'), findsOneWidget);
    expect(find.text('Public 50k'), findsOneWidget);
  });

  testWidgets('a search narrows both sections by title, and one that '
      'matches nothing says so and clears (issue #1374)', (tester) async {
    final social = _FakeSocial([
      _ch(id: 'a', title: 'June 100k', joined: true),
      _ch(id: 'b', title: 'Public 50k'),
      _ch(id: 'c', title: 'Hill week'),
    ]);
    await tester.pumpWidget(_app(social));
    await tester.pump();
    final field = find.widgetWithText(TextField, 'Search challenges');
    expect(field, findsOneWidget);
    await tester.enterText(field, 'HILL');
    await tester.pump();
    expect(find.text('Hill week'), findsOneWidget);
    expect(find.text('Public 50k'), findsNothing);
    expect(find.text('June 100k'), findsNothing);

    await tester.enterText(field, 'zzz');
    await tester.pump();
    final noMatch = find.byKey(const ValueKey('challenges-no-match'));
    expect(noMatch, findsOneWidget);
    expect(find.text('No challenges match your search'), findsOneWidget);
    await tester.tap(
        find.descendant(of: noMatch, matching: find.text('Clear search')));
    await tester.pump();
    expect(find.text('June 100k'), findsOneWidget);
    expect(find.text('Public 50k'), findsOneWidget);
  });

  testWidgets('with no challenges at all there is no search over nothing',
      (tester) async {
    await tester.pumpWidget(_app(_FakeSocial(const [])));
    await tester.pump();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('self-hides into empty copy when the user is in none', (tester) async {
    final social = _FakeSocial([
      _ch(id: 'b', title: 'Public 50k', joined: false, participantCount: 8),
    ]);
    await tester.pumpWidget(_app(social));
    await tester.pump();

    // My challenges section shows its empty copy; the public one still lists.
    expect(find.text('No challenges yet.'), findsOneWidget);
    // The shared one-row empty, not bare text under the heading (#1374).
    expect(
        find.ancestor(
            of: find.text('No challenges yet.'),
            matching: find.byType(EmptyState)),
        findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(find.text('Public 50k'), findsOneWidget);
    expect(find.byType(ErrorState), findsNothing);
  });

  testWidgets('renders ErrorState with Retry when the fetch throws', (tester) async {
    await tester.pumpWidget(_app(_ThrowingSocial()));
    await tester.pump();

    expect(find.byType(ErrorState), findsOneWidget);
    expect(find.text("Couldn't load challenges."), findsOneWidget);
    // The friendly no-data sections are NOT shown on failure.
    expect(find.text('MY CHALLENGES'), findsNothing);
    expect(find.text('BROWSE'), findsNothing);
    // The shared retry affordance is present.
    expect(find.widgetWithText(FilledButton, 'Retry'), findsOneWidget);
  });

  testWidgets('renders the friendly empty state (not ErrorState) when the fetch returns no rows',
      (tester) async {
    await tester.pumpWidget(_app(_FakeSocial(const [])));
    await tester.pump();

    // Nothing in either section: one shared empty state with a next step,
    // not two headed sections of hint text.
    expect(find.byType(ErrorState), findsNothing);
    expect(find.byType(EmptyState), findsOneWidget);
    expect(find.text('No challenges yet.'), findsOneWidget);
    expect(find.text('MY CHALLENGES'), findsNothing);
  });

  // decisions § 3494
  group('a challenge limited to a park collection', () {
    const unread = "Couldn't load the park collections, so a challenge limited "
        "to one doesn't say which.";
    final listed = [
      _ch(
          id: 'a',
          title: 'Every park',
          joined: true,
          metric: 'parks',
          parkCollectionId: 'col-1'),
      _ch(id: 'b', title: 'Any park', metric: 'parks'),
    ];

    testWidgets('names the collection in place of the metric', (tester) async {
      final api = _CollectionsApi();
      await tester.pumpWidget(_app(_FakeSocial(listed), api: api));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('National parks · '), findsOneWidget);
      expect(find.textContaining(RegExp('^Parks · ')), findsOneWidget);
      expect(find.text(unread), findsNothing);
      expect(api.reads, 1);
    });

    testWidgets('nothing is read when no challenge has one', (tester) async {
      final api = _CollectionsApi()..fails = true;
      await tester.pumpWidget(
          _app(_FakeSocial([_ch(id: 'b', title: 'Any park')]), api: api));
      await tester.pump();
      await tester.pump();
      expect(api.reads, 0);
      expect(find.text(unread), findsNothing);
    });

    testWidgets('a retired one keeps the metric, and nothing is said to have '
        'failed', (tester) async {
      await tester.pumpWidget(_app(
          _FakeSocial([
            _ch(
                id: 'a',
                title: 'Old parks',
                metric: 'parks',
                parkCollectionId: 'col-gone'),
          ]),
          api: _CollectionsApi()));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining(RegExp('^Parks · ')), findsOneWidget);
      expect(find.text(unread), findsNothing);
    });

    testWidgets('a failed read is said above the list, and Retry names it',
        (tester) async {
      final api = _CollectionsApi()..fails = true;
      await tester.pumpWidget(_app(_FakeSocial(listed), api: api));
      await tester.pump();
      await tester.pump();
      expect(find.text(unread), findsOneWidget);
      expect(find.text('Every park'), findsOneWidget);
      expect(find.textContaining(RegExp('^Parks · ')), findsNWidgets(2));

      api.fails = false;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump();
      expect(find.text(unread), findsNothing);
      expect(find.textContaining('National parks · '), findsOneWidget);
    });

    testWidgets('the list does not wait for a read that never answers, and it '
        'becomes the same message', (tester) async {
      final api = _CollectionsApi()..gate = Completer<void>();
      await tester.pumpWidget(_app(_FakeSocial(listed), api: api));
      await tester.pump();
      await tester.pump();
      expect(find.text('Every park'), findsOneWidget);
      expect(find.text(unread), findsNothing);
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(find.text(unread), findsOneWidget);
    });
  });

  group('joined-row progress signal', () {
    testWidgets('a value from the aggregate renders against the goal', (tester) async {
      await tester.pumpWidget(_app(_FakeSocial([
        _ch(id: 'a', title: 'June 100k', joined: true, myValue: 42000, myRank: 3),
      ])));
      await tester.pump();

      expect(find.textContaining('42.00 km'), findsOneWidget);
      expect(find.byType(ProgressBar), findsOneWidget);
      expect(find.text('#3'), findsOneWidget);
      expect(find.text('Progress unavailable — open for your result'), findsNothing);
    });

    testWidgets('an open challenge the aggregate did not cover says so instead of drawing a zero',
        (tester) async {
      // Live window, no value: outside the my_active_challenges page (or its
      // read failed), so the number is unknown — not zero.
      await tester.pumpWidget(_app(_FakeSocial([
        _ch(id: 'a', title: 'June 100k', joined: true),
      ])));
      await tester.pump();

      expect(find.text('Progress unavailable — open for your result'), findsOneWidget);
      expect(find.byType(ProgressBar), findsNothing);
      expect(find.textContaining('0.00 km'), findsNothing);
    });

    testWidgets('a challenge whose window has not opened shows a true zero', (tester) async {
      await tester.pumpWidget(_app(_FakeSocial([
        _ch(id: 'a', title: 'July 100k', joined: true, future: true),
      ])));
      await tester.pump();

      expect(find.byType(ProgressBar), findsOneWidget);
      expect(find.textContaining('0.00 km'), findsOneWidget);
      expect(find.text('Progress unavailable — open for your result'), findsNothing);
    });

    testWidgets('the earned badge shows beside the rank', (tester) async {
      await tester.pumpWidget(_app(_FakeSocial([
        _ch(
          id: 'a',
          title: 'June 100k',
          joined: true,
          myValue: 120000,
          myRank: 1,
          completedAt: DateTime.now(),
        ),
      ])));
      await tester.pump();

      expect(find.text('#1'), findsOneWidget);
      expect(find.text('Badge earned'), findsOneWidget);
      expect(find.text('Complete'), findsOneWidget);
    });

    testWidgets('a browse row carries no progress signal at all', (tester) async {
      await tester.pumpWidget(_app(_FakeSocial([
        _ch(id: 'b', title: 'Public 50k', participantCount: 8),
      ])));
      await tester.pump();

      expect(find.text('Public 50k'), findsOneWidget);
      expect(find.byType(ProgressBar), findsNothing);
      expect(find.text('Progress unavailable — open for your result'), findsNothing);
    });
  });

  group('create surface', () {
    testWidgets('the standalone mount keeps Create challenge in its ⋮, with '
        'no floating button', (tester) async {
      await tester.pumpWidget(_standalone(_FakeSocial([
        _ch(id: 'a', title: 'June 100k', joined: true),
      ])));
      await tester.pump();
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.text('Create challenge'), findsNothing);

      await _openMenu(tester);
      final row = find.byKey(const ValueKey('challenges-create'));
      expect(find.descendant(of: row, matching: find.text('Create challenge')),
          findsOneWidget);
      expect(
          find.descendant(
              of: row,
              matching: find.text('Set a goal and dates for others to join.')),
          findsOneWidget);
    });

    testWidgets('inside a hub it draws no FAB and hands Create challenge to '
        'the hub\'s ⋮', (tester) async {
      final actions = HubPrimaryActions();
      addTearDown(actions.dispose);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: HubTabScope(
            tab: 'challenges',
            actions: actions,
            child: ChallengesScreen(social: _FakeSocial(const [])),
          ),
        ),
      ));
      await tester.pump();
      await tester.pump();

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byType(AppBar), findsNothing);
      final menu = actions.menuOf('challenges');
      expect(menu.single.label, 'Create challenge');
      expect(menu.single.itemKey, const ValueKey('challenges-create'));
    });

    testWidgets('an empty board offers Create challenge in its empty state',
        (tester) async {
      await tester.pumpWidget(_standalone(_FakeSocial(const [])));
      await tester.pump();

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(
          find.descendant(
              of: find.byType(EmptyState),
              matching: find.text('Create challenge')),
          findsOneWidget);
    });

    testWidgets('the ⋮ row opens the create form', (tester) async {
      await tester.pumpWidget(_standalone(_FakeSocial(const [])));
      await tester.pump();

      await _openMenu(tester);
      await tester.tap(find.byKey(const ValueKey('challenges-create')));
      // The form autofocuses a text field whose caret animates forever, so
      // pumpAndSettle never returns here.
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Metric'), findsOneWidget);
      expect(find.text('Goal (optional)'), findsOneWidget);
    });

    testWidgets('the list ends with no room held for a floating button',
        (tester) async {
      await tester.pumpWidget(_standalone(_FakeSocial([
        _ch(id: 'a', title: 'June 100k', joined: true),
      ])));
      await tester.pump();

      final list = tester.widget<ListView>(find.byType(ListView));
      final pad = (list.padding as EdgeInsets?)!;
      expect(pad.bottom, greaterThanOrEqualTo(16));
      expect(pad.bottom, lessThan(kFabScrollClearance));
    });
  });
}
