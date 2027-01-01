import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderEditable, RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ui_kit/ui_kit.dart';

import '../lib/l10n/gen/app_localizations.dart';
import '../lib/screens/coach_screen.dart';
import '../lib/training_service.dart';
import 'realtime_drain.dart';
import 'supabase_test_init.dart';

/// A link in a Coach answer. `MarkdownStyleSheet.fromTheme` draws one in
/// Material's blue with no underline, whatever the theme.
class _Api extends ApiClient {
  @override
  String? get userId => 'u-viewer';

  @override
  Future<Map<String, dynamic>?> fetchAiDisclosure() async => const {
        'ai_disclosure_version': 2,
        'coach_consent_at': '2026-01-01T00:00:00Z',
      };

  @override
  Future<List<CoachMessageRow>> fetchCoachMessages({String? planId}) async => [
        CoachMessageRow(
          id: 'm-1',
          userId: 'u-viewer',
          role: 'assistant',
          content: 'Run easy today, then look at [your plan](/plans) for the '
              'long run.',
          createdAt: DateTime.utc(2026, 3, 1, 10),
        ),
      ];

  @override
  Future<List<DateTime>> listCoachArchives({String? planId}) async => [];

  @override
  Future<int> getCoachUsage() async => 0;

  @override
  Future<bool> isPro() async => false;
}

/// The style [words] are painted in, read off the laid-out text.
TextStyle _paintedStyle(WidgetTester tester, String words) {
  TextStyle? found;
  void look(InlineSpan root) {
    void visit(InlineSpan span, TextStyle? above) {
      if (span is! TextSpan) return;
      final style = above?.merge(span.style) ?? span.style;
      if (span.text == words) found = style;
      for (final c in span.children ?? const <InlineSpan>[]) {
        visit(c, style);
      }
    }

    visit(root, null);
  }

  for (final o in tester.allRenderObjects) {
    if (o is RenderParagraph) look(o.text);
    if (o is RenderEditable && o.text != null) look(o.text!);
  }
  return found!;
}

double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  return la > lb ? (la + 0.05) / (lb + 0.05) : (lb + 0.05) / (la + 0.05);
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await initializeTestSupabase();
  });

  for (final (name, theme) in [
    ('light', AppTheme.light),
    ('dark', AppTheme.dark),
  ]) {
    realtimeWidgetTest('a link in an answer is the app link colour in $name',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CoachScreen(api: _Api(), training: TrainingService()),
      ));
      await tester.pump(const Duration(milliseconds: 200));

      final link = _paintedStyle(tester, 'your plan');
      expect(link.color, AppSemanticColors.ofTheme(theme).primaryText);
      expect(link.decoration, TextDecoration.underline);
      final bubble = theme.colorScheme.surfaceContainerHighest;
      expect(
        tester.widgetList<Container>(find.byType(Container)).where((c) =>
            c.decoration is BoxDecoration &&
            (c.decoration! as BoxDecoration).color == bubble),
        isNotEmpty,
        reason: 'the answer is no longer on the ground measured here',
      );
      expect(_contrast(link.color!, bubble), greaterThanOrEqualTo(4.5));
    });
  }
}
