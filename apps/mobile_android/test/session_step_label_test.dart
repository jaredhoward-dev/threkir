import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/session_outline.dart';
import '../lib/session_step_label.dart';
import '../lib/session_steps.dart';

// One line per expanded session step, shared by the plan screen and the event
// page. Mirrors web's sessionStepLabel.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));

  SessionStep step(SessionItemKind kind,
          {String name = 'Pigeon', int? durationS, int? reps, SessionSide? side}) =>
      SessionStep(
        key: 'i1:1',
        itemId: 'i1',
        movementName: name,
        kind: kind,
        durationS: durationS,
        reps: reps,
        tempo: null,
        cue: null,
        side: side,
        cumulativeS: 0,
      );

  test('a hold, a flow and a reps item each read their own measure', () {
    expect(sessionStepLabel(en, step(SessionItemKind.hold, durationS: 45)),
        'Pigeon · hold 45s');
    expect(sessionStepLabel(en, step(SessionItemKind.flow, durationS: 90)),
        'Pigeon · flow 90s');
    expect(sessionStepLabel(en, step(SessionItemKind.reps, reps: 12)),
        'Pigeon · 12 reps');
  });

  test('a per-side item names its side before the measure', () {
    expect(
        sessionStepLabel(
            en, step(SessionItemKind.hold, durationS: 30, side: SessionSide.left)),
        'Pigeon (Left) · hold 30s');
    expect(
        sessionStepLabel(
            en, step(SessionItemKind.reps, reps: 8, side: SessionSide.right)),
        'Pigeon (Right) · 8 reps');
  });

  test('an inserted rest reads as Rest; a named rest keeps its name', () {
    expect(
        sessionStepLabel(
            en, step(SessionItemKind.rest, name: '', durationS: 15)),
        'Rest · 15s');
    expect(
        sessionStepLabel(
            en, step(SessionItemKind.rest, name: 'Breathe', durationS: 20)),
        'Breathe · 20s');
  });

  test('a missing measure reads as zero rather than throwing', () {
    expect(sessionStepLabel(en, step(SessionItemKind.hold)), 'Pigeon · hold 0s');
    expect(sessionStepLabel(en, step(SessionItemKind.reps)), 'Pigeon · 0 reps');
  });

  test('an amount is seconds or reps, and says when it is for each side', () {
    String amount(SessionItemKind kind,
            {int? durationS, int? reps, bool perSide = false}) =>
        sessionAmount(en,
            kind: kind, durationS: durationS, reps: reps, perSide: perSide);
    expect(amount(SessionItemKind.hold, durationS: 30), '30 s');
    expect(amount(SessionItemKind.reps, reps: 1), '1 rep');
    expect(amount(SessionItemKind.reps, reps: 8, perSide: true),
        '8 reps each side');
    expect(amount(SessionItemKind.rest, durationS: 20, perSide: true), '20 s');
    expect(amount(SessionItemKind.hold), '');
  });

  test('a block says its rounds and only the rests it has', () {
    SessionOutlineBlock block(int rounds, int between, int betweenRounds) =>
        SessionOutlineBlock(
          id: 'b',
          name: null,
          rounds: rounds,
          restBetweenS: between,
          restBetweenRoundsS: betweenRounds,
          seconds: 0,
          items: const [],
        );
    expect(sessionBlockMeta(en, block(1, 0, 0)), '1 round');
    expect(sessionBlockMeta(en, block(2, 15, 60)),
        '2 rounds · 15 s rest between movements · 60 s between rounds');
  });

  test('every locale keeps the movement name and the number', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = lookupAppLocalizations(locale);
      for (final s in [
        step(SessionItemKind.hold, durationS: 45, side: SessionSide.left),
        step(SessionItemKind.flow, durationS: 90),
        step(SessionItemKind.reps, reps: 12, side: SessionSide.right),
      ]) {
        final label = sessionStepLabel(l10n, s);
        expect(label, contains('Pigeon'), reason: '$locale ${s.kind}');
        expect(label, contains('${s.durationS ?? s.reps}'),
            reason: '$locale ${s.kind}');
      }
      expect(
          sessionStepLabel(l10n,
              step(SessionItemKind.hold, durationS: 30, side: SessionSide.left)),
          isNot(sessionStepLabel(l10n,
              step(SessionItemKind.hold, durationS: 30, side: SessionSide.right))),
          reason: '$locale: left and right must read differently');
    }
  });
}
