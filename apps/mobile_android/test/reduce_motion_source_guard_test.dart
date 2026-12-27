// Source-level guard: reduced motion is asked through `reduceMotion(context)`
// in `ui_kit`, and nothing else under the app's or a package's `lib/` reads
// `disableAnimations` itself.
//
// iOS Reduce Motion does not set `MediaQueryData.disableAnimations`; it
// arrives only as `AccessibilityFeatures.reduceMotion`, which the helper also
// reads. A direct `MediaQuery.disableAnimationsOf(context)` therefore honours
// Android's setting and ignores the iPhone's, and looks correct in every test
// that sets the MediaQuery flag, so the source is the only place it shows.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'source_scan.dart';

const _packages = '../../packages';
const _helper = '$_packages/ui_kit/lib/src/motion.dart';

final _directRead = RegExp(r'\bdisableAnimations');

List<String> _roots() => [
      'lib',
      for (final dir in Directory(_packages).listSync().whereType<Directory>())
        if (Directory('${dir.path}/lib').existsSync()) '${dir.path}/lib',
    ]..sort();

List<String> _hits(String path, String src) {
  final code = blankNonCode(src);
  final lines = src.split('\n');
  return [
    for (final m in _directRead.allMatches(code))
      () {
        final line = '\n'.allMatches(code.substring(0, m.start)).length;
        return '$path:${line + 1}  ${lines[line].trim()}';
      }(),
  ];
}

void main() {
  test('the scan reaches the app and every package', () {
    final roots = _roots();
    expect(rootExists('lib'), isTrue);
    expect(roots, contains('$_packages/ui_kit/lib'));
    expect(roots.length, greaterThan(2));
    for (final root in roots) {
      expect(dartFiles(root), isNotEmpty, reason: root);
    }
  });

  test('the helper is where the flag is read, so the pattern finds a read',
      () {
    expect(_hits(_helper, File(_helper).readAsStringSync()), isNotEmpty);
    expect(
        _hits('x.dart', 'final a = MediaQuery.disableAnimationsOf(context);'),
        hasLength(1));
    expect(_hits('x.dart', 'final a = MediaQuery.of(c).disableAnimations;'),
        hasLength(1));
    expect(_hits('x.dart', '// MediaQuery.disableAnimationsOf(context)\n'),
        isEmpty);
  });

  test('no direct disableAnimations read outside reduceMotion()', () {
    final hits = [
      for (final root in _roots())
        for (final file in dartFiles(root))
          if (file.path != _helper)
            ..._hits(file.path, file.readAsStringSync()),
    ];
    expect(hits, isEmpty,
        reason: 'Ask reduceMotion(context) from package:ui_kit instead: iOS '
            'Reduce Motion does not set disableAnimations.\n'
            '${hits.join('\n')}');
  });
}
