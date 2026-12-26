package com.threkir.app

import android.app.NotificationManager
import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/// Empties the shade at sign-out: a message's text stays there for the next
/// person otherwise. An ongoing notification is a recording, or background
/// work, and stays. Dart side: `clearDeliveredNotifications` over
/// `run_app/delivered_notifications`.
class DeliveredNotificationsBridge(private val context: Context, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler {

    private val methodChannel = MethodChannel(messenger, "run_app/delivered_notifications")

    init {
        methodChannel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "clear") {
            result.notImplemented()
            return
        }
        val manager = context.getSystemService(NotificationManager::class.java)
        for (shown in manager.activeNotifications) {
            if (!shown.isOngoing) manager.cancel(shown.tag, shown.id)
        }
        result.success(null)
    }
}
