import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/session_pacing.dart';
import '../lib/session_steps.dart';
import '../lib/session_voice.dart';
import '../lib/session_voice_words.dart';

/// The case table web's session_voice.test.ts reads too.
final List<Map<String, dynamic>> _cases = (jsonDecode(
        File('../../fixtures/session_voice_cases.json')
            .readAsStringSync())['cases'] as List)
    .cast<Map<String, dynamic>>();

const _locales = {
  'en': Locale('en'),
  'de': Locale('de'),
  'es': Locale('es'),
  'fr': Locale('fr'),
  'ja': Locale('ja'),
  'pt-BR': Locale('pt', 'BR'),
  'pt-PT': Locale('pt'),
};

SessionPlanItemInput _itemOf(Map<String, dynamic> j) => SessionPlanItemInput(
      id: j['id'] as String,
      blockId: j['block_id'] as String?,
      position: j['position'] as int,
      movementName: j['movement_name'] as String,
      kind: SessionItemKind.values.byName(j['kind'] as String),
      durationS: j['duration_s'] as int?,
      reps: j['reps'] as int?,
      perSide: j['per_side'] as bool,
      cue: j['cue'] as String?,
      repeats: j['repeats'] as int,
      restS: j['rest_s'] as int?,
      sideOrder: sessionSideOrderFromString(j['side_order'] as String),
    );

SessionPlanBlockInput _blockOf(Map<String, dynamic> j) => SessionPlanBlockInput(
      id: j['id'] as String,
      position: j['position'] as int,
      rounds: j['rounds'] as int,
      restBetweenS: j['rest_between_s'] as int?,
      restBetweenRoundsS: j['rest_between_rounds_s'] as int?,
    );

/// The lines a player says over the case, ticking every quarter second as
/// both players do, with a repeated look at an unchanged state in between.
List<String> _play(Map<String, dynamic> c, AppLocalizations l10n) {
  final steps = expandSessionSteps(SessionPlanInput(
    blocks: [for (final b in c['blocks'] as List) _blockOf(b)],
    items: [for (final i in c['items'] as List) _itemOf(i)],
  )).steps;
  final pacingSteps = [for (final s in steps) PacingStep.of(s)];
  final config = defaultPacing.copyWith(waitBetweenSteps: c['wait'] as bool);
  final said = <String>[];
  var now = 1000000;
  var state = startPacing(pacingSteps, now, config);
  VoiceMemory? memory;
  void look() {
    final heard = sessionVoice(memory, steps, pacingSteps, state,
        pacingRemainingS(state, pacingSteps, now, config),
        ending: VoiceWord.values.byName(c['ending'] as String? ?? 'complete'));
    memory = heard.memory;
    for (final line in heard.lines) {
      said.add(switch (line) {
        VoiceCount(:final seconds) => '$seconds',
        VoiceSentence(:final parts) => voiceWords(l10n, parts),
      });
    }
  }

  void tick(int ms) {
    now += ms;
    state = tickPacing(state, pacingSteps, now, config);
    look();
  }

  look();
  for (final move in c['play'] as List) {
    switch (move) {
      case String tap:
        state = tapPacing(
            state, pacingSteps, PacingTap.values.byName(tap), now, config);
        look();
      case {'afresh': true}:
        memory = null;
      case {'jump': int seconds}:
        tick(seconds * 1000);
      case num seconds:
        for (var i = 0; i < seconds * 4; i++) {
          tick(250);
        }
    }
    look();
  }
  return said;
}

void main() {
  for (final c in _cases) {
    for (final MapEntry(key: locale, value: lines)
        in (c['lines'] as Map<String, dynamic>).entries) {
      test('session voice, $locale: ${c['name']}', () {
        expect(_play(c, lookupAppLocalizations(_locales[locale]!)), lines);
      });
    }
  }

  test('one case is worded in every language the app has', () {
    expect(_locales, hasLength(AppLocalizations.supportedLocales.length));
    expect(
        _cases.any((c) =>
            (c['lines'] as Map).keys.toSet().containsAll(_locales.keys)),
        isTrue);
  });
}
