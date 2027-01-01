// Every map is checked against the one written baseline in
// docs/features/explore_map.md § The "Every map" baseline (issue #1601,
// decisions § 2915): pan, zoom, a way to open a movable map when the map
// itself takes no gestures, one tap back to the framed view, where I am, and
// a camera that never moves on its own once the reader has moved it.
//
// Each map was built on its own for its page, with whatever that page's
// change needed, so there was no list of what every map must do and no test
// that asked; the park page's course map and the course page's map shipped
// with `InteractiveFlag.none` and no way to a movable one. This guard is the
// test that asks, on the day a map is written:
//
//   * every `FlutterMap(` build site in lib/ (and ui_kit) is in `_maps`,
//     keyed by file and the class that builds it, so a new map is checked
//     against the baseline before it merges, and a registration whose site is
//     gone fails until it is dropped;
//   * a site that can be built without pan or zoom (`InteractiveFlag.none`,
//     or a flag set that masks out drag or pinch) names either the one-tap
//     way to a movable map or the issue line that owes one; and the entry
//     fails when the flag is gone, so the exemption can never go stale.
//
// The baseline's other items (back to the framed view, where I am, the camera
// latch) are behaviours, pinned in each map's own suite and listed per map in
// the doc's inventory table.
//
// And the sweep of every phone screen that shows a map against the seven
// layout rules (issue #1631, explore_map.md § Phone map pages):
//
//   * `_mapPages` is derived: a file under lib/ that builds one of the map
//     templates, a `FlutterMap(` in a screen, or one of the map widgets this
//     guard already registers is a map page, so a new one fails until it is
//     listed with what it is built on and the test that measures its stack's
//     seat (or why it has none);
//   * `_owed` is what a page still breaks, each entry with the source text
//     that shows it is still there, so a fix must drop its entry. Only a
//     break the sweep finds in code that was already there joins, dated.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Why a map takes no gestures, with exactly one of: the one-tap way to a
/// movable map, or the issue line (`#N`) that owes one.
typedef _Still = ({String why, String? opener, String? owed});

class _MapSite {
  const _MapSite({this.still});

  /// Null for a map that pans and zooms.
  final _Still? still;
}

const _maps = <String, _MapSite>{
  'lib/screens/explore_screen.dart::_ExploreScreenState': _MapSite(),
  'lib/screens/group_run_pin_screen.dart::_GroupRunPinScreenState':
      _MapSite(),
  'lib/screens/privacy_zones_screen.dart::_PrivacyZonesScreenState':
      _MapSite(),
  'lib/screens/route_builder_screen.dart::_RouteBuilderScreenState':
      _MapSite(),
  'lib/widgets/course_lines_map.dart::CourseLinesMap': _MapSite(
    still: (
      why: "an event's start and finish lines, a 160 dp glance inside the "
          'scrolling event page',
      opener: 'the Look around chip, and a tap anywhere on the map, push '
          'CourseLinesMapScreen: the same lines full screen with pan, pinch, '
          'the zoom pair and Whole course',
      owed: null,
    ),
  ),
  'lib/screens/course_lines_map_screen.dart::_CourseLinesMapScreenState':
      _MapSite(),
  'lib/widgets/live_run_map.dart::_LiveRunMapState': _MapSite(
    still: (
      why: 'with interactive: false it is the idle Run page\'s glance at the '
          'planned route and the fix (pre_run_status.dart), under which the '
          'page scrolls; every other host builds it with gestures',
      opener: 'the round Look around button, and a tap on the glance above its '
          'credit line, push RunGlanceMapScreen: the same place, route and '
          'course boxes on a LiveRunMap with gestures and the control stack '
          '(Re-centre and the zoom pair), following the Run page\'s fixes',
      owed: null,
    ),
  ),
  'lib/screens/park_course_map_screen.dart::_ParkCourseMapScreenState':
      _MapSite(),
  'lib/widgets/park_course_map.dart::ParkCourseMapState': _MapSite(
    still: (
      why: "the course page's map, which the page scrolls past under one "
          'finger (decisions § 2920)',
      opener: 'the Look around chip, and a tap anywhere on the map, push '
          'ParkCourseMapScreen: the same course full screen with pan, pinch, '
          'the zoom pair, Where I am and Whole course',
      owed: null,
    ),
  ),
  'lib/widgets/park_course_map.dart::ParkCoursesOverviewMapState': _MapSite(),
  'lib/widgets/route_share_card.dart::RouteShareCard': _MapSite(
    still: (
      why: 'the share card the sheet rasterises to a PNG; the reader sees '
          'the image, never this map',
      opener: 'not a map on screen: the route page above it pans and zooms',
      owed: null,
    ),
  ),
  'lib/widgets/run_share_card.dart::RunShareCard': _MapSite(
    still: (
      why: 'the share card the sheet rasterises to a PNG; the reader sees '
          'the image, never this map',
      opener: 'not a map on screen: the run page above it pans and zooms',
      owed: null,
    ),
  ),
};

/// What a map page is built on.
enum _On {
  /// ui_kit's `MapBrowsePage` or `MapFirstPage`: the template owns the
  /// insets and the seat.
  template,

  /// A `LiveRunMap` framed in a scrolling page, which seats its own stack.
  framed,

  /// A map that takes no gestures, with its opener (`_maps`' still entries).
  glance,

  /// The recording page, which places its map itself (its own contract).
  recording,
}

/// [seat] is the test that measures the stack's seat on this page;
/// [noSeat] says why none does. Exactly one.
typedef _Page = ({_On on, String? seat, String? noSeat});

const _mapPages = <String, _Page>{
  'lib/screens/explore_screen.dart': (
    on: _On.template,
    seat: 'test/explore_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/park_courses_screen.dart': (
    on: _On.template,
    seat: 'test/park_courses_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/park_course_map_screen.dart': (
    on: _On.template,
    seat: 'test/park_course_map_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/course_lines_map_screen.dart': (
    on: _On.template,
    seat: 'test/course_lines_map_test.dart',
    noSeat: null,
  ),
  'lib/screens/route_builder_screen.dart': (
    on: _On.template,
    seat: 'test/route_builder_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/group_run_pin_screen.dart': (
    on: _On.template,
    seat: 'test/group_run_pin_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/privacy_zones_screen.dart': (
    on: _On.template,
    seat: 'test/privacy_zones_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/live_spectator_screen.dart': (
    on: _On.template,
    seat: 'test/live_spectator_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/run_glance_map_screen.dart': (
    on: _On.template,
    seat: 'test/run_glance_map_insets_test.dart',
    noSeat: null,
  ),
  'lib/screens/route_detail_screen.dart': (
    on: _On.framed,
    seat: 'test/route_detail_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/public_route_screen.dart': (
    on: _On.framed,
    seat: 'test/public_route_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/run_detail_screen.dart': (
    on: _On.framed,
    seat: 'test/run_detail_map_controls_test.dart',
    noSeat: null,
  ),
  'lib/screens/public_run_screen.dart': (
    on: _On.framed,
    seat: 'test/public_run_screen_test.dart',
    noSeat: null,
  ),
  'lib/screens/event_detail_screen.dart': (
    on: _On.glance,
    seat: null,
    noSeat: 'a still glance with no stack; its full-screen map is '
        'course_lines_map_screen.dart',
  ),
  'lib/widgets/pre_run_status.dart': (
    on: _On.glance,
    seat: null,
    noSeat: 'a still glance whose one round button is measured in the '
        'stack\'s seat by pre_run_status_test.dart; its full-screen map is '
        'run_glance_map_screen.dart',
  ),
  'lib/screens/run_screen.dart': (
    on: _On.recording,
    seat: 'test/run_screen_recording_flow_test.dart',
    noSeat: null,
  ),
};

/// Map widgets whose hosts are not pages: the reader never sees the map.
const _neverOnScreen = <String, String>{
  'RouteShareCard': 'rasterised to a PNG by the share sheet',
  'RunShareCard': 'rasterised to a PNG by the share sheet',
};

/// What a page still breaks, worst first. [needle] is source text in [file]
/// that is there while the violation is; the entry fails once it is gone.
typedef _Owed = ({String file, int rule, String needle, String what});

const _owed = <_Owed>[
  (
    file: 'lib/widgets/course_lines_map.dart',
    rule: 3,
    needle: "ValueKey('course-lines-look-around')",
    what: "the labelled Look around chip on the event page's still glance "
        '(the baseline\'s opener; a product choice)',
  ),
  (
    file: 'lib/widgets/park_course_map.dart',
    rule: 3,
    needle: "ValueKey('park-course-look-around')",
    what: "the labelled Look around chip on the course page's still map "
        '(the baseline\'s opener; a product choice)',
  ),
];

/// Masked-out drag or pinch, or no flags at all.
final _gesturesOff = RegExp(
  r'InteractiveFlag\.none|~\s*InteractiveFlag\.(drag|pinchZoom|pinchMove)\b',
);

/// A camera zoom clamped to two number literals.
final _literalZoomClamp = RegExp(
  r'\.zoom\b[^;]{0,40}?\.clamp\(\s*\d[\d.]*\s*,\s*\d[\d.]*\s*\)',
);

String _code(String s) => s
    .split('\n')
    .map((l) => l.trimLeft().startsWith('//') ? '' : l)
    .join('\n');

/// The public widgets a page's file declares: what a test pumps to open it.
Set<String> _pageWidgets(String source) => {
      for (final m in RegExp(
              r'^class ([A-Z]\w*) extends (?:Stateful|Stateless)Widget\b',
              multiLine: true)
          .allMatches(source))
        m[1]!,
    };

/// The shared measurement (rules 1 and 7 on a template page): the stack's
/// end inset, the gap under it, the column standing on the sheet, the panel
/// or the bar, and nothing under a 3-button navigation bar.
const _sharedSeatHelper = 'test/map_page_seat.dart';
const _sharedSeatCall = 'expectMapPageSeat';

/// The same file's measurement for a `LiveRunMap` framed in its page: the
/// end inset, the gap above the drawn credit, and the frame above the bar.
const _framedSeatCall = 'expectFramedMapSeat';

/// Whether one widget test in [testSource] (a `testWidgets(` or a wrapper
/// named `…WidgetTest(`) both names one of [widgets], by pumping it or
/// finding it on screen, and measures `MapControlSeat.end`: in its own body
/// or in a helper function of the file it calls by name. Comments do not
/// count, and neither does the page in one test with the measurement in
/// another.
bool measuresSeatOn(String testSource, Set<String> widgets) {
  final code = _code(testSource);
  final helpers = <String, String>{};
  for (final m in RegExp(r'^([ \t]*)\w[\w<>?, ]* (\w+)\(', multiLine: true)
      .allMatches(code)) {
    final signature = m.end - 1 + _callSpan(code, m.end - 1).length;
    final after = code.substring(signature).trimLeft();
    final arrow = after.startsWith('=>');
    if (!arrow && !after.startsWith('{') && !after.startsWith('async')) {
      continue;
    }
    final close = code.indexOf(arrow ? ';\n' : '\n${m[1]}}', signature);
    helpers[m[2]!] = code.substring(m.start, close < 0 ? code.length : close);
  }
  for (final m
      in RegExp(r'\b(?:testWidgets|\w+WidgetTest)\(').allMatches(code)) {
    final test = _callSpan(code, m.end - 1);
    final body = test +
        [
          for (final MapEntry(key: name, value: text) in helpers.entries)
            if (RegExp('\\b$name\\(').hasMatch(test)) text,
        ].join();
    if ((body.contains('MapControlSeat.end') ||
            body.contains('$_sharedSeatCall(') ||
            body.contains('$_framedSeatCall(')) &&
        widgets.any((w) => RegExp('\\b$w\\b').hasMatch(body))) {
      return true;
    }
  }
  return false;
}

/// The text of the `FlutterMap(` call that opens at [open] (the index of
/// its `(`), to the paren that closes it. Quoted strings are skipped so a
/// `)` inside a message does not end the span early.
String _callSpan(String code, int open) {
  var depth = 0;
  String? quote;
  for (var i = open; i < code.length; i++) {
    final c = code[i];
    if (quote != null) {
      if (c == r'\') {
        i++;
      } else if (c == quote) {
        quote = null;
      }
      continue;
    }
    if (c == "'" || c == '"') {
      quote = c;
    } else if (c == '(') {
      depth++;
    } else if (c == ')') {
      depth--;
      if (depth == 0) return code.substring(open, i + 1);
    }
  }
  return code.substring(open);
}

/// Every `FlutterMap(` build site under [roots]: its key and whether its
/// options can leave the map without pan or zoom. Options built inline are
/// read from the call; options built beforehand (a local picked by a
/// condition, as the run share card's are) are read from the class body
/// above the call.
List<({String key, bool still})> _sites(List<String> roots) {
  final out = <({String key, bool still})>[];
  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    final files = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/gen/'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final f in files) {
      final path = f.path.replaceAll(r'\', '/');
      final code = _code(f.readAsStringSync());
      for (final m in RegExp(r'\bFlutterMap\(').allMatches(code)) {
        final before = code.substring(0, m.start);
        final cls = RegExp(r'\bclass\s+(\w+)').allMatches(before).lastOrNull;
        final owner = cls?.group(1) ?? '<top level>';
        final span = _callSpan(code, m.end - 1);
        final options = span.contains('MapOptions(')
            ? span
            : code.substring(cls?.start ?? 0, m.start);
        out.add((key: '$path::$owner', still: _gesturesOff.hasMatch(options)));
      }
    }
  }
  return out;
}

void main() {
  final sites = _sites(['lib', '../../packages/ui_kit/lib']);

  test('every FlutterMap build site is registered against the baseline, and '
      'every registration is live', () {
    final counts = <String, int>{};
    for (final s in sites) {
      counts[s.key] = (counts[s.key] ?? 0) + 1;
    }
    final unregistered = [
      for (final e in counts.entries)
        if (!_maps.containsKey(e.key)) e.key,
    ];
    expect(unregistered, isEmpty,
        reason: 'a new map is checked against docs/features/explore_map.md § '
            'The "Every map" baseline on the day it is written: add it to '
            '_maps, and a row to the inventory table there');
    final stale = [
      for (final k in _maps.keys)
        if (!counts.containsKey(k)) k,
    ];
    expect(stale, isEmpty,
        reason: 'no FlutterMap is built here any more; drop the entry');
  });

  test('a map that can be built without pan or zoom names its one-tap way '
      'to a movable map or the issue line that owes one, and the entry goes '
      'when the flag does', () {
    final stillByKey = <String, bool>{};
    for (final s in sites) {
      stillByKey[s.key] = (stillByKey[s.key] ?? false) || s.still;
    }
    final unexplained = <String>[];
    final stale = <String>[];
    final malformed = <String>[];
    for (final e in _maps.entries) {
      final still = stillByKey[e.key] ?? false;
      final entry = e.value.still;
      if (still && entry == null) unexplained.add(e.key);
      if (!still && entry != null) stale.add(e.key);
      if (entry == null) continue;
      final hasOpener = entry.opener != null;
      final hasOwed = entry.owed != null;
      if (hasOpener == hasOwed) {
        malformed.add('${e.key}: exactly one of opener or owed');
      } else if (hasOwed && !RegExp(r'#\d+').hasMatch(entry.owed!)) {
        malformed.add('${e.key}: owed names no issue');
      }
    }
    expect(unexplained, isEmpty,
        reason: 'a map built with InteractiveFlag.none (or drag or pinch '
            'masked out) has a one-tap way to a movable map, or records the '
            'gap with the issue line that owes it (explore_map.md § The '
            '"Every map" baseline)');
    expect(stale, isEmpty,
        reason: 'the map takes gestures now; drop its still entry');
    expect(malformed, isEmpty);
  });

  test('the guard reads the two park maps the owner found and the maps that '
      'pan', () {
    final byKey = {for (final s in sites) s.key: s.still};
    expect(
        byKey['lib/widgets/park_course_map.dart::ParkCoursesOverviewMapState'],
        isFalse,
        reason: "the park page's map pans and zooms since decisions § 2919");
    expect(byKey['lib/widgets/park_course_map.dart::ParkCourseMapState'],
        isTrue);
    expect(byKey['lib/screens/explore_screen.dart::_ExploreScreenState'],
        isFalse);
    expect(byKey['lib/widgets/run_share_card.dart::RunShareCard'], isTrue,
        reason: 'options built before the call are read from the class body');
  });

  test('every screen that shows a map is in the rules inventory, and every '
      'entry still shows one', () {
    final widgets = <String>{
      'MapFirstPage',
      'MapBrowsePage',
      for (final s in sites)
        if (s.key.startsWith('lib/widgets/'))
          s.key
              .split('::')
              .last
              .replaceFirst(RegExp(r'^_'), '')
              .replaceFirst(RegExp(r'State$'), ''),
    }..removeAll(_neverOnScreen.keys);
    final builds = RegExp('\\b(?:${widgets.join('|')})\\((?!\\{)');
    final shown = <String>{};
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/gen/'));
    for (final f in files) {
      final path = f.path.replaceAll(r'\', '/');
      final code = _code(f.readAsStringSync());
      if (builds.hasMatch(code) ||
          (path.startsWith('lib/screens/') && code.contains('FlutterMap('))) {
        shown.add(path);
      }
    }
    expect(shown.difference(_mapPages.keys.toSet()), isEmpty,
        reason: 'a screen that shows a map is read against the seven rules '
            '(conventions § Map pages) on the day it is written: add it to '
            '_mapPages and a row to explore_map.md § Phone map pages');
    expect(_mapPages.keys.toSet().difference(shown), isEmpty,
        reason: 'no map is shown here any more; drop the entry');
    for (final name in _neverOnScreen.keys) {
      expect(sites.any((s) => s.key.endsWith('::$name')), isTrue,
          reason: '$name builds no FlutterMap any more; drop it');
    }
  });

  test('a map page is built on what its entry says, and its seat is measured '
      'or the entry says why not', () {
    final problems = <String>[];
    for (final MapEntry(key: path, value: page) in _mapPages.entries) {
      final f = File(path);
      if (!f.existsSync()) continue;
      final code = _code(f.readAsStringSync());
      if ((page.seat == null) == (page.noSeat == null)) {
        problems.add('$path: exactly one of seat or noSeat');
      }
      if (page.on == _On.template && page.seat == null) {
        problems.add('$path: a page on the template is measured, by '
            '$_sharedSeatCall ($_sharedSeatHelper) or its own test; '
            'noSeat is for a glance with no stack');
      }
      if (page.on == _On.framed &&
          !(page.seat != null &&
              File(page.seat!).existsSync() &&
              _code(File(page.seat!).readAsStringSync())
                  .contains('$_framedSeatCall('))) {
        problems.add('$path: a framed map is measured by $_framedSeatCall '
            '($_sharedSeatHelper)');
      }
      if (page.seat case final seat?) {
        final t = File(seat);
        if (!t.existsSync()) {
          problems.add('$path: $seat is gone');
        } else if (!measuresSeatOn(
            t.readAsStringSync(), _pageWidgets(f.readAsStringSync()))) {
          problems.add('$path: $seat has no widget test that both names the '
              'page and measures MapControlSeat.end (in its own body or in '
              'a helper it calls)');
        }
      }
      final ok = switch (page.on) {
        _On.template =>
          RegExp(r'\b(?:MapFirstPage|MapBrowsePage)\(').hasMatch(code),
        _On.framed => code.contains('followRunner: false') &&
            !code.contains('MapChromeInsets('),
        _On.glance => !code.contains('MapFirstPage('),
        _On.recording => code.contains('controlStack: !isCountdown'),
      };
      if (!ok) problems.add('$path: not built on ${page.on.name} any more');
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('the seat rule wants the pump and the measurement in one test, '
      'through a helper too', () {
    const measure = 'expect(w - r.right, closeTo(MapControlSeat.end, 0.5));';
    const widgets = {'ThingScreen'};
    const inTest = "testWidgets('seat', (tester) async {\n"
        '  await tester.pumpWidget(const ThingScreen());\n  $measure\n});\n';
    expect(measuresSeatOn(inTest, widgets), isTrue);
    expect(measuresSeatOn(inTest, {'OtherScreen'}), isFalse);
    expect(_pageWidgets('class ThingScreen extends StatefulWidget {}\n'
        'class _Row extends StatelessWidget {}\nclass Model {}\n'), widgets);

    const shared = "testWidgets('seat', (tester) async {\n"
        '  await tester.pumpWidget(const ThingScreen());\n'
        '  expectMapPageSeat(tester);\n});\n';
    expect(measuresSeatOn(shared, widgets), isTrue);
    expect(measuresSeatOn(shared, {'OtherScreen'}), isFalse);
    final framed = shared.replaceAll(_sharedSeatCall, _framedSeatCall);
    expect(measuresSeatOn(framed, widgets), isTrue);
    expect(measuresSeatOn(framed, {'OtherScreen'}), isFalse);
    final helper0 = _code(File(_sharedSeatHelper).readAsStringSync());
    for (final needle in const [
      'void $_sharedSeatCall(',
      'closeTo(MapControlSeat.end, 0.5)',
      'closeTo(MapControlSeat.gap, 0.5)',
      'viewPadding.bottom',
      'MapAttribution',
    ]) {
      expect(helper0, contains(needle),
          reason: '$_sharedSeatHelper no longer measures this');
    }
    final framedBody =
        helper0.substring(helper0.indexOf('void $_framedSeatCall('));
    for (final needle in const [
      'closeTo(MapControlSeat.end, 0.5)',
      'closeTo(MapControlSeat.gap, 0.5)',
      'viewPadding.bottom',
      'MapAttribution',
    ]) {
      expect(framedBody, contains(needle),
          reason: '$_framedSeatCall no longer measures this');
    }
    expect(framedBody, isNot(contains('controlStackBase')),
        reason: 'the gap is read from the drawn credit, not from the map\'s '
            'own answer');

    const apart = "testWidgets('opens', (tester) async {\n"
        '  await tester.pumpWidget(const ThingScreen());\n});\n'
        "testWidgets('measures another', (tester) async {\n"
        '  await tester.pumpWidget(const OtherScreen());\n  $measure\n});\n';
    expect(measuresSeatOn(apart, widgets), isFalse);

    const mention = "testWidgets('opens', (tester) async {\n"
        '  await tester.pumpWidget(const ThingScreen());\n'
        '  // MapControlSeat.end is measured elsewhere\n});\n';
    expect(measuresSeatOn(mention, widgets), isFalse);

    const helper = 'Future<void> _pump(WidgetTester tester) async {\n'
        '  await tester.pumpWidget(const ThingScreen());\n}\n\n'
        "testWidgets('seat', (tester) async {\n"
        '  await _pump(tester);\n  $measure\n});\n';
    expect(measuresSeatOn(helper, widgets), isTrue);
    expect(measuresSeatOn(helper.replaceAll('await _pump(tester);', ''), widgets),
        isFalse);

    const nested = 'void main() {\n'
        '  Future<Size> pumpThing(WidgetTester tester) async {\n'
        '    await tester.pumpWidget(const ThingScreen());\n'
        '    return Size.zero;\n  }\n\n'
        "  realtimeWidgetTest('seat', (tester) async {\n"
        '    final size = await pumpThing(tester);\n    $measure\n  });\n}\n';
    expect(measuresSeatOn(nested, widgets), isTrue);

    const found = "testWidgets('opened by a tap', (tester) async {\n"
        '  expect(find.byType(ThingScreen), findsOneWidget);\n  $measure\n});\n';
    expect(measuresSeatOn(found, widgets), isTrue);

    const measured = 'void _expectSeat(WidgetTester tester) {\n  $measure\n}\n\n'
        "testWidgets('seat', (tester) async {\n"
        '  await tester.pumpWidget(const ThingScreen());\n'
        '  _expectSeat(tester);\n});\n';
    expect(measuresSeatOn(measured, widgets), isTrue);
  });

  test('what a map page still owes is still there, on a page in the '
      'inventory', () {
    final problems = <String>[];
    for (final o in _owed) {
      final f = File(o.file);
      if (!f.existsSync() || !_code(f.readAsStringSync()).contains(o.needle)) {
        problems.add('${o.file} (rule ${o.rule}): fixed or moved, drop or '
            'repoint the entry: ${o.what}');
      }
      if (o.rule < 1 || o.rule > 7) problems.add('${o.file}: no rule ${o.rule}');
      if (!_mapPages.containsKey(o.file) && !_maps.keys.any((k) => k.startsWith('${o.file}::'))) {
        problems.add('${o.file}: neither a map page nor a registered map');
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  // The tool maps that have adopted the shared parts (issue #1558,
  // explore_map.md § Page list): the control stack is ui_kit's round
  // MapRoundButton for the zoom pair (and for Locate, where the map has
  // one), the page is MapFirstPage so the credit and the controls sit above
  // whatever the bottom holds, and the map is north-up because the stack has
  // no compass. An adopter may not drift back to a Scaffold FAB or the older
  // square MapControlButton. The list only grows.
  test('an adopted tool map keeps the shared control stack', () {
    // `map` names the file that builds the FlutterMap when the page draws it
    // through a widget of its own (the park page's ParkCoursesOverviewMap):
    // the north-up flags and the reader's dot are read there.
    const onTheStack = <String, ({bool locate, String? map})>{
      'lib/screens/park_course_map_screen.dart': (locate: true, map: null),
      'lib/screens/park_courses_screen.dart':
          (locate: true, map: 'lib/widgets/park_course_map.dart'),
      'lib/screens/group_run_pin_screen.dart': (locate: true, map: null),
      'lib/screens/privacy_zones_screen.dart': (locate: true, map: null),
      'lib/screens/route_builder_screen.dart': (locate: true, map: null),
      'lib/screens/course_lines_map_screen.dart': (locate: false, map: null),
    };
    final problems = <String>[];
    for (final e in onTheStack.entries) {
      final f = File(e.key);
      if (!f.existsSync()) {
        problems.add('${e.key}: registered but missing');
        continue;
      }
      final code = _code(f.readAsStringSync());
      final mapPath = e.value.map;
      final mapCode =
          mapPath == null ? code : _code(File(mapPath).readAsStringSync());
      void need(bool ok, String what) {
        if (!ok) problems.add('${e.key}: $what');
      }

      need(code.contains('MapFirstPage('), 'not on MapFirstPage');
      need(
          RegExp(r'MapRoundButton\([^;]*?Icons\.add[^;]*?exploreMapZoomIn',
                  dotAll: true)
              .hasMatch(code),
          'no zoom-in round button');
      need(
          RegExp(r'MapRoundButton\([^;]*?Icons\.remove[^;]*?exploreMapZoomOut',
                  dotAll: true)
              .hasMatch(code),
          'no zoom-out round button');
      need(mapCode.contains('~InteractiveFlag.rotate'), 'not held north-up');
      need(!code.contains('FloatingActionButton'),
          'a FAB over the map, not the round control stack');
      need(!code.contains('MapControlButton('),
          'the older square MapControlButton, not MapRoundButton');
      if (e.value.locate) {
        need(
            RegExp(r'MapRoundButton\([^;]*?Icons\.my_location', dotAll: true)
                .hasMatch(code),
            'Locate is not the round button');
        need(mapCode.contains('ReaderPlaceDot'),
            'Locate draws no dot for the reader\'s place');
      }
    }
    // A tool map drawn by LiveRunMap takes the stack through its
    // controlStack flag, which draws the round Re-centre and zoom pair and
    // turns the rotate gesture off. The recording map's heading-up toggle is
    // the stack's top round button (the stack's compass), never a control
    // of its own beside it. The recording map leaves it off during the
    // countdown, whose tap-anywhere cancel would take a tap on the stack.
    // A framed LiveRunMap (followRunner: false, with gestures) takes the
    // stack without a flag: the zoom pair, and Show the whole route beside
    // it instead of a Re-centre.
    const viaLiveRunMap = [
      ('lib/screens/live_spectator_screen.dart', 'controlStack: true'),
      ('lib/screens/run_screen.dart', 'controlStack: !isCountdown'),
      ('lib/screens/run_screen.dart', 'return MapUnderPanel('),
      ('lib/screens/run_screen.dart', 'controlStackLift: layout.lift'),
      ('lib/screens/run_glance_map_screen.dart', 'controlStack: true'),
      (
        'lib/screens/run_screen.dart',
        'LiveRunMap(track: track, followRunner: false)',
      ),
      ('lib/screens/run_detail_screen.dart', 'followRunner: false'),
      ('lib/screens/route_detail_screen.dart', 'followRunner: false'),
      ('lib/screens/public_run_screen.dart', 'followRunner: false'),
      ('lib/screens/public_route_screen.dart', 'followRunner: false'),
    ];
    final live = _code(File('lib/widgets/live_run_map.dart').readAsStringSync());
    if (!RegExp(r'_stack\s*\?\s*InteractiveFlag\.all\s*&\s*~InteractiveFlag\.rotate')
            .hasMatch(live) ||
        !RegExp(r'bool get _stack =>\s*widget\.controlStack \|\| '
                r'\(widget\.interactive && !widget\.followRunner\);')
            .hasMatch(live) ||
        !RegExp(r"if \(_stack\) \.\.\.\[[^\]]*?ValueKey\('live-run-map-zoom-in'\)",
                dotAll: true)
            .hasMatch(live) ||
        !live.contains("ValueKey('live-run-map-zoom-in')") ||
        !live.contains("ValueKey('live-run-map-zoom-out')")) {
      problems.add('lib/widgets/live_run_map.dart: a control-stack or framed '
          'map no longer draws the round zoom pair or holds the map north-up');
    }
    if (!RegExp(
            r"MapRoundButton\(\s*key: const ValueKey\('heading-up-toggle'\)[^;]*?selected: widget\.headingUp",
            dotAll: true)
        .hasMatch(live)) {
      problems.add('lib/widgets/live_run_map.dart: the heading-up toggle is '
          'not a round toggle in the control stack');
    }
    if (live.contains('MapControlButton(') ||
        live.contains('FloatingActionButton') ||
        live.contains("heroTag: 'recenter'")) {
      problems.add('lib/widgets/live_run_map.dart: a control off the stack '
          '(the square MapControlButton, or a Re-centre or whole-route FAB)');
    }
    for (final (path, flag) in viaLiveRunMap) {
      final code = _code(File(path).readAsStringSync());
      if (!code.contains(flag) ||
          (flag == 'followRunner: false' &&
              code.contains('interactive: false'))) {
        problems.add('$path: its LiveRunMap is off the control stack');
      }
    }
    expect(problems, isEmpty);
  });

  // A zoom button steps through mapZoomStep (lib/map_zoom_step.dart), which
  // holds the step inside the map's own min and max zoom and never moves the
  // camera the wrong way. A literal clamp of its own sent a camera pinched
  // past 18 back out to 18 on Zoom in (issue #1558, decisions § 2968).
  test('a zoom button steps through mapZoomStep, never a literal clamp of '
      'its own', () {
    final found = <String>{};
    final files = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/gen/'));
    for (final f in files) {
      if (_literalZoomClamp.hasMatch(_code(f.readAsStringSync()))) {
        found.add(f.path.replaceAll(r'\', '/'));
      }
    }
    expect(found, isEmpty,
        reason: 'step the zoom with mapZoomStep(camera, delta) from '
            'lib/map_zoom_step.dart');
  });

  test('the literal zoom clamp pattern reads every shape the tree has held',
      () {
    for (final line in [
      '_map.move(camera.center, (camera.zoom + delta).clamp(2, 18).toDouble());',
      '_map.move(c.center, (c.zoom + delta).clamp(2, 18).toDouble());',
      '_map.move(camera.center, (camera.zoom - 2).clamp(2, 18).toDouble());',
      '_clampFollowZoom(camera.zoom.clamp(2, 19).toDouble() + delta);',
      'final z = (camera.zoom + delta).clamp(3.0, 22.0).toDouble();',
      'camera.center,\n      (camera.zoom + delta).clamp(2, 18).toDouble(),',
    ]) {
      expect(_literalZoomClamp.hasMatch(line), isTrue, reason: line);
    }
    for (final line in [
      '_map.move(camera.center, mapZoomStep(camera, delta));',
      'final t = ((zoom - framedZoom) / kGrow).clamp(0.0, 1.0);',
      'z.clamp(_followZoomMin, _followZoomMax).toDouble();',
    ]) {
      expect(_literalZoomClamp.hasMatch(line), isFalse, reason: line);
    }
  });

  test('the span reader stops at the call\'s own close paren, past strings '
      'holding parens', () {
    const code = "FlutterMap(options: MapOptions(a: ')'), x: f('(')) tail";
    expect(_callSpan(code, code.indexOf('(')),
        "(options: MapOptions(a: ')'), x: f('('))");
  });
}
