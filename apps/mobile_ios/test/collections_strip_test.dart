// ignore_for_file: avoid_relative_lib_imports
import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/collection_checklist_screen.dart';
import '../lib/screens/collections_screen.dart';
import '../lib/widgets/collections_strip.dart';
import '../lib/widgets/park_part_of.dart';

const _national = ParkCollection(id: 'c1', slug: 'national-parks', title: 'National parks');

ParkListing _listing(String id, String name) => ParkListing(
      park: ParkRow(
        id: id,
        slug: id,
        name: name,
        agency: 'nps',
        regionCode: 'US-VA',
        countryCode: 'US',
        timezone: 'America/New_York',
        isActive: true,
        createdAt: DateTime.utc(2026),
        kind: 'park',
      ),
      season: 2026,
      month: 6,
    );

ParkCollectionUnitRow _unit(String key, String parkId) => ParkCollectionUnitRow(
      collectionId: 'c1',
      collectionSlug: 'national-parks',
      unitKey: key,
      parkId: parkId,
      hasOpenCourse: true,
    );

const _ticks = [
  ParkCollectionTickRow(
      collectionId: 'c1', unitKey: 'park:shen', doneAt: '2026-01-01T00:00:00Z', parkId: 'shen'),
];

class _FakeApi extends ApiClient {
  final bool fail;
  final bool empty;
  _FakeApi({this.fail = false, this.empty = false});

  @override
  String? get userId => 'u1';

  @override
  Future<List<ParkCollection>> fetchParkCollections() async {
    if (fail) throw StateError('down');
    return empty ? const [] : const [_national];
  }

  @override
  Future<List<ParkCollectionUnitRow>> fetchParkCollectionUnits() async =>
      [_unit('park:shen', 'shen'), _unit('park:acad', 'acad')];

  @override
  Future<List<ParkCollectionTickRow>> fetchParkCollectionTicks() async =>
      _ticks;

  @override
  Future<List<ParkListing>> fetchParks() async =>
      [_listing('shen', 'Shenandoah'), _listing('acad', 'Acadia')];
}

Widget _app(Widget child) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  group('CollectionsStrip', () {
    testWidgets('shows each collection with progress and an All collections chip',
        (tester) async {
      await tester.pumpWidget(_app(CollectionsStrip(api: _FakeApi(), ticks: _ticks)));
      await tester.pumpAndSettle();
      expect(find.text('National parks · 1 of 2'), findsOneWidget);
      await tester.tap(find.byKey(const Key('collections-strip-all')));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionsScreen), findsOneWidget);
    });

    testWidgets('until the ticks are known each chip shows its title alone',
        (tester) async {
      await tester.pumpWidget(
          _app(CollectionsStrip(api: _FakeApi(), ticks: null)));
      await tester.pumpAndSettle();
      expect(find.text('National parks'), findsOneWidget);
      expect(find.textContaining(' of '), findsNothing);
      await tester.pumpWidget(
          _app(CollectionsStrip(api: _FakeApi(), ticks: _ticks)));
      await tester.pumpAndSettle();
      expect(find.text('National parks · 1 of 2'), findsOneWidget);
    });

    testWidgets('a chip opens its checklist', (tester) async {
      await tester.pumpWidget(_app(CollectionsStrip(api: _FakeApi(), ticks: _ticks)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('collections-strip-national-parks')));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionChecklistScreen), findsOneWidget);
    });

    testWidgets('renders nothing with no collection or after a failed read',
        (tester) async {
      await tester.pumpWidget(_app(CollectionsStrip(api: _FakeApi(empty: true), ticks: _ticks)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-strip')), findsNothing);
      await tester.pumpWidget(_app(CollectionsStrip(api: _FakeApi(fail: true), ticks: _ticks)));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('collections-strip')), findsNothing);
    });
  });

  group('ParkPartOf', () {
    testWidgets('names the collections a park is in, with progress, and opens one',
        (tester) async {
      await tester.pumpWidget(_app(ParkPartOf(api: _FakeApi(), parkId: 'shen')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('park-part-of')), findsOneWidget);
      expect(find.text('National parks, 1 of 2'), findsOneWidget);
      await tester.tap(find.byKey(const Key('park-part-of-national-parks')));
      await tester.pumpAndSettle();
      expect(find.byType(CollectionChecklistScreen), findsOneWidget);
    });

    testWidgets('renders nothing for a park in no collection or after a failed read',
        (tester) async {
      await tester.pumpWidget(_app(ParkPartOf(api: _FakeApi(), parkId: 'elsewhere')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('park-part-of')), findsNothing);
      await tester.pumpWidget(_app(ParkPartOf(api: _FakeApi(fail: true), parkId: 'shen')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('park-part-of')), findsNothing);
    });
  });
}
