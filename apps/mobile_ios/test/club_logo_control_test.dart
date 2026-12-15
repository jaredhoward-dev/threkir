import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/social_service.dart';
import '../lib/widgets/app_bar_actions.dart';
import '../lib/widgets/club_logo_control.dart';

class _FakeSocial extends SocialService {
  _FakeSocial({this.fail = false});

  final bool fail;
  final List<String> calls = [];
  String? uploadedType;

  @override
  Future<String> uploadClubLogo(
    String clubId, {
    required Uint8List bytes,
    required String contentType,
  }) async {
    calls.add('upload:$clubId');
    uploadedType = contentType;
    if (fail) throw Exception('storage down');
    return 'https://cdn.example/clubs/$clubId/logo.jpg?v=1';
  }

  @override
  Future<void> removeClubLogo(String clubId) async {
    calls.add('remove:$clubId');
    if (fail) throw Exception('storage down');
  }
}

final Uint8List _jpeg =
    Uint8List.fromList(img.encodeJpg(img.Image(width: 4, height: 4)));

Future<List<String?>> _pump(
  WidgetTester tester,
  SocialService social, {
  required bool hasLogo,
  Future<XFile?> Function()? pick,
}) async {
  final changes = <String?>[];
  var busy = false;
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: StatefulBuilder(
      builder: (context, setState) => Scaffold(
        appBar: AppBar(
          actions: [
            AppBarActions(
              actions: ClubLogoActions(
                social: social,
                clubId: 'club-1',
                onChanged: changes.add,
                onBusy: (b) => setState(() => busy = b),
                pickOverride: pick,
                cropOverride: (_, bytes) async => bytes,
              ).menu(context, hasLogo: hasLogo, busy: busy),
            ),
          ],
        ),
      ),
    ),
  ));
  return changes;
}

/// The logo actions live in the page's overflow menu, never as buttons.
Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More'));
  await tester.pumpAndSettle();
}

void main() {
  group('club logo paths', () {
    test('a logo is stored at clubs/{id}/logo.{ext}, as on web', () {
      expect(clubLogoPath('c1', 'image/jpeg'), 'clubs/c1/logo.jpg');
      expect(clubLogoPath('c1', 'image/png'), 'clubs/c1/logo.png');
      expect(clubLogoPath('c1', 'image/webp'), 'clubs/c1/logo.webp');
      expect(clubLogoPath('c1', 'image/heic'), isNull);
    });

    test('the remove-before-insert sweep covers every accepted extension', () {
      expect(clubLogoPaths('c1'), [
        'clubs/c1/logo.jpg',
        'clubs/c1/logo.png',
        'clubs/c1/logo.webp',
      ]);
    });
  });

  group('ClubLogoActions', () {
    testWidgets('offers Add and no Remove when the club has no logo',
        (tester) async {
      await _pump(tester, _FakeSocial(), hasLogo: false);
      await _openMenu(tester);
      expect(find.text('Add logo'), findsOneWidget);
      expect(find.text('Remove logo'), findsNothing);
    });

    testWidgets('uploads the cropped JPEG and reports the new URL',
        (tester) async {
      final social = _FakeSocial();
      final changes = await _pump(tester, social,
          hasLogo: false, pick: () async => XFile.fromData(_jpeg));
      await _openMenu(tester);
      await tester.tap(find.text('Add logo'));
      await tester.pumpAndSettle();
      expect(social.calls, ['upload:club-1']);
      expect(social.uploadedType, 'image/jpeg');
      expect(changes, ['https://cdn.example/clubs/club-1/logo.jpg?v=1']);
      expect(find.text('Club logo updated.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('refuses a file that is not an image before uploading',
        (tester) async {
      final social = _FakeSocial();
      final changes = await _pump(tester, social,
          hasLogo: false,
          pick: () async => XFile.fromData(Uint8List.fromList([1, 2, 3, 4])));
      await _openMenu(tester);
      await tester.tap(find.text('Add logo'));
      await tester.pumpAndSettle();
      expect(social.calls, isEmpty);
      expect(changes, isEmpty);
      expect(find.text('Unsupported image — choose a JPEG, PNG, or WebP.'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a failed upload is surfaced and changes nothing',
        (tester) async {
      final social = _FakeSocial(fail: true);
      final changes = await _pump(tester, social,
          hasLogo: true, pick: () async => XFile.fromData(_jpeg));
      await _openMenu(tester);
      await tester.tap(find.text('Change logo'));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      expect(find.textContaining("Couldn't update the club logo"),
          findsOneWidget);
      await _openMenu(tester);
      expect(find.text('Change logo'), findsOneWidget,
          reason: 'the action is usable again after a failure');
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('Remove asks first, and Cancel removes nothing',
        (tester) async {
      final social = _FakeSocial();
      final changes = await _pump(tester, social, hasLogo: true);
      await _openMenu(tester);
      await tester.tap(find.text('Remove logo'));
      await tester.pumpAndSettle();
      expect(find.text('Remove club logo?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(social.calls, isEmpty);
      expect(changes, isEmpty);
    });

    testWidgets('confirming Remove clears the logo', (tester) async {
      final social = _FakeSocial();
      final changes = await _pump(tester, social, hasLogo: true);
      await _openMenu(tester);
      await tester.tap(find.text('Remove logo'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Remove logo')));
      await tester.pumpAndSettle();
      expect(social.calls, ['remove:club-1']);
      expect(changes, [null]);
      expect(find.text('Club logo removed.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a failed remove is surfaced and keeps the logo',
        (tester) async {
      final social = _FakeSocial(fail: true);
      final changes = await _pump(tester, social, hasLogo: true);
      await _openMenu(tester);
      await tester.tap(find.text('Remove logo'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
          of: find.byType(AlertDialog), matching: find.text('Remove logo')));
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      expect(find.textContaining("Couldn't update the club logo"),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });
  });
}
