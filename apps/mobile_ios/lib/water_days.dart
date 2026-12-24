import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:uuid/uuid.dart';

import 'backend_timeout.dart';
import 'diary_day.dart';
import 'water_move.dart';
import 'water_queue.dart';

const kWaterQueuePrefix = 'water_queue_';
const kWaterSeenPrefix = 'water_seen_';
const _seenDays = 7;

class _Account {
  _Account(this.uid);

  final String uid;

  /// Taps the server has not confirmed, oldest first.
  List<WaterTap> queue = [];

  /// Counts the account answered, or stood in for when it could not be read.
  final Map<String, int> saved = {};

  /// The last count answered per day, kept across launches.
  Map<String, int> seen = {};

  /// Counts this phone held before the account did.
  final Map<String, int> device = {};
  final Set<String> failed = {};

  bool opened = false;
  Future<void>? opening;
  Future<bool>? sending;
  Future<void> last = Future.value();

  /// The last send could not get a tap through.
  bool held = false;
  bool refused = false;

  /// Signed out since: nothing of it may be shown, written or sent again.
  bool dropped = false;
}

/// The water counts the diary shows, one per day, and the taps still waiting
/// to reach the account (decisions § 3121).
///
/// Signed in, a tap is stored on the phone before it is sent, and leaves the
/// queue only when the server has counted it or refused it for its content.
/// Reads and sends of one account run one after another, so a read cannot
/// return a total from before a tap it raced, and a reply only changes the day
/// it was sent for. Signed out, the count stays on the phone.
///
/// Nothing here throws but a signed-out [change] the phone could not store.
class WaterDays extends ChangeNotifier {
  @visibleForTesting
  WaterDays(this._api);

  /// The app's one instance for [api], so two screens or a sync never send
  /// the same account's taps side by side.
  factory WaterDays.of(ApiClient? api) =>
      api == null ? WaterDays(null) : _byApi[api] ??= WaterDays(api);

  static final Expando<WaterDays> _byApi = Expando();

  final ApiClient? _api;
  _Account? _current;
  final Map<String, int> _anon = {};
  final Set<String> _anonFailed = {};

  /// Storage runs in turn, so an older queue is never written over a newer
  /// one and nothing is written after [clear].
  Future<void> _io = Future.value();

  Future<T> _stored<T>(Future<T> Function(SharedPreferences prefs) op) {
    final run = _io.then((_) async => op(await SharedPreferences.getInstance()));
    _io = run.then((_) {}, onError: (_) {});
    return run;
  }

  _Account? get _account {
    final uid = _api?.userId;
    if (uid == null) return null;
    final current = _current;
    if (current != null && current.uid == uid) return current;
    current?.dropped = true;
    return _current = _Account(uid);
  }

  bool _live(_Account a) => !a.dropped && _api?.userId == a.uid;

  /// Null until the day's count is known.
  int? mlOf(String day) {
    final a = _account;
    if (a == null) return _anon[day];
    return shownWaterMl(a.saved[day], a.queue, day);
  }

  /// The day's count could not be read and no earlier one is known.
  bool failedOf(String day) =>
      (_account?.failed ?? _anonFailed).contains(day);

  /// A tap of this day could not be sent and waits on the phone.
  bool waitingOf(String day) {
    final a = _account;
    return a != null && a.held && a.queue.any((t) => t.day == day);
  }

  /// Whether a tap was refused since this was last asked.
  bool takeRefused() {
    final a = _account;
    if (a == null || !a.refused) return false;
    a.refused = false;
    return true;
  }

  static String _anonKey(String day) => 'water_ml_anon_${waterDayKey(day)}';

  /// Resolves whether the count shown now is the account's own, read just now.
  Future<bool> load(String day) async {
    final a = _account;
    if (a == null) {
      try {
        _anon[day] = await _stored((p) async => p.getInt(_anonKey(day)) ?? 0);
        _anonFailed.remove(day);
      } catch (e) {
        debugPrint('water: read failed: ${safeErrorLabel(e)}');
        if (_anon[day] == null) _anonFailed.add(day);
      }
      notifyListeners();
      return false;
    }
    await send();
    return _inTurn(a, () => _read(a, day));
  }

  /// Shows the change at once and saves it.
  Future<void> change(String day, int deltaMl) async {
    final a = _account;
    if (a == null) {
      _anon[day] = await _stored((prefs) async {
        final key = _anonKey(day);
        final total = math.max(0, (prefs.getInt(key) ?? 0) + deltaMl);
        await prefs.setInt(key, total);
        return total;
      });
      notifyListeners();
      return;
    }
    final tap = WaterTap(
      id: const Uuid().v4(),
      day: day,
      deltaMl: deltaMl,
      at: DateTime.now().toUtc().toIso8601String(),
    );
    if (!a.opened) await _open(a);
    if (a.dropped) return;
    a.queue = [...a.queue, tap];
    notifyListeners();
    unawaited(_storeQueue(a));
    await send();
  }

  /// Sends the waiting taps, oldest first, one at a time, and stops at the
  /// first the server does not answer. Resolves whether it answered any.
  Future<bool> send() {
    final a = _account;
    if (a == null) return Future.value(false);
    return a.sending ??= _inTurn(a, () => _sendAll(a));
  }

  /// Drops every account's taps and remembered counts from the phone: the
  /// departing account's are not the next one's to see or send.
  Future<void> clear() async {
    _current?.dropped = true;
    _current = null;
    notifyListeners();
    try {
      await _stored((prefs) async {
        for (final key in prefs.getKeys().toList()) {
          if (key.startsWith(kWaterQueuePrefix) ||
              key.startsWith(kWaterSeenPrefix)) {
            await prefs.remove(key);
          }
        }
      });
    } catch (e) {
      debugPrint('water: clear failed: ${safeErrorLabel(e)}');
    }
  }

  Future<T> _inTurn<T>(_Account a, Future<T> Function() op) {
    final run = a.last.then((_) => op());
    a.last = run.then((_) {}, onError: (_) {});
    return run;
  }

  /// A failed read is tried again by the next call; until one works nothing
  /// is written, so taps stored by an earlier launch are not overwritten.
  Future<void> _open(_Account a) => a.opening ??= _stored((prefs) async {
        final stored = parseWaterQueue(prefs.getString('$kWaterQueuePrefix${a.uid}'));
        a.queue = [...stored, ...a.queue];
        a.seen = {
          ..._parseSeen(prefs.getString('$kWaterSeenPrefix${a.uid}')),
          ...a.seen,
        };
        a.opened = true;
      }).catchError((Object e) {
        a.opening = null;
        debugPrint('water: stored taps not read: ${safeErrorLabel(e)}');
      });

  static Map<String, int> _parseSeen(String? raw) {
    if (raw == null) return {};
    try {
      final decoded = jsonDecode(raw);
      return {
        if (decoded is Map<String, dynamic>)
          for (final MapEntry(:key, :value) in decoded.entries)
            if (value is int) key: value,
      };
    } on FormatException {
      return {};
    }
  }

  Future<void> _store(_Account a, String prefix, String Function() value) async {
    try {
      await _stored((prefs) async {
        if (a.dropped || !a.opened) return;
        await prefs.setString('$prefix${a.uid}', value());
      });
    } catch (e) {
      debugPrint('water: not stored: ${safeErrorLabel(e)}');
    }
  }

  Future<void> _storeQueue(_Account a) =>
      _store(a, kWaterQueuePrefix, () => jsonEncode(a.queue));

  void _remember(_Account a, Map<String, int> counts) {
    final all = {...a.seen, ...counts};
    final days = all.keys.toList()..sort();
    a.seen = {
      for (final day in days.skip(math.max(0, days.length - _seenDays)))
        day: all[day]!,
    };
    unawaited(_store(a, kWaterSeenPrefix, () => jsonEncode(a.seen)));
  }

  void _answered(_Account a, String day, int ml) {
    a.saved[day] = ml;
    a.failed.remove(day);
    _remember(a, {day: ml});
  }

  /// The best this phone knows without the account.
  int? _known(_Account a, String day) {
    final saved = a.saved[day];
    if (saved != null) return saved;
    final seen = a.seen[day], device = a.device[day];
    if (seen == null || device == null) return seen ?? device;
    return math.max(seen, device);
  }

  /// This phone's own counts go to the account before any tap does: the
  /// import keeps the larger count of a day, so a tap counted first would be
  /// lost under them. Resolves false when they still have to go.
  Future<bool> _move(_Account a, ApiClient api) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final days = deviceWaterFor(
          a.uid, {for (final k in prefs.getKeys()) k: prefs.get(k)}).days;
      a.device.addAll(days);
      await moveDeviceWater(prefs, a.uid,
          (days) => api.importDeviceWater(days).timeout(kBackendLoadTimeout));
      if (days.isNotEmpty && !a.dropped) {
        _remember(a, {
          for (final MapEntry(:key, :value) in days.entries)
            key: math.max(value, a.seen[key] ?? 0),
        });
      }
      return true;
    } catch (e) {
      debugPrint('water: move failed: ${safeErrorLabel(e)}');
      return e is PostgrestException && waterTapRefused(e.code);
    }
  }

  Future<bool> _sendAll(_Account a) async {
    var answered = false;
    try {
      await _open(a);
      if (!_live(a)) return false;
      final fresh =
          dropStaleTaps(a.queue, DateTime.now().toUtc().toIso8601String());
      if (fresh.length != a.queue.length) {
        a.queue = fresh;
        unawaited(_storeQueue(a));
      }
      if (a.queue.isEmpty) {
        a.held = false;
        return false;
      }
      final api = _api!;
      if (!await _move(a, api)) {
        a.held = true;
        return false;
      }
      while (a.queue.isNotEmpty) {
        await _io;
        if (!_live(a)) return answered;
        final tap = a.queue.first;
        int? total;
        try {
          total = await api
              .adjustWaterIntake(tap.day, tap.deltaMl, tap.id)
              .timeout(kBackendLoadTimeout);
        } catch (e) {
          debugPrint('water: tap not saved: ${safeErrorLabel(e)}');
          if (e is! PostgrestException || !waterTapRefused(e.code)) {
            a.held = true;
            return answered;
          }
        }
        if (a.dropped) return true;
        answered = true;
        a.queue = removeTap(a.queue, tap.id);
        unawaited(_storeQueue(a));
        if (total == null) {
          a.refused = true;
        } else {
          _answered(a, tap.day, total);
        }
        notifyListeners();
      }
      a.held = false;
      return answered;
    } catch (e) {
      debugPrint('water: send failed: ${safeErrorLabel(e)}');
      return answered;
    } finally {
      // Before anything else can run: a tap made from here on starts its own.
      a.sending = null;
      if (!a.dropped) notifyListeners();
    }
  }

  Future<bool> _read(_Account a, String day) async {
    await _open(a);
    if (!_live(a)) return false;
    final api = _api!;
    // A tap that got no answer may have landed, and a fresh total would then
    // count it again under the waiting one.
    final unsure = a.held && a.queue.any((t) => t.day == day);
    try {
      final known = unsure ? _known(a, day) : null;
      if (known != null) {
        a.saved[day] = known;
        a.failed.remove(day);
        return false;
      }
      await _move(a, api);
      final ml = await api.fetchWaterIntake(day).timeout(kBackendLoadTimeout);
      if (!_live(a)) return false;
      _answered(a, day, ml ?? 0);
      if (unsure) unawaited(send());
      return true;
    } catch (e) {
      debugPrint('water: read failed: ${safeErrorLabel(e)}');
      if (a.dropped) return false;
      final known = _known(a, day);
      if (known == null) {
        a.failed.add(day);
      } else {
        a.saved[day] = known;
        a.failed.remove(day);
      }
      return false;
    } finally {
      if (!a.dropped) notifyListeners();
    }
  }
}

/// The WorkManager wake's send. It writes nothing: it runs in its own isolate
/// with its own copy of the preferences, and storing a shorter queue from
/// there could drop a tap the app has just added. The app sends the same taps
/// again when it next opens, and the server counts each id once.
Future<void> sendWaitingWater(ApiClient api) async {
  final uid = api.userId;
  if (uid == null) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  // Counts still to be moved go first, and the app moves those.
  if (prefs.getKeys().any((k) => k.startsWith('water_ml_${uid}_'))) return;
  final waiting = dropStaleTaps(
    parseWaterQueue(prefs.getString('$kWaterQueuePrefix$uid')),
    DateTime.now().toUtc().toIso8601String(),
  );
  for (final tap in waiting) {
    if (api.userId != uid) return;
    try {
      await api
          .adjustWaterIntake(tap.day, tap.deltaMl, tap.id)
          .timeout(kBackendLoadTimeout);
    } on PostgrestException catch (e) {
      if (!waterTapRefused(e.code)) rethrow;
    }
  }
}
