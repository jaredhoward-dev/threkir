import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'session_resume.dart';

/// The follow-along runner's in-progress record, one per user, keyed by user
/// id so a shared phone never offers one person's session to another. The
/// wire shape and its validation are session_resume.dart's; this is only the
/// storage. Every call swallows its own failure: resume is an auxiliary layer
/// and must never break the runner (L4).
class SessionResumeStore {
  const SessionResumeStore();

  static const String keyPrefix = 'session_resume.';

  static String keyFor(String userId) => '$keyPrefix$userId';

  Future<SessionResumeRecord?> load(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return parseResume(prefs.getString(keyFor(userId)));
    } catch (e) {
      debugPrint('session resume read failed: $e');
      return null;
    }
  }

  Future<void> save(String userId, SessionResumeRecord record) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(keyFor(userId), serializeResume(record));
    } catch (e) {
      debugPrint('session resume write failed: $e');
    }
  }

  Future<void> clear(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(keyFor(userId));
    } catch (e) {
      debugPrint('session resume clear failed: $e');
    }
  }
}
