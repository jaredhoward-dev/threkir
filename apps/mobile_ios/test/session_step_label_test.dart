import 'dart:io';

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

  test('repeats read in words on one line; a movement done once and a rest have none', () {
    String words(int repeats,
            {SessionItemKind kind = SessionItemKind.hold,
            int? restS,
            bool perSide = false,
            SessionSideOrder sideOrder = SessionSideOrder.alternate}) =>
        sessionRepeatWords(en,
            kind: kind,
            perSide: perSide,
            repeats: repeats,
            restS: restS,
            sideOrder: sideOrder);
    expect(words(1), '');
    expect(
        words(1,
            restS: 10, perSide: true, sideOrder: SessionSideOrder.halfway),
        '');
    expect(words(3, kind: SessionItemKind.rest), '');
    expect(words(3), '3 times');
    expect(words(3, restS: 0), '3 times');
    expect(words(3, restS: 10), '3 times, 10 s rest');
    expect(words(3, perSide: true), '3 times · left then right each time');
    expect(words(3, restS: 10, perSide: true),
        '3 times, 10 s rest · left then right each time');
    expect(
        words(3,
            restS: 10, perSide: true, sideOrder: SessionSideOrder.halfway),
        '3 times, 10 s rest · all left, then all right');
    expect(words(3, sideOrder: SessionSideOrder.halfway), '3 times');
  });

  test('every locale says a movement\'s repeats in the web catalogue\'s words', () {
    const webFiles = {
      'en': 'en',
      'de': 'de',
      'es': 'es',
      'fr': 'fr',
      'ja': 'ja',
      'pt': 'pt-PT',
      'pt_BR': 'pt-BR',
    };
    expect(AppLocalizations.supportedLocales.map((l) => l.toString()).toSet(),
        webFiles.keys.toSet());
    for (final locale in AppLocalizations.supportedLocales) {
      final source = File(
              '../web/src/lib/i18n/locales/${webFiles[locale.toString()]}.ts')
          .readAsStringSync();
      String web(String key, {int? n, int? seconds}) {
        final raw = RegExp('"session\\.$key": "(.*)",\n')
            .firstMatch(source)!
            .group(1)!;
        final plural = RegExp(r'\{n, plural,(?: one \{([^}]*)\})? other \{([^}]*)\}\}');
        return raw
            .replaceAllMapped(
                plural,
                (m) => (n == 1 ? m.group(1) ?? m.group(2)! : m.group(2)!)
                    .replaceAll('#', '$n'))
            .replaceAll('{seconds}', '$seconds');
      }

      final l10n = lookupAppLocalizations(locale);
      String phone(int repeats, int? restS, SessionSideOrder? order) =>
          sessionRepeatWords(l10n,
              kind: SessionItemKind.hold,
              perSide: order != null,
              repeats: repeats,
              restS: restS,
              sideOrder: order ?? SessionSideOrder.alternate);
      for (final n in [2, 3]) {
        expect(phone(n, null, null), web('repeatTimes', n: n),
            reason: '$locale');
        expect(phone(n, 10, null), web('repeatTimesRest', n: n, seconds: 10),
            reason: '$locale');
      }
      expect(
          phone(3, 10, SessionSideOrder.alternate),
          '${web('repeatTimesRest', n: 3, seconds: 10)} · ${web('repeatAlternate')}',
          reason: '$locale');
      expect(
          phone(3, 10, SessionSideOrder.halfway),
          '${web('repeatTimesRest', n: 3, seconds: 10)} · ${web('repeatHalfway')}',
          reason: '$locale');
    }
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
