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
      of: text,
      matching: find.byType(RichText, skipOffstage: false),
      skipOffstage: false));
  expect(paragraph.didExceedMaxLines, isFalse, reason: '"$prompt" is cut');
}

/// Fails when the words on [button] are drawn past its edges.
void expectButtonWhole(WidgetTester tester, Finder button) {
  final label = find.descendant(of: button, matching: find.byType(RichText));
  final paragraph = tester.renderObject<RenderParagraph>(label);
  final words = paragraph.text.toPlainText();
  expect(paragraph.didExceedMaxLines, isFalse, reason: '"$words" is cut');
  final box = tester.getRect(button);
  final text = tester.getRect(label);
  final needed = paragraph.getMaxIntrinsicHeight(text.width);
  expect(text.height, greaterThanOrEqualTo(needed),
      reason: '"$words" is cut at the top and bottom');
  expect(box.expandToInclude(text), box, reason: '"$words" leaves its button');
}
