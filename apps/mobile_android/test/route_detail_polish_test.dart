import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Source-grep arch guards for the route-detail screen polish round.
/// Pins the visible UX changes so a refactor that reverts to the
/// buried-at-bottom layout fails loud:
///
///   1. "Start run" is pinned in the page's bottom bar (always
///      reachable), not a `FilledButton` at the end of a 700-line
///      ListView and not a button floating over the page's map
///      (issue #1631).
///   2. The diagnostic `MissingMapTilesHint` is mounted under the
///      map so the "still not seeing the map" failure mode is
///      diagnosable from the device.
///   3. Description has a "Description" heading + matched typography
///      with the rest of the screen.
///   4. Surface / run-count / featured metadata uses the new
///      `_MetaChip` pill shape, not the old centered `_inlineMeta`
///      mini-text row.
void main() {
  group('route_detail_screen — polish round (source-grep)', () {
    late String src;
    setUpAll(() {
      src = File('lib/screens/route_detail_screen.dart').readAsStringSync();
    });

    test(
        'Start run is pinned in the bottom bar, gated on '
        '`_displayWaypoints.length >= 2`',
        () {
      expect(
        src.contains('bottomBar: canStartRun'),
        isTrue,
        reason: 'Start run must be the page\'s pinned bottom bar, a tap '
            'away wherever the page is scrolled.',
      );
      expect(
        src.contains('floatingActionButton:'),
        isFalse,
        reason: 'No button floats over a page that draws a map.',
      );
      expect(
        src.contains('canStartRun = _displayWaypoints.length >= 2'),
        isTrue,
        reason: 'Start run must hide when there\'s no polyline to run: a '
            'clipped-to-empty privacy outcome shouldn\'t offer it.',
      );
    });

    test(
        'the OLD bottom-of-scroll Start Run FilledButton is REMOVED '
        '(no duplicate CTA)',
        () {
      // Negative assertion: the old "Start run with this route"
      // bottom-button must NOT exist anywhere — it would render
      // a second CTA above the pinned bar.
      expect(
        src.contains("'Start run with this route'"),
        isFalse,
        reason: 'The old bottom-of-list "Start run with this route" '
            'FilledButton must be removed — leaving it duplicates '
            'the pinned Start run and visually competes with it.',
      );
    });

    test(
        'MissingMapTilesHint is mounted under the LiveRunMap — '
        'diagnoses the "still not seeing the map" failure mode',
        () {
      expect(
        src.contains("import '../widgets/missing_map_tiles_hint.dart'"),
        isTrue,
        reason: 'route_detail must import the diagnostic widget.',
      );
      expect(
        src.contains('const MissingMapTilesHint(),'),
        isTrue,
        reason: 'The widget must be mounted in the build tree '
            '(no envKeyPresentOverride passed → it probes dotenv).',
      );
    });

    test(
        'description section uses a "Description" heading + structured '
        'Column (not just a bare paragraph)',
        () {
      expect(
        src.contains('routeDetailDescriptionHeading'),
        isTrue,
        reason: 'Description block must have a label heading so it '
            'reads as a deliberate section.',
      );
    });

    test(
        'surface / run-count / featured row uses the new _MetaChip '
        'pill shape — not the old _inlineMeta centered mini-row',
        () {
      expect(
        src.contains('class _MetaChip'),
        isTrue,
        reason: 'New _MetaChip widget must exist — visual parity '
            'with the routes-list pills.',
      );
      // Old helper must be gone — dead code removal.
      expect(
        src.contains('_inlineMeta('),
        isFalse,
        reason: 'Old `_inlineMeta` helper must be removed; its '
            'only callers were replaced by _MetaChip.',
      );
    });

    test(
        'the page owes no floating-button clearance: the pinned bar takes '
        'its own room under the scroll view',
        () {
      expect(
        src.contains('fabScrollClearance('),
        isFalse,
        reason: 'Nothing floats over the list, so its end needs no '
            'button-sized gap.',
      );
    });

    test(
        'starting a course-marker placement scrolls the map back into view',
        () {
      // The map is the FIRST list child; the markers panel sits hundreds of
      // pixels below the fold. Without this, "Tap the map to place this
      // marker" arrives with no map on screen and the placement looks broken.
      expect(
        src.contains('controller: _scrollController'),
        isTrue,
        reason: 'The detail ListView must carry the ScrollController that '
            '_revealMap drives.',
      );
      final onPlacing = src.indexOf('onPlacingChanged: (placing) {');
      expect(onPlacing, isNonNegative);
      final block = src.substring(onPlacing, onPlacing + 220);
      expect(
        block.contains('if (placing) _revealMap();'),
        isTrue,
        reason: 'Entering placing mode must reveal the map.',
      );
    });
  });
}
