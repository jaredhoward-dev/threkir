package com.threkir.app

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Lowers other audio from the first spoken cue waiting to the last. The
/// speech plugin asks for focus per utterance and gives it back after each, so
/// music rose and fell between two cues. Dart side: `lib/speech_focus.dart`
/// over `run_app/speech_focus`.
///
/// `hold` names the longest the utterance can take, and the focus is given
/// back after it whatever happens: a completion the engine never reports must
/// not leave the runner's music low.
class SpeechFocusBridge(context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val audio = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private val giveBack = Runnable { release() }
    private val request =
        AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
            )
            .build()

    init {
        MethodChannel(messenger, "run_app/speech_focus").setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hold" -> {
                handler.removeCallbacks(giveBack)
                val granted =
                    audio.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
                val longestMs = (call.arguments as? Number)?.toLong() ?: 0L
                if (granted) handler.postDelayed(giveBack, longestMs)
                result.success(granted)
            }
            "release" -> {
                release()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun release() {
        handler.removeCallbacks(giveBack)
        audio.abandonAudioFocusRequest(request)
    }
}
