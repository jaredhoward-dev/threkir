// ignore_for_file: avoid_relative_lib_imports
import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart'
    show DirectMessageRow, KeysetPage, UserProfileRow;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart' show AppMenuButton, AppTheme;

import '../lib/group_messages.dart';
import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/group_create_screen.dart';
import '../lib/screens/group_thread_screen.dart';
import '../lib/widgets/dm_bubble.dart';
import '../lib/screens/messages_screen.dart';
import '../lib/widgets/group_members_sheet.dart';
import 'app_font.dart';
import 'editor_layout.dart';
import 'pump_until.dart';
import 'three_button_nav_bar.dart';
import 'worst_case_layout.dart'
    show worstCaseApp, worstCaseTestWidgets;

const _me = 'me';
const _group = 'g-1';
const _quiet = Duration(hours: 1);

DirectMessageRow _msg(
  String id, {
  String from = 'p-1',
  int minute = 0,
  String? body,
  String kind = 'text',
}) =>
    DirectMessageRow(
      kind: kind,
      isGroup: true,
      id: id,
      conversationId: _group,
      senderId: from,
      body: body ?? 'body $id',
      createdAt: DateTime.utc(2026, 11, 10, 8, minute),
    );

GroupMember _member(String id, String? role,
        {String state = 'active', String? name}) =>
    GroupMember(userId: id, role: role, state: state, name: name);

DmThread _groupRow({
  String id = _group,
  String? title = 'Tuesday tempo',
  int? members = 3,
  String membership = 'active',
  String? lastBody = 'see you there',
  String lastKind = 'text',
  bool muted = false,
}) =>
    DmThread(
      conversationId: id,
      partnerId: null,
      kind: 'group',
      title: title,
      memberCount: members,
      membershipState: membership,
      lastBody: lastBody,
      lastKind: lastKind,
      lastAt: DateTime.utc(2026, 11, 10, 9),
      lastFromMe: false,
      unread: 0,
      muted: muted,
    );

UserProfileRow _person(String id, String name) => UserProfileRow(
    profilePrivate: false, id: id, displayName: name, shadowHidden: false);

class _FakeApi extends ApiClient {
  /// The flag read: null is a failed read.
  bool? groupsOn = true;
  int flagReads = 0;

  /// Holds a send in flight until completed.
  Completer<void>? sendGate;
  List<DmThread> threads = [];
  Object? threadsError;
  List<GroupInvite> invites = [];
  List<DirectMessageRow> messages = [];
  List<GroupPlaceholder> placeholders = [];
  List<GroupMember> members = [
    _member(_me, 'owner', name: 'Me'),
    _member('p-1', 'member', name: 'Ada'),
    _member('p-2', 'admin', name: 'Grace'),
  ];
  Object? membersError;
  List<UserProfileRow> followers = [];
  List<UserProfileRow> following = [];

  final List<String> calls = [];
  final List<String> sent = [];
  ({String title, List<String> invitees})? created;
  List<String>? invited;

  @override
  String? get userId => _me;

  @override
  Stream<String?> get authUserChanges => const Stream.empty();

  @override
  Future<bool?> fetchGroupMessagesEnabled() async {
    flagReads++;
    return groupsOn;
  }

  @override
  Future<List<DmThread>> fetchDmThreads() async {
    if (threadsError != null) throw threadsError!;
    return threads;
  }

  @override
  Future<List<GroupInvite>> fetchGroupInvites() async => invites;

  @override
  Future<void> acceptGroupInvite(String conversationId) async {
    calls.add('accept:$conversationId');
  }

  @override
  Future<void> declineGroupInvite(String conversationId) async {
    calls.add('decline:$conversationId');
  }

  @override
  Future<String> submitReport({
    required String targetKind,
    required String targetId,
    required String reason,
    String? notes,
  }) async {
    calls.add('report:$targetKind:$targetId:$reason');
    return 'r-1';
  }


  @override
  Future<String> createGroupConversation(
      String title, List<String> invitees) async {
    created = (title: title, invitees: invitees);
    return 'g-new';
  }

  @override
  Future<int> inviteToGroup(String conversationId, List<String> ids) async {
    invited = ids;
    return ids.length;
  }

  @override
  Future<KeysetPage<UserProfileRow>> fetchFollowers(String userId,
          {int limit = 100, List<Object?>? after}) async =>
      KeysetPage(followers, null);

  @override
  Future<KeysetPage<UserProfileRow>> fetchFollowing(String userId,
          {int limit = 100, List<Object?>? after}) async =>
      KeysetPage(following, null);

  @override
  Future<DmThreadPage> fetchGroupThread(String conversationId,
          {DirectMessageRow? before, int limit = 50}) async =>
      DmThreadPage(messages: messages, hasMore: false);

  @override
  Future<List<GroupMember>> fetchGroupMembers(String conversationId) async {
    if (membersError != null) throw membersError!;
    return members;
  }

  @override
  Future<Map<String, ({String? name, String? avatarUrl})>> fetchGroupProfiles(
          List<String> userIds) async =>
      {};

  @override
  Future<List<GroupPlaceholder>> fetchGroupBlockedPlaceholders(
          String conversationId, DateTime? since) async =>
      placeholders;

  @override
  Future<List<DmReactionRecord>> fetchDmReactions(List<String> ids) async =>
      const [];

  @override
  Future<void> markGroupRead(String conversationId, String through) async {
    calls.add('read:$through');
  }

  @override
  Future<bool> fetchDmImagesEnabled() async => false;

  @override
  Future<DirectMessageRow> sendGroupMessage(String conversationId, String body,
      {String? imageId}) async {
    await sendGate?.future;
    sent.add(body);
    return _msg('sent-${sent.length}', from: _me, minute: 59, body: body);
  }

  @override
  Future<void> leaveGroup(String conversationId) async {
    calls.add('leave:$conversationId');
  }

  @override
  Future<void> setDmConversationMuted(String conversationId,
      {required bool muted}) async {
    calls.add('mute:$muted');
  }

  @override
  Future<void> setGroupMemberRole(
      String conversationId, String userId, String role) async {
    calls.add('role:$userId:$role');
  }

  @override
  Future<void> transferGroupOwnership(
      String conversationId, String userId) async {
    calls.add('transfer:$userId');
  }

  @override
  Future<void> removeGroupMember(String conversationId, String userId) async {
    calls.add('remove:$userId');
  }

  @override
  Future<void> renameGroup(String conversationId, String title) async {
    calls.add('rename:$title');
  }
}

Widget _app(Widget home) => MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

Future<void> _drainBanner(WidgetTester tester) =>
    tester.pump(const Duration(seconds: 7));

bool _shows(Finder f) => f.evaluate().isNotEmpty;

/// The fakes answer in microtasks, so a few frames finish what a tap
/// started; a banner the action raises stays on the fake clock for
/// [_drainBanner] to expire.
Future<void> _flush(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.pump();
  }
}

Future<void> _pumpInbox(WidgetTester tester, _FakeApi api,
    {bool requests = false}) async {
  await tester.pumpWidget(_app(MessagesScreen(
    api: api,
    pollInterval: _quiet,
    threadPollInterval: _quiet,
    initialShowRequests: requests,
  )));
  await pumpUntil(tester, () => !_shows(find.byType(LinearProgressIndicator)),
      describe: 'the inbox to load');
  await tester.pump();
}

Future<void> _pumpThread(WidgetTester tester, _FakeApi api,
    {bool left = false}) async {
  await tester.pumpWidget(_app(GroupThreadScreen(
    api: api,
    conversationId: _group,
    title: 'Tuesday tempo',
    initialLeft: left,
    pollInterval: _quiet,
  )));
  await pumpUntil(
    tester,
    () =>
        _shows(find.byKey(const ValueKey('group-unavailable'))) ||
        _shows(find.byKey(const ValueKey('group-history-note'))) ||
        _shows(find.byKey(const ValueKey('group-left-notice'))),
    describe: 'the group thread to load',
  );
}

void main() {
  group('inbox', () {
    testWidgets('with the flag off, groups and New group stay hidden',
        (tester) async {
      final api = _FakeApi()
        ..groupsOn = false
        ..threads = [_groupRow()];
      await _pumpInbox(tester, api);
      expect(find.text('Tuesday tempo'), findsNothing);
      expect(find.byKey(const ValueKey('inbox-new-group')), findsNothing);
    });

    testWidgets(
        'a failed flag read hides groups until the next poll reads it '
        'again; a definite off is not re-read', (tester) async {
      final api = _FakeApi()
        ..groupsOn = null
        ..threads = [_groupRow()];
      const poll = Duration(seconds: 30);
      await tester.pumpWidget(_app(MessagesScreen(
        api: api,
        pollInterval: poll,
        threadPollInterval: _quiet,
      )));
      await pumpUntil(
          tester, () => !_shows(find.byType(LinearProgressIndicator)),
          describe: 'the inbox to load');
      await tester.pump();
      expect(find.text('Tuesday tempo'), findsNothing);
      expect(find.byKey(const ValueKey('inbox-new-group')), findsNothing);

      api.groupsOn = true;
      await tester.pump(poll);
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('inbox-new-group'))),
          describe: 'the poll to read the flag again');
      expect(find.text('Tuesday tempo'), findsOneWidget);
      expect(api.flagReads, 2);

      final off = _FakeApi()
        ..groupsOn = false
        ..threads = [_groupRow()];
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_app(MessagesScreen(
        api: off,
        pollInterval: poll,
        threadPollInterval: _quiet,
      )));
      await pumpUntil(
          tester, () => !_shows(find.byType(LinearProgressIndicator)),
          describe: 'the inbox to load');
      await tester.pump(poll);
      await tester.pump();
      expect(off.flagReads, 1);
      expect(find.text('Tuesday tempo'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a group row shows its title, size and the right preview',
        (tester) async {
      final api = _FakeApi()
        ..threads = [
          _groupRow(),
          _groupRow(
              id: 'g-2',
              title: 'Hill reps',
              members: null,
              membership: 'left',
              lastBody: 'bye'),
          _groupRow(
              id: 'g-3',
              title: 'Tempo club',
              lastKind: 'group_renamed',
              lastBody: 'Tempo club'),
        ];
      await _pumpInbox(tester, api);
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('inbox-new-group'))),
          describe: 'the flag to open the group surfaces');
      expect(find.text('Tuesday tempo'), findsOneWidget);
      expect(find.text('3 members'), findsNWidgets(2));
      expect(find.text('You left this group'), findsOneWidget);
      expect(find.text('Group renamed to Tempo club'), findsOneWidget);
    });

    testWidgets('an invitation sits in Requests; Join opens the group',
        (tester) async {
      final api = _FakeApi()
        ..invites = [
          GroupInvite(
            conversationId: _group,
            title: 'Tuesday tempo',
            inviterName: 'Ada',
            invitedAt: DateTime.utc(2026, 11, 10, 9),
            memberCount: 4,
          ),
        ];
      await _pumpInbox(tester, api);
      await pumpUntil(tester,
          () => _shows(find.byKey(const ValueKey('inbox-show-requests'))),
          describe: 'the Requests link');
      expect(find.text('Requests (1)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('inbox-show-requests')));
      await tester.pump();
      expect(find.text('Ada invited you · 4 members'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('group-invite-accept-g-1')));
      await pumpUntil(tester, () => _shows(find.byType(GroupThreadScreen)),
          describe: 'the joined group to open');
      expect(api.calls, contains('accept:g-1'));
      await _drainBanner(tester);
    });

    testWidgets('Decline asks first, and Cancel leaves the invitation',
        (tester) async {
      final api = _FakeApi()
        ..invites = [
          GroupInvite(
            conversationId: _group,
            title: 'Tuesday tempo',
            invitedAt: DateTime.utc(2026, 11, 10, 9),
            memberCount: 4,
          ),
        ];
      await _pumpInbox(tester, api, requests: true);
      await pumpUntil(
          tester,
          () => _shows(
              find.byKey(const ValueKey('group-invite-decline-g-1'))),
          describe: 'the invitation row');

      await tester.tap(find.byKey(const ValueKey('group-invite-decline-g-1')));
      await tester.pump();
      expect(find.text('Decline the invitation to Tuesday tempo?'),
          findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(api.calls, isNot(contains('decline:g-1')));

      await tester.tap(find.byKey(const ValueKey('group-invite-decline-g-1')));
      await tester.pump();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Decline')));
      await pumpUntil(tester, () => api.calls.contains('decline:g-1'),
          describe: 'the decline to reach the server');
      await tester.pump();
      expect(find.text('Tuesday tempo'), findsNothing);
      await _drainBanner(tester);
    });

    testWidgets('Report files the invitation itself, before joining',
        (tester) async {
      final api = _FakeApi()
        ..invites = [
          GroupInvite(
            conversationId: _group,
            title: 'Tuesday tempo',
            invitedAt: DateTime.utc(2026, 11, 10, 9),
            memberCount: 4,
          ),
        ];
      await _pumpInbox(tester, api, requests: true);
      await pumpUntil(
          tester,
          () => _shows(
              find.byKey(const ValueKey('group-invite-report-g-1'))),
          describe: 'the invitation row');

      await tester.tap(find.byKey(const ValueKey('group-invite-report-g-1')));
      await tester.pumpAndSettle();
      expect(find.text('Report group invitation'), findsOneWidget);
      await tester.tap(find.text('Submit report'));
      await pumpUntil(
          tester, () => api.calls.contains('report:group_invite:g-1:spam'),
          describe: 'the report to reach the server');
      expect(api.calls, isNot(contains('decline:g-1')));
      expect(api.calls, isNot(contains('accept:g-1')));
      await _drainBanner(tester);
    });
  });

  group('new group', () {
    testWidgets('needs a title and two people, then invites them',
        (tester) async {
      final api = _FakeApi()
        ..followers = [_person('p-1', 'Ada'), _person('p-2', 'Grace')]
        ..following = [_person('p-3', 'Linus')];
      String? popped;
      await tester.pumpWidget(_app(Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            popped = await Navigator.of(context).push<String>(
                MaterialPageRoute(
                    builder: (_) => GroupCreateScreen(api: api)));
          },
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('group-person-p-1'))),
          describe: 'the follow graph');

      final submit = find.byKey(const ValueKey('group-create-submit'));
      FilledButton button() => tester.widget<FilledButton>(submit);
      await tester.enterText(
          find.byKey(const ValueKey('group-title-input')), '  Tempo  ');
      await tester.tap(find.byKey(const ValueKey('group-person-p-1')));
      await tester.pump();
      expect(button().onPressed, isNull, reason: 'one person is not a group');
      await tester.tap(find.byKey(const ValueKey('group-person-p-3')));
      await tester.pump();
      expect(find.text('2 of 31 selected'), findsOneWidget);
      expect(button().onPressed, isNotNull);

      await tester.tap(submit);
      await pumpUntil(tester, () => popped != null,
          describe: 'the screen to pop with the new group');
      expect(api.created?.title, 'Tempo');
      expect(api.created?.invitees, ['p-1', 'p-3']);
      expect(popped, 'g-new');
      await _drainBanner(tester);
    });
  });

  // A joined emoji is one glyph on screen and several code points to the
  // server, so the field cannot leave the limit to what the screen shows.
  const family = '\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}';

  group('new group: a title too long for the server', () {
    testWidgets(
        'nine joined emoji are 63 code points: Create is off and the field '
        'says why', (tester) async {
      final api = _FakeApi()
        ..followers = [_person('p-1', 'Ada'), _person('p-2', 'Grace')];
      await tester.pumpWidget(_app(GroupCreateScreen(api: api)));
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('group-person-p-1'))),
          describe: 'the follow graph');
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      final input = find.byKey(const ValueKey('group-title-input'));
      final submit = find.byKey(const ValueKey('group-create-submit'));
      FilledButton button() => tester.widget<FilledButton>(submit);

      await tester.tap(find.byKey(const ValueKey('group-person-p-1')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('group-person-p-2')));
      await tester.pump();
      expect(find.text('2 of 31 selected'), findsOneWidget);
      expect(find.text(l10n.groupsTitleInvalid), findsNothing,
          reason: 'an untouched title is not an error');

      await tester.enterText(input, family * 9);
      await tester.pump();
      expect(tester.widget<TextField>(input).controller!.text, family * 9,
          reason: 'the field does not cut the title short');
      expect(find.text(l10n.groupsTitleInvalid), findsOneWidget);
      expect(button().onPressed, isNull);

      await tester.enterText(input, family * 8);
      await tester.pump();
      expect(find.text(l10n.groupsTitleInvalid), findsNothing);
      expect(button().onPressed, isNotNull);

      await tester.enterText(input, 'x' * 61);
      await tester.pump();
      expect(find.text(l10n.groupsTitleInvalid), findsOneWidget);
      expect(button().onPressed, isNull);
    });
  });

  group('new group: leaving', () {
    Future<void> open(WidgetTester tester, _FakeApi api) async {
      await tester.pumpWidget(_app(Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push<String>(
              MaterialPageRoute(builder: (_) => GroupCreateScreen(api: api))),
          child: const Text('open'),
        ),
      )));
      await tester.tap(find.text('open'));
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('group-person-p-1'))),
          describe: 'the follow graph');
    }

    Future<void> back(WidgetTester tester) async {
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    testWidgets('an untouched form closes; a typed title asks first',
        (tester) async {
      final api = _FakeApi()..followers = [_person('p-1', 'Ada')];
      await open(tester, api);
      await back(tester);
      expect(find.byType(GroupCreateScreen), findsNothing);

      await tester.tap(find.text('open'));
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('group-person-p-1'))),
          describe: 'the follow graph');
      await tester.enterText(
          find.byKey(const ValueKey('group-title-input')), 'Tempo');
      await back(tester);
      expect(find.text('Discard changes?'), findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Discard')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(GroupCreateScreen), findsNothing);
    });

    testWidgets(
        'Create group is reachable at 320 dp, 2x text and a 3-button bar, '
        'with and without the keyboard', (tester) async {
      final api = _FakeApi()..followers = [_person('p-1', 'Ada')];
      await expectEditorSaveReachable(
        tester,
        page: () => GroupCreateScreen(api: api),
        save: find.byKey(const ValueKey('group-create-submit')),
      );
    });
  });

  // Issue #1374 TO-6 / TO-8: the group thread itself, not only its title,
  // at the worst case: a long name over the member count, named senders, a
  // rename line, the history note and the composer.
  worstCaseTestWidgets('A group thread', (tester, locale) async {
    final api = _FakeApi()
      ..messages = [
        _msg('m1',
            from: 'p-1',
            minute: 1,
            body: 'Tempo at six from the north gate, bring a headlamp'),
        _msg('m2',
            from: 'p-2',
            minute: 2,
            body: 'Tuesday tempo crew and friends of the river path',
            kind: 'group_renamed'),
        _msg('m3', from: _me, minute: 3, body: 'In, see you there'),
      ];
    await tester.pumpWidget(worstCaseApp(
      locale: locale,
      home: GroupThreadScreen(
        api: api,
        conversationId: _group,
        title: 'Tuesday tempo crew and friends of the river path',
        pollInterval: _quiet,
      ),
    ));
    await pumpUntil(
      tester,
      () => _shows(find.byKey(const ValueKey('message-composer'))),
      describe: 'the group thread to load',
    );
    await tester.pump();
    final list = tester.state<ScrollableState>(find.descendant(
        of: find.byType(ListView), matching: find.byType(Scrollable)));
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pump();
    expect(find.byKey(const ValueKey('group-history-note')), findsOneWidget);
  });

  group('thread', () {
    testWidgets('names senders, draws the rename line and the blocked place',
        (tester) async {
      final api = _FakeApi()
        ..messages = [
          _msg('m1', from: 'p-1', minute: 1, body: 'tempo at 6'),
          _msg('m2',
              from: 'p-2', minute: 2, body: 'Tempo club', kind: 'group_renamed'),
          _msg('m4', from: _me, minute: 4, body: 'in'),
        ]
        ..placeholders = [
          (id: 'm3', createdAt: DateTime.utc(2026, 11, 10, 8, 1, 30)),
        ];
      await _pumpThread(tester, api);
      await pumpUntil(
          tester, () => _shows(find.text('Message from someone you blocked')),
          describe: 'the blocked placeholder');

      expect(find.text('Ada'), findsOneWidget);
      expect(find.text('Grace renamed the group to Tempo club'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-title')), findsOneWidget);
      expect(find.text('Tempo club'), findsOneWidget,
          reason: 'the newest rename line names the title');
      expect(find.text("Messages from before you joined aren't shown."),
          findsOneWidget);
      expect(api.calls, contains('read:m4'));
    });

    testWidgets('sends to the group and keeps a draft per group',
        (tester) async {
      final api = _FakeApi()..messages = [_msg('m1')];
      await _pumpThread(tester, api);
      await tester.enterText(
          find.byKey(const ValueKey('message-composer')), 'half-typed');
      await tester.pumpWidget(const SizedBox());
      await _pumpThread(tester, api);
      expect(find.text('half-typed'), findsOneWidget,
          reason: 'coming back to the group keeps what was typed');

      await tester.tap(find.byKey(const ValueKey('message-send')));
      await pumpUntil(tester, () => api.sent.isNotEmpty,
          describe: 'the send');
      await tester.pump();
      expect(api.sent, ['half-typed']);
      expect(find.text('half-typed'), findsOneWidget,
          reason: 'the stored message is on screen');
      final composer = tester.widget<TextField>(
          find.byKey(const ValueKey('message-composer')));
      expect(composer.controller!.text, isEmpty);
    });

    testWidgets('text typed while a send is in flight stays in the composer',
        (tester) async {
      final api = _FakeApi()
        ..messages = [_msg('m1')]
        ..sendGate = Completer<void>();
      await _pumpThread(tester, api);
      final field = find.byKey(const ValueKey('message-composer'));
      await tester.enterText(field, 'slow one');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('message-send')));
      await tester.pump();
      await tester.enterText(field, 'typed meanwhile');
      api.sendGate!.complete();
      await pumpUntil(tester, () => api.sent.isNotEmpty, describe: 'the send');
      await tester.pump();
      expect(api.sent, ['slow one']);
      expect(tester.widget<TextField>(field).controller!.text,
          'typed meanwhile');
    });

    testWidgets(
        'a failed flag read shows nothing of the group, and the next poll '
        'opens it', (tester) async {
      final api = _FakeApi()
        ..groupsOn = null
        ..messages = [_msg('m1', body: 'tempo at 6')];
      const poll = Duration(seconds: 10);
      await tester.pumpWidget(_app(GroupThreadScreen(
        api: api,
        conversationId: _group,
        title: 'Tuesday tempo',
        pollInterval: poll,
      )));
      await pumpUntil(tester, () => api.flagReads == 1,
          describe: 'the first flag read');
      await tester.pump();
      expect(find.byKey(const ValueKey('group-unavailable')), findsNothing);
      expect(find.text('tempo at 6'), findsNothing);
      expect(find.byKey(const ValueKey('message-composer')), findsNothing);

      api.groupsOn = true;
      await tester.pump(poll);
      await pumpUntil(tester, () => _shows(find.text('tempo at 6')),
          describe: 'the poll to read the flag again and load the thread');
      expect(find.byKey(const ValueKey('message-composer')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets(
        'a blocked renamer\'s newer rename leaves the header on the group\'s '
        'own title, not an older rename line', (tester) async {
      final api = _FakeApi()
        ..threads = [_groupRow(title: 'Hill reps')]
        ..messages = [
          _msg('m1',
              from: 'p-2', minute: 1, body: 'Tempo club', kind: 'group_renamed'),
          _msg('m2', from: 'p-1', minute: 2, body: 'see you'),
        ]
        ..placeholders = [(id: 'm3', createdAt: DateTime.utc(2026, 11, 10, 8, 3))];
      await _pumpThread(tester, api);
      String header() =>
          tester.widget<Text>(find.byKey(const ValueKey('group-title'))).data!;
      await pumpUntil(tester, () => header() == 'Hill reps',
          describe: 'the header to take the group row\'s title');
      expect(header(), isNot('Tempo club'));
    });

    testWidgets('Leave asks first; Cancel stays', (tester) async {
      final api = _FakeApi()..messages = [_msg('m1')];
      await _pumpThread(tester, api);
      await tester.tap(find.byKey(const ValueKey('group-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('group-leave')));
      await tester.pumpAndSettle();
      expect(find.text('Leave Tuesday tempo?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(api.calls, isNot(contains('leave:g-1')));

      await tester.tap(find.byKey(const ValueKey('group-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('group-leave')));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Leave')));
      await pumpUntil(tester, () => api.calls.contains('leave:g-1'),
          describe: 'the leave to reach the server');
      await _drainBanner(tester);
    });

    testWidgets('someone who left reads only their own messages, no composer',
        (tester) async {
      final api = _FakeApi()
        ..membersError = const GroupActionRefused(GroupRefusal.notFound)
        ..messages = [
          _msg('m1', from: 'p-1', body: 'not for a leaver'),
          _msg('m2', from: _me, minute: 1, body: 'mine'),
        ];
      await _pumpThread(tester, api, left: true);
      expect(find.byKey(const ValueKey('group-left-notice')), findsOneWidget);
      expect(find.text('mine'), findsOneWidget);
      expect(find.text('not for a leaver'), findsNothing);
      expect(find.byKey(const ValueKey('message-composer')), findsNothing);
      expect(find.byKey(const ValueKey('group-leave')), findsNothing);
    });

    testWidgets('a group the viewer is not in, or the flag off, is unavailable',
        (tester) async {
      final api = _FakeApi()
        ..membersError = const GroupActionRefused(GroupRefusal.notFound);
      await _pumpThread(tester, api);
      expect(find.text("This group isn't available."), findsOneWidget);

      final off = _FakeApi()
        ..groupsOn = false
        ..messages = [_msg('m1')];
      await tester.pumpWidget(const SizedBox());
      await _pumpThread(tester, off);
      expect(find.text("This group isn't available."), findsOneWidget);
      expect(find.byKey(const ValueKey('message-composer')), findsNothing);
    });

    testWidgets('mute is in the menu, runs at once and then offers unmute',
        (tester) async {
      final api = _FakeApi()..messages = [_msg('m1')];
      await _pumpThread(tester, api);
      await tester.tap(find.byKey(const ValueKey('group-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Mute'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('group-mute-toggle')));
      await pumpUntil(tester, () => api.calls.contains('mute:true'),
          describe: 'the mute');
      await _drainBanner(tester);
      await tester.tap(find.byKey(const ValueKey('group-menu')));
      await tester.pumpAndSettle();
      expect(find.text('Unmute'), findsOneWidget);
    });

    testWidgets('a mute that was not read is not drawn as off', (tester) async {
      final api = _FakeApi()
        ..messages = [_msg('m1')]
        ..threads = [_groupRow(muted: true)]
        ..threadsError = StateError('offline');
      await _pumpThread(tester, api);
      await tester.pump();
      final menu = find.byKey(const ValueKey('group-menu'));
      final mute = find.byKey(const ValueKey('group-mute-toggle'));
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(mute, findsNothing);
      expect(find.byKey(const ValueKey('group-leave')), findsOneWidget);

      api.threadsError = null;
      await tester.tap(find.byKey(const ValueKey('group-mute-retry')));
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(find.text('Unmute'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-mute-retry')), findsNothing);
      expect(api.calls.where((c) => c.startsWith('mute')), isEmpty);
    });

    testWidgets('leaving mid-send keeps a failed message and what was typed '
        'after it', (tester) async {
      final api = _FakeApi()
        ..messages = [_msg('m1')]
        ..sendGate = Completer<void>();
      await _pumpThread(tester, api);
      final field = find.byKey(const ValueKey('message-composer'));
      await tester.enterText(field, 'see you at 6');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('message-send')));
      await tester.pump();
      await tester.enterText(field, 'by the gate');
      await tester.pumpWidget(const SizedBox());
      api.sendGate!.completeError(StateError('down'));
      await tester.pump();

      await _pumpThread(tester, api);
      expect(tester.widget<TextField>(field).controller!.text,
          'see you at 6\nby the gate');
    });

    testWidgets('a poll that already holds the message being sent does not '
        'show it twice', (tester) async {
      const poll = Duration(seconds: 10);
      final api = _FakeApi()
        ..messages = [_msg('m1')]
        ..sendGate = Completer<void>();
      await tester.pumpWidget(_app(GroupThreadScreen(
        api: api,
        conversationId: _group,
        title: 'Tuesday tempo',
        pollInterval: poll,
      )));
      final field = find.byKey(const ValueKey('message-composer'));
      await pumpUntil(tester, () => _shows(field), describe: 'the composer');
      await tester.enterText(field, 'see you at 6');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('message-send')));
      await tester.pump();
      // Stored on the server, its answer still on the way.
      api.messages = [
        _msg('m1'),
        _msg('sent-1', from: _me, minute: 59, body: 'see you at 6'),
      ];
      await tester.pump(poll);
      await tester.pump();
      expect(find.text('see you at 6'), findsOneWidget);

      api.sendGate!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.text('see you at 6'), findsOneWidget);
    });

    testWidgets('a message shows as sending at once, and a failed one comes '
        'back above what was typed since', (tester) async {
      final api = _FakeApi()
        ..messages = [_msg('m1')]
        ..sendGate = Completer<void>();
      await _pumpThread(tester, api);
      final field = find.byKey(const ValueKey('message-composer'));
      await tester.enterText(field, 'see you at 6');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('message-send')));
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(
          find.byWidgetPredicate((w) =>
              w is DmBubble && w.sending && w.body == 'see you at 6'),
          findsOneWidget);

      await tester.enterText(field, 'by the gate');
      api.sendGate!.completeError(StateError('down'));
      await pumpUntil(
          tester,
          () => !tester
              .widgetList<DmBubble>(find.byType(DmBubble))
              .any((b) => b.sending),
          describe: 'the failure');
      expect(tester.widget<TextField>(field).controller!.text,
          'see you at 6\nby the gate');
      await _drainBanner(tester);
    });
  });

  group('members sheet', () {
    Future<void> pumpSheet(WidgetTester tester, _FakeApi api,
        {List<GroupMember>? members}) async {
      await tester.pumpWidget(_app(Scaffold(
        body: GroupMembersSheet(
          api: api,
          conversationId: _group,
          title: 'Tuesday tempo',
          members: members ?? api.members,
          onChanged: () async {},
        ),
      )));
      await tester.pump();
    }

    Future<void> pick(WidgetTester tester, String user, String action) async {
      await tester.tap(find.byKey(ValueKey('group-member-menu-$user')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('group-member-$action-$user')));
      await tester.pumpAndSettle();
    }

    testWidgets('the owner sees roles, admins first, invitations last',
        (tester) async {
      final api = _FakeApi()
        ..members = [
          _member('i-1', null, state: 'invited', name: 'Ivy'),
          _member('p-1', 'member', name: 'Ada'),
          _member(_me, 'owner', name: 'Me'),
          _member('p-2', 'admin', name: 'Grace'),
        ];
      await pumpSheet(tester, api);
      expect(find.text('3 members'), findsOneWidget);
      final order = tester
          .widgetList<ListTile>(find.byType(ListTile))
          .map((t) => t.key)
          .toList();
      expect(order, [
        const ValueKey('group-member-me'),
        const ValueKey('group-member-p-2'),
        const ValueKey('group-member-p-1'),
        const ValueKey('group-member-i-1'),
      ]);
      expect(find.text('Me (you)'), findsOneWidget);
      expect(find.text('Invited'), findsOneWidget);
      expect(find.byKey(const ValueKey('group-member-menu-me')), findsNothing);
    });

    testWidgets('making an admin runs at once; removal and hand-over confirm',
        (tester) async {
      final api = _FakeApi();
      await pumpSheet(tester, api);

      await pick(tester, 'p-1', 'promote');
      expect(api.calls, contains('role:p-1:admin'));
      await _drainBanner(tester);

      await pick(tester, 'p-1', 'remove');
      expect(find.text('Remove Ada from the group?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.calls, isNot(contains('remove:p-1')));
      await pick(tester, 'p-1', 'remove');
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Remove')));
      await _flush(tester);
      expect(api.calls.contains('remove:p-1'), isTrue);
      await _drainBanner(tester);

      await pick(tester, 'p-2', 'transfer');
      expect(find.text('Make Grace the owner?'), findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Make owner')));
      await _flush(tester);
      expect(api.calls.contains('transfer:p-2'), isTrue);
      await _drainBanner(tester);
    });

    testWidgets('an admin cancels an invitation but changes no roles',
        (tester) async {
      final api = _FakeApi()
        ..members = [
          _member('o-1', 'owner', name: 'Olu'),
          _member(_me, 'admin', name: 'Me'),
          _member('p-1', 'member', name: 'Ada'),
          _member('i-1', null, state: 'invited', name: 'Ivy'),
        ];
      await pumpSheet(tester, api);
      expect(find.byKey(const ValueKey('group-member-menu-o-1')), findsNothing,
          reason: 'nobody removes the owner');
      await tester.tap(find.byKey(const ValueKey('group-member-menu-p-1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-member-promote-p-1')),
          findsNothing);
      await tester.tapAt(Offset.zero);
      await tester.pumpAndSettle();

      await pick(tester, 'i-1', 'remove');
      expect(find.text('Cancel the invitation to Ivy?'), findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Cancel invitation')));
      await _flush(tester);
      expect(api.calls.contains('remove:i-1'), isTrue);
      await _drainBanner(tester);
    });

    testWidgets('a member sees the roster and nothing to manage',
        (tester) async {
      final api = _FakeApi()
        ..members = [
          _member('o-1', 'owner', name: 'Olu'),
          _member(_me, 'member', name: 'Me'),
        ];
      await pumpSheet(tester, api);
      expect(find.byKey(const ValueKey('group-rename')), findsNothing);
      expect(find.byKey(const ValueKey('group-invite-more')), findsNothing);
      expect(find.byType(AppMenuButton), findsNothing);
    });

    testWidgets('invite picks from the follow graph, minus the group',
        (tester) async {
      final api = _FakeApi()
        ..followers = [_person('p-1', 'Ada'), _person('p-9', 'Zed')];
      await pumpSheet(tester, api);
      await tester.tap(find.byKey(const ValueKey('group-invite-more')));
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('group-person-p-9'))),
          describe: 'the picker');
      expect(find.byKey(const ValueKey('group-person-p-1')), findsNothing,
          reason: 'already a member');
      await tester.tap(find.byKey(const ValueKey('group-person-p-9')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('group-invite-send')));
      await _flush(tester);
      expect(api.invited, isNotNull);
      expect(api.invited, ['p-9']);
      await _drainBanner(tester);
    });

    Future<void> openSheet(WidgetTester tester, _FakeApi api,
            {double keyboard = 0}) =>
        openSheetOverNavBar(
          tester,
          (context) => showGroupMembersSheet(
            context,
            api: api,
            conversationId: _group,
            title: 'Tuesday tempo',
            members: api.members,
            onChanged: () async {},
          ),
          keyboard: keyboard,
        );

    testWidgets(
        'with the keyboard up, the people the search finds and Send invites '
        'stay above it (issue #1374 IK-2)', (tester) async {
      final api = _FakeApi()
        ..followers = [
          for (var i = 0; i < 8; i++) _person('f-$i', 'Runner $i'),
          _person('p-9', 'Zed'),
        ];
      await openSheet(tester, api, keyboard: 300);
      await tester.tap(find.byKey(const ValueKey('group-invite-more')));
      await pumpUntil(
          tester, () => _shows(find.byKey(const ValueKey('group-person-p-9'))),
          describe: 'the picker');
      await tester.enterText(
          find.byKey(const ValueKey('group-people-search')), 'Zed');
      await tester.pumpAndSettle();
      final zed = find.byKey(const ValueKey('group-person-p-9'));
      await tester.ensureVisible(zed);
      await tester.pumpAndSettle();
      expect(tester.getRect(zed).bottom, lessThanOrEqualTo(780 - 300));
      expect(zed.hitTestable(), findsOneWidget);
      await tester.tap(zed);
      await tester.pump();
      expectAboveNavBar(
          tester, find.byKey(const ValueKey('group-invite-send')));
    });

    testWidgets('Back with a rename typed asks before dropping it',
        (tester) async {
      await openSheet(tester, _FakeApi());
      await tester.tap(find.byKey(const ValueKey('group-rename')));
      await tester.pump();
      await tester.enterText(
          find.byKey(const ValueKey('group-rename-input')), 'Hill reps');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      expect(find.text(l10n.discardChangesTitle), findsOneWidget);
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(l10n.discardChangesCancel)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('group-members-sheet')), findsOneWidget);
      expect(find.text('Hill reps'), findsOneWidget);
    });

    testWidgets('rename saves a trimmed title', (tester) async {
      final api = _FakeApi();
      await pumpSheet(tester, api);
      await tester.tap(find.byKey(const ValueKey('group-rename')));
      await tester.pump();
      await tester.enterText(
          find.byKey(const ValueKey('group-rename-input')), '  Hill reps ');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('group-rename-save')));
      await _flush(tester);
      expect(api.calls.contains('rename:Hill reps'), isTrue);
      await _drainBanner(tester);
    });

    testWidgets(
        'rename says why Save is off for a title too long for the server',
        (tester) async {
      final api = _FakeApi();
      await pumpSheet(tester, api);
      final l10n = await AppLocalizations.delegate.load(const Locale('en'));
      await tester.tap(find.byKey(const ValueKey('group-rename')));
      await tester.pump();
      final input = find.byKey(const ValueKey('group-rename-input'));
      final save = find.byKey(const ValueKey('group-rename-save'));
      FilledButton button() => tester.widget<FilledButton>(save);
      expect(find.text(l10n.groupsTitleInvalid), findsNothing);

      await tester.enterText(input, family * 9);
      await tester.pump();
      expect(find.text(l10n.groupsTitleInvalid), findsOneWidget);
      expect(button().onPressed, isNull);

      await tester.enterText(input, '   ');
      await tester.pump();
      expect(find.text(l10n.groupsTitleInvalid), findsOneWidget);
      expect(button().onPressed, isNull);

      await tester.enterText(input, family * 8);
      await tester.pump();
      expect(find.text(l10n.groupsTitleInvalid), findsNothing);
      await tester.tap(save);
      await _flush(tester);
      expect(api.calls.contains('rename:${family * 8}'), isTrue);
      await _drainBanner(tester);
    });
  });

  group('thread layout', () {
    const longName = 'Tuesday tempo and the long Sunday hill-repeat crew';

    Future<void> pumpWorst(WidgetTester tester, _FakeApi api,
        {double keyboard = 0,
        bool left = false,
        Size phone = const Size(320, 640),
        bool pushed = false,
        Locale? locale,
        ThemeData? theme}) async {
      tester.view.physicalSize = phone;
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(
          bottom: keyboard > 0 ? 0 : kThreeButtonNavBar);
      tester.view.viewPadding =
          const FakeViewPadding(bottom: kThreeButtonNavBar);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.reset);
      final thread = GroupThreadScreen(
        api: api,
        conversationId: _group,
        title: longName,
        initialLeft: left,
        pollInterval: _quiet,
      );
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        initialRoute: pushed ? '/thread' : '/',
        routes: {
          '/': (_) => pushed ? const Scaffold() : thread,
          '/thread': (_) => thread,
        },
      ));
      await pumpUntil(
        tester,
        () =>
            _shows(find.byKey(const ValueKey('message-composer'))) ||
            _shows(find.byKey(const ValueKey('group-left-notice'))),
        describe: 'the group thread footer',
      );
      await tester.pump();
    }

    void expectOnScreen(WidgetTester tester, Key key, {required double floor}) {
      expect(tester.takeException(), isNull);
      final r = tester.getRect(find.byKey(key));
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(320 + 0.5));
      expect(r.top, greaterThan(tester.getRect(find.byType(AppBar)).bottom));
      expect(r.bottom, lessThanOrEqualTo(floor + 0.5),
          reason: '$key sits under the system bar or the keyboard');
    }

    testWidgets('the composer and Send clear a 48 dp bar at 2x on 320 dp',
        (tester) async {
      final api = _FakeApi()
        ..messages = [
          for (var i = 0; i < 20; i++) _msg('m$i', minute: i, body: 'hi $i'),
        ];
      await pumpWorst(tester, api);

      expect(find.byKey(const ValueKey('group-member-count')), findsOneWidget);
      expectOnScreen(tester, const ValueKey('message-composer'), floor: 592);
      expectOnScreen(tester, const ValueKey('message-send'), floor: 592);
      expect(find.byKey(const ValueKey('message-send')).hitTestable(),
          findsOneWidget);
      expect(tester.getRect(find.byKey(const ValueKey('message-send'))).bottom,
          greaterThan(592 - kThreeButtonNavBar),
          reason: 'the composer pads the nav bar a second time');
      for (final k in const [
        'group-members-button',
        'group-menu',
      ]) {
        expect(find.byKey(ValueKey(k)).hitTestable(), findsOneWidget,
            reason: '$k is cut from the bar');
      }
    });

    // Issue #1594 TO-8: does the two-line title overflow the top bar at the
    // largest text size? A full group, so the count is at its longest, in
    // every locale. The bar draws its title at 1.34x at most (Flutter's
    // AppBar clamps it), and a name or count it still shortens is whole on a
    // long press.
    for (final phone in const [Size(360, 800), Size(320, 640)]) {
      for (final locale in AppLocalizations.supportedLocales) {
        testWidgets(
            'the name and a full group\'s count sit inside the top bar at 2x '
            'on ${phone.width.toInt()} dp [${locale.toLanguageTag()}]',
            (tester) async {
          final api = _FakeApi()
            ..messages = [_msg('m1')]
            ..members = [
              _member(_me, 'owner', name: 'Me'),
              for (var i = 1; i < kGroupMaxMembers; i++)
                _member('p-$i', 'member', name: 'Runner $i'),
            ];
          await pumpWorst(tester, api,
              phone: phone, pushed: true, locale: locale);
          expect(tester.takeException(), isNull);
          expect(find.byType(BackButton).hitTestable(), findsOneWidget);

          final l10n = lookupAppLocalizations(locale);
          final countText = l10n.groupsMemberCount(kGroupMaxMembers);
          final nameFinder = find.byKey(const ValueKey('group-title'));
          final countFinder = find.byKey(const ValueKey('group-member-count'));
          expect(tester.widget<Text>(nameFinder).data, longName);
          expect(tester.widget<Text>(countFinder).data, countText);

          final bar = tester.getRect(find.byType(AppBar));
          expect(bar.right, phone.width);
          final name = tester.getRect(nameFinder);
          final count = tester.getRect(countFinder);
          final actions = tester
              .getRect(find.byKey(const ValueKey('group-members-button')));
          for (final (what, r) in [('the name', name), ('the count', count)]) {
            expect(r.width, greaterThan(0), reason: '$what has no width');
            expect(r.height, greaterThan(0), reason: '$what has no height');
            expect(r.top, greaterThanOrEqualTo(bar.top),
                reason: '$what rises out of the bar');
            expect(r.bottom, lessThanOrEqualTo(bar.bottom),
                reason: '$what is clipped by the bar');
            expect(
                r.left,
                greaterThanOrEqualTo(
                    tester.getRect(find.byType(BackButton)).right),
                reason: '$what runs under Back');
            expect(r.right, lessThanOrEqualTo(actions.left),
                reason: '$what runs under the bar actions');
          }
          expect(name.bottom, lessThanOrEqualTo(count.top),
              reason: 'the name and the count overlap');
          expect(nameFinder.hitTestable(), findsOneWidget);
          expect(countFinder.hitTestable(), findsOneWidget);
          for (final (finder, whole) in [
            (nameFinder, longName),
            (countFinder, countText),
          ]) {
            if (tester.renderObject<RenderParagraph>(finder).didExceedMaxLines) {
              expect(find.byTooltip(whole), findsOneWidget,
                  reason: '"$whole" is shortened with no long-press to read '
                      'it whole');
            }
          }
          for (final k in const [
            'group-members-button',
            'group-menu',
          ]) {
            final f = find.byKey(ValueKey(k));
            expect(f.hitTestable(), findsOneWidget,
                reason: '$k is cut from the bar');
            final r = tester.getRect(f);
            expect(r.width, greaterThanOrEqualTo(48), reason: k);
            expect(r.height, greaterThanOrEqualTo(48), reason: k);
            expect(r.right, lessThanOrEqualTo(phone.width), reason: k);
            expect(r.bottom, lessThanOrEqualTo(bar.bottom), reason: k);
          }
        });
      }
    }

    // The test font draws every glyph a full em wide, so it cannot say
    // whether the bar's one-line name and count are cut on a phone. In the
    // app's own font and theme: the count is whole in every locale, and the
    // name keeps its first letters (6 of them on 320 dp, 9 on 360 dp, when
    // this was written) before the ellipsis.
    for (final phone in const [Size(360, 800), Size(320, 640)]) {
      for (final locale in AppLocalizations.supportedLocales) {
        testWidgets(
            'in the app font a full group\'s count is whole and the name '
            'starts readably at 2x on ${phone.width.toInt()} dp '
            '[${locale.toLanguageTag()}]', (tester) async {
          await tester.runAsync(loadAppFont);
          final api = _FakeApi()
            ..messages = [_msg('m1')]
            ..members = [
              _member(_me, 'owner', name: 'Me'),
              for (var i = 1; i < kGroupMaxMembers; i++)
                _member('p-$i', 'member', name: 'Runner $i'),
            ];
          await pumpWorst(tester, api,
              phone: phone,
              pushed: true,
              locale: locale,
              theme: AppTheme.light);
          expect(tester.takeException(), isNull);

          final count = tester.renderObject<RenderParagraph>(
              find.byKey(const ValueKey('group-member-count')));
          expect(count.text.toPlainText(),
              lookupAppLocalizations(locale).groupsMemberCount(kGroupMaxMembers));
          expect(count.didExceedMaxLines, isFalse,
              reason: 'the member count is cut short');

          final name = tester.renderObject<RenderParagraph>(
              find.byKey(const ValueKey('group-title')));
          final shown = name
              .getPositionForOffset(
                  Offset(name.size.width - 1, name.size.height / 2))
              .offset;
          expect(shown, greaterThanOrEqualTo(5),
              reason: 'the bar leaves the name $shown characters');
        });
      }
    }

    testWidgets('the composer rises above the keyboard', (tester) async {
      final api = _FakeApi()..messages = [_msg('m1')];
      await pumpWorst(tester, api, keyboard: 280);

      expectOnScreen(tester, const ValueKey('message-composer'), floor: 360);
      expectOnScreen(tester, const ValueKey('message-send'), floor: 360);
    });

    testWidgets('the left notice wraps whole above the 48 dp bar',
        (tester) async {
      final api = _FakeApi()
        ..membersError = const GroupActionRefused(GroupRefusal.notFound)
        ..messages = [_msg('m1', from: _me, body: 'mine')];
      await pumpWorst(tester, api, left: true);

      expect(find.byKey(const ValueKey('message-composer')), findsNothing);
      expectOnScreen(tester, const ValueKey('group-left-notice'), floor: 592);
      expect(
          tester.getRect(find.byKey(const ValueKey('group-left-notice'))).bottom,
          greaterThan(592 - kThreeButtonNavBar),
          reason: 'the notice pads the nav bar a second time');
      final notice = tester.getRect(find.text(
          'You left this group. You can still unsend your own messages.'));
      expect(notice.width, greaterThan(200),
          reason: 'the notice is squeezed to a word per line');
    });
  });
}
