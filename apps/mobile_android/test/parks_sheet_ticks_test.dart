import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/parks_screen.dart' show parksViewSheetSlivers;
import '../lib/widgets/park_course_map.dart' show ParkMapPin;

// Decisions § 2939: a park the reader has a collection tick in ends its row in
// the Parks sheet with a check read as Done, never colour alone; with no
// ticks (signed out, or a failed read) the rows are as they were.

ParkMapPin _pin(String id, String name) => ParkMapPin(
      id: id,
      name: name,
      regionCode: 'US-VA',
      courseCount: 2,
      point: (lat: 37, lng: -77),
    );

Future<void> _pump(WidgetTester tester, Set<String> ticked) =>
    tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => CustomScrollView(
            slivers: parksViewSheetSlivers(
              context,
              inView: [_pin('p1', 'Pocahontas'), _pin('p2', 'Douthat')],
              spot: null,
              ticked: ticked,
              onFit: (_) {},
              onOpenPark: (_) {},
              onClearSpot: () {},
            ),
          ),
        ),
      ),
    ));

void main() {
  testWidgets('a ticked park ends its row with a check read as Done',
      (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, {'p1'});
    expect(find.byKey(const ValueKey('parks-sheet-park-done-p1')), findsOneWidget);
    expect(find.byKey(const ValueKey('parks-sheet-park-done-p2')), findsNothing);
    final row = tester.getSemantics(
        find.byKey(const ValueKey('parks-sheet-park-p1')));
    expect(row.label, contains('Pocahontas'));
    expect(row.label, contains('Done'));
    final other = tester.getSemantics(
        find.byKey(const ValueKey('parks-sheet-park-p2')));
    expect(other.label, isNot(contains('Done')));
    semantics.dispose();
  });

  testWidgets('with no ticks no row carries a check', (tester) async {
    await _pump(tester, const {});
    expect(find.byKey(const ValueKey('parks-sheet-park-p1')), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);
  });
}
