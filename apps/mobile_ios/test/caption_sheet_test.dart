import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/caption_sheet.dart';
import '../lib/widgets/top_banner.dart';

// Issue #1374 FS-11: the run, route and club photo galleries closed the editor
// before the write and lost the typed caption when it failed.
void main() {
  Future<List<String?>> open(
    WidgetTester tester, {
    required Future<bool> Function() answer,
  }) async {
    final saved = <String?>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showCaptionSheet(
              context,
              title: 'Edit caption',
              initial: 'Old caption',
              cancelLabel: 'Cancel',
              saveLabel: 'Save',
              onSave: (v) {
                saved.add(v);
                return answer();
              },
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return saved;
  }

  testWidgets('a failed save keeps the editor open with the typed text',
      (tester) async {
    final saved = await open(tester, answer: () async => false);
    await tester.enterText(find.byType(TextField), 'Sunrise over the ridge');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, ['Sunrise over the ridge']);
    expect(find.text('Sunrise over the ridge'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isFalse);
  });

  testWidgets('while the write is in flight the field and buttons hold still',
      (tester) async {
    final gate = Completer<bool>();
    await open(tester, answer: () => gate.future);
    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).readOnly, isTrue);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.byType(CaptionSheet), findsOneWidget,
        reason: 'Cancel is off while saving');

    gate.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(CaptionSheet), findsNothing);
  });

  testWidgets('a cleared caption saves as null', (tester) async {
    final saved = await open(tester, answer: () async => true);
    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, [null]);
  });

  testWidgets('the field opens focused, named, and says its limit',
      (tester) async {
    await open(tester, answer: () async => true);
    expect(
        tester
            .state<EditableTextState>(find.byType(EditableText))
            .widget
            .focusNode
            .hasFocus,
        isTrue);
    expect(find.text('Caption (optional)'), findsOneWidget);
    expect(find.text('11/280'), findsOneWidget);
  });

  testWidgets('a caption past the limit is kept and not sent', (tester) async {
    final saved = await open(tester, answer: () async => true);
    final runner = String.fromCharCode(0x1f3c3);
    await tester.enterText(find.byType(TextField), runner * 281);
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(saved, isEmpty);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        runner * 281);
    await tester.pump(kTopBannerMaxDuration);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), runner * 280);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, [runner * 280]);
  });

  testWidgets('Cancel closes at once with nothing typed, and asks otherwise',
      (tester) async {
    final saved = await open(tester, answer: () async => true);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byType(CaptionSheet), findsNothing);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'New');
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(CaptionSheet), findsOneWidget);
    expect(saved, isEmpty);
  });
}
