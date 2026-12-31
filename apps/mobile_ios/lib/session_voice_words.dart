/// The words for `session_voice`'s lines. Web words them in
/// `social/session_voice_words.ts`; the cases in
/// fixtures/session_voice_cases.json hold the two to the same sentences in
/// every language.
library;

import 'audio_cues.dart' show spokenDuration;
import 'l10n/gen/app_localizations.dart';
import 'session_steps.dart';
import 'session_voice.dart';

String _spokenName(AppLocalizations l10n, VoiceName part) =>
    switch (part.side) {
      SessionSide.left => l10n.sessionSideLeft(part.name),
      SessionSide.right => l10n.sessionSideRight(part.name),
      null => part.name.isEmpty ? l10n.sessionRest : part.name,
    };

String _partWords(AppLocalizations l10n, VoicePart part) => switch (part) {
      VoiceSay(word: VoiceWord.hold) => l10n.sessionRunHold,
      VoiceSay(word: VoiceWord.go) => l10n.sessionRunGo,
      VoiceSay(word: VoiceWord.switchSides) => l10n.sessionRunSwitchSides,
      VoiceSay(word: VoiceWord.complete) => l10n.sessionRunComplete,
      VoiceSay(word: VoiceWord.summary) => l10n.sessionRunSummary,
      VoiceName(isNext: true) => l10n.sessionRunNext(_spokenName(l10n, part)),
      VoiceName() => _spokenName(l10n, part),
      VoiceLength(:final seconds) => spokenDuration(seconds, l10n),
      VoiceRound(:final n, :final total) => l10n.sessionRunRound(n, total),
      VoiceRepeat(:final n, :final total) => l10n.sessionRunRepeat(n, total),
      VoiceCue(:final text) => text,
    };

String voiceWords(AppLocalizations l10n, List<VoicePart> parts) => [
      for (final part in parts) _partWords(l10n, part),
    ].reduce(l10n.commonSentencePair);
