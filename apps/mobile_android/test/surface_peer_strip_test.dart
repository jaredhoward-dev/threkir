import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, EdgeFadeScroll, EdgeFadeScrollState, ViewSwitch;

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/surface_peer_strip.dart';

/// A peer past the edge has to say it is there: as a bare sideways scroller
/// the run surface's last peer, Races, sat past the right edge with nothing
/// saying so (decisions § 1954). The strip is a `ViewSwitch`, which spans the
/// row while every label fits and otherwise scrolls with an edge fade.
void main() {
  for (final locale in const [Locale('en'), Locale('fr'), Locale('es')]) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('every peer is on screen or behind a fade at 360 dp '
          '($locale, ${scale}x)',
          (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.light,
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Builder(builder: (context) {
            final l10n = AppLocalizations.of(context);
            return Scaffold(
              body: SurfacePeerStrip(label: l10n.gymSurfaceLabel, peers: [
                SurfacePeer(label: l10n.gymTabLog),
                SurfacePeer(label: l10n.gymPeerRoutines, onTap: () {}),
                SurfacePeer(label: l10n.gymPeerSessions, onTap: () {}),
                SurfacePeer(label: l10n.gymTabRecords, onTap: () {}),
              ]),
            );
          }),
        ));
        await tester.pumpAndSettle();
        expect(find.byType(ChoiceChip), findsNothing,
            reason: 'a chip filters; it never opens a page');
        final peers = [
          for (var i = 0; i < 4; i++)
            find.byKey(ValueKey('view-switch-segment-$i')),
        ];
        for (final p in peers) {
          expect(p, findsOneWidget);
        }
        if (tester.getRect(peers.last).right > 360) {
          final fade =
              tester.state<EdgeFadeScrollState>(find.byType(EdgeFadeScroll));
          expect(fade.fadesEnd, isTrue,
              reason: 'the last peer is past the edge, and the strip says so');
        }
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('tapping a peer runs its action; the current peer has none',
      (tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SurfacePeerStrip(label: 'Run surfaces', peers: [
          const SurfacePeer(label: 'Runs'),
          SurfacePeer(label: 'Races', onTap: () => opened++),
        ]),
      ),
    ));
    await tester.tap(find.text('Runs'));
    await tester.tap(find.text('Races'));
    expect(opened, 1);
    expect(
      tester.widget<ViewSwitch<int>>(find.byType(ViewSwitch<int>)).selected,
      0,
    );
  });
}
