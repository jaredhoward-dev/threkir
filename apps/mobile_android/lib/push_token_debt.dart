import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'delivered_notifications.dart';

/// This phone's push token still belongs to an account that signed out
/// (decisions § 3421). Deleting the token needs a connection, and until it is
/// gone the server goes on sending that account's messages here. Kept on disk
/// so a later start, or the background task, can finish it.
class PushTokenDebt {
  static const prefsKey = 'push_token_deletion_owed';

  static const _deleteTimeout = Duration(seconds: 20);

  /// For a note that could not be written: this process still knows.
  static bool _owedHere = false;

  static Future<void> owe() async {
    _owedHere = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(prefsKey, true);
    } catch (e) {
      debugPrint('Push token deletion not noted: $e');
    }
  }

  static Future<bool> owed() async {
    if (_owedHere) return true;
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(prefsKey) ?? false;
    } catch (e) {
      debugPrint('Push token note not read: $e');
      return false;
    }
  }

  /// Delete the token if that is owed, and take what it brought meanwhile out
  /// of the shade. True when nothing is owed any more.
  static Future<bool> settle(Future<bool> Function() deleteToken) async {
    if (!await owed()) return true;
    try {
      if (!await deleteToken().timeout(_deleteTimeout)) return false;
      await clearDeliveredNotifications();
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(prefsKey);
      _owedHere = false;
      return true;
    } catch (e) {
      debugPrint('Push token not deleted: $e');
      return false;
    }
  }

  static const _portName = 'push_token_debt.deleted';

  /// [settle] for the background task, which has no lock on the token: the app
  /// may have settled the debt and registered a new one for the next account
  /// meanwhile, and that is then the one deleted here. So the app is told once
  /// the deletion has ended, however it did (decisions § 3540).
  static Future<bool> settleInBackground(
    Future<bool> Function() deleteToken,
  ) =>
      settle(() => deleteToken().whenComplete(
          () => IsolateNameServer.lookupPortByName(_portName)?.send(null)));

  /// Calls [heard] after every deletion the background task makes while the
  /// app runs. Answers how to stop.
  static void Function() onBackgroundDeletion(void Function() heard) {
    final port = ReceivePort()..listen((_) => heard());
    IsolateNameServer.removePortNameMapping(_portName);
    IsolateNameServer.registerPortWithName(port.sendPort, _portName);
    return () {
      if (IsolateNameServer.lookupPortByName(_portName) == port.sendPort) {
        IsolateNameServer.removePortNameMapping(_portName);
      }
      port.close();
    };
  }

  @visibleForTesting
  static void forgetForTest() => _owedHere = false;
}
