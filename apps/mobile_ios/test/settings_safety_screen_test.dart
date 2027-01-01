import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme, ListSkeleton;

import '../lib/auth_error.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/settings_safety_screen.dart';
import '../lib/settings_sync.dart';
import 'app_font.dart';
import 'prompt_whole.dart';
import 'pump_until.dart';
import 'raced_settings.dart';
import 'worst_case_layout.dart';

Future<void> _pump(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // api null: no Supabase round-trips — exercises the offline/empty UI
      // (the screen short-circuits the load when api/userId is null).
      home: const SettingsSafetyScreen(api: null),
    ),
  );
  await tester.pumpAndSettle();
}

/// Surfaces one incoming request and gates the confirm RPC so the in-flight
/// window stays open across a second tap.
class _SafetyApi extends ApiClient {
  _SafetyApi({this.hasPhone = false});

  final bool hasPhone;
  int confirmCalls = 0;
  final List<bool> confirmOptIns = [];
  final Completer<void> confirmGate = Completer<void>();

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => const [];

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async => [
        PendingSafetyRequest(
          id: 'req-1',
          ownerName: 'Jordan',
          hasPhone: hasPhone,
          createdAt: DateTime.utc(2026, 5, 1),
        ),
      ];

  @override
  Future<bool> confirmSafetyRequest(String id, {bool smsOptIn = false}) async {
    confirmCalls++;
    confirmOptIns.add(smsOptIn);
    await confirmGate.future;
    return true;
  }

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async => const [];
}

/// Lists the four SMS states an owner's contact row can be in.
class _ContactListApi extends ApiClient {
  _ContactListApi(this._contacts);

  final List<SafetyContact> _contacts;

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => _contacts;

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async =>
      const [];

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async => const [];
}

/// Records what the add call was handed, so the normalisation the screen
/// applies before the insert is observable.
class _AddCaptureApi extends ApiClient {
  final List<({String email, String? phone})> adds = [];

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => const [];

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async =>
      const [];

  @override
  Future<SafetyContact> addSafetyContact(String email, {String? phone}) async {
    adds.add((email: email, phone: phone));
    return SafetyContact(
      id: 'sc-new',
      contactEmail: email,
      contactPhone: phone,
      createdAt: DateTime.utc(2026, 5, 1),
    );
  }

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async => const [];
}


/// The contact add always fails — drives the add-failure banner + its
/// Retry action (which must re-submit the kept email text).
class _AddFailApi extends ApiClient {
  int addCalls = 0;

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => const [];

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async =>
      const [];

  @override
  Future<SafetyContact> addSafetyContact(String email, {String? phone}) async {
    addCalls++;
    throw Exception('network down');
  }

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async => const [];
}

/// Jordan's row as the server holds it: pending, confirmed, or gone. An answer
/// lands on it, is refused before it lands, or lands with its reply lost.
class _ServerRowApi extends ApiClient {
  _ServerRowApi({this.pending = true});

  bool pending;
  bool confirmed = false;
  bool refuse = false;
  bool loseReply = false;
  bool readsFail = false;
  int answers = 0;

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => const [];

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async {
    if (readsFail) throw Exception('network down');
    return [
      if (pending)
        PendingSafetyRequest(
          id: 'row-1',
          ownerName: 'Jordan',
          hasPhone: false,
          createdAt: DateTime.utc(2026, 5, 1),
        ),
    ];
  }

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async {
    if (readsFail) throw Exception('network down');
    return [
      if (confirmed)
        SafetyContactOf(
          id: 'row-1',
          ownerId: 'owner-1',
          ownerName: 'Jordan',
          hasPhone: false,
          smsOptInAt: null,
          createdAt: DateTime.utc(2026, 5, 1),
        ),
    ];
  }

  Future<bool> _answer(bool matched, void Function() save) async {
    answers++;
    if (refuse) throw Exception('network down');
    if (matched) save();
    if (loseReply) throw Exception('network down');
    return matched;
  }

  @override
  Future<bool> confirmSafetyRequest(String id, {bool smsOptIn = false}) =>
      _answer(pending, () {
        pending = false;
        confirmed = true;
      });

  @override
  Future<bool> declineSafetyRequest(String id) =>
      _answer(pending || confirmed, () => pending = confirmed = false);
}

/// One confirmed relationship the signed-in user is the CONTACT of. The
/// opt-in state lives on the fake, not on the widget, so the switch is only
/// ever driven by what a reload reports.
class _ContactOfApi extends ApiClient {
  _ContactOfApi({this.hasPhone = true, this.optInResult = true});

  final bool hasPhone;
  final bool optInResult;
  bool optedIn = false;
  bool withdrawn = false;

  /// The SMS choice throws: after saving it, or without.
  bool optInReplyLost = false;
  bool optInRefused = false;
  bool readsFail = false;
  int reads = 0;
  final List<({String id, bool optIn})> optInCalls = [];
  final List<String> declines = [];
  final List<String> removes = [];

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => const [];

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async =>
      const [];

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async {
    reads++;
    if (readsFail) throw Exception('network down');
    return withdrawn
        ? const []
        : [
            SafetyContactOf(
              id: 'rel-1',
              ownerId: 'owner-1',
              ownerName: 'Jordan',
              hasPhone: hasPhone,
              smsOptInAt: optedIn ? DateTime.utc(2026, 5, 2) : null,
              createdAt: DateTime.utc(2026, 5, 1),
            ),
          ];
  }

  @override
  Future<bool> setSafetySmsOptIn(String id, bool optIn) async {
    optInCalls.add((id: id, optIn: optIn));
    if (optInRefused) throw Exception('network down');
    if (optInReplyLost) {
      optedIn = optIn;
      throw Exception('network down');
    }
    if (optInResult) optedIn = optIn;
    return optInResult;
  }

  @override
  Future<bool> declineSafetyRequest(String id) async {
    declines.add(id);
    withdrawn = true;
    return true;
  }

  @override
  Future<void> removeSafetyContact(String id) async {
    removes.add(id);
  }
}

/// Never resolves either load, so the loading frame is observable.
class _HangingApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() =>
      Completer<List<SafetyContact>>().future;

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() =>
      Completer<List<PendingSafetyRequest>>().future;

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() =>
      Completer<List<SafetyContactOf>>().future;
}

/// The server's safety_audience gate reads open (decisions § 1964).
class _SafetyAudienceApi extends ApiClient {
  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async => const [];

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async =>
      const [];

  @override
  Future<bool> safetyAudienceEnabled() async => true;

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async => const [];
}

/// Fails the next [failReads] list reads, then serves one saved contact.
/// Drives the "couldn't load" state that used to read as "no contacts"
/// (issue #1374 FS-1).
class _FlakyReadApi extends ApiClient {
  _FlakyReadApi({this.failReads = 1, this.contactOfFails = false});

  int failReads;
  final bool contactOfFails;
  int reads = 0;

  @override
  String? get userId => 'me';

  @override
  Future<List<SafetyContact>> fetchMySafetyContacts() async {
    reads++;
    if (failReads > 0) {
      failReads--;
      throw Exception('network down');
    }
    return [
      SafetyContact(
        id: 'sc-1',
        contactEmail: 'sam@example.com',
        createdAt: DateTime.utc(2026, 5, 1),
      ),
    ];
  }

  @override
  Future<List<PendingSafetyRequest>> fetchPendingSafetyRequests() async =>
      const [];

  @override
  Future<List<SafetyContactOf>> fetchSafetyContactOf() async {
    if (contactOfFails) throw Exception('network down');
    return const [];
  }

  @override
  Future<void> removeSafetyContact(String id) async {
    failReads = 1;
  }
}

/// Records bag writes and reports `synced` so the pref controls enable —
/// same shape as settings_email_notifications_test's fake. `service` has been
/// read and holds nothing, so the screen renders the defaults (Off / switch
/// off).
class _ReadSettings extends SettingsService {
  _ReadSettings() : super(deviceId: 'd', platform: 'android');

  @override
  bool isUniversalKnown(String key) => true;

  @override
  bool isDeviceKnown(String key) => true;

  final Map<String, dynamic> written = {};

  /// Writes stay on this phone: nothing reaches the server.
  bool offline = false;

  @override
  bool isUniversalQueued(String key) => offline && written.containsKey(key);

  @override
  T? effective<T>(String key, {T? fallback}) =>
      written[key] as T? ?? fallback;
}

/// Settings the phone has not read until [online].
class _UnreadSettings extends _ReadSettings {
  bool online = false;
  bool _read = false;

  @override
  Future<SettingsService> load() async {
    _read = online;
    return this;
  }

  @override
  bool isUniversalKnown(String key) => _read;

  @override
  bool isDeviceKnown(String key) => _read;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      _read && key == SettingsKeys.safetyOverdueMinutes ? 30 as T : fallback;
}

class _UnreadSync extends _FakeSettingsSync {
  _UnreadSync(super.prefs, this.settings);
  final _UnreadSettings settings;

  @override
  SettingsService? get service => settings;

  @override
  Future<SettingsService> reloadedService() => settings.load();

  void changed() => notifyListeners();
}

class _StoreSync extends _FakeSettingsSync {
  _StoreSync(super.prefs, this.service);

  @override
  final SettingsService service;

  @override
  Future<void> updateDevice(Map<String, dynamic> changes) =>
      service.updateDevice(changes);
}

class _FakeSettingsSync extends SettingsSyncService {
  _FakeSettingsSync(Preferences prefs) : super(preferences: prefs);

  final List<Map<String, dynamic>> universalWrites = [];
  final List<Map<String, dynamic>> deviceWrites = [];

  @override
  bool get synced => true;

  @override
  SettingsService? get service => _service;
  final _service = _ReadSettings();

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    universalWrites.add(changes);
    _service.written.addAll(changes);
    notifyListeners();
  }

  @override
  Future<void> updateDevice(Map<String, dynamic> changes) async {
    deviceWrites.add(changes);
    _service.written.addAll(changes);
    notifyListeners();
  }
}

/// Every settings write fails. A safety control that stays flipped after a
/// rejected write tells the runner they are covered when the server says
/// otherwise.
class _ThrowingSettingsSync extends SettingsSyncService {
  _ThrowingSettingsSync(Preferences prefs) : super(preferences: prefs);

  int deviceAttempts = 0;

  @override
  bool get synced => true;

  @override
  SettingsService? get service => _service;
  final _service = _ReadSettings();

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    throw Exception('network down');
  }

  @override
  Future<void> updateDevice(Map<String, dynamic> changes) async {
    deviceAttempts++;
    throw Exception('network down');
  }
}

/// Every settings write waits for [answers] and is then refused, as two quick
/// changes are when the first is still on its way as the second is made.
class _SlowRefusalSync extends _ThrowingSettingsSync {
  _SlowRefusalSync(super.prefs);

  final List<Completer<void>> answers = [];

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) {
    answers.add(Completer<void>());
    return answers.last.future;
  }
}

/// The server holds a newer window than the one being saved.
class _KeptSettingsSync extends SettingsSyncService {
  _KeptSettingsSync(Preferences prefs) : super(preferences: prefs);
  final _KeptService _kept = _KeptService();

  @override
  bool get synced => true;

  @override
  SettingsService? get service => _kept;

  @override
  Future<void> updateUniversal(Map<String, dynamic> changes) async {
    _kept.minutes = 60;
    throw const SettingsNotAppliedException(['safety_overdue_minutes']);
  }
}

class _KeptService extends _ReadSettings {
  int? minutes;

  @override
  T? effective<T>(String key, {T? fallback}) =>
      key == 'safety_overdue_minutes' ? minutes as T? : fallback;
}

Future<_ThrowingSettingsSync> _throwingSync() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  return _ThrowingSettingsSync(prefs);
}

Future<_FakeSettingsSync> _fakeSync() async {
  SharedPreferences.setMockInitialValues({});
  final prefs = Preferences();
  await prefs.init();
  return _FakeSettingsSync(prefs);
}

/// The prefs section sits below the add form and the contact list, outside a
/// lazily-built ListView's first viewport. Scroll it in before reading it.
Future<Finder> _scrollTo(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    250,
    scrollable: find.byType(Scrollable).first,
  );
  return target;
}

void main() {
  group('SettingsSafetyScreen', () {
    testWidgets('the loading frame stands form rows, not a bare spinner',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: _HangingApi()),
        ),
      );
      await tester.pump();
      expect(find.byType(ListSkeleton), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('settings that were not read are never drawn as off, and '
        'offer nothing to change', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      final sync = _UnreadSync(prefs, _UnreadSettings());
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(api: null, settingsSync: sync),
      ));
      await tester.pumpAndSettle();
      final l10n =
          AppLocalizations.of(tester.element(find.byType(SettingsSafetyScreen)));
      await _scrollTo(
          tester, find.byKey(const ValueKey('safety-settings-unread')));
      expect(find.text(l10n.safetyOverdueOff), findsNothing);
      expect(find.byType(DropdownButton<int?>), findsNothing);
      expect(find.byType(Switch), findsNothing);

      sync.settings.online = true;
      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('safety-settings-unread')), findsNothing);
      await _scrollTo(tester, find.byType(DropdownButton<int?>));
      expect(
          tester
              .widget<DropdownButton<int?>>(find.byType(DropdownButton<int?>))
              .value,
          30);
      expect(sync.universalWrites, isEmpty);
      expect(sync.deviceWrites, isEmpty);
    });

    testWidgets('alerts the account has on are shown on after a setting '
        'changed during the first read', (tester) async {
      final server = BagServer(
        universal: {SettingsKeys.safetyOverdueMinutes: 30},
        device: {SettingsKeys.autoLiveShare: true},
      );
      late _StoreSync sync;
      await tester.runAsync(() async {
        final service = await settingsChangedDuringFirstRead(server);
        final prefs = Preferences();
        await prefs.init();
        sync = _StoreSync(prefs, service);
      });
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(api: null, settingsSync: sync),
      ));
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byType(DropdownButton<int?>));
      expect(
          tester
              .widget<DropdownButton<int?>>(find.byType(DropdownButton<int?>))
              .value,
          30);
      await _scrollTo(tester, find.byType(Switch).first);
      await tester.ensureVisible(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch).first).value, isTrue);
      await tester.tap(find.byType(Switch).first);
      await pumpUntil(
          tester, () => server.device[SettingsKeys.autoLiveShare] == false,
          describe: 'the switch turned off on the server');
      expect(server.universal[SettingsKeys.safetyOverdueMinutes], 30);
    });

    testWidgets('settings read while the page is open replace the error',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      final sync = _UnreadSync(prefs, _UnreadSettings());
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(api: null, settingsSync: sync),
      ));
      await tester.pumpAndSettle();
      sync.settings.online = true;
      await sync.settings.load();
      sync.changed();
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byType(DropdownButton<int?>));
      expect(find.byType(DropdownButton<int?>), findsOneWidget);
    });

    testWidgets('a failed read says it could not load, never "no contacts"',
        (tester) async {
      final api = _FlakyReadApi();
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(api: api),
      ));
      await tester.pumpAndSettle();
      final l10n =
          AppLocalizations.of(tester.element(find.byType(SettingsSafetyScreen)));

      expect(find.text(l10n.safetyLoadFailed), findsOneWidget);
      expect(find.text(l10n.safetyEmpty), findsNothing);

      await tester.tap(find.text(l10n.errorStateRetry));
      await tester.pumpAndSettle();
      expect(api.reads, 2);
      expect(find.text(l10n.safetyLoadFailed), findsNothing);
      expect(find.text('sam@example.com'), findsOneWidget);
    });

    testWidgets('one failed section leaves the other sections standing',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(
            api: _FlakyReadApi(failReads: 0, contactOfFails: true)),
      ));
      await tester.pumpAndSettle();
      final l10n =
          AppLocalizations.of(tester.element(find.byType(SettingsSafetyScreen)));

      expect(find.text('sam@example.com'), findsOneWidget);
      final error = await _scrollTo(tester, find.text(l10n.safetyLoadFailed));
      expect(error, findsOneWidget);
      expect(find.text(l10n.safetyContactOfTitle), findsOneWidget);
    });

    testWidgets('a failed reload keeps the last good list and says it is stale',
        (tester) async {
      final api = _FlakyReadApi(failReads: 0);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(api: api),
      ));
      await tester.pumpAndSettle();
      final l10n =
          AppLocalizations.of(tester.element(find.byType(SettingsSafetyScreen)));
      expect(find.text('sam@example.com'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, l10n.safetyRemove));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(TextButton, l10n.safetyRemove)));
      await tester.pumpAndSettle();

      expect(find.text('sam@example.com'), findsOneWidget);
      expect(find.text(l10n.safetyLoadFailed), findsNothing);
      expect(find.text(l10n.commonStaleRefreshFailed), findsOneWidget);
      expect(find.text(l10n.safetyRemovedToast), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('renders the add form, intro and empty state', (tester) async {
      await _pump(tester);
      expect(find.text('Safety contacts'), findsWidgets);
      expect(find.text('Contact email'), findsOneWidget);
      expect(find.text('Add contact'), findsOneWidget);
      expect(find.text('No safety contacts yet.'), findsOneWidget);
      // No incoming-requests section without pending requests.
      expect(find.text('Requests for you'), findsNothing);
    });

    testWidgets('a bad email or phone is refused under its own field',
        (tester) async {
      await _pump(tester);
      await tester.enterText(find.byType(TextField).first, 'not-an-email');
      await tester.tap(find.text('Add contact'));
      await tester.pump();
      final email = find.byType(TextField).first;
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(
          find.descendant(
              of: email, matching: find.text('Enter a valid email address.')),
          findsOneWidget);

      // Typing clears it, and both fields are graded at once.
      await tester.enterText(email, 'still not');
      await tester.pump();
      expect(find.text('Enter a valid email address.'), findsNothing);
      await tester.enterText(find.byType(TextField).at(1), '12');
      await tester.tap(find.text('Add contact'));
      await tester.pump();
      expect(find.text('Enter a valid email address.'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(TextField).at(1),
              matching: find.text(l10n.safetyInvalidPhone)),
          findsOneWidget);
    });

    testWidgets('a valid-looking email passes the inline check',
        (tester) async {
      await _pump(tester);
      await tester.enterText(find.byType(TextField).first, 'partner@example.com');
      await tester.tap(find.text('Add contact'));
      await tester.pump();
      // With api == null the add is a no-op, but it must NOT trip the
      // invalid-email guard — that is the only client-side branch.
      expect(find.text('Enter a valid email address.'), findsNothing);
    });

    testWidgets('double-tapping Confirm on an incoming request fires once',
        (tester) async {
      final api = _SafetyApi();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      // The incoming-requests section sits below the overdue/auto-share
      // prefs; scroll it into the lazily-built ListView viewport first.
      final confirm = find.widgetWithText(FilledButton, 'Confirm');
      await tester.scrollUntilVisible(
        confirm,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(confirm, findsOneWidget);

      await tester.tap(confirm);
      await tester.pump();
      // Second tap while the first confirm is gated in flight — disabled now.
      await tester.tap(confirm, warnIfMissed: false);
      await tester.pump();

      expect(api.confirmCalls, 1);

      api.confirmGate.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'a failed contact add shows a Retry banner that re-submits the '
        'kept email (issue #666 U8)', (tester) async {
      final api = _AddFailApi();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byType(TextField).first, 'partner@example.com');
      await tester.tap(find.text('Add contact'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(api.addCalls, 1);
      expect(find.textContaining('Could not add contact'), findsOneWidget);
      final retry = find.widgetWithText(TextButton, 'Retry');
      expect(retry, findsOneWidget);

      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(api.addCalls, 2);
    });

    Future<void> pumpRow(
        WidgetTester tester, _ServerRowApi api, String button) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(button),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester, Finder button) async {
      await tester.tap(button);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
    }

    const nowContact = "You're now a safety contact.";

    for (final (button, says) in const [
      (
        'Confirm',
        'Could not confirm the request. '
            "You are not this runner's safety contact yet."
      ),
      ('Decline', 'Could not decline the request. It is still open.'),
    ]) {
      testWidgets('$button that did not land says so, and keeps the request',
          (tester) async {
        final api = _ServerRowApi()..refuse = true;
        await pumpRow(tester, api, button);
        await press(tester, find.text(button));

        expect(find.textContaining(says), findsOneWidget);
        expect(find.textContaining('add contact:'), findsNothing);
        expect(find.text(button), findsOneWidget);

        await press(tester, find.widgetWithText(TextButton, 'Retry'));
        expect(api.answers, 2);
      });

      testWidgets('$button that cannot be read back claims neither outcome',
          (tester) async {
        final api = _ServerRowApi();
        await pumpRow(tester, api, button);
        api
          ..loseReply = true
          ..readsFail = true;
        await press(tester, find.text(button));

        expect(find.textContaining("We couldn't tell whether that was saved."),
            findsOneWidget);
        expect(find.textContaining('Could not'), findsNothing);
        expect(find.text(nowContact), findsNothing);
        expect(find.text('Request declined.'), findsNothing);
      });
    }

    testWidgets('Confirm saved with its reply lost says the reader is a contact',
        (tester) async {
      final api = _ServerRowApi()..loseReply = true;
      await pumpRow(tester, api, 'Confirm');
      await press(tester, find.text('Confirm'));

      expect(find.text(nowContact), findsOneWidget);
      expect(find.textContaining('Could not'), findsNothing);
      expect(find.text('Confirm'), findsNothing);
    });

    testWidgets('Decline saved with its reply lost says the request is closed',
        (tester) async {
      final api = _ServerRowApi()..loseReply = true;
      await pumpRow(tester, api, 'Decline');
      await press(tester, find.text('Decline'));

      expect(find.textContaining('This request is no longer open.'),
          findsOneWidget);
      expect(find.textContaining('Could not'), findsNothing);
      expect(find.text('Decline'), findsNothing);
    });

    testWidgets('Confirm on a withdrawn request never says contact',
        (tester) async {
      final api = _ServerRowApi();
      await pumpRow(tester, api, 'Confirm');
      api.pending = false;
      await press(tester, find.text('Confirm'));

      expect(
          find.textContaining(
              'Nothing was confirmed. This request is no longer open.'),
          findsOneWidget);
      expect(find.text(nowContact), findsNothing);
    });

    testWidgets('Decline on a withdrawn request does not claim the decline',
        (tester) async {
      final api = _ServerRowApi();
      await pumpRow(tester, api, 'Decline');
      api.pending = false;
      await press(tester, find.text('Decline'));

      expect(find.textContaining('This request is no longer open.'),
          findsOneWidget);
      expect(find.text('Request declined.'), findsNothing);
    });

    testWidgets('Confirm on a request answered elsewhere says what holds',
        (tester) async {
      final api = _ServerRowApi();
      await pumpRow(tester, api, 'Confirm');
      api
        ..pending = false
        ..confirmed = true;
      await press(tester, find.text('Confirm'));
      expect(find.text(nowContact), findsOneWidget);
    });

    for (final (button, says) in const [
      ('Confirm', nowContact),
      ('Decline', 'Request declined.'),
    ]) {
      testWidgets('$button that saved is said even when the reload fails',
          (tester) async {
        final api = _ServerRowApi();
        await pumpRow(tester, api, button);
        api.readsFail = true;
        await press(tester, find.text(button));

        final stale =
            AppLocalizations.of(tester.element(find.byType(SettingsSafetyScreen)))
                .commonStaleRefreshFailed;
        expect(find.text('$says\n$stale'), findsOneWidget);
        expect(find.widgetWithText(TextButton, 'Retry'), findsOneWidget);
        expect(find.text(button), findsNothing);
      });
    }

    testWidgets('a withdrawal saved with its reply lost is not denied',
        (tester) async {
      final api = _ServerRowApi(pending: false)
        ..confirmed = true
        ..loseReply = true;
      await pumpRow(tester, api, 'Withdraw');
      await tester.tap(find.text('Withdraw'));
      await tester.pumpAndSettle();
      await press(tester, find.text('Withdraw').last);
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text("You're no longer a safety contact."), findsOneWidget);
      expect(find.textContaining('Could not'), findsNothing);
    });
  });

  group('SettingsSafetyScreen — SMS escalation leg', () {
    testWidgets('a punctuated number is normalised before the insert',
        (tester) async {
      final api = _AddCaptureApi();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Contact email'),
          'partner@example.com');
      await tester.enterText(
          find.widgetWithText(TextField, 'Phone for SMS (optional)'),
          '+44 (0) 7700 900123');
      await tester.tap(find.text('Add contact'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(api.adds, hasLength(1));
      expect(api.adds.single.phone, '+447700900123',
          reason: 'the trunk zero must be dropped, not kept as a digit');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('an unusable number is refused before the round trip',
        (tester) async {
      final api = _AddCaptureApi();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Contact email'),
          'partner@example.com');
      await tester.enterText(
          find.widgetWithText(TextField, 'Phone for SMS (optional)'),
          '07700900123');
      await tester.tap(find.text('Add contact'));
      await tester.pump();

      expect(api.adds, isEmpty);
      expect(find.textContaining('international format'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('an empty phone field still adds an email-only contact',
        (tester) async {
      final api = _AddCaptureApi();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.widgetWithText(TextField, 'Contact email'),
          'partner@example.com');
      await tester.tap(find.text('Add contact'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(api.adds, hasLength(1));
      expect(api.adds.single.phone, isNull);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets(
        'a stored number without the contact opt-in is not shown as SMS on',
        (tester) async {
      final api = _ContactListApi([
        SafetyContact(
          id: 'sc-armed',
          contactEmail: 'armed@example.com',
          contactPhone: '+447700900123',
          contactUserId: 'u2',
          confirmedAt: DateTime.utc(2026, 5, 2),
          smsOptInAt: DateTime.utc(2026, 5, 2),
          createdAt: DateTime.utc(2026, 5, 1),
        ),
        SafetyContact(
          id: 'sc-waiting',
          contactEmail: 'waiting@example.com',
          contactPhone: '+447700900124',
          contactUserId: 'u3',
          confirmedAt: DateTime.utc(2026, 5, 2),
          createdAt: DateTime.utc(2026, 5, 1),
        ),
        SafetyContact(
          id: 'sc-email-only',
          contactEmail: 'emailonly@example.com',
          contactUserId: 'u4',
          confirmedAt: DateTime.utc(2026, 5, 2),
          createdAt: DateTime.utc(2026, 5, 1),
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      // Exactly one row may claim SMS, and it is the one that opted in.
      expect(find.text('SMS on'), findsOneWidget);
      expect(find.text("SMS off — they haven't opted in yet"), findsOneWidget);
    });

    testWidgets('the opt-in is offered only when the requester stored a number',
        (tester) async {
      final without = _SafetyApi();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: without),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.widgetWithText(FilledButton, 'Confirm'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Also alert me by SMS'), findsNothing);
    });

    testWidgets('ticking the opt-in carries it into the confirm RPC',
        (tester) async {
      final api = _SafetyApi(hasPhone: true);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      final optIn = find.text('Also alert me by SMS');
      await tester.scrollUntilVisible(
        optIn,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(optIn);
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      await tester.pump();

      expect(api.confirmOptIns, [true]);
      api.confirmGate.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('confirming without ticking consents to email only',
        (tester) async {
      final api = _SafetyApi(hasPhone: true);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();

      final confirm = find.widgetWithText(FilledButton, 'Confirm');
      await tester.scrollUntilVisible(
        confirm,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      // scrollUntilVisible stops once any of it shows; bring it all in.
      await tester.ensureVisible(confirm);
      await tester.pumpAndSettle();
      await tester.tap(confirm);
      await tester.pump();

      expect(api.confirmOptIns, [false],
          reason: 'silence is not consent to be texted');
      api.confirmGate.complete();
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('SettingsSafetyScreen — overdue + auto-live-share prefs', () {
    testWidgets('renders the overdue section with Off default + the switch off',
        (tester) async {
      final sync = await _fakeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byType(SwitchListTile));
      expect(find.text('Overdue alert'), findsOneWidget);
      expect(find.text('Off'), findsOneWidget);
      final toggle = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(toggle.value, isFalse);
      // The public-by-link disclosure is load-bearing copy.
      expect(
        find.textContaining('viewable by anyone with the link'),
        findsOneWidget,
      );
    });

    testWidgets('picking a window writes the universal pref', (tester) async {
      final sync = await _fakeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(await _scrollTo(tester, find.text('Off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();

      expect(sync.universalWrites, [
        {'safety_overdue_minutes': 30},
      ]);
    });

    testWidgets('the auto-live-share toggle writes the device pref',
        (tester) async {
      final sync = await _fakeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();

      await _scrollTo(tester, find.byType(SwitchListTile));
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();

      expect(sync.deviceWrites, [
        {'auto_live_share': true},
      ]);
      expect(sync.universalWrites, isEmpty,
          reason: 'the device pref must not leak into the universal bag');
    });

    testWidgets('a rejected auto-live-share write reverts the switch',
        (tester) async {
      final sync = await _throwingSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byType(SwitchListTile));
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isFalse);

      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();

      expect(sync.deviceAttempts, 1);
      // The write was refused, so the control must not keep reading "on".
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isFalse,
          reason: 'a safety switch may not claim a setting the server rejected');
      expect(find.textContaining('Could not save setting'), findsOneWidget);

    });

    testWidgets('a rejected overdue-window write reverts the dropdown',
        (tester) async {
      final sync = await _throwingSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byType(DropdownButton<int?>));
      expect(
          tester.widget<DropdownButton<int?>>(find.byType(DropdownButton<int?>))
              .value,
          isNull);

      await tester.tap(find.byType(DropdownButton<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();

      expect(
          tester.widget<DropdownButton<int?>>(find.byType(DropdownButton<int?>))
              .value,
          isNull,
          reason: 'a rejected escalation window must not read as configured');
      expect(find.textContaining('Could not save setting'), findsOneWidget);

      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('two refused windows in a row leave the stored one on screen',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      final sync = _SlowRefusalSync(prefs);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      final window = find.byType(DropdownButton<int?>);
      await _scrollTo(tester, window);
      for (final choice in ['30 min', '60 min']) {
        await tester.tap(window);
        await tester.pumpAndSettle();
        await tester.tap(find.text(choice).last);
        await tester.pumpAndSettle();
      }
      expect(tester.widget<DropdownButton<int?>>(window).value, 60);

      for (final answer in sync.answers) {
        answer.completeError(Exception('refused'));
        await tester.pumpAndSettle();
      }
      expect(sync.answers, hasLength(2));
      expect(tester.widget<DropdownButton<int?>>(window).value, isNull);
      expect(find.textContaining('Could not save setting'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('an alert change that waits on this phone is not called updated',
        (tester) async {
      final sync = await _fakeSync();
      sync._service.offline = true;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(await _scrollTo(tester, find.text('Off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();

      final l10n = lookupAppLocalizations(const Locale('en'));
      expect(find.text(l10n.commonSavedOnPhone), findsOneWidget);
      expect(find.text(l10n.safetyOverdueSaved), findsNothing);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('when the server kept another window the dropdown shows that one',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = Preferences();
      await prefs.init();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(
              api: null, settingsSync: _KeptSettingsSync(prefs)),
        ),
      );
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.byType(DropdownButton<int?>));
      await tester.tap(find.byType(DropdownButton<int?>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();

      expect(
          tester.widget<DropdownButton<int?>>(find.byType(DropdownButton<int?>))
              .value,
          60);
      expect(find.textContaining('Could not save setting'), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('controls are disabled without a settings service',
        (tester) async {
      await _pump(tester); // api: null, settingsSync: null
      await _scrollTo(tester, find.byType(DropdownButton<int?>));
      final dropdown = tester.widget<DropdownButton<int?>>(
        find.byType(DropdownButton<int?>),
      );
      expect(dropdown.onChanged, isNull);
      await _scrollTo(tester, find.byType(SwitchListTile));
      final toggle = tester.widget<SwitchListTile>(find.byType(SwitchListTile));
      expect(toggle.onChanged, isNull);
    });

    testWidgets(
        'the off-route toggle is hidden until the deploy flag is on, then '
        'writes the universal pref', (tester) async {
      // Flag off (dotenv not initialized) → hidden.
      dotenv.clean();
      final sync = await _fakeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SwitchListTile, 'Off-route alert'),
          findsNothing);

      // Flag on → the toggle appears and writes the universal pref.
      dotenv.loadFromString(
        mergeWith: {'OFF_ROUTE_ESCALATION_ENABLED': 'true'},
        isOptional: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();

      // The tile sits below the lazy list's build extent (the
      // auto-live-share subtitle grew a line for issue #664), so scroll
      // it into existence before asserting.
      await tester.scrollUntilVisible(
        find.text('Off-route alert'),
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      final offRoute = find.widgetWithText(SwitchListTile, 'Off-route alert');
      expect(offRoute, findsOneWidget);
      await tester.tap(offRoute);
      await tester.pumpAndSettle();

      expect(sync.universalWrites, [
        {'safety_off_route_alerts': true},
      ]);
      final saved = lookupAppLocalizations(const Locale('en')).commonSavedOnPhone;
      expect(find.text(saved), findsNothing);

      sync._service.offline = true;
      await tester.tap(offRoute);
      await tester.pumpAndSettle();
      expect(find.text(saved), findsOneWidget);
      await tester.pump(const Duration(seconds: 7));

      // Reset the global flag so no later test in the file sees the toggle.
      dotenv.clean();
    });
  });

  // The relationships the user is the CONTACT of — the only surface
  // `set_safety_sms_opt_in` can be reached from once the confirm step is
  // behind them (decisions 726).
  group('SettingsSafetyScreen — you are a safety contact for', () {
    Future<_ContactOfApi> pumpContactOf(
      WidgetTester tester, {
      bool hasPhone = true,
      bool optInResult = true,
    }) async {
      final api = _ContactOfApi(hasPhone: hasPhone, optInResult: optInResult);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: api),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('You are a safety contact'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets('names the runner and offers the SMS consent, off',
        (tester) async {
      await pumpContactOf(tester);
      expect(find.text('Emergency contact for Jordan'), findsOneWidget);
      final sms = find.widgetWithText(
          SwitchListTile, 'Alert me by SMS as well as email');
      expect(sms, findsOneWidget);
      expect(tester.widget<SwitchListTile>(sms).value, isFalse);
    });

    testWidgets('turning SMS on calls the RPC and follows the server',
        (tester) async {
      final api = await pumpContactOf(tester);
      await tester.tap(find.widgetWithText(
          SwitchListTile, 'Alert me by SMS as well as email'));
      await tester.pumpAndSettle();

      expect(api.optInCalls.length, 1);
      expect(api.optInCalls.first.id, 'rel-1');
      expect(api.optInCalls.first.optIn, isTrue);
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(
                SwitchListTile, 'Alert me by SMS as well as email'))
            .value,
        isTrue,
      );
    });

    testWidgets('a refused write leaves the switch where the server has it',
        (tester) async {
      final api = await pumpContactOf(tester, optInResult: false);
      await tester.tap(find.widgetWithText(
          SwitchListTile, 'Alert me by SMS as well as email'));
      await tester.pumpAndSettle();

      expect(api.optInCalls.length, 1);
      expect(
        tester
            .widget<SwitchListTile>(find.widgetWithText(
                SwitchListTile, 'Alert me by SMS as well as email'))
            .value,
        isFalse,
      );
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('an SMS choice on a relationship that ended meanwhile says so',
        (tester) async {
      final api = await pumpContactOf(tester);
      api
        ..optInRefused = true
        ..withdrawn = true;
      await tester.tap(find.widgetWithText(
          SwitchListTile, 'Alert me by SMS as well as email'));
      await tester.pumpAndSettle();
      expect(
          find.text(lookupAppLocalizations(const Locale('en'))
              .safetyContactOfSmsNoChange),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    });

    for (final (name, saved, readsFail, on) in const [
      ('saved with its reply lost is shown and said as saved', true, false, true),
      ('not saved is shown as it was, and said to have failed', false, false,
        false),
      ('that cannot be read back is claimed neither way', true, true, false),
    ]) {
      testWidgets('an SMS choice $name', (tester) async {
        final api = await pumpContactOf(tester);
        api
          ..optInReplyLost = saved
          ..optInRefused = !saved
          ..readsFail = readsFail;
        final toggle = find.widgetWithText(
            SwitchListTile, 'Alert me by SMS as well as email');
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        final l10n = lookupAppLocalizations(const Locale('en'));
        final error = friendlyError(l10n, Exception('network down'));
        final lines = {
          l10n.safetyContactOfSmsOnToast: saved && !readsFail,
          l10n.safetyContactOfSmsFailed(error): !saved,
          l10n.safetyAnswerUnread(error): readsFail,
        };
        for (final MapEntry(key: line, value: shown) in lines.entries) {
          expect(find.text(line), shown ? findsOneWidget : findsNothing);
        }
        expect(tester.widget<SwitchListTile>(toggle).value, on);
        if (!saved) {
          expect(api.reads, 2, reason: 'the failure is said over a fresh read');
        }
        await tester.pump(const Duration(seconds: 7));
      });
    }

    testWidgets('withdrawing declines, never the owner-scoped remove',
        (tester) async {
      final api = await pumpContactOf(tester);
      await tester.tap(find.widgetWithText(TextButton, 'Withdraw'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Withdraw'),
      ));
      await tester.pumpAndSettle();

      // `removeSafetyContact` is owner-scoped since 720 — wiring the button
      // to it would match nothing here and still report success.
      expect(api.declines, ['rel-1']);
      expect(api.removes, isEmpty);
      expect(find.text('Emergency contact for Jordan'), findsNothing);
      await tester.pump(const Duration(seconds: 6));
    });

    testWidgets('no number on file offers the note, not the toggle',
        (tester) async {
      await pumpContactOf(tester, hasPhone: false);
      expect(
        find.widgetWithText(
            SwitchListTile, 'Alert me by SMS as well as email'),
        findsNothing,
      );
      expect(
        find.textContaining('SMS alerts need a mobile number for you'),
        findsOneWidget,
      );
    });
  });

  group('SettingsSafetyScreen — auto-live-share on the safety audience', () {
    Future<_FakeSettingsSync> pumpGateOpen(WidgetTester tester) async {
      final sync = await _fakeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(
              api: _SafetyAudienceApi(), settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      return sync;
    }

    SwitchListTile autoToggle(WidgetTester tester) =>
        tester.widget<SwitchListTile>(find.widgetWithText(
            SwitchListTile, 'Auto live share'));

    testWidgets('with the gate open the switch says the share is never public',
        (tester) async {
      await pumpGateOpen(tester);
      await _scrollTo(tester, find.text('Auto live share'));
      expect(find.textContaining('It is never public'), findsOneWidget);
      expect(find.textContaining('viewable by anyone with the link'),
          findsNothing);
      expect(autoToggle(tester).value, isFalse,
          reason: 'nothing is armed, so nothing would watch the stub');
    });

    testWidgets('arming the overdue alert turns the unset switch on',
        (tester) async {
      final sync = await pumpGateOpen(tester);
      await tester.tap(await _scrollTo(tester, find.text('Off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('Auto live share'));
      expect(autoToggle(tester).value, isTrue);
      expect(sync.deviceWrites, isEmpty,
          reason: 'the default is derived, never written for the runner');
    });

    testWidgets('an explicit off wins over the default', (tester) async {
      final sync = await pumpGateOpen(tester);
      await tester.tap(await _scrollTo(tester, find.text('Off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('Auto live share'));
      await tester.tap(find.widgetWithText(SwitchListTile, 'Auto live share'));
      await tester.pumpAndSettle();
      expect(sync.deviceWrites, [
        {'auto_live_share': false},
      ]);
      expect(autoToggle(tester).value, isFalse);
    });

    testWidgets('with the gate closed an armed alert never defaults it on',
        (tester) async {
      final sync = await _fakeSync();
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SettingsSafetyScreen(api: null, settingsSync: sync),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(await _scrollTo(tester, find.text('Off')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();
      await _scrollTo(tester, find.text('Auto live share'));
      expect(autoToggle(tester).value, isFalse);
    });
  });

  worstCaseTestWidgets('the safety page', (tester, locale) async {
    final sync = await tester.runAsync(_fakeSync);
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: SettingsSafetyScreen(api: null, settingsSync: sync),
    ));
    await tester.pump();
    await tester.pump();
    await walkScrollable(tester, primaryScrollable(), 'Safety');
  });

  for (final scale in kPromptTextScales) {
    testWidgets('the contact fields name themselves whole in German at '
        '${scale}x text', (tester) async {
      await loadAppFont();
      useSmallPhone(tester, scale);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SettingsSafetyScreen(api: null),
      ));
      await tester.pumpAndSettle();
      expectPromptWhole(tester, 'E-Mail des Kontakts');
      expectPromptWhole(tester, 'Telefon für SMS (optional)');
    });

    testWidgets('Remove on a contact shows its whole word in German at '
        '${scale}x text', (tester) async {
      await loadAppFont();
      useSmallPhone(tester, scale);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: SettingsSafetyScreen(
          api: _ContactListApi([
            SafetyContact(
              id: 'a',
              contactEmail: 'sam@example.com',
              createdAt: DateTime.utc(2026, 5, 1),
            ),
          ]),
        ),
      ));
      await tester.pumpAndSettle();
      final remove = find.widgetWithText(TextButton, 'Entfernen');
      await tester.scrollUntilVisible(remove, 200,
          scrollable: find.byType(Scrollable).first);
      expectButtonWhole(tester, remove);
    });
  }
}
