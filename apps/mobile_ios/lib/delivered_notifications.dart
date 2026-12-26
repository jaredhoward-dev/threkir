import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel deliveredNotificationsChannel =
    MethodChannel('run_app/delivered_notifications');

/// Take this app's notifications out of the shade and off the lock screen: a
/// message's text and sender stay there after a sign-out otherwise. A
/// recording's own notification stays. Never throws.
Future<void> clearDeliveredNotifications() async {
  try {
    await deliveredNotificationsChannel.invokeMethod<void>('clear');
  } catch (e) {
    debugPrint('Delivered notifications not cleared: $e');
  }
}
