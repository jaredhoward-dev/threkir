import 'dart:async' show Timer, unawaited;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Keeps the runner's music lowered from the first waiting cue to the last.
///
/// `flutter_tts` lowers it for one utterance at a time: on Android it asks for
/// audio focus with each `speak` and gives it back at the end of each, and on
/// iOS it closes the audio session after each, so music came back up between
/// two cues and down again. Here the focus is the app's own on Android
/// (`SpeechFocusBridge.kt`), and on iOS the session is left open until
/// [release].
///
/// An L4 auxiliary effect: a failure is logged, and the cue is still spoken.
class SpeechFocus {
  SpeechFocus(this._tts, {bool? isAndroid, bool? isIOS})
      : _isAndroid = isAndroid ?? Platform.isAndroid,
        _isIOS = isIOS ?? Platform.isIOS;

  static const channelName = 'run_app/speech_focus';
  static const _channel = MethodChannel(channelName);

  final FlutterTts _tts;
  final bool _isAndroid;
  final bool _isIOS;
  Timer? _limit;

  /// Stop the iOS plugin closing the session at the end of each utterance.
  /// Before the first cue.
  Future<void> prepare() async {
    if (!_isIOS) return;
    try {
      await _tts.autoStopSharedSession(false);
    } catch (e) {
      debugPrint('speech focus prepare failed: $e');
    }
  }

  /// Lower other audio, or keep it lowered, for an utterance that takes at
  /// most [longest]. It comes back up by itself after that (natively on
  /// Android, on a timer here on iOS), so a completion the engine never reports
  /// cannot leave the music low for the rest of the run. False when it was not granted here and the
  /// plugin should ask for it.
  Future<bool> hold(Duration longest) async {
    if (_isIOS) {
      _limit?.cancel();
      _limit = Timer(longest, () => unawaited(release()));
    }
    if (!_isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('hold', longest.inMilliseconds) ??
          false;
    } catch (e) {
      debugPrint('speech focus hold failed: $e');
      return false;
    }
  }

  /// Nothing more to say: other audio comes back up.
  Future<void> release() async {
    _limit?.cancel();
    _limit = null;
    try {
      if (_isAndroid) await _channel.invokeMethod<void>('release');
      if (_isIOS) await _tts.setSharedInstance(false);
    } catch (e) {
      debugPrint('speech focus release failed: $e');
    }
  }
}
