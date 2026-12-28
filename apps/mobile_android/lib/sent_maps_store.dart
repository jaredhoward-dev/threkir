import 'package:api_client/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [SentMaps] in the preferences, a key for each map: the app and the
/// background sync, an isolate of its own, never write over each other's. The
/// account's id is in the key, so erasing the account takes it
/// (`eraseAccountPrefs`).
class SentMapsStore implements SentMaps {
  const SentMapsStore();

  static String _prefix(String userId) => 'sent_map_${userId}_';

  @override
  Future<void> sent(String userId, String runId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('${_prefix(userId)}$runId', true);
  }

  @override
  Future<Set<String>> sentBy(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final prefix = _prefix(userId);
    return {
      for (final key in prefs.getKeys())
        if (key.startsWith(prefix)) key.substring(prefix.length),
    };
  }

  @override
  Future<void> settled(String userId, Iterable<String> runIds) async {
    final prefs = await SharedPreferences.getInstance();
    for (final id in runIds) {
      await prefs.remove('${_prefix(userId)}$id');
    }
  }
}
