import 'package:api_client/api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/goals.dart';
import '../lib/preferences.dart';
import '../lib/settings_sync.dart';

Future<Preferences> freshPrefs() async {
  SharedPreferences.setMockInitialValues({});
  final p = Preferences();
  await p.init();
  return p;
}

class _MemCache implements SettingsCache {
  final Map<String, Map<String, dynamic>> universal = {};
  final Map<String, Map<String, dynamic>> device = {};

  @override
  Map<String, dynamic>? readUniversal(String userId) => universal[userId];
  @override
  Map<String, dynamic>? readDevice(String userId, String deviceId) =>
      device['$userId/$deviceId'];
  @override
  Future<void> writeUniversal(String userId, Map<String, dynamic> prefs) async =>
      universal[userId] = prefs;
  @override
  Future<void> writeDevice(
          String userId, String deviceId, Map<String, dynamic> prefs) async =>
      device['$userId/$deviceId'] = prefs;
  @override
  List<PendingSettingsChange> readPending(String userId, String deviceId) =>
      const [];
  @override
  Future<void> appendPending(
      String userId, String deviceId, PendingSettingsChange change) async {}
  @override
  Future<void> clearPending(String userId, String deviceId) async {}
  @override
  Future<void> replacePending(String userId, String deviceId,
      List<PendingSettingsChange> queue) async {}
  @override
  Future<void> dropUser(String userId) async {
    universal.remove(userId);
    device.removeWhere((k, _) => k.startsWith('$userId/'));
  }
}

class _FakeSettingsService implements SettingsService {
  _FakeSettingsService(
      {this.universalBag = const <String, dynamic>{},
      this.deviceBag = const <String, dynamic>{},
      this.serverHydrated = true});

  final Map<String, dynamic> universalBag;
  final Map<String, dynamic> deviceBag;
  final bool serverHydrated;
  final List<Map<String, dynamic>> universalWrites = [];
  final List<Map<String, dynamic>> deviceWrites = [];

  @override
  Map<String, dynamic> get universal => universalBag;
  @override
  Map<String, dynamic> get device => deviceBag;
  @override
  Map<String, dynamic>? get universalBeforeLoad => null;
  @override
  bool get isServerHydrated => serverHydrated;
  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    universalWrites.add(changes);
  }

  @override
  Future<void> updateDevice(Map<String, dynamic> changes) async {
    deviceWrites.add(changes);
  }

  int loads = 0;
  @override
  Future<SettingsService> load() async {
    loads++;
    return this;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A settings service over a pretend server: [load] copies [server], a write
/// merges into both, as `merge_my_settings` does.
class _BagService implements SettingsService {
  _BagService(this.server,
      {this.hydrated = true, this.deviceBag = const <String, dynamic>{}});

  Map<String, dynamic> server;
  bool hydrated;
  final Map<String, dynamic> deviceBag;
  Future<void> Function()? onLoad;
  bool refuseNext = false;
  Map<String, dynamic>? heldInstead;
  late Map<String, dynamic> _bag = Map.of(server);
  Map<String, dynamic>? before;
  final List<Map<String, dynamic>> writes = [];

  @override
  Map<String, dynamic>? get universalBeforeLoad => before;

  @override
  Map<String, dynamic> get universal => _bag;
  @override
  Map<String, dynamic> get device => deviceBag;
  @override
  bool get isServerHydrated => hydrated;
  @override
  T? effective<T>(String key, {T? fallback}) =>
      (deviceBag[key] ?? _bag[key] ?? fallback) as T?;

  @override
  Future<SettingsService> load() async {
    await onLoad?.call();
    before = Map.of(_bag);
    if (hydrated) _bag = Map.of(server);
    return this;
  }

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    final held = heldInstead;
    if (held != null) {
      _bag = server = held;
      throw SettingsNotAppliedException([...changes.keys]);
    }
    if (refuseNext) {
      refuseNext = false;
      throw Exception('refused');
    }
    writes.add(changes);
    _bag = SettingsService.applyPrefsChanges(_bag, changes);
    server = _bag;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Decisions § 2656: the phone tells the Wear watch its voice switches only
  // once it knows them; an absent key means "on" only in a bag the server
  // returned, not in a cache-only load after a reinstall.
  group('voice values known to the phone', () {
    test('a server-hydrated sign-in makes them known', () async {
      final prefs = await freshPrefs();
      expect(prefs.audioCuesKnown, isFalse);
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => _FakeSettingsService(),
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      expect(prefs.audioCuesKnown, isTrue);
      expect(prefs.voiceCueKnown(VoiceCue.parkCourse), isTrue);
    });

    test('a load the server did not return leaves them unknown', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async =>
            _FakeSettingsService(serverHydrated: false),
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      expect(svc.synced, isTrue);
      expect(prefs.audioCuesKnown, isFalse);
      expect(prefs.voiceCueKnown(VoiceCue.parkCourse), isFalse);
    });

    test('a value a bag names is known even unhydrated', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => _FakeSettingsService(
            universalBag: {SettingsKeys.voiceFeedbackEnabled: false},
            serverHydrated: false),
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      expect(prefs.audioCues, isFalse);
      expect(prefs.audioCuesKnown, isTrue);
    });

    // The applyVoiceCueTypes path: what decides whether `park_course_voice`
    // reaches the Wear watch before a server-hydrated sync.
    test('a per-cue value a bag names is known even unhydrated', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => _FakeSettingsService(universalBag: {
          SettingsKeys.voiceCueTypes: {VoiceCue.parkCourse: false},
        }, serverHydrated: false),
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      expect(prefs.voiceCueEnabled(VoiceCue.parkCourse), isFalse);
      expect(prefs.voiceCueKnown(VoiceCue.parkCourse), isTrue);
      expect(prefs.audioCuesKnown, isFalse, reason: 'the bag named no master');
    });

    test('a bag that does not name park_course leaves it unknown', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => _FakeSettingsService(universalBag: {
          SettingsKeys.voiceCueTypes: {VoiceCue.splits: false},
        }, serverHydrated: false),
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      expect(prefs.voiceCueKnown(VoiceCue.splits), isTrue);
      expect(prefs.voiceCueKnown(VoiceCue.parkCourse), isFalse);
    });
  });

  group('time_zone sync on sign-in (issue #1182)', () {
    Future<_FakeSettingsService> signIn(
        Map<String, dynamic> bag, Future<String?> Function() reader) async {
      final fake = _FakeSettingsService(universalBag: bag);
      final svc = SettingsSyncService(
        preferences: await freshPrefs(),
        serviceLoader: () async => fake,
        timeZoneReader: reader,
      );
      await svc.onSignedIn();
      expect(svc.synced, isTrue);
      return fake;
    }

    test('writes the device zone when the bag has none', () async {
      final fake = await signIn({}, () async => 'Pacific/Auckland');
      expect(fake.universalWrites, [
        {SettingsKeys.timeZone: 'Pacific/Auckland'},
      ]);
    });

    test('writes nothing over a bag the server did not return', () async {
      final fake = _FakeSettingsService(serverHydrated: false);
      final svc = SettingsSyncService(
        preferences: await freshPrefs(),
        serviceLoader: () async => fake,
        timeZoneReader: () async => 'Pacific/Auckland',
      );
      await svc.onSignedIn();
      expect(svc.synced, isTrue);
      expect(fake.universalWrites, isEmpty);
    });

    test('writes a changed zone, and nothing when it is unchanged', () async {
      final moved = await signIn(
          {SettingsKeys.timeZone: 'Europe/London'}, () async => 'America/Denver');
      expect(moved.universalWrites, [
        {SettingsKeys.timeZone: 'America/Denver'},
      ]);
      final stayed = await signIn(
          {SettingsKeys.timeZone: 'Europe/London'}, () async => 'Europe/London');
      expect(stayed.universalWrites, isEmpty);
    });

    test('an unknown device zone or a failing reader writes nothing and does '
        'not fail the sign-in', () async {
      expect((await signIn({}, () async => null)).universalWrites, isEmpty);
      expect(
          (await signIn({}, () async => throw StateError('no plugin')))
              .universalWrites,
          isEmpty);
    });
  });

  group('debugApplyUniversal', () {
    test('preferred_unit "mi" sets useMiles to true', () async {
      final prefs = await freshPrefs();
      expect(prefs.useMiles, isFalse);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.preferredUnit: 'mi'});

      expect(prefs.useMiles, isTrue);
    });

    test('preferred_unit "km" leaves useMiles=false (or flips back)',
        () async {
      final prefs = await freshPrefs();
      await prefs.setUseMiles(true);
      expect(prefs.useMiles, isTrue);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.preferredUnit: 'km'});

      expect(prefs.useMiles, isFalse);
    });

    test('non-string preferred_unit value is silently ignored', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.preferredUnit: 42});

      expect(prefs.useMiles, isFalse);
    });

    test('voice_split_pace_mode updates the local split pace mode', () async {
      final prefs = await freshPrefs();
      expect(prefs.splitPaceMode, SplitPaceMode.split);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.voiceSplitPaceMode: 'average'});

      expect(prefs.splitPaceMode, SplitPaceMode.average);
    });

    test('an unknown voice_split_pace_mode falls back to split', () async {
      final prefs = await freshPrefs();
      await prefs.setSplitPaceMode(SplitPaceMode.both);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.voiceSplitPaceMode: 'loud'});

      expect(prefs.splitPaceMode, SplitPaceMode.split);
    });

    test('default_activity_type updates the local default', () async {
      final prefs = await freshPrefs();
      expect(prefs.defaultActivityType, isNot('cycle'));
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.defaultActivityType: 'cycle'});

      expect(prefs.defaultActivityType, 'cycle');
    });

    test('empty default_activity_type string is rejected', () async {
      final prefs = await freshPrefs();
      final original = prefs.defaultActivityType;
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.defaultActivityType: ''});

      expect(prefs.defaultActivityType, original);
    });

    test('body_weight_kg overlays a positive value into local prefs',
        () async {
      // The run-detail calorie estimate reads `preferences.bodyWeightKg`
      // and falls through to 70 kg when unset. A user who set their
      // weight on /settings/account on web must see that value
      // reflected on mobile's calorie pill on next sign-in.
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.bodyWeightKg: 82.5});

      expect(prefs.bodyWeightKg, 82.5);
    });

    test('body_weight_kg of 0 / negative clears the local value (defensive)',
        () async {
      // A corrupted bag row must not poison the calorie path with a
      // zero weight (kcal = 0 × ... = 0). Clearing falls through to
      // the documented 70 kg default.
      final prefs = await freshPrefs();
      await prefs.setBodyWeightKg(80);
      expect(prefs.bodyWeightKg, 80);

      final svc = SettingsSyncService(preferences: prefs);
      svc.debugApplyUniversal({SettingsKeys.bodyWeightKg: 0});
      expect(prefs.bodyWeightKg, isNull);
    });

    test('body_weight_kg of non-numeric is silently ignored', () async {
      final prefs = await freshPrefs();
      await prefs.setBodyWeightKg(75);

      final svc = SettingsSyncService(preferences: prefs);
      svc.debugApplyUniversal({SettingsKeys.bodyWeightKg: 'eighty'});

      // Local value preserved — the bad bag value didn't clear it.
      expect(prefs.bodyWeightKg, 75);
    });

    test('privacy_default "public" overlays + flips newRunsArePublic',
        () async {
      // The user-flagged gap: setting was set in the UI but never
      // read at save time. The settings-sync overlay is the path
      // that carries the cloud value into local Preferences, and
      // `Preferences.newRunsArePublic` is what `run_screen` reads
      // to decide the saved-run visibility. Pin the chain.
      final prefs = await freshPrefs();
      expect(prefs.newRunsArePublic, isFalse);

      final svc = SettingsSyncService(preferences: prefs);
      svc.debugApplyUniversal({SettingsKeys.privacyDefault: 'public'});

      expect(prefs.privacyDefault, 'public');
      expect(prefs.newRunsArePublic, isTrue);
    });

    test('privacy_default "private" overlays + keeps newRunsArePublic false',
        () async {
      final prefs = await freshPrefs();
      await prefs.setPrivacyDefault('public');
      expect(prefs.newRunsArePublic, isTrue);

      final svc = SettingsSyncService(preferences: prefs);
      svc.debugApplyUniversal({SettingsKeys.privacyDefault: 'private'});

      expect(prefs.privacyDefault, 'private');
      expect(prefs.newRunsArePublic, isFalse);
    });

    test('privacy_default "followers" overlays but stays non-public', () async {
      // No DB column for followers-only yet (see Preferences test
      // group) — the overlay records the setter's value but
      // `newRunsArePublic` stays false until the schema grows.
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);
      svc.debugApplyUniversal({SettingsKeys.privacyDefault: 'followers'});

      expect(prefs.privacyDefault, 'followers');
      expect(prefs.newRunsArePublic, isFalse);
    });

    test('privacy_default of non-string is silently ignored', () async {
      final prefs = await freshPrefs();
      await prefs.setPrivacyDefault('public');

      final svc = SettingsSyncService(preferences: prefs);
      svc.debugApplyUniversal({SettingsKeys.privacyDefault: 42});

      // Local value preserved.
      expect(prefs.privacyDefault, 'public');
      expect(prefs.newRunsArePublic, isTrue);
    });

    test('empty bag is a no-op', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal(const {});

      expect(prefs.useMiles, isFalse);
      expect(prefs.goals, isEmpty);
    });

    test('unknown keys in the bag are ignored', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({
        'made_up_key': 'whatever',
        'another_unknown': 42,
      });

      expect(prefs.useMiles, isFalse);
    });
  });

  group('debugApplyDevice', () {
    test('voice_feedback_enabled true flips audioCues on', () async {
      final prefs = await freshPrefs();
      await prefs.setAudioCues(false);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({SettingsKeys.voiceFeedbackEnabled: true});

      expect(prefs.audioCues, isTrue);
    });

    test('voice_cue_types map overlays per-cue toggles, absent ids stay on',
        () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({
        SettingsKeys.voiceCueTypes: {
          VoiceCue.splits: false,
          VoiceCue.cutoffCatchUp: false,
          'future_unknown_cue': false,
          'not_a_bool': 'nope',
        },
      });

      expect(prefs.voiceCueEnabled(VoiceCue.splits), isFalse);
      expect(prefs.voiceCueEnabled(VoiceCue.cutoffCatchUp), isFalse);
      expect(prefs.voiceCueEnabled(VoiceCue.paceAlerts), isTrue);
      expect(prefs.voiceCueEnabled('future_unknown_cue'), isFalse);
      expect(prefs.voiceCueEnabled('not_a_bool'), isTrue);
    });

    test('a universal voice_cue_types map reaches the recorder', () async {
      // Web's settings page can only write the universal bag — the browser
      // is its own device row and never records — so a per-cue choice made
      // there is dead unless the universal overlay reads the key too.
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({
        SettingsKeys.voiceCueTypes: {VoiceCue.splits: false},
      });

      expect(prefs.voiceCueEnabled(VoiceCue.splits), isFalse);
      expect(prefs.voiceCueEnabled(VoiceCue.paceAlerts), isTrue);
    });

    test('a device voice_cue_types entry overrides the universal one',
        () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({
        SettingsKeys.voiceCueTypes: {
          VoiceCue.splits: false,
          VoiceCue.offRoute: false,
        },
      });
      svc.debugApplyDevice({
        SettingsKeys.voiceCueTypes: {VoiceCue.splits: true},
      });

      expect(prefs.voiceCueEnabled(VoiceCue.splits), isTrue);
      expect(prefs.voiceCueEnabled(VoiceCue.offRoute), isFalse);
    });

    test('a universal voice_feedback_enabled reaches the recorder', () async {
      // Web's master spoken-cues toggle can only write the universal bag —
      // the browser is its own device row and never records — so the choice
      // is dead unless the universal overlay reads the key too.
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.voiceFeedbackEnabled: false});

      expect(prefs.audioCues, isFalse);
    });

    test('a device voice_feedback_enabled overrides the universal one',
        () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.voiceFeedbackEnabled: false});
      svc.debugApplyDevice({SettingsKeys.voiceFeedbackEnabled: true});

      expect(prefs.audioCues, isTrue);
    });

    test('voice_feedback_enabled absent in both bags keeps the local default',
        () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal(const {});
      svc.debugApplyDevice(const {});

      expect(prefs.audioCues, isTrue);
    });

    test('non-bool universal voice_feedback_enabled is dropped, not coerced',
        () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyUniversal({SettingsKeys.voiceFeedbackEnabled: 'yes'});
      expect(prefs.audioCues, isTrue);

      await prefs.setAudioCues(false);
      svc.debugApplyUniversal({SettingsKeys.voiceFeedbackEnabled: 1});
      expect(prefs.audioCues, isFalse);
    });

    test('voice_cue_types merge keeps locally-toggled ids the bag omits',
        () async {
      final prefs = await freshPrefs();
      await prefs.setVoiceCueEnabled(VoiceCue.offRoute, false);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({
        SettingsKeys.voiceCueTypes: {VoiceCue.splits: false},
      });

      expect(prefs.voiceCueEnabled(VoiceCue.offRoute), isFalse);
      expect(prefs.voiceCueEnabled(VoiceCue.splits), isFalse);
    });

    test('voice_feedback_interval_km maps to splitIntervalMetres', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({SettingsKeys.voiceFeedbackIntervalKm: 1.5});

      expect(prefs.splitIntervalMetres, 1500);
    });

    test('voice_feedback_interval_km accepts integer-typed values', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({SettingsKeys.voiceFeedbackIntervalKm: 2});

      expect(prefs.splitIntervalMetres, 2000);
    });

    test('a stored interval no runner could follow is the activity default',
        () async {
      for (final km in [0, -5, 0.001]) {
        final prefs = await freshPrefs();
        await prefs.setSplitIntervalMetres(2000);
        SettingsSyncService(preferences: prefs)
            .debugApplyDevice({SettingsKeys.voiceFeedbackIntervalKm: km});
        expect(prefs.splitIntervalMetres, 0, reason: '$km km');
      }
    });

    test('non-bool voice_feedback_enabled is ignored', () async {
      final prefs = await freshPrefs();
      await prefs.setAudioCues(true);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({SettingsKeys.voiceFeedbackEnabled: 'yes'});

      expect(prefs.audioCues, isTrue);
    });

    test('keep_screen_on flag round-trips', () async {
      final prefs = await freshPrefs();
      await prefs.setKeepScreenOn(false);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({SettingsKeys.keepScreenOn: true});
      expect(prefs.keepScreenOn, isTrue);

      svc.debugApplyDevice({SettingsKeys.keepScreenOn: false});
      expect(prefs.keepScreenOn, isFalse);
    });

    test('haptic_feedback_enabled round-trips, a non-bool is dropped',
        () async {
      final prefs = await freshPrefs();
      expect(prefs.hapticFeedback, isTrue);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice({SettingsKeys.hapticFeedbackEnabled: false});
      expect(prefs.hapticFeedback, isFalse);

      svc.debugApplyDevice({SettingsKeys.hapticFeedbackEnabled: 'on'});
      expect(prefs.hapticFeedback, isFalse);

      svc.debugApplyDevice({SettingsKeys.hapticFeedbackEnabled: true});
      expect(prefs.hapticFeedback, isTrue);
    });

    test('empty device bag is a no-op', () async {
      final prefs = await freshPrefs();
      await prefs.setAudioCues(true);
      await prefs.setKeepScreenOn(true);
      final svc = SettingsSyncService(preferences: prefs);

      svc.debugApplyDevice(const {});

      expect(prefs.audioCues, isTrue);
      expect(prefs.keepScreenOn, isTrue);
    });
  });

  group('initial state', () {
    test('synced is false until onSignedIn runs', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      expect(svc.synced, isFalse);
      expect(svc.service, isNull);
    });

    test('writes load the service on demand when onSignedIn never ran',
        () async {
      // A null service used to make every write return silently: the setup
      // wizard's whole answer bag (units, primary goal, notifications) was
      // discarded with nothing thrown and nothing queued. `load()` degrades
      // to the on-disk cache + pending queue rather than failing, so "not
      // loaded yet" is never a reason to drop a write.
      final prefs = await freshPrefs();
      final fake = _FakeSettingsService();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => fake,
      );

      await svc.updateUniversal({SettingsKeys.primaryGoal: '10k'});
      await svc.updateDevice({SettingsKeys.keepScreenOn: true});
      await prefs.setUseMiles(true);
      await svc.pushPreferredUnit();

      expect(fake.universalWrites, [
        {SettingsKeys.primaryGoal: '10k'},
        {SettingsKeys.preferredUnit: 'mi'},
      ]);
      expect(fake.deviceWrites, [
        {SettingsKeys.keepScreenOn: true},
      ]);
      expect(svc.synced, isTrue);
      expect(svc.service, same(fake));
    });

    test('an override changed for this phone holds here at once', () async {
      final prefs = await freshPrefs();
      await prefs.setKeepScreenOn(true);
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => _FakeSettingsService(
            deviceBag: {SettingsKeys.keepScreenOn: false}),
      );

      await svc.updateDevice({SettingsKeys.keepScreenOn: false});

      expect(prefs.keepScreenOn, isFalse);
    });

    test('a write recovers after onSignedIn failed to load', () async {
      final prefs = await freshPrefs();
      final fake = _FakeSettingsService();
      var attempt = 0;
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async {
          attempt += 1;
          if (attempt == 1) throw Exception('transient load failure');
          return fake;
        },
      );

      await svc.onSignedIn();
      expect(svc.service, isNull);
      expect(svc.synced, isFalse);

      await svc.updateUniversal({SettingsKeys.privacyDefault: 'private'});

      expect(fake.universalWrites, [
        {SettingsKeys.privacyDefault: 'private'},
      ]);
      expect(svc.synced, isTrue);
    });

    test('a write with no loadable service throws instead of reporting success',
        () async {
      // The keys routed through updateUniversal have no local Preferences
      // mirror, so a swallowed failure loses the value outright. The caller
      // has to be able to see it.
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => throw Exception('Not authenticated'),
      );

      await expectLater(
        svc.updateUniversal({SettingsKeys.primaryGoal: '10k'}),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        svc.updateDevice({SettingsKeys.keepScreenOn: true}),
        throwsA(isA<Exception>()),
      );
      await expectLater(
        svc.pushPreferredUnit(),
        throwsA(isA<Exception>()),
      );
      expect(svc.synced, isFalse);
    });
  });

  group('goals live in the settings bag (decisions § 3112)', () {
    const weekly = RunGoal(
        id: 'local', period: GoalPeriod.week, distanceMetres: 30000);

    SettingsSyncService syncOver(Preferences prefs, _BagService service) =>
        SettingsSyncService(
          preferences: prefs,
          serviceLoader: () async => service,
          timeZoneReader: () async => null,
        );

    test('a goal set elsewhere replaces the phone\'s copy of it', () async {
      final prefs = await freshPrefs();
      final service = _BagService({'weekly_mileage_goal_m': 30000});
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      expect(prefs.goals.single.distanceMetres, 30000);

      service.server = {
        'weekly_mileage_goal_m': 45000,
        'run_goals': {
          'web': {'period': 'month', 'run_count': 12}
        },
      };
      expect(await svc.refresh(), isTrue);

      expect(prefs.goals.map((g) => g.id), ['weekly', 'web']);
      expect(prefs.goals.first.distanceMetres, 45000);
      expect(service.writes, isEmpty, reason: 'reading never writes back');
    });

    test('goals cleared elsewhere leave the phone', () async {
      final prefs = await freshPrefs();
      final service = _BagService({'weekly_mileage_goal_m': 30000});
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      service.server = {};
      await svc.refresh();
      expect(prefs.goals, isEmpty);
    });

    test('goals only this phone held move to the account once, its figure '
        'losing to the server\'s', () async {
      final prefs = await freshPrefs();
      await prefs.upsertGoal(weekly);
      await prefs.upsertGoal(const RunGoal(
          id: 'm', period: GoalPeriod.month, timeSeconds: 36000));
      final service = _BagService({'weekly_mileage_goal_m': 50000});
      final svc = syncOver(prefs, service);

      await svc.onSignedIn();

      expect(service.writes, [
        {
          'run_goals': {
            'm': {'period': 'month', 'time_s': 36000}
          }
        }
      ]);
      expect(prefs.goals.map((g) => (g.id, g.distanceMetres)),
          [('weekly', 50000.0), ('m', null)]);

      await svc.refresh();
      expect(service.writes, hasLength(1));
    });

    test('a saved copy of the bag never decides the move', () async {
      final prefs = await freshPrefs();
      await prefs.upsertGoal(weekly);
      final service = _BagService({}, hydrated: false);
      final svc = syncOver(prefs, service);

      await svc.onSignedIn();
      expect(service.writes, isEmpty);
      expect(prefs.goals.single.id, 'local');
      expect(prefs.goalsOnServer, isFalse);

      service
        ..hydrated = true
        ..server = {'weekly_mileage_goal_m': 50000};
      await svc.refresh();
      expect(prefs.goals.single.distanceMetres, 50000);
    });

    test('saving and removing write only the goal they touch', () async {
      final prefs = await freshPrefs();
      final service = _BagService({
        'run_goals': {
          'web': {'period': 'month', 'run_count': 12}
        }
      });
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();

      await svc.saveGoal(weekly);
      expect(service.writes.last.keys, ['new_weekly_goal']);
      expect(service.server['weekly_mileage_goal_m'], 30000);
      expect(prefs.goals.map((g) => g.id), ['weekly', 'web']);

      await svc.removeGoal('weekly');
      expect(prefs.goals.map((g) => g.id), ['web']);
    });

    test('a refused save changes nothing the account holds, and throws for '
        'the editor to restore and tell', () async {
      final prefs = await freshPrefs();
      final service = _BagService({
        'run_goals': {
          'g': {'period': 'month', 'run_count': 12}
        }
      });
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();

      service.refuseNext = true;
      await expectLater(
          svc.saveGoal(const RunGoal(
              id: 'g', period: GoalPeriod.month, runCount: 20)),
          throwsException);
      expect(prefs.goalsOnServer, isTrue,
          reason: 'a refusal must not send the phone back to moving its '
              'goals, which would skip this id and lose the edit');
      await svc.refresh();
      expect(prefs.goals.single.runCount, 12);
    });

    test('a goal the server holds a newer one for is shown as the server has '
        'it, and the save throws', () async {
      final prefs = await freshPrefs();
      final service = _BagService({
        'run_goals': {
          'g': {'period': 'month', 'run_count': 12}
        }
      });
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      service.heldInstead = {
        'run_goals': {
          'g': {'period': 'month', 'run_count': 30}
        }
      };
      await expectLater(
          svc.saveGoal(const RunGoal(
              id: 'g', period: GoalPeriod.month, runCount: 20)),
          throwsA(isA<SettingsNotAppliedException>()));
      expect(prefs.goals.single.runCount, 30);
    });

    test('the weekly copy deleted before the first goal sync stays deleted, '
        'offline then online', () async {
      final prefs = await freshPrefs();
      await prefs.upsertGoal(weekly);
      final service = _BagService({'weekly_mileage_goal_m': 30000},
          hydrated: false);
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      expect(prefs.goalsOnServer, isFalse);

      expect(svc.isWeeklyCopy('local'), isTrue);
      await prefs.removeGoal('local');
      await svc.removeGoal('local', asWeekly: true);
      expect(service.writes.last, {
        'weekly_mileage_goal_m': null,
        'run_goals': {'weekly': null},
      });

      service.hydrated = true;
      await svc.refresh();
      expect(service.server.containsKey('weekly_mileage_goal_m'), isFalse);
      expect(prefs.goals, isEmpty);
    });

    test('the weekly figure cleared in Settings before the first goal sync '
        'is not brought back by the copy', () async {
      final prefs = await freshPrefs();
      await prefs.upsertGoal(weekly);
      final service = _BagService({'weekly_mileage_goal_m': 30000},
          hydrated: false);
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();

      await svc.updateUniversal({'weekly_mileage_goal_m': null});
      expect(prefs.goals, isEmpty);

      service.hydrated = true;
      await svc.refresh();
      expect(service.server.containsKey('weekly_mileage_goal_m'), isFalse);
      expect(prefs.goals, isEmpty);
    });

    test('a weekly figure cleared on web is not brought back by a phone that '
        'moves its goals later', () async {
      final prefs = await freshPrefs();
      await prefs.upsertGoal(weekly);
      // The phone last saw 30 km; the account has none now.
      final service = _BagService({'weekly_mileage_goal_m': 30000},
          hydrated: false);
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      service
        ..hydrated = true
        ..server = {};
      await svc.refresh();
      expect(service.writes, isEmpty);
      expect(prefs.goals, isEmpty);
    });

    test('a run started while the read was out leaves the phone as it was',
        () async {
      final prefs = await freshPrefs();
      final service = _BagService({'preferred_unit': 'km'});
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      service.server = {'preferred_unit': 'mi'};
      expect(await svc.refresh(mayApply: () => false), isFalse);
      expect(prefs.useMiles, isFalse);
    });

    test('the refresh after a run applies what the held-back one read, '
        'removals included', () async {
      final prefs = await freshPrefs();
      final service = _BagService({'body_weight_kg': 70, 'carbs_per_hour': 90});
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      expect(prefs.bodyWeightKg, 70);

      // Cleared on web while a run was starting: the read is held back.
      service.server = {'preferred_unit': 'mi'};
      expect(await svc.refresh(mayApply: () => false), isFalse);
      expect(prefs.bodyWeightKg, 70);

      expect(await svc.refresh(), isTrue);
      expect(prefs.bodyWeightKg, isNull);
      expect(prefs.carbsPerHourG, 60, reason: 'back to the default');
      expect(prefs.useMiles, isTrue);
    });

    test('a weekly figure cleared on web stays cleared even when a run held '
        'back the read that saw it go', () async {
      final prefs = await freshPrefs();
      await prefs.upsertGoal(weekly);
      final service = _BagService({'weekly_mileage_goal_m': 30000},
          hydrated: false);
      final svc = syncOver(prefs, service);
      await svc.onSignedIn();
      service
        ..hydrated = true
        ..server = {};
      expect(await svc.refresh(mayApply: () => false), isFalse);
      await svc.refresh();
      expect(service.writes, isEmpty);
      expect(prefs.goals, isEmpty);
    });

    test('the settings page\'s weekly field moves the goal card', () async {
      final prefs = await freshPrefs();
      final svc = syncOver(prefs, _BagService({}));
      await svc.onSignedIn();
      await svc.updateUniversal({'weekly_mileage_goal_m': 20000});
      expect(prefs.goals.single.distanceMetres, 20000);
    });
  });

  group('refresh', () {
    test('picks up a setting changed elsewhere and drops a cleared one',
        () async {
      final prefs = await freshPrefs();
      final service = _BagService({'preferred_unit': 'km', 'body_weight_kg': 70});
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => service,
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      expect(prefs.bodyWeightKg, 70);

      service.server = {'preferred_unit': 'mi'};
      await svc.refresh();
      expect(prefs.useMiles, isTrue);
      expect(prefs.bodyWeightKg, isNull);
    });

    test('an unreachable server changes nothing and says so', () async {
      final prefs = await freshPrefs();
      final service = _BagService({'preferred_unit': 'mi'});
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => service,
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      service
        ..hydrated = false
        ..server = {};
      expect(await svc.refresh(), isFalse);
      expect(prefs.useMiles, isTrue);
    });

    test('a sign-out while the read is out is not undone by it', () async {
      final prefs = await freshPrefs();
      final service = _BagService({'preferred_unit': 'mi'});
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => service,
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      service.onLoad = svc.onSignedOut;
      expect(await svc.refresh(), isFalse);
      expect(prefs.useMiles, isFalse);
      expect(prefs.goals, isEmpty);
    });

    test('a voice switch set off on this phone is never flipped on in between',
        () async {
      final prefs = await freshPrefs();
      final service = _BagService({'voice_feedback_enabled': true},
          deviceBag: {'voice_feedback_enabled': false});
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => service,
        timeZoneReader: () async => null,
      );
      await svc.onSignedIn();
      final seen = <bool>{};
      prefs.addListener(() => seen.add(prefs.audioCues));
      service.server = {'voice_feedback_enabled': true, 'preferred_unit': 'mi'};
      await svc.refresh();
      expect(seen, {false});
    });
  });

  group('the unit in the profile column (decisions § 3435)', () {
    late Preferences prefs;
    late _BagService service;
    Future<String?> Function()? column;
    late SettingsSyncService svc;

    void sync(Map<String, dynamic> bag,
        {Map<String, dynamic> device = const {}, bool hydrated = true}) {
      service = _BagService(bag, deviceBag: device, hydrated: hydrated);
      svc = SettingsSyncService(
        preferences: prefs,
        profileUnitReader: () async => column!(),
        serviceLoader: () async => service,
        timeZoneReader: () async => null,
      );
    }

    setUp(() async {
      prefs = await freshPrefs();
      column = () async => 'mi';
    });

    test('says the unit when no bag names one', () async {
      sync({});
      await svc.onSignedIn();
      expect(prefs.useMiles, isTrue);
    });

    test('has it back after an undo takes the key out', () async {
      column = () async => 'km';
      sync({'preferred_unit': 'mi'});
      await svc.onSignedIn();
      expect(prefs.useMiles, isTrue);
      service.server = {};
      expect(await svc.refresh(), isTrue);
      expect(prefs.useMiles, isFalse);
    });

    test('is not read when a bag names one, this phone\'s own first', () async {
      column = () async => fail('read the column');
      sync({'preferred_unit': 'km'}, device: {'preferred_unit': 'mi'});
      await svc.onSignedIn();
      expect(prefs.useMiles, isTrue);
      sync({'preferred_unit': 'km'});
      await svc.onSignedIn();
      expect(prefs.useMiles, isFalse);
    });

    test('changes nothing when it cannot be read, or holds no row', () async {
      await prefs.setUseMiles(true, byRunner: false);
      for (final read in <Future<String?> Function()>[
        () async => throw Exception('network down'),
        () async => null,
      ]) {
        column = read;
        sync({});
        await svc.onSignedIn();
        expect(await svc.refresh(), isTrue);
        expect(prefs.useMiles, isTrue);
      }
    });

    test('gives way to a unit chosen before signing in, which is saved to the '
        'account', () async {
      column = () async => 'km';
      await prefs.setUseMiles(true);
      sync({});
      await svc.onSignedIn();
      expect(prefs.useMiles, isTrue);
      expect(service.server['preferred_unit'], 'mi');
      expect(prefs.unitChosenHere, isFalse);

      service.server = {};
      await svc.refresh();
      expect(prefs.useMiles, isFalse, reason: 'an undo still has the column');
    });

    test('a unit the account names comes before one chosen signed out',
        () async {
      await prefs.setUseMiles(true);
      sync({'preferred_unit': 'km'});
      await svc.onSignedIn();
      expect(prefs.useMiles, isFalse);
      expect(service.server['preferred_unit'], 'km');
    });

    test('miles from a build that kept no note of a choice give way to the '
        'account, which is not written to', () async {
      SharedPreferences.setMockInitialValues({'use_miles': true});
      prefs = Preferences();
      await prefs.init();
      column = () async => 'km';
      sync({});
      await svc.onSignedIn();
      expect(service.writes, isEmpty);
      expect(prefs.useMiles, isFalse);
    });

    test('is not asked over a saved copy of the bags', () async {
      column = () async => fail('read the column');
      sync({}, hydrated: false);
      await svc.onSignedIn();
      expect(prefs.useMiles, isFalse);
    });

    test('gives way to a sign-out, a choice made here and a run started while '
        'it was read', () async {
      column = () async => 'km';
      sync({});
      await svc.onSignedIn();

      column = () async {
        await svc.onSignedOut();
        return 'mi';
      };
      await svc.refresh();
      expect(prefs.useMiles, isFalse);

      column = () async => 'km';
      sync({});
      await svc.onSignedIn();
      column = () async {
        await prefs.setUseMiles(true);
        await svc.pushPreferredUnit();
        return 'km';
      };
      await svc.refresh();
      expect(prefs.useMiles, isTrue);

      column = () async => 'mi';
      sync({});
      await svc.onSignedIn();
      var recording = false;
      column = () async {
        recording = true;
        return 'km';
      };
      await svc.refresh(mayApply: () => !recording);
      expect(prefs.useMiles, isTrue);
    });

    test('a unit chosen here replaces this phone\'s own', () async {
      final fake = _FakeSettingsService(deviceBag: {'preferred_unit': 'km'});
      svc = SettingsSyncService(
          preferences: prefs, serviceLoader: () async => fake);
      await prefs.setUseMiles(true);
      await svc.pushPreferredUnit();
      expect(fake.universalWrites, [{'preferred_unit': 'mi'}]);
      expect(fake.deviceWrites, [{'preferred_unit': 'mi'}]);
    });
  });

  group('reloadedService', () {
    // Which zones a run is published under must see a zone added on another
    // device since sign-in, so this re-reads the server rather than handing
    // back the bags sign-in loaded.
    test('loads the service once, then re-reads it on every call', () async {
      final prefs = await freshPrefs();
      final fake = _FakeSettingsService();
      var loaderCalls = 0;
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async {
          loaderCalls++;
          return fake;
        },
      );

      expect(await svc.reloadedService(), same(fake));
      expect(await svc.reloadedService(), same(fake));
      expect(loaderCalls, 1);
      expect(fake.loads, 2);
    });

    test('throws with no session to load against', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => throw Exception('Not authenticated'),
      );
      expect(svc.reloadedService(), throwsException);
    });
  });

  group('onSignedOut account reset (issue #231)', () {
    // The sign-in overlay only overwrites keys PRESENT in the next
    // account's bag, so any bag-mirrored pref left set at sign-out
    // carries the prior account's value into the next account.
    test('resets the bag-mirrored Preferences to defaults', () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);

      await prefs.setPrivacyDefault('public');
      await prefs.setBodyWeightKg(82.5);
      await prefs.setUseMiles(true);
      await prefs.setDefaultActivityType('cycle');
      await prefs.setCarbsPerHourG(90);
      await prefs.setFluidPerHourMl(750);
      await prefs.setAudioCues(false);
      await prefs.setSplitIntervalMetres(800);
      await prefs.upsertGoal(RunGoal(
        id: newGoalId(),
        period: GoalPeriod.week,
        distanceMetres: 40000,
      ));
      await prefs.setRunsSyncCursor(DateTime.utc(2026, 7, 1));

      await svc.onSignedOut();

      expect(prefs.privacyDefault, 'private',
          reason: "A's public-by-default must not make B's runs public");
      expect(prefs.newRunsArePublic, isFalse);
      expect(prefs.bodyWeightKg, isNull,
          reason: "A's body weight must not drive B's calorie estimates");
      expect(prefs.useMiles, isFalse);
      expect(prefs.defaultActivityType, 'run');
      expect(prefs.carbsPerHourG, 60, reason: 'documented fueling default');
      expect(prefs.fluidPerHourMl, 500);
      expect(prefs.audioCues, isTrue);
      expect(prefs.splitIntervalMetres, 0);
      expect(prefs.goals, isEmpty,
          reason: "A's goals must not render as B's");
      expect(prefs.runsSyncCursor, isNull,
          reason: "clearing the watermark forces B's first fetch down the "
              'FULL path — a delta against A\'s timestamp would skip '
              "B's older history");
    });

    test('drops the prior user\'s cached bags when the id is known',
        () async {
      final prefs = await freshPrefs();
      final cache = _MemCache();
      await cache.writeUniversal('user-a', {'privacy_zones': []});
      final svc = SettingsSyncService(preferences: prefs, cache: cache);

      await svc.onSignedOut(priorUserId: 'user-a');

      expect(cache.readUniversal('user-a'), isNull,
          reason: "A's cached bag (privacy zones included) must not stay "
              'on disk after sign-out');
    });

    test('reset is idempotent and safe with no cache / no prior id',
        () async {
      final prefs = await freshPrefs();
      final svc = SettingsSyncService(preferences: prefs);
      await svc.onSignedOut();
      await svc.onSignedOut(priorUserId: null);
      expect(prefs.privacyDefault, 'private');
    });
  });

  group('Apple Watch zone mirror', () {
    test('sign-in derives the ladder from the bag and pushes it', () async {
      final prefs = await freshPrefs();
      final zones = <List<int>?>[];
      prefs.appleWatchPrefsPush = _recordZones(zones);
      final bag = _BagSettingsService({SettingsKeys.maxHrBpm: 200});
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => bag,
      );

      await svc.onSignedIn();
      await pumpEventQueue();

      expect(zones.last, [120, 140, 160, 180, 200]);
    });

    test('an edit through updateUniversal reaches the wrist without a relaunch',
        () async {
      final prefs = await freshPrefs();
      final zones = <List<int>?>[];
      prefs.appleWatchPrefsPush = _recordZones(zones);
      final bag = _BagSettingsService({});
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => bag,
      );
      await svc.onSignedIn();
      await pumpEventQueue();
      expect(zones.last, isEmpty,
          reason: 'no signal is an explicit clear, never the legacy 190 ladder');

      await svc.updateUniversal({
        SettingsKeys.hrZones: {'z1': 110, 'z2': 130, 'z3': 150, 'z4': 165, 'z5': 185},
      });
      await pumpEventQueue();
      expect(zones.last, [110, 130, 150, 165, 185]);

      await svc.updateUniversal({SettingsKeys.hrZones: null});
      await pumpEventQueue();
      expect(zones.last, isEmpty);
    });

    test('a service that cannot answer does not fail the write', () async {
      // `_FakeSettingsService` has no `effective`; the mirror is L4.
      final prefs = await freshPrefs();
      final fake = _FakeSettingsService();
      final svc = SettingsSyncService(
        preferences: prefs,
        serviceLoader: () async => fake,
      );
      await svc.updateUniversal({SettingsKeys.maxHrBpm: 190});
      expect(fake.universalWrites, [
        {SettingsKeys.maxHrBpm: 190},
      ]);
    });
  });
}

Future<bool> Function({
  required String preferredUnit,
  required bool audioCues,
  String? defaultActivityType,
  String? privacyDefault,
  List<int>? hrZoneCutoffs,
  String? voiceFeedbackVerbosity,
  bool? workoutStepCues,
}) _recordZones(List<List<int>?> into) => ({
      required preferredUnit,
      required audioCues,
      defaultActivityType,
      privacyDefault,
      hrZoneCutoffs,
      voiceFeedbackVerbosity,
      workoutStepCues,
    }) async {
      into.add(hrZoneCutoffs);
      return true;
    };

/// A bag that answers `effective` the way the real service does for a
/// universal-only key, and applies writes (null removes).
class _BagSettingsService implements SettingsService {
  _BagSettingsService(Map<String, dynamic> seed) : _bag = {...seed};
  final Map<String, dynamic> _bag;

  @override
  Map<String, dynamic> get universal => Map.unmodifiable(_bag);
  @override
  Map<String, dynamic> get device => const <String, dynamic>{};
  @override
  bool get isServerHydrated => true;
  @override
  T? effective<T>(String key, {T? fallback}) =>
      _bag[key] == null ? fallback : _bag[key] as T?;
  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    for (final e in changes.entries) {
      if (e.value == null) {
        _bag.remove(e.key);
      } else {
        _bag[e.key] = e.value;
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
