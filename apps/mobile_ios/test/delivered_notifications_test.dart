import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/delivered_notifications.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(
      deliveredNotificationsChannel, null));

  test('asks the platform to clear', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(deliveredNotificationsChannel,
        (call) async {
      calls.add(call.method);
      return null;
    });
    await clearDeliveredNotifications();
    expect(calls, ['clear']);
  });

  test('a platform that cannot does not throw into the sign-out', () async {
    await expectLater(clearDeliveredNotifications(), completes);
    messenger.setMockMethodCallHandler(deliveredNotificationsChannel,
        (_) async => throw PlatformException(code: 'x'));
    await expectLater(clearDeliveredNotifications(), completes);
  });
}
