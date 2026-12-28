import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/l10n/gen/app_localizations_en.dart';
import '../lib/widgets/char_limit_counter.dart';
import '../lib/widgets/chat_composer.dart';
import '../lib/widgets/top_banner.dart';

final _l10n = AppLocalizationsEn();
final _runner = String.fromCharCode(0x1f3c3);
final _family = String.fromCharCodes(
    [0x1f468, 0x200d, 0x1f469, 0x200d, 0x1f467, 0x200d, 0x1f466]);

void main() {
  late TextEditingController controller;
  late List<bool> refused;

  setUp(() {
    controller = TextEditingController();
    refused = [];
  });
  tearDown(() => controller.dispose());

  Future<void> pump(WidgetTester tester, {bool onlyOver = false}) =>
      tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(children: [
              const SizedBox(height: 200),
              TextField(
                controller: controller,
                buildCounter:
                    charLimitCounter(controller, 60, onlyOver: onlyOver),
              ),
              TextButton(
                onPressed: () =>
                    refused.add(refuseTooLong(context, [controller])),
                child: const Text('save'),
              ),
            ]),
          ),
        ),
      ));

  Future<void> save(WidgetTester tester) async {
    await tester.tap(find.text('save'));
    await tester.pump();
  }

  testWidgets('the count agrees with the limit for emoji the server takes',
      (tester) async {
    await pump(tester);
    await tester.enterText(find.byType(TextField), _runner * 60);
    await tester.pump();
    expect(find.text('60/60'), findsOneWidget);
    await save(tester);
    expect(refused, [false]);
  });

  testWidgets('a long paste is kept, counted in the error colour and refused',
      (tester) async {
    await pump(tester);
    final pasted = _family * 9;
    await tester.enterText(find.byType(TextField), pasted);
    await tester.pump();
    expect(controller.text, pasted);
    final count = tester.widget<Text>(find.text('63/60'));
    final scheme =
        Theme.of(tester.element(find.byType(TextField))).colorScheme;
    expect(count.style?.color, scheme.error);
    expect(count.semanticsLabel, _l10n.commonTextTooLong(63, 60));

    await save(tester);
    expect(refused, [true]);
    expect(find.text(_l10n.commonTextTooLong(63, 60)), findsOneWidget);
    expect(controller.text, pasted);
    await tester.pump(kTopBannerMaxDuration);
    await tester.pumpAndSettle();
  });

  testWidgets('onlyOver shows the count only past the limit', (tester) async {
    await pump(tester, onlyOver: true);
    await tester.enterText(find.byType(TextField), 'x' * 60);
    await tester.pump();
    expect(find.text('60/60'), findsNothing);
    await tester.enterText(find.byType(TextField), 'x' * 61);
    await tester.pump();
    expect(find.text('61/60'), findsOneWidget);
  });

  testWidgets('a message past its cap is kept in the composer and counted',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: ChatComposer(
          controller: controller,
          hint: 'Message',
          onSend: () {},
          maxChars: 4000,
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), 'x' * 4001);
    await tester.pump();
    expect(controller.text.length, 4001);
    expect(find.text('4001/4000'), findsOneWidget);
  });
}
