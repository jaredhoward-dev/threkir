import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/auth_change_aware.dart';

class _Api extends ApiClient {
  String? user = 'a';
  final _changes = StreamController<String?>.broadcast(sync: true);

  @override
  String? get userId => user;

  @override
  Stream<String?> get authUserChanges => _changes.stream;

  void become(String? id) {
    user = id;
    _changes.add(id);
  }
}

class _Form extends StatefulWidget {
  const _Form(this.api);
  final ApiClient api;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form>
    with AuthChangeAware, ClosesForAnotherAccount {
  @override
  ApiClient? get authApi => widget.api;

  int left = 0;

  @override
  void onAccountLeft() => left++;

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('form'));
}

void main() {
  Future<_Api> open(WidgetTester tester, {String? as = 'a'}) async {
    final api = _Api()..user = as;
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
        MaterialApp(navigatorKey: nav, home: const Text('home')));
    unawaited(nav.currentState!
        .push(MaterialPageRoute<void>(builder: (_) => _Form(api))));
    await tester.pumpAndSettle();
    expect(find.text('form'), findsOneWidget);
    return api;
  }

  testWidgets('closes when another account signs in', (tester) async {
    final api = await open(tester);
    api.become(null);
    await tester.pumpAndSettle();
    expect(find.text('form'), findsOneWidget);
    api.become('b');
    await tester.pumpAndSettle();
    expect(find.text('form'), findsNothing);
    expect(find.text('home'), findsOneWidget);
  });

  testWidgets('stays for the same runner signing in again', (tester) async {
    final api = await open(tester);
    final form = tester.state<_FormState>(find.byType(_Form));
    api.become(null);
    expect(form.openerSignedOut, isTrue);
    expect(form.openedByAnother, isFalse);
    api.become('a');
    await tester.pumpAndSettle();
    expect(find.text('form'), findsOneWidget);
    expect(form.openerSignedOut, isFalse);
  });

  testWidgets('onAccountLeft fires for an account leaving, not for a sign-in',
      (tester) async {
    final api = await open(tester, as: null);
    final form = tester.state<_FormState>(find.byType(_Form));
    api.become('a');
    expect(form.left, 0);
    api.become('a');
    expect(form.left, 0);
    api.become(null);
    expect(form.left, 1);
  });

  testWidgets('one opened signed out goes with whoever signs in',
      (tester) async {
    final api = await open(tester, as: null);
    api.become('b');
    await tester.pumpAndSettle();
    expect(find.text('form'), findsOneWidget);
  });
}
