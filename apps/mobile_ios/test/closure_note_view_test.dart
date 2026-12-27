import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/widgets/closure_note_view.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');
const _note = 'Closed: the Limberlost Trail is closed. '
    'Source: National Park Service, https://www.nps.gov/shen/x.htm';

void main() {
  late List<String> opened;
  late bool opens;

  setUp(() {
    opened = [];
    opens = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_launcher, (call) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
        return opens;
      }
      return true;
    });
  });
  tearDown(() => TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_launcher, null));

  Future<void> pump(WidgetTester tester, String note,
          {Locale locale = const Locale('en'), double scale = 1}) =>
      tester.pumpWidget(MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(body: ClosureNoteView(note: note)),
      ));

  final link = find.byKey(const Key('park-course-closure-source'));

  testWidgets('the source is a link that opens the address', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, _note);
    expect(
        find.text('Closed: the Limberlost Trail is closed.'), findsOneWidget);
    expect(find.textContaining('https://'), findsNothing);
    expect(tester.getSize(link).height, greaterThanOrEqualTo(48));
    expect(
      tester.getSemantics(
          find.bySemanticsLabel('Source: National Park Service')),
      matchesSemantics(
          label: 'Source: National Park Service',
          isLink: true,
          hasTapAction: true),
    );
    await tester.tap(link);
    await tester.pump();
    expect(opened, ['https://www.nps.gov/shen/x.htm']);
    semantics.dispose();
  });

  testWidgets('a browser that does not open says so', (tester) async {
    opens = false;
    await pump(tester, _note);
    await tester.tap(link);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text("Couldn't open that link."), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
  });

  testWidgets('an address that is not http(s) stays text', (tester) async {
    const note = 'Closed. Source: County Parks, javascript:alert(1)';
    await pump(tester, note);
    expect(find.text(note), findsOneWidget);
    expect(link, findsNothing);
  });

  testWidgets('every language fits a narrow phone at twice the text size',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final locale in AppLocalizations.supportedLocales) {
      await pump(tester, _note, locale: locale, scale: 2);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$locale');
      expect(
          find.text(lookupAppLocalizations(locale)
              .parksClosureSource('National Park Service')),
          findsOneWidget);
    }
  });
}
