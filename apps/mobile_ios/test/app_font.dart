import 'package:flutter/services.dart';

/// Loads Manrope, the app's font, so a test can measure text as a phone
/// draws it. The default test font draws every glyph a full em wide, nearly
/// twice Manrope's average, so it settles "does this overflow" on the safe
/// side but cannot say whether a one-line label is cut short on a device.
///
/// Fonts stay loaded for the rest of the test file's process. Only a tree
/// themed with `AppTheme` asks for Manrope, so tests on the default theme
/// keep the test font.
Future<void> loadAppFont() async {
  for (final family in const ['Manrope', 'packages/ui_kit/Manrope']) {
    final loader = FontLoader(family);
    for (final weight in const [
      'Light',
      'Regular',
      'Medium',
      'SemiBold',
      'Bold',
      'ExtraBold',
    ]) {
      loader.addFont(
          rootBundle.load('packages/ui_kit/fonts/Manrope-$weight.ttf'));
    }
    await loader.load();
  }
}
