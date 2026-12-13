// The Explore search sheet's states go through the shared state widgets
// (issue #1374 finding 5, decisions § 2686): a first search draws skeleton
// rows, no match is the one-row EmptyState, and a failed search is the
// one-row error with a Retry that runs the same query again.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/geocoding.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/explore_map_chrome.dart';

Future<void> _open(
  WidgetTester tester,
  Future<List<ExploreSearchHit>> Function(String query) search,
) async {
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Builder(
      builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => showExploreSearch(
            context,
            hint: 'Search routes',
            search: search,
            emptyText: 'No routes match',
            failedText: 'Search failed',
          ),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.enterText(
      find.byKey(const ValueKey('explore-search-field')), 'creek');
  // The sheet searches a short pause after the last keystroke.
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('a first search shows skeleton rows, then the inline empty',
      (tester) async {
    final answer = Completer<List<ExploreSearchHit>>();
    await _open(tester, (_) => answer.future);
    await tester.pump();

    expect(find.byType(LoadingState), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    answer.complete(const []);
    await tester.pump();

    expect(find.byType(LoadingState), findsNothing);
    final empty = find.byKey(const ValueKey('explore-search-empty'));
    expect(tester.widget(empty), isA<EmptyState>());
    expect(
        find.descendant(of: empty, matching: find.text('No routes match')),
        findsOneWidget);
  });

  testWidgets('a failed search offers Retry, which runs the query again',
      (tester) async {
    final queries = <String>[];
    var fail = true;
    await _open(tester, (q) async {
      queries.add(q);
      if (fail) throw StateError('offline');
      return [(id: 'r1', name: 'Creek loop', meta: '')];
    });
    await tester.pump();

    final failed = find.byKey(const ValueKey('explore-search-failed'));
    expect(failed, findsOneWidget);
    expect(find.descendant(of: failed, matching: find.text('Search failed')),
        findsOneWidget);

    fail = false;
    await tester.tap(find.descendant(of: failed, matching: find.text('Retry')));
    await tester.pump();
    await tester.pump();

    expect(queries, ['creek', 'creek']);
    expect(failed, findsNothing);
    expect(find.text('Creek loop'), findsOneWidget);
  });

  testWidgets('a place lookup that throws leaves the named hits, and a '
      'picked place closes the sheet with it', (tester) async {
    var fail = true;
    final picked = <PlaceResult>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showExploreSearch(
              context,
              hint: 'Search',
              search: (_) async => [(id: 'r1', name: 'Creek loop', meta: '')],
              places: (_) async {
                if (fail) throw StateError('offline');
                return const PlaceSearchOutcome.ok(
                    [PlaceResult(name: 'Creekside', lat: 1, lng: 2)]);
              },
              onPlace: picked.add,
              emptyText: 'No routes match',
              failedText: 'Search failed',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('explore-search-field')), 'creek');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(find.byKey(const ValueKey('explore-search-hit-r1')), findsOneWidget);
    expect(find.byKey(const ValueKey('explore-search-failed')), findsNothing);
    expect(find.byKey(const Key('place-search-unavailable')), findsOneWidget);

    fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byKey(const Key('place-search-unavailable')), findsNothing);
    expect(find.byKey(const ValueKey('explore-search-hit-r1')), findsOneWidget);
    await tester.tap(find.text('Creekside'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('explore-search-field')), findsNothing);
    expect(picked.single.name, 'Creekside');
  });

  testWidgets('a sheet opening on a kept search lists its named hits and asks '
      'the geocoder nothing until the reader types', (tester) async {
    final searched = <String>[];
    final geocoded = <String>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showExploreSearch(
              context,
              hint: 'Search',
              initialQuery: 'creek',
              onQuery: (_) {},
              search: (q) async {
                searched.add(q);
                return [(id: 'r1', name: 'Creek loop', meta: '')];
              },
              places: (q) async {
                geocoded.add(q);
                return const PlaceSearchOutcome.ok(
                    [PlaceResult(name: 'Creekside', lat: 1, lng: 2)]);
              },
              emptyText: 'No routes match',
              failedText: 'Search failed',
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(searched, ['creek']);
    expect(find.byKey(const ValueKey('explore-search-hit-r1')), findsOneWidget);
    expect(geocoded, isEmpty);
    expect(find.text('Creekside'), findsNothing);

    await tester.enterText(
        find.byKey(const ValueKey('explore-search-field')), 'creeks');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();

    expect(searched, ['creek', 'creeks']);
    expect(geocoded, ['creeks']);
    expect(find.text('Creekside'), findsOneWidget);
  });
}
