import 'dart:isolate';
import 'dart:math';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'delivered_notifications.dart';

/// This phone's push token still belongs to an account that signed out
/// (decisions § 3421). Deleting the token needs a connection, and until it is
/// gone the server goes on sending that account's messages here. Kept on disk
/// so a later start, or the background task, can finish it.
class PushTokenDebt {
  static const _key = 'push_token_deletion_owed';

  /// Every sign-out writes a note under a key of its own, so a deletion that
  /// began before a sign-out cannot take that sign-out's note with it
  /// (decisions § 3622). The bare key is a note from before that.
  static bool isNote(String key) => key == _key || key.startsWith('$_key.');

  static const _deleteTimeout = Duration(seconds: 20);

  /// For a note that could not be written: this process still knows.
  static final _owedHere = <String>{};

  static Future<void> owe() async {
    final id = '${DateTime.now().microsecondsSinceEpoch}'
        '.${Random().nextInt(1 << 32)}';
    _owedHere.add(id);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('$_key.$id', true);
      // A deletion that began after this sign-out and ended before the note
      // landed has paid for it: the note would only buy a second deletion.
      if (!_owedHere.contains(id)) await prefs.remove('$_key.$id');
    } catch (e) {
      debugPrint('Push token deletion not noted: $e');
    }
  }

  /// [fromDisk] is for the background task, which writes no note itself and
  /// so cannot know of one written since it last read.
  static Future<bool> owed({bool fromDisk = false}) async =>
      _owedHere.isNotEmpty || (await _noted(fromDisk: fromDisk)).isNotEmpty;

  static Future<Set<String>> _noted({bool fromDisk = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // The background task may have cleared a note this isolate still
      // caches. With none cached the app has nothing to check, and a reload
      // can drop another store's write made while it runs from the cache.
      if (fromDisk || prefs.getKeys().any(isNote)) await prefs.reload();
      return prefs.getKeys().where(isNote).toSet();
    } catch (e) {
      debugPrint('Push token note not read: $e');
      return const {};
    }
  }

  /// Delete the token if that is owed, and take what it brought meanwhile out
  /// of the shade. Only the sign-outs noted before the deletion began are
  /// settled by it. True when nothing is owed any more.
  static Future<bool> settle(Future<bool> Function() deleteToken) async {
    final here = _owedHere.toSet();
    final noted = await _noted();
    if (here.isEmpty && noted.isEmpty) return true;
    try {
      if (!await deleteToken().timeout(_deleteTimeout)) return false;
      await clearDeliveredNotifications();
      final prefs = await SharedPreferences.getInstance();
      for (final key in noted) {
        await prefs.remove(key);
      }
      _owedHere.removeAll(here);
      return !await owed();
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
  static void forgetForTest() => _owedHere.clear();
}
