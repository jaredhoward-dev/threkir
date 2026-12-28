// Widget + unit tests for `lib/widgets/challenge_form_sheet.dart` — the
// mobile create-challenge surface, mirror of the create half of web's
// `ChallengeEditor.svelte`.
//
// The load-bearing pins here are the two things a naive port of that editor
// gets wrong: the goal is typed in a unit the reader is shown, not in the raw
// metres / seconds the column stores; and the create throttle's refusal has to
// name its bucket and its wait rather than collapsing into a generic error
// (decisions § 747).

import 'dart:async';

import 'package:api_client/api_client.dart' show ApiClient;
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;

import '../lib/challenge_goal.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/social_service.dart';
import '../lib/widgets/challenge_form_sheet.dart';

class _Created {
  final String title;
  final String? description;
  final String metric;
  final String scope;
  final num? goalValue;
  final String? activityType;
  final String? clubId;
  final String? parkCollectionId;
  final DateTime startsAt;
  final DateTime endsAt;
  _Created({
    required this.title,
    required this.description,
    required this.metric,
    required this.scope,
    required this.goalValue,
    required this.activityType,
    required this.clubId,
    this.parkCollectionId,
    required this.startsAt,
    required this.endsAt,
  });
}

class _FakeSocial extends SocialService {
  final List<ClubView> clubs;
  final Object? throwOnCreate;
  final Completer<void>? hold;
  final calls = <_Created>[];
  _FakeSocial({
    this.clubs = const [],
    this.throwOnCreate,
    this.hold,
  });

  @override
  Future<List<ClubView>> fetchMyClubs() async => clubs;


  @override
  Future<String> createChallenge({
    required String title,
    String? description,
    required String metric,
    required String scope,
    num? goalValue,
    String? activityType,
    String? clubId,
    required DateTime startsAt,
    required DateTime endsAt,
    bool isPublic = true,
    String? parkCollectionId,
  }) async {
    calls.add(_Created(
      title: title,
      description: description,
      metric: metric,
      scope: scope,
      goalValue: goalValue,
      activityType: activityType,
      clubId: clubId,
      parkCollectionId: parkCollectionId,
      startsAt: startsAt,
      endsAt: endsAt,
    ));
    if (hold != null) await hold!.future;
    final err = throwOnCreate;
    if (err != null) throw err;
    return 'new-challenge-id';
  }
}

class _ThrowingClubs extends _FakeSocial {
  bool fails = true;
  _ThrowingClubs({super.clubs});
  @override
  Future<List<ClubView>> fetchMyClubs() async =>
      fails ? throw Exception('offline') : clubs;
}

class _GatedClubs extends _FakeSocial {
  Completer<void>? gate = Completer<void>();
  bool fails = false;
  _GatedClubs({super.clubs});
  @override
  Future<List<ClubView>> fetchMyClubs() async {
    final fail = fails;
    await gate?.future;
    return fail ? throw Exception('offline') : clubs;
  }
}

ClubView _club(String id, String name, {String role = 'owner'}) => ClubView(
      row: ClubRow(kind: 'club', 
        shadowHidden: false,
        id: id,
        ownerId: 'me',
        name: name,
        slug: name.toLowerCase(),
        isPublic: true,
        joinPolicy: 'open',
        memberCount: 2,
        isVerified: false,
        requiresActivityWaiver: false,
      ),
      memberCount: 2,
      viewerRole: role,
      viewerStatus: 'active',
      joinPolicy: 'open',
    );

String? resolved;

List<ParkCollection> _collections = const [];
bool _collectionsFail = false;
Completer<void>? _collectionsGate;

class _FakeApi extends ApiClient {
  @override
  Future<List<ParkCollection>> fetchParkCollections() async {
    final fail = _collectionsFail;
    await _collectionsGate?.future;
    if (fail) throw Exception('offline');
    return _collections;
  }
}

Widget _host(SocialService social) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (ctx) => Center(
            child: ElevatedButton(
              onPressed: () async {
                resolved = await showChallengeFormSheet(ctx, social: social, api: _FakeApi());
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

/// The form autofocuses its title field, whose caret animates forever, so
/// `pumpAndSettle` never returns here. Pump a bounded run of frames instead.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _open(WidgetTester tester, SocialService social,
    {List<ParkCollection> collections = const []}) async {
  resolved = null;
  _collections = collections;
  // A tall portrait surface: the form is longer than the default 800x600 test
  // window, and half of it would sit outside the render tree.
  tester.view.physicalSize = const Size(480, 1600);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_host(social));
  await tester.tap(find.text('open'));
  await _settle(tester);
}

/// Scroll the target into the viewport before tapping it — the form scrolls,
/// so a finder can resolve to a widget that is laid out off-screen.
Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await _settle(tester);
  await tester.tap(finder);
  await _settle(tester);
}

Finder get _submit => find.widgetWithText(FilledButton, 'Create challenge');
Finder get _title => find.byKey(const Key('challenge-title'));
Finder get _goal => find.byKey(const Key('challenge-goal'));

Future<void> _useUnit({required bool miles}) async {
  SharedPreferences.setMockInitialValues({'use_miles': miles});
  final prefs = Preferences();
  await prefs.init();
  registerActivePreferences(prefs);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await initializeDateFormatting();
    await _useUnit(miles: false);
  });
  tearDownAll(resetActivePreferencesForTest);

  group('goal units', () {
    test('a distance goal is typed in the reader unit, stored in metres', () {
      expect(challengeGoalToStored(100, 'distance', DistanceUnit.km), 100000);
      expect(
        challengeGoalToStored(100, 'distance', DistanceUnit.mi),
        closeTo(160934.4, 0.01),
      );
    });

    test('a time goal is typed in hours, stored in seconds', () {
      expect(challengeGoalToStored(20, 'duration', DistanceUnit.km), 72000);
      // The distance pref does not touch a clock.
      expect(challengeGoalToStored(20, 'duration', DistanceUnit.mi), 72000);
    });

    test('an elevation goal round-trips through the factor the display '
        'formatter uses', () {
      final stored =
          challengeGoalToStored(1000, 'vert', DistanceUnit.mi).toDouble();
      final rendered = UnitFormat.elevation(stored, DistanceUnit.mi);
      // A second copy of the feet-per-metre factor would drift here.
      expect(rendered.replaceAll(RegExp(r'[^0-9]'), ''), '1000');
      expect(rendered, endsWith('ft'));
      expect(challengeGoalToStored(1000, 'vert', DistanceUnit.km), 1000);
    });

    test('a count goal is stored verbatim in either unit', () {
      for (final unit in DistanceUnit.values) {
        expect(challengeGoalToStored(12, 'activity_count', unit), 12);
        expect(challengeGoalToStored(12, 'streak_days', unit), 12);
      }
    });

    test('an unknown metric is measured as a distance, matching the fallback '
        'every other challenge surface takes', () {
      expect(challengeGoalToStored(5, 'not_a_metric', DistanceUnit.km), 5000);
    });

    testWidgets('the suffix names the unit the number is read in',
        (tester) async {
      late AppLocalizations l10n;
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(builder: (ctx) {
          l10n = AppLocalizations.of(ctx);
          return const SizedBox.shrink();
        }),
      ));
      expect(challengeGoalSuffix(l10n, 'distance', DistanceUnit.mi), 'mi');
      expect(challengeGoalSuffix(l10n, 'distance', DistanceUnit.km), 'km');
      expect(challengeGoalSuffix(l10n, 'vert', DistanceUnit.mi), 'ft');
      expect(challengeGoalSuffix(l10n, 'vert', DistanceUnit.km), 'm');
      expect(challengeGoalSuffix(l10n, 'duration', DistanceUnit.km), 'h');
      expect(challengeGoalSuffix(l10n, 'activity_count', DistanceUnit.km),
          'activities');
      expect(challengeGoalSuffix(l10n, 'streak_days', DistanceUnit.km), 'days');
    });
  });

  testWidgets('the form renders every field the web editor carries',
      (tester) async {
    await _open(tester, _FakeSocial());

    expect(find.text('Title'), findsOneWidget);
    expect(find.text('Description'), findsOneWidget);
    expect(find.text('Metric'), findsOneWidget);
    expect(find.text('Type'), findsOneWidget);
    expect(find.text('Goal (optional)'), findsOneWidget);
    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('Starts'), findsOneWidget);
    expect(find.text('Ends'), findsOneWidget);
    for (final metric in [
      'Distance',
      'Time',
      'Elevation',
      'Activities',
      'Active days'
    ]) {
      expect(find.widgetWithText(ChoiceChip, metric), findsOneWidget);
    }
    for (final scope in ['Individual', 'Club vs club', 'Group goal']) {
      expect(find.widgetWithText(ChoiceChip, scope), findsOneWidget);
    }
    // km, because the seeded pref is metric.
    expect(find.text('km'), findsOneWidget);
  });

  testWidgets('a 100 km goal is sent as 100000, not as 100', (tester) async {
    final social = _FakeSocial();
    await _open(tester, social);

    await tester.enterText(_title, 'June 100k');
    await tester.enterText(_goal, '100');
    await _tap(tester, _submit);

    expect(social.calls, hasLength(1));
    expect(social.calls.single.goalValue, 100000);
    expect(social.calls.single.title, 'June 100k');
    expect(social.calls.single.metric, 'distance');
    expect(social.calls.single.scope, 'individual');
    expect(social.calls.single.endsAt.isAfter(social.calls.single.startsAt),
        isTrue);
    expect(resolved, 'new-challenge-id');
  });

  testWidgets('a mile-unit reader 100 is sent as 160934.4 m', (tester) async {
    await _useUnit(miles: true);
    final social = _FakeSocial();
    await _open(tester, social);

    expect(find.text('mi'), findsOneWidget);
    await tester.enterText(_title, 'Century');
    await tester.enterText(_goal, '100');
    await _tap(tester, _submit);

    expect(social.calls.single.goalValue, closeTo(160934.4, 0.01));
  });

  testWidgets('switching the metric clears a goal typed in the old unit',
      (tester) async {
    final social = _FakeSocial();
    await _open(tester, social);

    await tester.enterText(_title, 'Mixed');
    await tester.enterText(_goal, '100');
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Time'));

    // A 100 that meant kilometres must not become 100 hours.
    expect(tester.widget<TextField>(_goal).controller!.text, '');
    expect(find.text('h'), findsOneWidget);

    await _tap(tester, _submit);
    expect(social.calls.single.metric, 'duration');
    expect(social.calls.single.goalValue, isNull);
  });

  testWidgets('an empty title flags the field and sends nothing',
      (tester) async {
    final social = _FakeSocial();
    await _open(tester, social);

    await _tap(tester, _submit);

    expect(find.text('Give the challenge a title.'), findsOneWidget);
    expect(social.calls, isEmpty);
    expect(resolved, isNull);
  });

  testWidgets('a non-positive goal flags the field and sends nothing',
      (tester) async {
    final social = _FakeSocial();
    await _open(tester, social);

    await tester.enterText(_title, 'Zero goal');
    await tester.enterText(_goal, '0');
    await _tap(tester, _submit);

    expect(find.text('Goal: enter a positive number'), findsOneWidget);
    expect(social.calls, isEmpty);
  });

  testWidgets('the goal reads back as the converted figure entrants will see',
      (tester) async {
    // The readback is what makes a mistyped 100 visible before it becomes a
    // 100 metre goal: it renders the STORED number through the leaderboard's
    // own formatter, not the number that was typed.
    await _open(tester, _FakeSocial());

    await tester.enterText(_goal, '100');
    await _settle(tester);
    expect(find.text('Entrants see 100.00 km'), findsOneWidget);

    await _tap(tester, find.widgetWithText(ChoiceChip, 'Time'));
    await tester.enterText(_goal, '5');
    await _settle(tester);
    expect(find.text('Entrants see 5h 0m'), findsOneWidget);

    // The two counting metrics store what was typed, so a readback would only
    // repeat it back.
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Activities'));
    await tester.enterText(_goal, '12');
    await _settle(tester);
    expect(find.textContaining('Entrants see'), findsNothing);
  });

  testWidgets('an active-days goal the window cannot hold is refused inline',
      (tester) async {
    // `challenges_goal_ck` refuses it with a 23514 naming neither the goal
    // nor the window; the ceiling is stated before the goal is even typed.
    final social = _FakeSocial();
    await _open(tester, social);

    await tester.enterText(_title, 'Impossible streak');
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Active days'));
    expect(
      find.textContaining('active days fit in this window'),
      findsOneWidget,
    );

    await tester.enterText(_goal, '400');
    await _tap(tester, _submit);

    // Now the same sentence is the field's error as well as its hint.
    expect(
      find.textContaining('active days fit in this window'),
      findsNWidgets(2),
    );
    expect(social.calls, isEmpty);
  });

  testWidgets('an active-days goal inside the window is sent through',
      (tester) async {
    final social = _FakeSocial();
    await _open(tester, social);

    await tester.enterText(_title, 'Streak week');
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Active days'));
    await tester.enterText(_goal, '7');
    await _tap(tester, _submit);

    expect(social.calls.single.metric, 'streak_days');
    expect(social.calls.single.goalValue, 7);
  });

  testWidgets('a start pushed past the end is refused inline, not by a 23514',
      (tester) async {
    // `challenges_window_ck` raises a check_violation naming neither bound, so
    // the author would be told only that something went wrong. Push the start
    // a year out — past the default 30-day end — through the real picker.
    final social = _FakeSocial();
    await _open(tester, social);
    await tester.enterText(_title, 'Backwards');

    await _tap(
        tester,
        find.ancestor(
            of: find.text('Starts'), matching: find.byType(InkWell)));
    // Calendar header toggle -> year grid -> next year -> the 15th -> OK.
    await tester.tap(find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.byIcon(Icons.arrow_drop_down),
    ));
    await _settle(tester);
    await tester.tap(find.text('${DateTime.now().year + 1}'));
    await _settle(tester);
    await tester.tap(find.text('15').first);
    await _settle(tester);
    await tester.tap(find.text('OK'));
    await _settle(tester);
    // Accept the time the picker opened on.
    await tester.tap(find.text('OK'));
    await _settle(tester);

    await _tap(tester, _submit);

    expect(find.text('The end must be after the start.'), findsOneWidget);
    expect(social.calls, isEmpty);
  });

  testWidgets('a throttled create names the bucket and the wait',
      (tester) async {
    // decisions § 747: the generic branch would collapse this into "something
    // went wrong", which is the swallow that ADR fixed on web — on the one
    // class of failure whose whole remedy is knowing how long to wait.
    final social = _FakeSocial(
      throwOnCreate: const PostgrestException(
        message: 'rate limit exceeded for create_challenge, retry in 900s',
        code: 'P0001',
      ),
    );
    await _open(tester, social);

    await tester.enterText(_title, 'Too many');
    await _tap(tester, _submit);

    expect(
      find.text("You're creating challenges too quickly — please wait "
          "15 minutes and try again."),
      findsOneWidget,
    );
    expect(find.text('Something went wrong. Please try again.'), findsNothing);
    expect(resolved, isNull);
  });

  testWidgets('an unrelated failure gets the friendly generic message',
      (tester) async {
    final social = _FakeSocial(throwOnCreate: Exception('boom'));
    await _open(tester, social);

    await tester.enterText(_title, 'Broken');
    await _tap(tester, _submit);

    expect(
        find.text('Something went wrong. Please try again.'), findsOneWidget);
    expect(find.textContaining('boom'), findsNothing);
  });

  testWidgets('a second tap while the first create is in flight sends nothing',
      (tester) async {
    final hold = Completer<void>();
    final social = _FakeSocial(hold: hold);
    await _open(tester, social);

    await tester.enterText(_title, 'Once');
    await _tap(tester, _submit);

    // While the create is in flight the label is replaced by a spinner and
    // the button reports no callback at all, so a second tap cannot land.
    final busy = find.byType(FilledButton);
    expect(
      find.descendant(of: busy, matching: find.byType(CircularProgressIndicator)),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(busy).onPressed, isNull);
    await tester.tap(busy, warnIfMissed: false);
    await _settle(tester);
    expect(social.calls, hasLength(1));

    hold.complete();
    await _settle(tester);
    expect(resolved, 'new-challenge-id');
  });

  group('club anchor', () {
    testWidgets('only clubs the author administers are offered',
        (tester) async {
      final social = _FakeSocial(clubs: [
        _club('c1', 'Owned'),
        _club('c2', 'Joined', role: 'member'),
      ]);
      await _open(tester, social);

      expect(find.text('Club'), findsOneWidget);
      await _tap(tester, find.text('Open (anyone)'));
      expect(find.text('Owned'), findsWidgets);
      expect(find.text('Joined'), findsNothing);
    });

    testWidgets('the picker is absent when the author administers none',
        (tester) async {
      await _open(tester,
          _FakeSocial(clubs: [_club('c2', 'Joined', role: 'member')]));
      expect(find.text('Club'), findsNothing);
    });

    testWidgets('a failed club read is said in the picker\'s place, and Retry '
        'brings the picker', (tester) async {
      final social = _ThrowingClubs(clubs: [_club('c1', 'Owned')]);
      await _open(tester, social);
      final error = find.text("Couldn't load your clubs. A challenge created "
          'now is open to anyone.');
      expect(error, findsOneWidget);

      social.fails = false;
      await _tap(tester, find.text('Retry'));
      expect(error, findsNothing);
      expect(find.text('Club'), findsOneWidget);
    });

    testWidgets('a failed club read leaves the form usable', (tester) async {
      final social = _ThrowingClubs();
      await _open(tester, social);

      expect(find.text('Club'), findsNothing);
      await tester.enterText(_title, 'Still works');
      await tester.tap(_submit);
      await _settle(tester);
      expect(social.calls, hasLength(1));
    });

    testWidgets('Create waits for the club list (decisions § 3494)',
        (tester) async {
      final social = _GatedClubs(clubs: [_club('c1', 'Owned')]);
      await _open(tester, social);
      await tester.enterText(_title, 'Club month');
      await _settle(tester);
      expect(find.text('Loading…'), findsOneWidget);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNull);
      await _tap(tester, _submit);
      expect(social.calls, isEmpty);

      social.gate!.complete();
      await _settle(tester);
      expect(find.text('Loading…'), findsNothing);
      expect(find.text('Open (anyone)'), findsOneWidget);
      await _tap(tester, _submit);
      expect(social.calls, hasLength(1));
    });

    testWidgets('a challenge between clubs does not wait for them',
        (tester) async {
      final social = _GatedClubs();
      await _open(tester, social);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Club vs club'));
      expect(find.text('Loading…'), findsNothing);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNotNull);
      social.gate!.complete();
      await _settle(tester);
    });

    testWidgets('a club list that never answers becomes the error, and Create '
        'waits again while Retry is out', (tester) async {
      final social = _GatedClubs(clubs: [_club('c1', 'Owned')]);
      await _open(tester, social);
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(find.byKey(const Key('challenge-clubs-error')), findsOneWidget);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNotNull);

      final gate = social.gate = Completer<void>();
      await _tap(tester, find.text('Retry'));
      expect(tester.widget<FilledButton>(_submit).onPressed, isNull);
      gate.complete();
      await _settle(tester);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNotNull);
      expect(find.text('Open (anyone)'), findsOneWidget);
    });

    testWidgets('club_vs_club drops the anchor, matching the scope CHECK',
        (tester) async {
      final social = _FakeSocial(clubs: [_club('c1', 'Owned')]);
      await _open(tester, social);

      await _tap(tester, find.text('Open (anyone)'));
      await _tap(tester, find.text('Owned').last);

      await _tap(tester, find.widgetWithText(ChoiceChip, 'Club vs club'));
      expect(find.text('Club'), findsNothing);

      await tester.enterText(_title, 'Derby');
      await tester.tap(_submit);
      await _settle(tester);

      expect(social.calls.single.scope, 'club_vs_club');
      expect(social.calls.single.clubId, isNull);
    });
  });

  group('park collection picker', () {
    tearDown(() {
      _collectionsFail = false;
      _collectionsGate = null;
    });
    const collections = [
      ParkCollection(id: 'col-1', title: 'National parks', slug: 'national-parks'),
    ];
    final picker = find.byKey(const Key('challenge-collection'));

    Future<void> pickCollection(WidgetTester tester) async {
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      await _tap(tester, picker);
      await _tap(tester, find.text('National parks').last);
    }

    testWidgets('is absent on a distance challenge and shown for parks',
        (tester) async {
      await _open(tester, _FakeSocial(), collections: collections);

      expect(picker, findsNothing);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      expect(picker, findsOneWidget);
    });

    testWidgets('is absent when no collection is active', (tester) async {
      await _open(tester, _FakeSocial());
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      expect(picker, findsNothing);
    });

    testWidgets('collections that could not be read are said on a park '
        'challenge, and Retry brings the picker (decisions § 3466)',
        (tester) async {
      _collectionsFail = true;
      final social = _FakeSocial();
      await _open(tester, social, collections: collections);
      final error = find.byKey(const Key('challenge-collections-error'));
      expect(error, findsNothing, reason: 'a distance challenge has no use '
          'for them');

      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      expect(error, findsOneWidget);
      expect(picker, findsNothing);
      expect(
          find.text("Couldn't load the park collections. A challenge created "
              'now counts any park.'),
          findsOneWidget);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNotNull);

      _collectionsFail = false;
      await _tap(tester,
          find.descendant(of: error, matching: find.text('Retry')));
      expect(error, findsNothing);
      expect(picker, findsOneWidget);
    });

    testWidgets('collections that never answer become the same error',
        (tester) async {
      _collectionsGate = Completer<void>();
      await _open(tester, _FakeSocial(), collections: collections);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      await tester.pump(const Duration(seconds: 15));
      await tester.pump();
      expect(find.byKey(const Key('challenge-collections-error')),
          findsOneWidget);
    });

    testWidgets('Create waits for the collections on a park challenge alone '
        '(decisions § 3483)', (tester) async {
      final gate = _collectionsGate = Completer<void>();
      final social = _FakeSocial();
      await _open(tester, social, collections: collections);
      await tester.enterText(_title, 'Every park');
      await _settle(tester);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNotNull,
          reason: 'a distance challenge has no use for them');

      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      expect(find.text('Loading collections…'), findsOneWidget);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNull);
      await _tap(tester, _submit);
      expect(social.calls, isEmpty);

      gate.complete();
      await _settle(tester);
      expect(find.text('Loading collections…'), findsNothing);
      expect(picker, findsOneWidget);
      await _tap(tester, _submit);
      expect(social.calls, hasLength(1));
    });

    testWidgets('Create waits again while Retry is out', (tester) async {
      _collectionsFail = true;
      final social = _FakeSocial();
      await _open(tester, social, collections: collections);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Parks'));
      _collectionsFail = false;
      final gate = _collectionsGate = Completer<void>();
      await _tap(tester, find.text('Retry'));
      expect(tester.widget<FilledButton>(_submit).onPressed, isNull);
      gate.complete();
      await _settle(tester);
      expect(tester.widget<FilledButton>(_submit).onPressed, isNotNull);
    });

    testWidgets('a failure after the form closed lands nowhere',
        (tester) async {
      _collectionsFail = true;
      final gate = _collectionsGate = Completer<void>();
      await _open(tester, _FakeSocial(), collections: collections);
      await tester.pumpWidget(const SizedBox());
      gate.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('the chosen collection reaches the create call',
        (tester) async {
      final social = _FakeSocial();
      await _open(tester, social, collections: collections);
      await pickCollection(tester);
      await tester.enterText(_title, 'Every park');
      await _tap(tester, _submit);

      expect(social.calls, hasLength(1));
      expect(social.calls.single.metric, 'parks');
      expect(social.calls.single.parkCollectionId, 'col-1');
    });

    testWidgets('a collection retired while the form was open is refused at '
        'the picker, and stays the choice until another is made '
        '(decisions § 3528)', (tester) async {
      const refusal = 'This park collection is no longer offered. Pick another '
          'one, or Any park.';
      const utah = ParkCollection(id: 'col-2', title: 'Utah', slug: 'utah');
      final social = _FakeSocial(
        throwOnCreate: const PostgrestException(
            message: 'park_collection_retired', code: 'P0001'),
      );
      await _open(tester, social, collections: [...collections, utah]);
      await pickCollection(tester);
      await tester.enterText(_title, 'Every park');
      _collections = const [utah];
      await _tap(tester, _submit);

      expect(tester.takeException(), isNull);
      expect(find.text(refusal), findsOneWidget);
      expect(find.text('Every park'), findsOneWidget);
      expect(find.descendant(of: picker, matching: find.text('National parks')),
          findsOneWidget,
          reason: 'never moved to any park by itself');

      await _tap(tester, _submit);
      expect(social.calls.map((c) => c.parkCollectionId), ['col-1', 'col-1']);

      await _tap(tester, picker);
      await _tap(tester, find.text('Utah').last);
      expect(tester.takeException(), isNull);
      expect(find.text(refusal), findsNothing);
      await _tap(tester, _submit);
      expect(social.calls.last.parkCollectionId, 'col-2');
      expect(social.calls.last.title, 'Every park');
    });

    testWidgets('the refusal stays at the picker when no collection is left, '
        'or the list cannot be read again', (tester) async {
      for (final fails in [false, true]) {
        _collectionsFail = false;
        await _open(
          tester,
          _FakeSocial(
            throwOnCreate: const PostgrestException(
                message: 'park_collection_retired', code: 'P0001'),
          ),
          collections: collections,
        );
        await pickCollection(tester);
        await tester.enterText(_title, 'Every park');
        _collections = const [];
        _collectionsFail = fails;
        await _tap(tester, _submit);
        expect(tester.takeException(), isNull);
        expect(find.textContaining('no longer offered'), findsOneWidget);
        expect(picker, findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('leaving the park metrics drops the collection',
        (tester) async {
      final social = _FakeSocial();
      await _open(tester, social, collections: collections);
      await pickCollection(tester);
      await _tap(tester, find.widgetWithText(ChoiceChip, 'Distance'));
      await tester.enterText(_title, 'Far');
      await _tap(tester, _submit);

      expect(social.calls.single.metric, 'distance');
      expect(social.calls.single.parkCollectionId, isNull);
    });
  });
}
