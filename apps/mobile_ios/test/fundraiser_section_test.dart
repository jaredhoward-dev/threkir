import 'dart:async';
import 'dart:io' show SocketException;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/social_service.dart';
import '../lib/widgets/fundraiser_section.dart';
import 'worst_case_layout.dart';

class _FakeSocial extends SocialService {
  final FundraiserView fundraiser;
  final FundraiserTotalsView totals;
  final List<DonationFeedEntry> feed;
  Object? loadError;
  bool totalsFail = false;
  bool feedFails = false;

  _FakeSocial({
    required this.fundraiser,
    required this.totals,
    required this.feed,
  });

  @override
  bool get isReady => true;

  @override
  Future<FundraiserView?> fetchFundraiserForRun(String runId) async =>
      loadError != null ? throw loadError! : fundraiser;

  @override
  Future<FundraiserView?> fetchFundraiserForEvent(String eventId) async =>
      loadError != null ? throw loadError! : fundraiser;

  @override
  Future<FundraiserTotalsView?> fetchFundraiserTotals(String id) async =>
      totalsFail ? throw Exception('refused') : totals;

  @override
  Future<List<DonationFeedEntry>> fetchFundraiserFeed(
    String id, {
    int limit = 50,
  }) async =>
      feedFails ? throw Exception('refused') : feed;
}

FundraiserView _fundraiser(
        {String title = 'Charity run', String currency = 'usd'}) =>
    FundraiserView(
      id: 'f1',
      title: title,
      charityName: 'Charity',
      charityUrl: null,
      story: null,
      goalCents: 100000,
      currency: currency,
      status: 'active',
    );

DonationFeedEntry _entry({String? displayName, String? message}) =>
    DonationFeedEntry(
      displayName: displayName,
      message: message,
      amountCents: 2500,
      currency: 'usd',
      isAnonymous: false,
      paidAt: DateTime(2026, 6, 1),
    );

Future<void> _pump(
  WidgetTester tester, {
  required _FakeSocial social,
  double width = 320,
  bool event = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: SingleChildScrollView(
              child: FundraiserSection(
                social: social,
                runId: event ? null : 'r1',
                eventId: event ? 'e1' : null,
              ),
            ),
          ),
        ),
      ),
    ),
  );
  // Let the initState fetch chain (fundraiser → totals → feed) resolve.
  await tester.pump();
  await tester.pump();
}

void main() {
  worstCaseTestWidgets('Fundraiser section', (tester, locale) async {
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Scaffold(
        body: SingleChildScrollView(
          child: FundraiserSection(
            social: _FakeSocial(
              fundraiser:
                  _fundraiser(title: 'Running the city marathon for the shelter'),
              totals: const FundraiserTotalsView(
                raisedCents: 1234567,
                donorCount: 321,
                goalCents: 2500000,
                currency: 'usd',
              ),
              feed: [_entry(displayName: 'Alexandra', message: 'Go go go')],
            ),
            runId: 'r1',
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump();
  });

  group('FundraiserSection', () {
    testWidgets('renders the thermometer + donation feed', (tester) async {
      final social = _FakeSocial(
        fundraiser: _fundraiser(),
        totals: const FundraiserTotalsView(
          raisedCents: 50000,
          donorCount: 3,
          goalCents: 100000,
          currency: 'usd',
        ),
        feed: [_entry(displayName: 'Alice', message: 'Go go go')],
      );
      await _pump(tester, social: social);
      expect(find.text('Charity run'), findsOneWidget);
      expect(find.text('3 supporters'), findsOneWidget);
      expect(find.text('Alice'), findsOneWidget);
      expect(find.text('Go go go'), findsOneWidget);
    });

    testWidgets('a long donor name survives a narrow width without '
        'overflowing', (tester) async {
      const longName =
          'Bartholomew Archibald Montgomery Fitzgerald-Featherstonehaugh '
          'the Third of Ashby-de-la-Zouch';
      final social = _FakeSocial(
        fundraiser: _fundraiser(),
        totals: const FundraiserTotalsView(
          raisedCents: 120000,
          donorCount: 12,
          goalCents: 100000,
          currency: 'usd',
        ),
        feed: [_entry(displayName: longName, message: 'Well done')],
      );
      await _pump(tester, social: social);
      // The donor name shares its row with the amount; it must ellipsize
      // instead of throwing a RenderFlex overflow (the harness fails the
      // test on one). The over-goal badge row must survive too.
      expect(find.text(longName), findsOneWidget);
      expect(find.text('Over goal!'), findsOneWidget);
    });

    testWidgets('a yen goal keeps every digit and names its currency',
        (tester) async {
      final social = _FakeSocial(
        fundraiser: _fundraiser(currency: 'jpy'),
        totals: const FundraiserTotalsView(
          raisedCents: 50000,
          donorCount: 3,
          goalCents: 100000,
          currency: 'jpy',
        ),
        feed: const [],
      );
      await _pump(tester, social: social);
      expect(find.textContaining('50000 JPY'), findsWidgets);
      expect(find.textContaining('500.00'), findsNothing);
    });
  });

  group('a read that failed (decisions § 3452)', () {
    _FakeSocial social() => _FakeSocial(
          fundraiser: _fundraiser(),
          totals: const FundraiserTotalsView(
            raisedCents: 50000,
            donorCount: 3,
            goalCents: 100000,
            currency: 'usd',
          ),
          feed: [_entry(displayName: 'Alice', message: 'Go go go')],
        );
    final error = find.byKey(const Key('fundraiser-error'));

    testWidgets('an event says so, and Retry brings the fundraiser',
        (tester) async {
      final s = social()..loadError = const SocketException('offline');
      await _pump(tester, social: s, event: true);
      expect(error, findsOneWidget);

      s.loadError = null;
      await tester.tap(find.text('Retry'));
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      expect(error, findsNothing);
      expect(find.text('Charity run'), findsOneWidget);
    });

    testWidgets('a run says so when the server failed, and stays quiet with no '
        'connection', (tester) async {
      await _pump(tester, social: social()..loadError = Exception('refused'));
      expect(error, findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester,
          social: social()..loadError = const SocketException('offline'));
      expect(error, findsNothing);
    });

    testWidgets('a run whose server never answers stays quiet, an event does '
        'not', (tester) async {
      final late = TimeoutException('no answer', const Duration(seconds: 15));
      await _pump(tester, social: social()..loadError = late);
      expect(error, findsNothing);
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, social: social()..loadError = late, event: true);
      expect(error, findsOneWidget);
    });

    testWidgets('an unread total is never nothing raised, nor an unread list '
        'nobody', (tester) async {
      final s = social()
        ..totalsFail = true
        ..feedFails = true;
      await _pump(tester, social: s);
      await tester.pump();
      expect(find.text('Charity run'), findsOneWidget);
      expect(find.textContaining(r'$0'), findsNothing);
      expect(find.text('0 supporters'), findsNothing);
      expect(find.byKey(const Key('fundraiser-totals-error')), findsOneWidget);
      expect(find.byKey(const Key('fundraiser-feed-error')), findsOneWidget);
      expect(find.text('Donate on web'), findsOneWidget);
    });
  });
}
