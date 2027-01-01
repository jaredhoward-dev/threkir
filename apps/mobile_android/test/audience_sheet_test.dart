// "Who can see this" on the phone (decisions § 1874): the four levels,
// named people, revoke, and the two exits the caller acts on.

import 'package:api_client/api_client.dart' show ShareableKind;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ui_kit/ui_kit.dart' show ActionListTile, AppTheme;

import '../lib/audience_level.dart';
import '../lib/dm_recipients.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/audience_sheet.dart';
import 'app_font.dart';
import 'prompt_whole.dart';

class _FakeBackend implements AudienceBackend {
  AudienceColumns? columns =
      const AudienceColumns(isPublic: false, followersOnly: false);
  List<AudiencePerson> shares;

  /// Followers of the owner; [following] is the other direction.
  List<AudiencePerson> people;
  List<AudiencePerson> following;
  bool failSetLevel = false;
  bool failColumns = false;
  bool failShares = false;
  final List<String> calls = [];

  _FakeBackend({
    this.shares = const [],
    this.people = const [],
    this.following = const [],
  });

  @override
  Future<AudienceColumns?> fetchColumns() async {
    if (failColumns) throw Exception('down');
    return columns;
  }

  @override
  Future<List<AudiencePerson>> fetchShares() async =>
      failShares ? throw Exception('down') : shares;

  @override
  Future<AudienceFollowGraph> fetchFollowGraph() async {
    DmCandidateProfile profile(AudiencePerson p) =>
        DmCandidateProfile(id: p.id, displayName: p.displayName);
    return (
      selfId: 'u-owner',
      followers: [for (final p in people) profile(p)],
      following: [for (final p in following) profile(p)],
    );
  }

  @override
  Future<void> setLevel(AudienceLevel level) async {
    calls.add('setLevel:${level.name}');
    if (failSetLevel) throw Exception('refused');
    columns = audienceColumns(level);
    if (levelRevokesGrants(level)) shares = const [];
  }

  @override
  Future<void> addShare(String recipientId) async {
    calls.add('add:$recipientId');
  }

  @override
  Future<void> revokeShare(String recipientId) async {
    calls.add('revoke:$recipientId');
  }
}

const _morgan = AudiencePerson(id: 'u-morgan', displayName: 'Morgan Lee');
const _alex = AudiencePerson(id: 'u-alex', displayName: 'Alex Chen');

AudienceSheetResult? _result;

Future<void> _open(WidgetTester tester, AudienceBackend backend) async {
  _result = null;
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                _result = await showAudienceSheet(context, backend: backend);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await _tap(tester, find.text('open'));
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

bool _selected(WidgetTester tester, AudienceLevel level) => tester
    .widget<ListTile>(find.byKey(ValueKey('audience-level-${level.name}')))
    .selected;

void main() {
  testWidgets('a private run with no grants reads as Only me', (tester) async {
    await _open(tester, _FakeBackend(people: const [_morgan]));
    expect(_selected(tester, AudienceLevel.private), isTrue);
    expect(find.text('Not shared with anyone yet.'), findsOneWidget);
    expect(find.byKey(const ValueKey('audience-share-link')), findsNothing);
  });

  testWidgets('choosing Followers stores it and offers the in-app link', (
    tester,
  ) async {
    final backend = _FakeBackend();
    await _open(tester, backend);
    await _tap(tester, find.byKey(const ValueKey('audience-level-followers')));
    expect(backend.calls, ['setLevel:followers']);
    expect(_selected(tester, AudienceLevel.followers), isTrue);
    expect(find.text('Updated who can see this.'), findsOneWidget);

    await _tap(tester, find.byKey(const ValueKey('audience-share-link')));
    expect(_result, AudienceSheetResult.shareLink);
  });

  testWidgets('Public is handed back to the caller, never written here', (
    tester,
  ) async {
    final backend = _FakeBackend();
    await _open(tester, backend);
    await _tap(tester, find.byKey(const ValueKey('audience-level-public')));
    expect(backend.calls, isEmpty);
    expect(_result, AudienceSheetResult.requestPublic);
  });

  testWidgets('sharing with a person makes the level Specific people', (
    tester,
  ) async {
    final backend = _FakeBackend(people: const [_alex, _morgan]);
    await _open(tester, backend);
    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('audience-person-u-morgan')),
        matching: find.text('Share'),
      ),
    );
    expect(backend.calls, ['add:u-morgan']);
    expect(_selected(tester, AudienceLevel.specific), isTrue);
    expect(
      find.byKey(const ValueKey('audience-shared-u-morgan')),
      findsOneWidget,
    );
    expect(find.text('Morgan Lee can now open it.'), findsOneWidget);
  });

  testWidgets('the search narrows the people list by name', (tester) async {
    await _open(tester, _FakeBackend(people: const [_alex, _morgan]));
    await tester.enterText(
      find.byKey(const ValueKey('audience-search')),
      'mor',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('audience-person-u-morgan')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('audience-person-u-alex')), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey('audience-search')),
      'zzz',
    );
    await tester.pumpAndSettle();
    expect(find.text('No one matches that name.'), findsOneWidget);
  });

  testWidgets(
    'people are merged and ordered by dm_recipients, as web orders them',
    (tester) async {
      await _open(
        tester,
        _FakeBackend(
          people: const [
            AudiencePerson(id: 'u-zoe', displayName: 'zoe'),
            AudiencePerson(id: 'u-unnamed'),
            AudiencePerson(id: 'u-owner', displayName: 'Me'),
            _alex,
          ],
          following: const [
            AudiencePerson(id: 'u-emile', displayName: 'Émile'),
            _alex,
          ],
        ),
      );
      final ids = tester
          .widgetList<ActionListTile>(
            find.byWidgetPredicate(
              (w) =>
                  w is ActionListTile &&
                  w.key is ValueKey<String> &&
                  (w.key! as ValueKey<String>)
                      .value
                      .startsWith('audience-person-'),
            ),
          )
          .map((t) => (t.key! as ValueKey<String>).value)
          .toList();
      // Folded order puts Émile between Alex and zoe, where a plain
      // toLowerCase sort put it last; the unnamed row goes after every name,
      // Alex in both directions is listed once, and the owner never appears.
      expect(ids, [
        'audience-person-u-alex',
        'audience-person-u-emile',
        'audience-person-u-zoe',
        'audience-person-u-unnamed',
      ]);
    },
  );

  testWidgets('the search is accent-folded: "jose" finds José', (tester) async {
    await _open(
      tester,
      _FakeBackend(
        people: const [
          AudiencePerson(id: 'u-jose', displayName: 'José Núñez'),
          AudiencePerson(id: 'u-unnamed'),
          _alex,
        ],
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('audience-search')),
      'jose nun',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('audience-person-u-jose')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('audience-person-u-alex')), findsNothing);
    // An unnamed row has no text the query could have matched, even though
    // it renders under the fallback name.
    expect(
      find.byKey(const ValueKey('audience-person-u-unnamed')),
      findsNothing,
    );
  });

  testWidgets('revoking one person removes them and says so', (tester) async {
    final backend = _FakeBackend(
      shares: const [_morgan],
      people: const [_morgan],
    );
    await _open(tester, backend);
    expect(_selected(tester, AudienceLevel.specific), isTrue);
    await _tap(tester, find.byTooltip('Stop sharing with Morgan Lee'));
    expect(backend.calls, ['revoke:u-morgan']);
    expect(
      find.byKey(const ValueKey('audience-shared-u-morgan')),
      findsNothing,
    );
    expect(find.text('Morgan Lee can no longer open it.'), findsOneWidget);
    expect(_selected(tester, AudienceLevel.private), isTrue);
  });

  testWidgets('Only me with live grants asks first, and Cancel keeps them', (
    tester,
  ) async {
    final backend = _FakeBackend(shares: const [_morgan]);
    await _open(tester, backend);
    await _tap(tester, find.byKey(const ValueKey('audience-level-private')));
    expect(find.text('Stop sharing with everyone?'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(backend.calls, isEmpty);
    expect(_selected(tester, AudienceLevel.specific), isTrue);

    await _tap(tester, find.byKey(const ValueKey('audience-level-private')));
    await _tap(tester, find.widgetWithText(TextButton, 'Only me'));
    expect(backend.calls, ['setLevel:private']);
    expect(find.text('Not shared with anyone yet.'), findsOneWidget);
  });

  testWidgets('an unread share list is not Only me, and Only me still asks', (
    tester,
  ) async {
    final backend = _FakeBackend(shares: const [_morgan])..failShares = true;
    await _open(tester, backend);
    for (final level in audienceLevels) {
      expect(_selected(tester, level), isFalse);
    }
    await _tap(tester, find.byKey(const ValueKey('audience-level-private')));
    expect(find.text('Stop sharing with everyone?'), findsOneWidget);
    expect(backend.calls, isEmpty);
  });

  testWidgets('a refused change is reported and the level stays put', (
    tester,
  ) async {
    final backend = _FakeBackend()..failSetLevel = true;
    await _open(tester, backend);
    await _tap(tester, find.byKey(const ValueKey('audience-level-followers')));
    expect(_selected(tester, AudienceLevel.private), isTrue);
    expect(
      find.textContaining("Couldn't change who can see this"),
      findsOneWidget,
    );
  });

  testWidgets('an unreadable row offers retry instead of the levels', (
    tester,
  ) async {
    final backend = _FakeBackend()..failColumns = true;
    await _open(tester, backend);
    expect(
      find.byKey(const ValueKey('audience-columns-error')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('audience-level-private')), findsNothing);

    backend.failColumns = false;
    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('audience-columns-error')),
        matching: find.text('Retry'),
      ),
    );
    expect(_selected(tester, AudienceLevel.private), isTrue);
  });

  group('audienceLinkUrl', () {
    test('builds the in-app link from the base, trailing slashes trimmed', () {
      expect(audienceLinkUrl(ShareableKind.run, 'r1', webBase: 'https://x.test/'),
          'https://x.test/runs/r1');
      expect(audienceLinkUrl(ShareableKind.route, 'q1', webBase: 'https://x.test'),
          'https://x.test/routes/q1');
    });
    test('a blank base falls back to production, not a relative link', () {
      expect(audienceLinkUrl(ShareableKind.run, 'r1', webBase: ''),
          'https://threkir.com/runs/r1');
    });
  });

  for (final scale in kPromptTextScales) {
    testWidgets('the people list shows its buttons and search hint whole in '
        'German at ${scale}x text', (tester) async {
      await loadAppFont();
      useSmallPhone(tester, scale);
      tester.view.physicalSize = const Size(320, 640);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        locale: const Locale('de'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAudienceSheet(context,
                  backend: _FakeBackend(
                      shares: const [_morgan], people: const [_alex, _morgan])),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      final l10n = lookupAppLocalizations(const Locale('de'));
      expectPromptWhole(tester, l10n.audienceSearchHint);
      final share = find.widgetWithText(TextButton, l10n.audienceShareAction,
          skipOffstage: false);
      await tester.ensureVisible(share);
      await tester.pumpAndSettle();
      expectButtonWhole(tester, share);
    });
  }
}
