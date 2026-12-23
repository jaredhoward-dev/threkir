import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:core_models/core_models.dart' show DistanceUnit;
import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:run_recorder/run_recorder.dart' show
    PaceDriftEvent,
    StepProgressKind,
    WorkoutStep;

import 'l10n/gen/app_localizations.dart';
import 'l10n/locale_support.dart';
import 'l10n/number_format.dart';
import 'route_voice.dart' show WayBackSide;
import 'speech_focus.dart';
import 'speech_queue.dart';
import 'race_phases.dart' show RacePhaseIntent;
import 'turn_cues.dart' show TurnDirection;
import 'workout_step_name.dart';
import 'preferences.dart';

/// Speaks running stats out loud (km splits, etc.) using text-to-speech.
///
/// Phrases are read from the gen-l10n catalogue for the active locale — TTS
/// is context-free (no `BuildContext`), so it resolves the catalogue via
/// [lookupAppLocalizations] keyed by [activeLocaleTag]. The TTS engine
/// language follows the same active locale through [ttsLanguageTag].

/// Resolve the gen-l10n catalogue for a BCP-47-ish [localeTag], falling back
/// to the default (English) locale for an unknown/unparseable tag.
AppLocalizations ttsL10n(String localeTag) =>
    lookupAppLocalizations(localeFromTag(localeTag) ?? defaultLocale);

/// Map an app-locale tag (`en`, `de`, `pt-BR`) to the BCP-47 language tag the
/// platform TTS engine expects (`en-US`, `de-DE`, `pt-BR`). Unknown tags fall
/// back to `en-US` so a cue always speaks in *some* voice rather than failing.
String ttsLanguageTag(String localeTag) {
  final base = localeTag.toLowerCase().split(RegExp('[-_]'))[0];
  switch (localeTag.toLowerCase()) {
    case 'pt-br':
    case 'pt_br':
      return 'pt-BR';
    case 'pt-pt':
    case 'pt_pt':
      return 'pt-PT';
  }
  switch (base) {
    case 'en':
      return 'en-US';
    case 'de':
      return 'de-DE';
    case 'fr':
      return 'fr-FR';
    case 'es':
      return 'es-ES';
    case 'ja':
      return 'ja-JP';
    // Bare `pt` is the European catalogue here, as `_baseToLocale` resolves
    // it — speaking Brazilian over European text is the same disagreement
    // between a tag and its content that the catalogue itself carried.
    case 'pt':
      return 'pt-PT';
    default:
      return 'en-US';
  }
}

/// A number with one decimal as [localeTag] writes it, which is how its voice
/// reads it: "5,2" in German, French, Spanish and Portuguese. Given "5.2" those
/// voices say a date, a time or "five point two" in English.
String _spokenDecimal(double value, String localeTag) =>
    formatFixed(value, 1, localeTag.replaceAll('-', '_'));

/// Format a speed string for TTS.
///
/// Returns the empty string when [secondsPerKm] is null or non-positive
/// — the caller appends this to a split announcement, so the empty
/// string degrades the cue to just the distance.
String formatSpeedUtterance(double? secondsPerKm, DistanceUnit unit,
    [String? localeTag]) {
  if (secondsPerKm == null || secondsPerKm <= 0) return '';
  final tag = localeTag ?? activeLocaleTag;
  final l10n = ttsL10n(tag);
  final kmh = 3600 / secondsPerKm;
  if (unit == DistanceUnit.mi) {
    final mph = kmh / 1.609344;
    return l10n.ttsSpeedMi(_spokenDecimal(mph, tag));
  }
  return l10n.ttsSpeedKm(_spokenDecimal(kmh, tag));
}

/// Format a pace string for TTS. Mirror of [formatSpeedUtterance] —
/// empty-string on null or non-positive input.
String formatPaceUtterance(double? secondsPerKm, DistanceUnit unit,
    [String? localeTag]) {
  if (secondsPerKm == null || secondsPerKm <= 0) return '';
  final l10n = ttsL10n(localeTag ?? activeLocaleTag);
  const metresPerMile = 1609.344;
  final secondsPerUnit = unit == DistanceUnit.mi
      ? secondsPerKm * (metresPerMile / 1000)
      : secondsPerKm;
  final m = secondsPerUnit ~/ 60;
  final s = (secondsPerUnit % 60).toInt();
  return unit == DistanceUnit.mi
      ? l10n.ttsPaceMi(m, s)
      : l10n.ttsPaceKm(m, s);
}

/// Spoken distance: km/metres for metric, miles/yards for imperial.
/// Round km/mile values drop the decimal ("5 kilometres" not "5.0
/// kilometres", "1 mile" not "1.0 miles"). Imperial sub-mile values
/// render in yards (matches how runners read race distances on
/// imperial signage). Mirror of the visual `UnitFormat.distance` —
/// the spoken form replaces "km" / "mi" / "m" / "yd" with the
/// word-form a TTS engine can pronounce naturally.
String formatSpokenDistance(double metres, DistanceUnit unit,
    [String? localeTag]) {
  final tag = localeTag ?? activeLocaleTag;
  final l10n = ttsL10n(tag);
  if (unit == DistanceUnit.mi) {
    const metresPerMile = 1609.344;
    final miles = metres / metresPerMile;
    if (miles >= 1) {
      if (miles == miles.roundToDouble()) {
        return l10n.ttsDistanceWholeMiles(miles.round());
      }
      return l10n.ttsDistanceMiles(_spokenDecimal(miles, tag));
    }
    // Sub-mile → yards. 1 metre = 1.09361 yards.
    final yards = (metres * 1.09361).round();
    return l10n.ttsDistanceYards(yards);
  }
  if (metres >= 1000) {
    final km = metres / 1000;
    if (km == km.roundToDouble()) return l10n.ttsDistanceWholeKm(km.round());
    return l10n.ttsDistanceKm(_spokenDecimal(km, tag));
  }
  return l10n.ttsDistanceMetres(metres.round());
}

/// Bare pace utterance ("5 minutes 41 seconds per kilometre") without the
/// "Pace," prefix of [formatPaceUtterance] — for embedding mid-sentence in
/// the cutoff catch-up and phase-transition cues. Empty string on null /
/// non-positive input, same degrade rule as the other formatters.
String formatPaceTailUtterance(double? secondsPerKm, DistanceUnit unit,
    [String? localeTag]) {
  if (secondsPerKm == null || secondsPerKm <= 0) return '';
  final l10n = ttsL10n(localeTag ?? activeLocaleTag);
  const metresPerMile = 1609.344;
  final secPerUnit = unit == DistanceUnit.mi
      ? (secondsPerKm * (metresPerMile / 1000)).round()
      : secondsPerKm.round();
  final m = secPerUnit ~/ 60;
  final s = secPerUnit % 60;
  return unit == DistanceUnit.mi
      ? (s == 0 ? l10n.ttsStepPaceMiWhole(m) : l10n.ttsStepPaceMi(m, s))
      : (s == 0 ? l10n.ttsStepPaceKmWhole(m) : l10n.ttsStepPaceKm(m, s));
}

/// Compose the workout-step intro line ("Warmup", "Rep 3 of 5", etc.)
/// followed by spoken distance + pace. Pure — used by the live audio
/// cues during a structured workout. The pace and distance honour
/// the user's unit pref so a mi-mode runner hears "Warmup. 1 mile
/// at 8 minutes per mile" instead of the km form.
String spokenDuration(int sec, AppLocalizations l10n) {
  final m = sec ~/ 60;
  final s = sec % 60;
  if (m == 0) return l10n.ttsDurationSeconds(s);
  final mPart = l10n.ttsDurationMinutes(m);
  return s == 0 ? mPart : l10n.ttsDurationMinutesSeconds(mPart, s);
}

String formatWorkoutStepUtterance(WorkoutStep step, DistanceUnit unit,
    [String? localeTag]) {
  final tag = localeTag ?? activeLocaleTag;
  final l10n = ttsL10n(tag);
  const metresPerMile = 1609.344;
  final paceSecPerUnit = unit == DistanceUnit.mi
      ? (step.targetPaceSecPerKm * (metresPerMile / 1000)).round()
      : step.targetPaceSecPerKm;
  final paceM = paceSecPerUnit ~/ 60;
  final paceS = paceSecPerUnit % 60;
  final paceTail = unit == DistanceUnit.mi
      ? (paceS == 0
          ? l10n.ttsStepPaceMiWhole(paceM)
          : l10n.ttsStepPaceMi(paceM, paceS))
      : (paceS == 0
          ? l10n.ttsStepPaceKmWhole(paceM)
          : l10n.ttsStepPaceKm(paceM, paceS));
  final dist = formatSpokenDistance(step.targetDistanceMetres, unit, tag);
  final intro = workoutStepName(step, l10n);
  if (step.open) return intro;
  // Time-based steps (walk-run intervals, timed warmup/cooldown) announce
  // their duration; distance-based steps announce distance + pace.
  if (step.isDurationBased) {
    return l10n.ttsStepDuration(intro, spokenDuration(step.targetDurationSec!, l10n));
  }
  // A walk-run step has no pace target; the easy pace it carries is only the
  // plan's distance estimate (decisions § 2074).
  if (!step.gradesPace) return l10n.ttsStepDistance(intro, dist);
  return l10n.ttsStepDistancePace(intro, dist, paceTail);
}

/// The in-step progress cue: "Halfway through this rep", the last-50 m
/// warning in the runner's own unit ("Fifty yards to go" in miles — the
/// window is 50 m, about 55 yd), or "Ten seconds to go" on a timed step.
String workoutStepProgressUtterance(StepProgressKind kind, DistanceUnit unit,
    [String? localeTag]) {
  final l10n = ttsL10n(localeTag ?? activeLocaleTag);
  return switch (kind) {
    StepProgressKind.halfway => l10n.ttsStepHalfway,
    StepProgressKind.lastFiftyMetres => unit == DistanceUnit.mi
        ? l10n.ttsStepLastFiftyYards
        : l10n.ttsStepLastFifty,
    StepProgressKind.lastTenSeconds => l10n.ttsStepLastTenSeconds,
  };
}

/// The structured-workout pace-drift nudge, fired when the step's average
/// pace sits beyond twice its tolerance. The runner measures the miss per
/// kilometre; a miles runner hears it converted to per mile, and both units
/// say which one they mean. Rounded to 5 s like the general pace alert,
/// because sub-5 s residue isn't actionable mid-step — and never below 5 s,
/// since the cue only fires on a miss of at least twice the tolerance.
String workoutPaceDriftUtterance(PaceDriftEvent e, DistanceUnit unit,
    [String? localeTag]) {
  final l10n = ttsL10n(localeTag ?? activeLocaleTag);
  const kmPerMile = 1.609344;
  final perUnit = unit == DistanceUnit.mi
      ? e.deltaSecPerKm * kmPerMile
      : e.deltaSecPerKm.toDouble();
  final rounded = (perUnit / 5).round() * 5;
  final delta = rounded < 5 ? 5 : rounded;
  if (unit == DistanceUnit.mi) {
    return e.ahead
        ? l10n.ttsPaceDriftAheadMi(delta)
        : l10n.ttsPaceDriftBehindMi(delta);
  }
  return e.ahead
      ? l10n.ttsPaceDriftAheadKm(delta)
      : l10n.ttsPaceDriftBehindKm(delta);
}

/// How far the runner has covered at a split, as the spoken count plus
/// whether the unit word should be singular. The tick interval is in METRES
/// and the unit word comes from the runner's preference, so the count has to
/// be converted into that same unit — counting kilometres and saying "miles"
/// (what an imperial runner on the default 1 km interval used to hear) is
/// wrong by 60 %, and a metric runner on the 500 m interval used to hear the
/// first split rounded up to "1 kilometre".
///
/// Rounds to one decimal FIRST and only then decides whole-vs-fractional, so
/// the 1609 m "1 mi" preset reads "1 mile" rather than "1.0 miles".
({String count, bool singular}) splitCueDistance(
  int distanceTicks,
  double tickIntervalMetres,
  DistanceUnit unit, [
  String? localeTag,
]) {
  const metresPerMile = 1609.344;
  final metres = distanceTicks * tickIntervalMetres;
  final units =
      unit == DistanceUnit.mi ? metres / metresPerMile : metres / 1000;
  final rounded = (units * 10).round() / 10;
  final whole = rounded == rounded.roundToDouble();
  return (
    count: whole
        ? '${rounded.round()}'
        : _spokenDecimal(rounded, localeTag ?? activeLocaleTag),
    singular: rounded == 1,
  );
}

/// Compose the spoken split cue for the given [paceMode]. Pure — [splitTail]
/// and [avgTail] are pre-formatted pace/speed utterances (empty string when
/// unavailable). Degrades to the split-only form when the requested average
/// tail is missing, so the cue never goes silent. Extracted so the mode
/// selection is unit-testable without a TTS engine.
String splitCueUtterance(
  AppLocalizations l10n, {
  required String count,
  required String unitWord,
  required String splitTail,
  required String avgTail,
  required String paceMode,
}) {
  if (paceMode == SplitPaceMode.average && avgTail.isNotEmpty) {
    return l10n.ttsSplitAverage(count, unitWord, avgTail);
  }
  if (paceMode == SplitPaceMode.both &&
      splitTail.isNotEmpty &&
      avgTail.isNotEmpty) {
    return l10n.ttsSplitBoth(count, unitWord, splitTail, avgTail);
  }
  return l10n.ttsSplit(count, unitWord, splitTail);
}

/// A distance for a cue the runner acts on in the next few hundred metres:
/// whole tens of yards or metres ("140 yards"), since "137" is no easier to
/// run to and longer to hear. A mile or a kilometre and over reads as
/// [formatSpokenDistance] does.
String formatSpokenCueDistance(double metres, DistanceUnit unit,
    [String? localeTag]) {
  final tag = localeTag ?? activeLocaleTag;
  final l10n = ttsL10n(tag);
  int tens(double v) => v < 10 ? 10 : (v / 10).round() * 10;
  if (unit == DistanceUnit.mi) {
    final yards = tens(metres * 1.09361);
    if (yards >= 1760) return formatSpokenDistance(metres, unit, tag);
    return l10n.ttsDistanceYards(yards);
  }
  final m = tens(metres);
  if (m >= 1000) return formatSpokenDistance(metres, unit, tag);
  return l10n.ttsDistanceMetres(m);
}

/// A turn in words: "In 140 yards, turn left", or "Turn left" with no
/// [distance] at the turn itself, and ", then right" when [then] follows close
/// behind. Every direction takes a distance, the slight turns and the U-turn
/// included. Null for a direction that is no turn. The voice gives [distance]
/// in words, the lock screen as it is read ("120 yd").
String? turnSentence(
  AppLocalizations l10n,
  TurnDirection direction, {
  String? distance,
  TurnDirection? then,
}) {
  final d = distance;
  final first = switch (direction) {
    TurnDirection.left =>
      d == null ? l10n.ttsTurnLeftNow : l10n.ttsTurnLeftIn(d),
    TurnDirection.right =>
      d == null ? l10n.ttsTurnRightNow : l10n.ttsTurnRightIn(d),
    TurnDirection.slightLeft =>
      d == null ? l10n.ttsSlightLeft : l10n.ttsSlightLeftIn(d),
    TurnDirection.slightRight =>
      d == null ? l10n.ttsSlightRight : l10n.ttsSlightRightIn(d),
    TurnDirection.uturn => d == null ? l10n.ttsUturn : l10n.ttsUturnIn(d),
    TurnDirection.straight => null,
  };
  if (first == null) return null;
  return switch (then) {
    TurnDirection.left => l10n.ttsTurnThenLeft(first),
    TurnDirection.right => l10n.ttsTurnThenRight(first),
    TurnDirection.slightLeft => l10n.ttsTurnThenSlightLeft(first),
    TurnDirection.slightRight => l10n.ttsTurnThenSlightRight(first),
    TurnDirection.uturn => l10n.ttsTurnThenUturn(first),
    TurnDirection.straight || null => first,
  };
}

/// [turnSentence] as it is spoken, with [distanceM] in the runner's unit.
String? turnUtterance(
  TurnDirection direction, {
  double? distanceM,
  TurnDirection? then,
  required DistanceUnit unit,
  String? localeTag,
}) {
  final tag = localeTag ?? activeLocaleTag;
  return turnSentence(
    ttsL10n(tag),
    direction,
    distance: distanceM == null
        ? null
        : formatSpokenCueDistance(distanceM, unit, tag),
    then: then,
  );
}

/// "Off route. The route is 60 yards to your left.": how far, and which way
/// from the direction the runner is going.
String offRouteUtterance(double offRouteM, WayBackSide side, DistanceUnit unit,
    [String? localeTag]) {
  final tag = localeTag ?? activeLocaleTag;
  final l10n = ttsL10n(tag);
  final d = formatSpokenCueDistance(offRouteM, unit, tag);
  return switch (side) {
    WayBackSide.ahead => l10n.ttsOffRouteAhead(d),
    WayBackSide.left => l10n.ttsOffRouteLeft(d),
    WayBackSide.right => l10n.ttsOffRouteRight(d),
    WayBackSide.behind => l10n.ttsOffRouteBehind(d),
    WayBackSide.unknown => l10n.ttsOffRouteAway(d),
  };
}

/// How a platform is set up so a cue lowers the runner's music. Android
/// marks the voice as navigation guidance, which only says what kind of sound
/// it is: the music is lowered by audio focus ([SpeechFocus]). iOS uses the
/// playback category with duckOthers, which lowers it for as long as the
/// session is open. Every other platform has neither.
enum TtsDuckingStrategy { androidNavigation, iosDuck, none }

TtsDuckingStrategy ttsDuckingStrategyFor({
  required bool isAndroid,
  required bool isIOS,
}) {
  if (isAndroid) return TtsDuckingStrategy.androidNavigation;
  if (isIOS) return TtsDuckingStrategy.iosDuck;
  return TtsDuckingStrategy.none;
}

/// flutter_tts `QUEUE_ADD` — a new utterance waits its turn instead of
/// dropping the one being spoken.
const int kTtsQueueAdd = 1;

final _abbreviatedUnit = RegExp(
    r"(?<![\p{L}\d./,])(\d+(?:[.,]\d+)?)(\s?)(s|secs?|mins?|hrs?|kgs?|lbs?)(?![\p{L}\d'’])",
    unicode: true,
    caseSensitive: false);

const _unitWords = {
  's': 'second',
  'sec': 'second',
  'min': 'minute',
  'hr': 'hour',
  'kg': 'kilogram',
  'lb': 'pound',
};

/// [text] with a number's short unit spelled out for the voice: an engine
/// reads "10 s" as "ten ess". For text people type (a movement's cue, a note
/// beside a run); the text on screen stays as typed.
///
/// English only: another language is returned as typed, because its short
/// forms and plurals are its own. "m" is left alone, since it is metres or
/// minutes, and so is a decade ("1980s").
String spokenUnits(String text, String localeTag) {
  if (!localeTag.toLowerCase().startsWith('en')) return text;
  return text.replaceAllMapped(_abbreviatedUnit, (m) {
    final number = m[1]!;
    var unit = m[3]!.toLowerCase();
    if (unit == 's') {
      if (m[3] != 's') return m[0]!;
      if (m[2]!.isEmpty && RegExp(r'^(1[89]|20)\d0$').hasMatch(number)) {
        return m[0]!;
      }
    } else if (unit.endsWith('s')) {
      unit = unit.substring(0, unit.length - 1);
    }
    return '$number ${_unitWords[unit]}${number == '1' ? '' : 's'}';
  });
}

/// The queue mode to push to the engine, or null when the platform has no
/// such call.
///
/// Android's TextToSpeech defaults to `QUEUE_FLUSH`, so a split cue landing
/// on the same tick as a cut-off or off-route warning silently truncates it
/// mid-word. iOS `AVSpeechSynthesizer.speak` always enqueues, and the plugin
/// has no `setQueueMode` there — so the same Dart in the byte-identical twin
/// behaves differently per platform until Android is told to queue too.
int? ttsQueueModeFor({required bool isAndroid}) =>
    isAndroid ? kTtsQueueAdd : null;

class AudioCues {
  AudioCues({
    @visibleForTesting FlutterTts? tts,
    @visibleForTesting SpeechFocus Function(FlutterTts tts)? focus,
  }) : _tts = tts ?? FlutterTts() {
    _focus = (focus ?? SpeechFocus.new)(_tts);
  }

  final FlutterTts _tts;
  late final SpeechFocus _focus;
  bool _initialized = false;
  String? _appliedLanguageTag;

  late final SpeechQueue _queue =
      SpeechQueue(speak: _speakNow, onIdle: () => unawaited(_focus.release()));

  /// One utterance to the engine, with other audio lowered from the first cue
  /// waiting to the last ([SpeechFocus]). Where the app could not take the
  /// focus itself, the plugin asks for it for this utterance alone.
  Future<void> _speakNow(String text) async {
    await _applyLanguage();
    final held = await _focus.hold(SpeechQueue.budgetFor(text));
    await _tts.speak(spokenUnits(text, activeLocaleTag), focus: !held);
  }

  Future<void> _say(String text) async => _queue.add(() => text);

  Future<void> _init() async {
    if (_initialized) return;
    // Latch _initialized BEFORE the platform calls so a partial
    // failure (e.g. setLanguage rejects on a fresh install where the
    // TTS engine hasn't downloaded en-US data yet) doesn't trap every
    // future announceX in a re-init loop. The plugin keeps whatever
    // settings landed; subsequent announceX may speak in the default
    // voice / rate / volume, which is preferable to silent retries.
    _initialized = true;
    try {
      _tts.setCompletionHandler(_queue.done);
      _tts.setCancelHandler(_queue.done);
      _tts.setErrorHandler((_) => _queue.done());
      await _focus.prepare();
      await _applyLanguage();
      await _tts.setSpeechRate(0.5);
      await _tts.setVolume(1.0);
      final queueMode = ttsQueueModeFor(isAndroid: Platform.isAndroid);
      if (queueMode != null) await _tts.setQueueMode(queueMode);
      // Each platform call is best-effort: a failure here must not stop the
      // cue from speaking, so it stays inside the same L4 try/catch as the
      // voice settings.
      switch (ttsDuckingStrategyFor(
        isAndroid: Platform.isAndroid,
        isIOS: Platform.isIOS,
      )) {
        case TtsDuckingStrategy.androidNavigation:
          // USAGE_ASSISTANCE_NAVIGATION_GUIDANCE: the stream the voice
          // plays on. It asks for no audio focus.
          await _tts.setAudioAttributesForNavigation();
        case TtsDuckingStrategy.iosDuck:
          await _tts.setIosAudioCategory(
            IosTextToSpeechAudioCategory.playback,
            [
              IosTextToSpeechAudioCategoryOptions.mixWithOthers,
              IosTextToSpeechAudioCategoryOptions.duckOthers,
            ],
            IosTextToSpeechAudioMode.voicePrompt,
          );
        case TtsDuckingStrategy.none:
          break;
      }
    } catch (e) {
      debugPrint('audio_cues._init partial failure: $e');
    }
  }

  /// Re-apply the TTS engine language to match the active locale. Resolved
  /// per-announcement (cheap, robust against a mid-session locale change) and
  /// best-effort — a setLanguage failure must NOT stop the cue (L4). Skips the
  /// platform call when the language hasn't changed since the last apply.
  Future<void> _applyLanguage() async {
    final tag = ttsLanguageTag(activeLocaleTag);
    if (tag == _appliedLanguageTag) return;
    try {
      await _tts.setLanguage(tag);
      _appliedLanguageTag = tag;
    } catch (e) {
      debugPrint('audio_cues.setLanguage($tag) failed: $e');
    }
  }

  /// Announce a split, e.g. "1 kilometre, pace 5 minutes 30 seconds".
  ///
  /// If [useSpeed] is true, announces speed in km/h or mph instead of pace.
  /// [tickIntervalMetres] lets the cue describe non-1km intervals (e.g. 5km
  /// for cycling): "5 kilometres" instead of "1 kilometre".
  ///
  /// [paceMode] ([SplitPaceMode]) selects what pace is read out:
  /// [SplitPaceMode.split] speaks the split's own pace (the default and
  /// prior behaviour), [SplitPaceMode.average] the cumulative average
  /// pace since the run started ([averagePaceSecondsPerKm]), and
  /// [SplitPaceMode.both] speaks both. The mode composes independently of
  /// every other cue. It degrades gracefully: if the requested average
  /// isn't available yet (null / non-positive), the cue falls back to the
  /// split-pace announcement rather than going silent.
  Future<void> announceSplit({
    required int distanceTicks,
    required double? paceSecondsPerKm,
    required DistanceUnit unit,
    bool useSpeed = false,
    double tickIntervalMetres = 1000,
    double? averagePaceSecondsPerKm,
    String paceMode = SplitPaceMode.split,
  }) async {
    await _init();
    await _applyLanguage();
    final tag = activeLocaleTag;
    final l10n = ttsL10n(tag);
    final covered =
        splitCueDistance(distanceTicks, tickIntervalMetres, unit, tag);
    final unitWord = unit == DistanceUnit.mi
        ? (covered.singular ? l10n.ttsSplitUnitMile : l10n.ttsSplitUnitMiles)
        : (covered.singular
            ? l10n.ttsSplitUnitKilometre
            : l10n.ttsSplitUnitKilometres);
    String tailOf(double? p) => useSpeed
        ? formatSpeedUtterance(p, unit, tag)
        : formatPaceUtterance(p, unit, tag);
    await _say(splitCueUtterance(
      l10n,
      count: covered.count,
      unitWord: unitWord,
      splitTail: tailOf(paceSecondsPerKm),
      avgTail: tailOf(averagePaceSecondsPerKm),
      paceMode: paceMode,
    ));
  }

  /// Announce that the run started.
  Future<void> announceStart() async {
    await _init();
    await _applyLanguage();
    await _say(ttsL10n(activeLocaleTag).ttsRunStarted);
  }

  /// Announce that the run finished, with summary.
  Future<void> announceFinish({
    required double distanceMetres,
    required Duration elapsed,
    required DistanceUnit unit,
  }) async {
    await _init();
    await _applyLanguage();
    final tag = activeLocaleTag;
    final l10n = ttsL10n(tag);
    // The spoken form, not UnitFormat's on-screen "5.2 km" — an engine reads
    // that abbreviation out as letters, and in a non-English voice it isn't
    // the right word at all. Every other cue already goes through here.
    final distance = formatSpokenDistance(distanceMetres, unit, tag);
    final mins = elapsed.inMinutes;
    await _say(l10n.ttsRunComplete(distance, mins));
  }

  /// Warn that the runner has left the route or course, tell them they are
  /// back, or give a turn: the cues that are only worth hearing now. They go
  /// ahead of everything waiting, are worded by [compose] at the moment they
  /// are spoken (so a turn's distance is the true one then), and are dropped
  /// when [compose] answers null or after [keepFor]. Best-effort like every
  /// cue: the caller's `_ttsCue` wraps it.
  Future<void> announceRouteCue(
    String? Function() compose, {
    Duration keepFor = const Duration(seconds: 20),
  }) async {
    await _init();
    _queue.add(compose, first: true, keepFor: keepFor);
  }

  /// Tell the runner they're outside the target pace window. With
  /// [deltaSecPerUnit] (seconds per km or mile, matching [unit]) the cue
  /// speaks the correction amount instead of a bare "speed up" — the
  /// runner shouldn't have to do mid-race arithmetic.
  Future<void> announcePaceAlert({
    required bool tooSlow,
    int? deltaSecPerUnit,
    DistanceUnit unit = DistanceUnit.km,
  }) async {
    await _init();
    await _applyLanguage();
    final l10n = ttsL10n(activeLocaleTag);
    final String phrase;
    if (deltaSecPerUnit == null || deltaSecPerUnit <= 0) {
      phrase = tooSlow ? l10n.ttsPaceAlertFast : l10n.ttsPaceAlertSlow;
    } else if (tooSlow) {
      phrase = unit == DistanceUnit.mi
          ? l10n.ttsPaceAlertSpeedUpByMi(deltaSecPerUnit)
          : l10n.ttsPaceAlertSpeedUpByKm(deltaSecPerUnit);
    } else {
      phrase = unit == DistanceUnit.mi
          ? l10n.ttsPaceAlertSlowDownByMi(deltaSecPerUnit)
          : l10n.ttsPaceAlertSlowDownByKm(deltaSecPerUnit);
    }
    await _say(phrase);
  }

  /// Catch-up cue when the next cutoff is at risk: distance to the cutoff
  /// plus the flat pace still sufficient to make it.
  Future<void> announceCutoffCatchUp({
    required double distanceToM,
    required double requiredPaceSecPerKm,
    required DistanceUnit unit,
  }) async {
    await _init();
    await _applyLanguage();
    final tag = activeLocaleTag;
    final l10n = ttsL10n(tag);
    await _say(l10n.ttsCutoffCatchUp(
      formatSpokenDistance(distanceToM, unit, tag),
      formatPaceTailUtterance(requiredPaceSecPerKm, unit, tag),
    ));
  }

  /// The next cutoff's limit has already passed — say so instead of
  /// projecting an impossible pace.
  Future<void> announceCutoffUnreachable() async {
    await _init();
    await _applyLanguage();
    await _say(ttsL10n(activeLocaleTag).ttsCutoffUnreachable);
  }

  static const int markerOnPlanBandS = 15;

  /// Ahead/behind-plan cue when crossing a course marker that carries a
  /// target time. [deltaS] is target minus actual elapsed at the
  /// crossing — positive means ahead of plan. Within [markerOnPlanBandS]
  /// either way the cue says "on plan" rather than a meaningless few
  /// seconds.
  Future<void> announceMarkerTarget({
    required String label,
    required int deltaS,
  }) async {
    await _init();
    await _applyLanguage();
    final l10n = ttsL10n(activeLocaleTag);
    if (deltaS.abs() <= markerOnPlanBandS) {
      await _say(l10n.ttsMarkerOnPlan(label));
    } else if (deltaS > 0) {
      await _say(l10n.ttsMarkerAheadOfPlan(label, spokenDuration(deltaS, l10n)));
    } else {
      await _say(
          l10n.ttsMarkerBehindPlan(label, spokenDuration(-deltaS, l10n)));
    }
  }

  /// Announce entering a pacing-strategy phase: "Phase 2 of 3.
  /// Settle into your goal pace. Target 5 minutes 40 seconds per
  /// kilometre." [index] is 1-based.
  Future<void> announcePhaseTransition({
    required int index,
    required int total,
    required RacePhaseIntent intent,
    double? targetPaceSecPerKm,
    DistanceUnit unit = DistanceUnit.km,
  }) async {
    await _init();
    await _applyLanguage();
    final tag = activeLocaleTag;
    final l10n = ttsL10n(tag);
    final phrase = switch (intent) {
      RacePhaseIntent.holdBack => l10n.ttsPhaseHoldBack,
      RacePhaseIntent.settle => l10n.ttsPhaseSettle,
      RacePhaseIntent.race => l10n.ttsPhaseRace,
      RacePhaseIntent.even => l10n.ttsPhaseEven,
    };
    var text = l10n.ttsPhaseStart(index, total, phrase);
    if (targetPaceSecPerKm != null && targetPaceSecPerKm > 0) {
      text =
          '$text ${l10n.ttsPhaseTargetPace(formatPaceTailUtterance(targetPaceSecPerKm, unit, tag))}';
    }
    await _say(text);
  }

  /// Announce a structured-workout step transition. Reuses the same
  /// TTS engine the splits cues use; failures are swallowed by the
  /// caller's try/catch (layered-resilience contract). [unit] is the
  /// user's distance preference so the spoken distance + pace match
  /// what they see on screen ("Warmup. 1 mile at 8 minutes per mile"
  /// vs "Warmup. 1.6 kilometres at 5 minutes per kilometre").
  Future<void> announceWorkoutStepTransition(
    WorkoutStep step,
    DistanceUnit unit,
  ) async {
    await _init();
    await _applyLanguage();
    await _say(formatWorkoutStepUtterance(step, unit, activeLocaleTag));
  }

  /// In-step progress cue — see [workoutStepProgressUtterance].
  Future<void> announceWorkoutStepProgress(
      StepProgressKind kind, DistanceUnit unit) async {
    await _init();
    await _applyLanguage();
    await _say(workoutStepProgressUtterance(kind, unit, activeLocaleTag));
  }

  /// Pace-drift nudge — see [workoutPaceDriftUtterance].
  Future<void> announceWorkoutPaceDrift(
      PaceDriftEvent e, DistanceUnit unit) async {
    await _init();
    await _applyLanguage();
    await _say(workoutPaceDriftUtterance(e, unit, activeLocaleTag));
  }

  /// Final cue when the last step's auto-advance fires.
  Future<void> announceWorkoutComplete() async {
    await _init();
    await _applyLanguage();
    await _say(ttsL10n(activeLocaleTag).ttsWorkoutComplete);
  }

  /// Speak a guided-run cue fired by the recorder — QUEUED, unlike the
  /// preview path below.
  ///
  /// A guided run fires on fixed time marks (0:00, 5:00, 10:00 ...), so its
  /// cues land on the same tick as a split, an off-route warning or a cut-off
  /// catch-up. [speakGuidedCue]'s `stop()` would cut one of those off
  /// mid-word, so the recording path rides the engine's queue mode
  /// ([ttsQueueModeFor]) like every other run cue instead.
  Future<void> announceGuidedCue(String text) async {
    await _init();
    await _applyLanguage();
    await _say(text);
  }

  /// Speak an arbitrary guided-run cue, replacing anything in flight.
  ///
  /// This is the one cue that must interrupt rather than queue: it backs the
  /// library's per-cue preview button, and tapping down a list should play
  /// the cue you just tapped, not enqueue every one you tried. Run cues want
  /// the opposite ([ttsQueueModeFor]), so the interruption is explicit here
  /// instead of riding on the engine's queue mode — which differs by
  /// platform.
  Future<void> speakGuidedCue(String text) async {
    await _init();
    await _applyLanguage();
    try {
      _queue.clear();
      await _tts.stop();
    } catch (e) {
      debugPrint('audio_cues.speakGuidedCue stop failed: $e');
    }
    await _tts.speak(spokenUnits(text, activeLocaleTag), focus: true);
  }

  /// A follow-along session's line for the step it is on: replaces whatever
  /// is being said, so a skip never leaves the old movement talking. It goes
  /// through the queue so [countSessionStep] knows it is still being said.
  Future<void> speakSessionStep(String text) => _sessionLine(() async {
        if (!_queue.isEmpty) await stop();
        _queue.add(() => text);
      });

  /// One number of a follow-along countdown. It waits for the line before it
  /// and is dropped once the next number is due, so a count is never spoken
  /// late and never cuts a movement's name off.
  Future<void> countSessionStep(int seconds) => _sessionLine(() async =>
      _queue.add(() => '$seconds',
          keepFor: const Duration(milliseconds: 800)));

  Future<void> _sessionLines = Future.value();

  // One after the other: the first line sets the engine up, and the count
  // that follows on the same tick must not get in ahead of it.
  Future<void> _sessionLine(Future<void> Function() add) {
    final line = _sessionLines.then((_) async {
      await _init();
      await add();
    });
    _sessionLines = line.catchError((Object _) {});
    return line;
  }

  /// Speak a Drive this course note or status line
  /// (docs/features/course_drive.md), queued like every run cue so a note
  /// landing on a leg-done line never cuts it off. The ducking set up in
  /// [_init] is what lets it talk over Google Maps' own prompts without
  /// pausing them. The caller wraps it: a failure never stops the drive.
  Future<void> announceDriveText(String text) async {
    await _init();
    await _applyLanguage();
    await _say(text);
  }

  Future<void> stop() async {
    _queue.clear();
    await _tts.stop();
  }
}
