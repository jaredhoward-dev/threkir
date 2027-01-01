import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui_kit/ui_kit.dart';

const _title = 'Entraînement';
const _statusBar = 24.0;

Widget _app(Widget home, {bool reduceMotion = false, double scale = 2}) =>
    MaterialApp(
      theme: AppTheme.light,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
        ),
        child: child!,
      ),
      home: home,
    );

double _barOpacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(find.descendant(
        of: find.byType(PageBarTitle), matching: find.byType(AnimatedOpacity)))
    .opacity;

final _heading = find.descendant(
    of: find.byType(PageHeader), matching: find.text(_title));

class _Hub extends StatefulWidget {
  const _Hub(
      {this.onAction,
      this.initialIndex = 0,
      this.collapseTitle,
      this.titleInStrip = false});

  final VoidCallback? onAction;
  final int initialIndex;
  final ValueListenable<bool>? collapseTitle;
  final bool titleInStrip;

  @override
  State<_Hub> createState() => _HubState();
}

class _HubState extends State<_Hub> with SingleTickerProviderStateMixin {
  late final TabController _controller = TabController(
      length: 2, vsync: this, initialIndex: widget.initialIndex);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _tab(String name) => ListView(
        key: PageStorageKey(name),
        children: [
          for (var i = 0; i < 40; i++) ListTile(title: Text('$name row $i')),
        ],
      );

  @override
  Widget build(BuildContext context) => RootPage.tabbed(
        title: _title,
        controller: _controller,
        labels: const ['One', 'Two'],
        collapseTitle: widget.collapseTitle,
        titleInStrip: widget.titleInStrip,
        actions: [
          IconButton(
            key: const ValueKey('root-action'),
            tooltip: 'Bell',
            icon: const Icon(Icons.notifications_none),
            onPressed: widget.onAction,
          ),
        ],
        children: [_tab('one'), _tab('two')],
      );
}

Widget _plain({List<Widget> actions = const [], String title = _title}) =>
    RootPage(
      title: title,
      actions: actions,
      body: ListView(children: [
        for (var i = 0; i < 40; i++) ListTile(title: Text('row $i')),
      ]),
    );

Future<void> _phone(WidgetTester tester) async {
  tester.view.physicalSize = const Size(320, 640);
  tester.view.devicePixelRatio = 1;
  tester.view.padding = const FakeViewPadding(top: _statusBar);
  tester.view.viewPadding = const FakeViewPadding(top: _statusBar);
  addTearDown(tester.view.reset);
}

/// The title row at rest: no empty toolbar row above the heading, the
/// actions on the same row and centred on it, one copy of them, no bar.
void _expectAtRest(WidgetTester tester, Finder action) {
  final heading = tester.getRect(_heading);
  final header = tester.getRect(find.byType(PageHeader));
  expect(header.top, moreOrLessEquals(_statusBar),
      reason: 'the header starts at the status bar, with no bar row above');
  expect(heading.top - _statusBar,
      lessThanOrEqualTo(AppSpace.md + 24 + 0.5),
      reason: 'only the header padding (and centring on a 48 dp action) '
          'sits between the status bar and the title');
  expect(action, findsOneWidget);
  expect(tester.getCenter(action).dy, moreOrLessEquals(heading.center.dy),
      reason: 'the actions share the title row and its vertical centre');
  expect(tester.getRect(action).top, greaterThanOrEqualTo(_statusBar));
  expect(_barOpacity(tester), 0);
  expect(find.byType(AppBar).hitTestable(), findsNothing,
      reason: 'no compact bar at rest');
  expect(tester.getSemantics(_heading),
      matchesSemantics(isHeader: true, label: _title));
}

/// How many semantics nodes say [name], as a label or a tooltip.
int _semanticsNamed(WidgetTester tester, String name) {
  var count = 0;
  bool visit(SemanticsNode node) {
    if (node.label == name || node.tooltip == name) count++;
    node.visitChildren(visit);
    return true;
  }

  visit(tester.binding.pipelineOwner.semanticsOwner!.rootSemanticsNode!);
  return count;
}

void main() {
  testWidgets('a hub opens on its title row under the status bar, the strip '
      'right under it, and collapses into a compact bar with its action',
      (tester) async {
    await _phone(tester);
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(_app(_Hub(onAction: () => taps++)));
    await tester.pump();

    final action = find.byKey(const ValueKey('root-action'));
    _expectAtRest(tester, action);
    expect(tester.getRect(find.byType(TabBar)).top,
        moreOrLessEquals(tester.getRect(find.byType(PageHeader)).bottom),
        reason: 'the strip follows the title row directly');
    expect(_semanticsNamed(tester, 'Bell'), 1);
    expect(_semanticsNamed(tester, _title), 1,
        reason: 'at rest the heading says the name and the bar is silent');

    await tester.drag(find.text('one row 0'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(_barOpacity(tester), 1, reason: 'collapsed, the bar says the name');
    final bar = tester.getRect(find.byType(AppBar));
    expect(bar.top, moreOrLessEquals(_statusBar));
    expect(tester.getRect(find.byType(TabBar)).top,
        moreOrLessEquals(bar.bottom),
        reason: 'the strip pins under the bar');
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.getCenter(action).dy, moreOrLessEquals(bar.center.dy),
        reason: 'the action sits in the compact bar');
    expect(_semanticsNamed(tester, 'Bell'), 1,
        reason: 'one copy of the action, never two');
    expect(_semanticsNamed(tester, _title), 1,
        reason: 'the name is said once: the bar, the heading gone under it');
    expect(tester.takeException(), isNull);

    await tester.tap(action);
    expect(taps, 1);

    // The collapse belongs to the hub, not a tab: switching does not move
    // the strip, and the first tab keeps its place.
    final stripTop = tester.getRect(find.byType(TabBar)).top;
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TabBar)).top, stripTop);
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();
    expect(find.text('one row 0'), findsNothing,
        reason: 'the first tab kept its scroll position');
    semantics.dispose();
  });

  testWidgets('the content moves with the finger as the header collapses: '
      'nothing jumps when the bar appears', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(const _Hub()));
    await tester.pump();

    // Followed past the top of the list too, where a finder stops seeing it.
    final first = find.text('one row 0', skipOffstage: false);
    final gesture =
        await tester.startGesture(tester.getCenter(find.byType(TabBarView)));
    await gesture.moveBy(const Offset(0, -30));
    await tester.pump();
    var strip = tester.getRect(find.byType(TabBar)).top;
    var row = tester.getRect(first).top;
    var sawBar = false;
    for (var i = 0; i < 60; i++) {
      await gesture.moveBy(const Offset(0, -4));
      await tester.pump();
      await tester.pump();
      final nextStrip = tester.getRect(find.byType(TabBar)).top;
      final nextRow = tester.getRect(first).top;
      expect(row - nextRow, moreOrLessEquals(4),
          reason: 'step $i: the row moves with the finger');
      expect(strip - nextStrip, inInclusiveRange(-0.01, 4.01),
          reason: 'step $i: the strip only ever rises, never jumps');
      strip = nextStrip;
      row = nextRow;
      sawBar = sawBar || _barOpacity(tester) == 1;
    }
    await gesture.up();
    expect(sawBar, isTrue, reason: 'the walk crossed the collapse');
  });

  testWidgets('the bar title is a heading too, and appears at once under '
      'reduce motion', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(const _Hub(), reduceMotion: true));
    await tester.pump();
    await tester.drag(find.text('one row 0'), const Offset(0, -600));
    await tester.pump();
    await tester.pump();
    final fade = tester.widget<AnimatedOpacity>(find.descendant(
        of: find.byType(PageBarTitle), matching: find.byType(AnimatedOpacity)));
    expect(fade.duration, Duration.zero);
    expect(fade.opacity, 1);
    final barTitle = find.descendant(
        of: find.byType(AppBar), matching: find.text(_title));
    expect(tester.getSemantics(barTitle),
        matchesSemantics(isHeader: true, label: _title, namesRoute: true));
  });

  testWidgets('a root with a scroll view of its own opens on its title row '
      'and keeps its action in reach collapsed', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(_plain(actions: const [
      IconButton(
        key: ValueKey('you-action'),
        onPressed: null,
        icon: Icon(Icons.more_vert),
      ),
    ])));
    await tester.pump();
    final action = find.byKey(const ValueKey('you-action'));
    _expectAtRest(tester, action);
    expect(
        tester
            .getRect(find.ancestor(
                of: find.text('row 0'), matching: find.byType(ListTile)))
            .top,
        moreOrLessEquals(tester.getRect(find.byType(PageHeader)).bottom),
        reason: 'the body follows the title row directly');

    await tester.drag(find.text('row 3'), const Offset(0, -800));
    await tester.pumpAndSettle();
    expect(_barOpacity(tester), 1);
    expect(action.hitTestable(), findsOneWidget);
    expect(tester.getCenter(action).dy,
        moreOrLessEquals(tester.getRect(find.byType(AppBar)).center.dy));
  });

  // decisions § 2610: a map never scrolls the page, so the large title sat
  // over it for good; a tab that asks collapses it as a scroll would.
  testWidgets('a hub collapses its title when the showing tab asks, and '
      'leaves it collapsed for the next tab', (tester) async {
    await _phone(tester);
    final collapse = ValueNotifier(false);
    addTearDown(collapse.dispose);
    await tester.pumpWidget(_app(_Hub(collapseTitle: collapse)));
    await tester.pump();
    expect(_barOpacity(tester), 0);
    final restTop = tester.getRect(find.byType(TabBar)).top;

    collapse.value = true;
    await tester.pumpAndSettle();
    expect(_barOpacity(tester), 1, reason: 'the bar says the name');
    final bar = tester.getRect(find.byType(AppBar));
    final stripTop = tester.getRect(find.byType(TabBar)).top;
    expect(stripTop, moreOrLessEquals(bar.bottom));
    expect(stripTop, lessThan(restTop), reason: 'the tab got the room');

    collapse.value = false;
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(TabBar)).top, stripTop,
        reason: 'the strip does not move again when the next tab shows');
  });

  testWidgets('with reduced motion the title collapses at once',
      (tester) async {
    await _phone(tester);
    final collapse = ValueNotifier(true);
    addTearDown(collapse.dispose);
    await tester.pumpWidget(
        _app(_Hub(collapseTitle: collapse), reduceMotion: true));
    await tester.pump();
    await tester.pump();
    expect(tester.getRect(find.byType(TabBar)).top,
        moreOrLessEquals(_statusBar + kToolbarHeight));
  });

  testWidgets('a root without actions puts its title right under the status '
      'bar, on the row a root with actions has', (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(_plain(), scale: 1));
    await tester.pump();
    expect(
        tester.getRect(_heading).center.dy,
        moreOrLessEquals(
            _statusBar + AppSpace.xs + kMinInteractiveDimension / 2),
        reason: 'the title is centred on a row an action could fill');
    expect(find.byType(AppBar).hitTestable(), findsNothing);
  });

  // decisions § 2610: a ⋮ on one tab and none on the next moved the strip
  // 16 dp on every switch; at 1.0x the row is the compact bar's height
  // whether an action shows or not, so the strip never moves and the title
  // row costs no more than the bar it collapses into.
  testWidgets('the title row is one height with or without an action, the '
      'compact bar\'s at 1.0x', (tester) async {
    await _phone(tester);
    double row() => tester.getRect(find.byType(ListView)).top - _statusBar;
    // A title that fits one line beside the action in the test font.
    await tester.pumpWidget(_app(_plain(title: 'Runs'), scale: 1));
    await tester.pump();
    final bare = row();
    await tester.pumpWidget(_app(
        _plain(title: 'Runs', actions: [
          IconButton(
              onPressed: () {},
              icon: const Icon(Icons.more_vert),
              tooltip: 'More'),
        ]),
        scale: 1));
    await tester.pump();
    expect(row(), moreOrLessEquals(bare));
    expect(row(), moreOrLessEquals(kToolbarHeight));
  });

  testWidgets('right to left, the actions lead the title row',
      (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(Directionality(
      textDirection: TextDirection.rtl,
      child: _plain(actions: const [
        IconButton(
          key: ValueKey('rtl-action'),
          onPressed: null,
          icon: Icon(Icons.more_vert),
        ),
      ]),
    )));
    await tester.pump();
    final action = tester.getRect(find.byKey(const ValueKey('rtl-action')));
    expect(action.left, 0);
    expect(tester.getRect(_heading).left, greaterThanOrEqualTo(action.right));
  });

  testWidgets('an action that draws nothing leaves the title row its gutter, '
      'either way round', (tester) async {
    await _phone(tester);
    for (final dir in TextDirection.values) {
      await tester.pumpWidget(_app(Directionality(
        textDirection: dir,
        child: _plain(actions: const [SizedBox.shrink()]),
      )));
      await tester.pump();
      final header = tester.getRect(find.byType(PageHeader));
      // The header's own end padding is the narrow one an icon button gets,
      // so the row keeps the rest of the gutter clear outside it.
      const outside = AppInsets.gutter - AppSpace.xs;
      if (dir == TextDirection.ltr) {
        expect(header.right, moreOrLessEquals(320 - outside), reason: '$dir');
      } else {
        expect(header.left, moreOrLessEquals(outside), reason: '$dir');
      }
    }
  });

  testWidgets('the status bar keeps the colour of what is under it',
      (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(const _Hub(), reduceMotion: true));
    await tester.pump();
    Color statusColor() {
      final box = find.byWidgetPredicate((w) =>
          w is AnimatedContainer &&
          w.constraints?.maxHeight == _statusBar);
      return (tester.widget<AnimatedContainer>(box).decoration!
              as BoxDecoration)
          .color!;
    }

    final theme = AppTheme.light.appBarTheme;
    expect(statusColor(),
        WidgetStateProperty.resolveAs(theme.backgroundColor, <WidgetState>{}));
    await tester.drag(find.text('one row 0'), const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(statusColor(),
        WidgetStateProperty.resolveAs(
            theme.backgroundColor, {WidgetState.scrolledUnder}));
  });

  testWidgets('the pinned header scope ends where the strip ends',
      (tester) async {
    await _phone(tester);
    await tester.pumpWidget(_app(DefaultTabController(
      length: 1,
      child: Builder(
        builder: (context) => RootPage.tabbed(
          title: _title,
          controller: DefaultTabController.of(context),
          labels: const ['One'],
          children: const [SizedBox()],
        ),
      ),
    )));
    await tester.pump();
    final key =
        tester.widget<PinnedHeaderScope>(find.byType(PinnedHeaderScope)).headerKey;
    final box = key.currentContext!.findRenderObject()! as RenderBox;
    expect(box.localToGlobal(Offset(0, box.size.height)).dy,
        moreOrLessEquals(tester.getRect(find.byType(TabBar)).bottom));
  });

  testWidgets('with the title in the strip, the strip is the one bar under the '
      'status bar, holds the actions and is headed by the title; back out of '
      'it the title row returns and the list keeps its place', (tester) async {
    await _phone(tester);
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await tester.pumpWidget(_app(_Hub(onAction: () => taps++)));
    await tester.pump();
    final action = find.byKey(const ValueKey('root-action'));
    final list = find.descendant(
        of: find.byKey(const PageStorageKey('one')),
        matching: find.byType(Scrollable));
    final state = tester.state(list);

    await tester
        .pumpWidget(_app(_Hub(onAction: () => taps++, titleInStrip: true)));
    await tester.pump();
    expect(tester.state(list), same(state), reason: 'the turn kept the list');
    final strip = tester.getRect(find.byType(TabBar));
    expect(strip.top, _statusBar);
    expect(find.byType(PageHeader), findsNothing);
    expect(_semanticsNamed(tester, _title), 1);
    expect(tester.getRect(action).left, moreOrLessEquals(strip.right));
    expect(tester.getSize(action).height, greaterThanOrEqualTo(48));
    await tester.tap(action);
    expect(taps, 1);
    await tester.tap(find.text('Two'));
    await tester.pumpAndSettle();
    expect(find.text('two row 0').hitTestable(), findsOneWidget);
    await tester.tap(find.text('One'));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_app(_Hub(onAction: () => taps++)));
    await tester.pumpAndSettle();
    _expectAtRest(tester, action);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('a hub opens on the tab its controller names', (tester) async {
    // In the app shell the strip's pager and the header's scroll shared a
    // PageStorage identifier, and the pager restored the header's 0.0 as its
    // page; home_screen_test's Log lift / Log food cases pin that in the
    // shell, where the stored offset exists.
    await _phone(tester);
    await tester.pumpWidget(_app(const _Hub(initialIndex: 1)));
    await tester.pump();
    expect(find.text('two row 0'), findsOneWidget);
    expect(find.text('one row 0'), findsNothing);
  });
}
