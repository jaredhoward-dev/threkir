import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart' show AppTheme;

import '../lib/account_erasure.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/preferences.dart';
import '../lib/screens/settings_account_screen.dart';
import '../lib/undo_queue.dart';
import '../lib/widgets/top_banner.dart' show kTopBannerMaxDuration;
import '../lib/widgets/undo_bar.dart';
import 'app_font.dart';
import 'prompt_whole.dart';
import 'pump_until.dart';
import 'supabase_test_init.dart';

// Issue #1064: the delete-account challenge is one fixed localized word for
// every account. The email is a Hide My Email relay address here — the case
// the old email challenge made unfinishable.
const _relayEmail = '4554ffzhy7@privaterelay.appleid.com';

class _DeleteApi extends ApiClient {
  int deleteCalls = 0;
  int signOutCalls = 0;
  final List<String> calls = [];
  bool deleteFails = false;
  bool signOutFails = false;

  @override
  String? get userId => 'u1';
  @override
  String? get userEmail => _relayEmail;
  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => null;
  @override
  Future<UserProfileRow?> fetchMyProfile() async => UserProfileRow(profilePrivate: false, 
        shadowHidden: false,
        id: 'u1',
        displayName: 'Runner',
        avatarUrl: null,
      );
  @override
  Future<void> deleteAccount() async {
    deleteCalls++;
    calls.add('deleteAccount');
    if (deleteFails) throw Exception('offline');
  }

  @override
  Future<void> signOut() async {
    signOutCalls++;
    calls.add('signOut');
    if (signOutFails) throw Exception('offline');
  }
}

class _FakeErasure implements AccountErasure {
  _FakeErasure(this.calls);
  final List<String> calls;

  @override
  Future<void> prepare(String userId) async => calls.add('prepare $userId');

  @override
  Future<bool> eraseConfirmed(String userId) async {
    calls.add('erase $userId');
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

bool _supabaseReady = false;

Future<void> _ensureSupabase() async {
  if (_supabaseReady) return;
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  await initializeTestSupabase();
  _supabaseReady = true;
}

Future<void> _openDialog(
  WidgetTester tester,
  _DeleteApi api, {
  Locale locale = const Locale('en'),
  AccountErasure? erasure,
  ThemeData? theme,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SettingsAccountScreen(
        apiClient: api,
        preferences: Preferences(),
        settingsSync: null,
        erasure: erasure,
      ),
    ),
  );
  await tester.pumpAndSettle();
  final l10n = lookupAppLocalizations(locale);
  final tile = find.text(l10n.settingsAccountDeleteAccount);
  await tester.scrollUntilVisible(
    tile,
    300,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.tap(tile);
  await pumpUntil(
    tester,
    () => find.byType(AlertDialog).evaluate().isNotEmpty,
    describe: 'the delete-account dialog to open',
  );
}

Finder get _challengeField => find.descendant(
    of: find.byType(AlertDialog), matching: find.byType(TextField));

FilledButton _deleteButton(WidgetTester tester) => tester.widget<FilledButton>(
      find.descendant(
          of: find.byType(AlertDialog), matching: find.byType(FilledButton)),
    );

Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(_challengeField, text);
  await tester.pump();
}

void main() {
  setUp(() async {
    await _ensureSupabase();
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('label names the fixed word, never the account email',
      (tester) async {
    await _openDialog(tester, _DeleteApi());

    expect(find.text('Type "DELETE" to confirm'), findsOneWidget);
    // Scoped to the dialog: the page behind it shows the signed-in email.
    expect(
        find.descendant(
            of: find.byType(AlertDialog),
            matching: find.textContaining(_relayEmail)),
        findsNothing);
  });

  testWidgets('the account email does not enable Delete', (tester) async {
    await _openDialog(tester, _DeleteApi());

    expect(_deleteButton(tester).onPressed, isNull);
    await _type(tester, _relayEmail);
    expect(_deleteButton(tester).onPressed, isNull);
  });

  testWidgets('the fixed word (any case, padded) confirms and deletes',
      (tester) async {
    final api = _DeleteApi();
    await _openDialog(tester, api);

    await _type(tester, '  delete ');
    expect(_deleteButton(tester).onPressed, isNotNull);

    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await pumpUntil(
      tester,
      () => api.signOutCalls == 1,
      describe: 'deleteAccount + signOut after confirming',
    );
    expect(api.deleteCalls, 1);
    // Let the "Account deleted" banner's dismiss timer expire.
    await tester.pump(kTopBannerMaxDuration);
  });

  // Reason: deleting the account with a delete still held in its undo
  // window ended the session first, so the held commit fired afterwards
  // with no session.
  testWidgets('a delete held in its undo window commits before the account '
      'is deleted', (tester) async {
    addTearDown(debugResetUndo);
    setUndoWindowS(0);
    final api = _DeleteApi();
    undoQueue.defer(DeferredDestruction(
      message: 'Removed',
      commit: () async => api.calls.add('commit'),
      restore: () {},
    ));
    await _openDialog(tester, api);

    await _type(tester, 'DELETE');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await pumpUntil(
      tester,
      () => api.signOutCalls == 1,
      describe: 'deleteAccount + signOut after confirming',
    );
    expect(api.calls, ['commit', 'deleteAccount', 'signOut']);
    await tester.pump(kTopBannerMaxDuration);
  });

  testWidgets('the phone is erased only once the server has confirmed',
      (tester) async {
    final api = _DeleteApi();
    await _openDialog(tester, api, erasure: _FakeErasure(api.calls));
    await _type(tester, 'DELETE');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await pumpUntil(tester, () => api.calls.length == 3,
        describe: 'the erasure after the deletion');
    expect(api.calls, ['prepare u1', 'deleteAccount', 'erase u1']);
    await tester.pump(kTopBannerMaxDuration);
  });

  testWidgets('a deletion that fails erases nothing and stays signed in',
      (tester) async {
    final api = _DeleteApi()..deleteFails = true;
    await _openDialog(tester, api, erasure: _FakeErasure(api.calls));
    await _type(tester, 'DELETE');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    await pumpUntil(tester, () => api.deleteCalls == 1,
        describe: 'the deletion to be tried');
    final l10n = lookupAppLocalizations(const Locale('en'));
    await pumpUntil(
        tester,
        () => find.text(l10n.errorStateRetry).evaluate().isNotEmpty,
        describe: 'the failure to be shown');
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.settingsAccountCancel));
    await tester.pumpAndSettle();
    expect(api.calls, ['prepare u1', 'deleteAccount']);
  });

  // Reason (#1691): the answer can be lost after the account is gone, so the
  // failure offers the same request again, and its yes erases the phone.
  testWidgets('trying again after a lost answer erases once confirmed',
      (tester) async {
    final api = _DeleteApi()..deleteFails = true;
    await _openDialog(tester, api, erasure: _FakeErasure(api.calls));
    await _type(tester, 'DELETE');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    final l10n = lookupAppLocalizations(const Locale('en'));
    await pumpUntil(
        tester,
        () => find.text(l10n.errorStateRetry).evaluate().isNotEmpty,
        describe: 'the way to try again');
    await tester.pumpAndSettle();
    api.deleteFails = false;
    await tester.tap(find.text(l10n.errorStateRetry));
    await pumpUntil(tester, () => api.calls.contains('erase u1'),
        describe: 'the erasure after the second answer');
    expect(api.calls, [
      'prepare u1',
      'deleteAccount',
      'prepare u1',
      'deleteAccount',
      'erase u1',
    ]);
    await tester.pump(kTopBannerMaxDuration);
  });

  testWidgets('a sign-out that fails is not shown as a failed deletion',
      (tester) async {
    final api = _DeleteApi()..signOutFails = true;
    await _openDialog(tester, api);
    await _type(tester, 'DELETE');
    await tester.tap(find.descendant(
        of: find.byType(AlertDialog), matching: find.byType(FilledButton)));
    final l10n = lookupAppLocalizations(const Locale('en'));
    await pumpUntil(
        tester,
        () => find.text(l10n.settingsAccountDeleted).evaluate().isNotEmpty,
        describe: 'the deleted banner');
    await tester.pump(kTopBannerMaxDuration);
  });

  for (final scale in kPromptTextScales) {
    testWidgets('the instruction is whole on a small phone in German at '
        '${scale}x text', (tester) async {
      await loadAppFont();
      await _openDialog(tester, _DeleteApi(),
          locale: const Locale('de'), theme: AppTheme.light);
      useSmallPhone(tester, scale);
      await tester.pumpAndSettle();
      expectPromptWhole(tester, 'Gib „LÖSCHEN“ ein, um zu bestätigen');
    });
  }

  testWidgets('the word follows the locale', (tester) async {
    final api = _DeleteApi();
    await _openDialog(tester, api, locale: const Locale('de'));

    expect(find.text('Gib „LÖSCHEN“ ein, um zu bestätigen'), findsOneWidget);
    await _type(tester, 'DELETE');
    expect(_deleteButton(tester).onPressed, isNull);
    await _type(tester, 'löschen');
    expect(_deleteButton(tester).onPressed, isNotNull);
    expect(api.deleteCalls, 0);
  });
}
