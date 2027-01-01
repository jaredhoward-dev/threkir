import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/manual_duration_input.dart';
import '../lib/race_service.dart';
import '../lib/screens/event_detail_screen.dart';
import '../lib/screens/races_screen.dart';
import '../lib/screens/route_builder_screen.dart';
import '../lib/social_service.dart';
import '../lib/widgets/activity_waiver_dialog.dart';
import '../lib/widgets/option_dialog.dart';
import 'worst_case_layout.dart';

class _ConfiguredRaceService extends RaceService {
  @override
  Future<bool> isProviderConfigured(String provider) async => true;
}

const _race = RaceListingView(
  id: 'r1',
  provider: 'runsignup',
  providerRaceId: '123',
  name: 'Blue Ridge Mountain Marathon and Half Marathon',
  raceDate: '2020-05-10',
  distanceM: 21097,
  locationLabel: null,
  entryUrl: null,
  resultsUrl: null,
  isVerified: true,
  distanceMAway: null,
);

/// Fails unless the dialog's own buttons are on screen and [last], the end of
/// its form, can be scrolled into the one scroll view above them.
Future<void> _expectFormReachable(WidgetTester tester, Finder last) async {
  expectNoOverflow(tester, 'the dialog');
  final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
  final screen = Offset.zero & kWorstCasePhone;
  for (final action in dialog.actions!) {
    final rect = tester.getRect(find.byWidget(action));
    expect(screen.contains(rect.topLeft) && screen.contains(rect.bottomRight),
        isTrue,
        reason: 'a button is off the screen at $rect');
  }
  final views = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(SingleChildScrollView));
  expect(views, findsOneWidget, reason: 'one scroll area, not two');
  expect(tester.getSize(views).height, greaterThan(40),
      reason: 'the buttons leave the form no room');
  await tester.ensureVisible(last);
  await tester.pump();
  final view = tester.getRect(views);
  final end = tester.getRect(last);
  expect(end.top, greaterThanOrEqualTo(view.top - 0.5));
  expect(end.bottom, lessThanOrEqualTo(view.bottom + 0.5),
      reason: 'the end of the form cannot be scrolled into view');
  expectNoOverflow(tester, 'the dialog, scrolled to its end');
}

/// Questions that delete nothing, at the size that used to hide their text
/// (decisions § 3371). `delete_dialog_guard_test.dart` holds every other
/// dialog to the same shape.
void main() {
  for (final (name, ask, body) in <(
    String,
    Future<bool> Function(BuildContext),
    String Function(AppLocalizations),
  )>[
    (
      'the slow-duration question',
      confirmImplausiblySlowDuration,
      (l) => l.manualDurationSlowBody,
    ),
    ('the club waiver', confirmActivityWaiver, (l) => l.clubWaiverBody),
  ]) {
    worstCaseTestWidgets(name, (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => ask(context),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await expectDialogReadable(tester, body(l10nFor(locale)));
    });
  }

  // The forms that kept a scroll view inside `content:` until their files
  // were free (decisions § 3371).
  for (final (name, open, last) in <(
    String,
    Future<Object?> Function(BuildContext),
    Finder Function(AppLocalizations),
  )>[
    (
      'the submit a race form',
      (context) => showRaceListingForm(context, _ConfiguredRaceService()),
      (l) => find.widgetWithText(TextField, l.racesFieldResultsUrl),
    ),
    (
      'the race result import form',
      (context) => showRaceImportSheet(context,
          service: _ConfiguredRaceService(), race: _race),
      (l) => find.widgetWithText(TextField, l.racesOverallPlace),
    ),
    (
      'the result edit form',
      (context) => showDialog<ResultEdit>(
            context: context,
            builder: (_) => ResultEditDialog(
              result: EventResultView(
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
              ),
              name: 'Alexandria Montgomery-Fitzgerald',
            ),
          ),
      (l) => find.byType(DropdownButtonFormField<String>),
    ),
    (
      'the save route form',
      (context) => showDialog<SaveDialogResult>(
            context: context,
            builder: (_) => const SaveRouteDialog(
              clubChoices: [
                RouteClubChoice(id: 'c1', name: 'Riverside Track Club'),
              ],
            ),
          ),
      // At 2x the tile's subtitle is taller than the scroll view, so the
      // control is what has to be reached.
      (l) => find.descendant(
          of: find.widgetWithText(SwitchListTile, l.routeBuilderMakePublic),
          matching: find.byType(Switch)),
    ),
  ]) {
    worstCaseTestWidgets(name, (tester, locale) async {
      await tester.pumpWidget(worstCaseApp(
        locale: locale,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => open(context),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await _expectFormReachable(tester, last(l10nFor(locale)));
    });
  }

  // Spanish `prefsDefaultRunVisibility` is the longest title a picker has.
  worstCaseTestWidgets('a picker with a long title and many options',
      (tester, locale) async {
    String? picked;
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await showDialog<String>(
            context: context,
            builder: (ctx) => OptionDialog(
              title: l10nFor(locale).prefsDefaultRunVisibility,
              options: [
                for (var i = 0; i < 12; i++)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(ctx, '$i'),
                    child: Text('option $i'),
                  ),
              ],
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final title = find.text(l10nFor(locale).prefsDefaultRunVisibility);
    final dialog = tester.getRect(
        find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first);
    expect(tester.getRect(title).top, greaterThanOrEqualTo(dialog.top));

    final before = tester.getRect(title).top;
    await tester.drag(find.byType(OptionDialog), const Offset(0, -2000));
    await tester.pumpAndSettle();
    expect(tester.getRect(title).top, lessThan(before),
        reason: 'the title keeps its room and the options lose theirs');
    await tester.tap(find.text('option 11'));
    await tester.pumpAndSettle();
    expect(picked, '11');
  });
}
