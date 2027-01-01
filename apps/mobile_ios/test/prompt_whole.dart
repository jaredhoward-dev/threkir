import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Text sizes an instruction above a field is checked at.
const kPromptTextScales = [1.5, 2.0];

/// A 360 x 640 dp phone at [scale] text.
void useSmallPhone(WidgetTester tester, double scale) {
  tester.view.physicalSize = const Size(360, 640);
  tester.view.devicePixelRatio = 1;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

/// Fails when [prompt] is drawn with its end cut off.
void expectPromptWhole(WidgetTester tester, String prompt) {
  final text = find.text(prompt, skipOffstage: false);
  expect(text, findsOneWidget);
  final paragraph = tester.renderObject<RenderParagraph>(find.descendant(
      of: text, matching: find.byType(RichText), skipOffstage: false));
  expect(paragraph.didExceedMaxLines, isFalse, reason: '"$prompt" is cut');
}
