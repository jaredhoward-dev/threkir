import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../motion.dart';
import '../theme/corner_radii.dart';
import '../theme/spacing.dart';
import 'pushed_page.dart' show PageTitleScope;
import 'report_size.dart';
import 'sheet_scaffold.dart' show systemBottomInset;

/// The draggable sheet of a [MapFirstPage]: a list over the bottom of the
/// map, from a peek of [minSize] up to [maxSize] of the map's height. Where
/// [sideWidth] says so it stands beside the map instead.
///
/// [slivers] are the sheet's content. The page puts a drag handle above them
/// and the system inset below them, and keeps each one clear of a side nav
/// bar or cutout, so a sliver only lays out its own rows.
@immutable
class MapFirstSheet {
  const MapFirstSheet({
    required this.slivers,
    this.peek,
    this.controller,
    this.initialSize = 0.4,
    this.minSize = 0.15,
    this.maxSize = 0.85,
    this.snapSizes,
    this.sideWidth,
    this.sideHeader,
    this.onScroll,
  }) : assert(minSize <= initialSize && initialSize <= maxSize),
       // The map keeps a band at the top even with the sheet raised, where
       // its credit and the page's top overlays stay readable.
       assert(maxSize < 1);

  final List<Widget> slivers;

  /// What the collapsed sheet shows, above [slivers]: the page measures it
  /// and rests the sheet at its height plus the system bar and the host's
  /// clearance, so its text is whole at any text size and on any phone. A
  /// fixed share of the map cut it (the nav bar came out of the share).
  /// [minSize] then only holds until the first measure. Taking the peek away
  /// (a picked item's card) keeps the height it had.
  final Widget? peek;
  final DraggableScrollableController? controller;
  final double initialSize;
  final double minSize;
  final double maxSize;

  /// Resting sizes between [minSize] and [maxSize]; the sheet snaps to the
  /// nearest when released. Null lets it rest anywhere.
  final List<double>? snapSizes;

  /// How wide the sheet is when it stands at the map's start edge, the whole
  /// height of the map and not draggable, or 0 for over the map's foot. On a
  /// phone on its side a share of the height is a line or two of text. The
  /// width includes a side bar or cutout at that edge.
  final double Function(BoxConstraints map)? sideWidth;

  /// What the page shows above its map (a hub tab's view chips), at the top
  /// of the sheet while it stands beside the map, where a row across the page
  /// would take the map's height. The page leaves its own row out there, by
  /// [widthBeside].
  final Widget? sideHeader;

  /// [rule]'s answer for a page laid out in [box], with no keyboard up: a
  /// tablet's map is as short as a turned phone's while someone types over
  /// it.
  static double widthBeside(BuildContext context, BoxConstraints box,
      double Function(BoxConstraints map)? rule) {
    if (rule == null) return 0;
    final view = View.of(context);
    return rule(box.copyWith(
        maxHeight: box.maxHeight +
            view.viewInsets.bottom / view.devicePixelRatio));
  }

  /// Every scroll notification from the sheet's list, for a page that loads
  /// more as the list nears its end.
  final bool Function(ScrollNotification notification)? onScroll;
}

/// A map sheet's controller that knows where the sheet is going.
///
/// A pick raises the sheet and frames the picked thing in the same tap, so
/// the frame must clear the height the sheet will rest at, not the one it
/// still has: [coveredPx] answers that. [settle] puts back the height
/// [raiseTo] found once the card closes, unless the reader has moved the
/// sheet since.
///
/// Beside the map ([MapFirstSheet.sideWidth]) there is no height to move: the
/// sheet covers nothing of the map's foot, and a raise shows the top of its
/// list. Back over the foot it opens at the height last asked for.
class MapSheetController extends DraggableScrollableController {
  double? _target;
  double? _before;
  double? _raisedTo;
  double? _asked;
  ScrollController? _side;

  /// Whether the sheet stands beside the map.
  bool get beside => _side != null;

  /// The map height the sheet covers once it has finished moving.
  double get coveredPx => isAttached && !beside
      ? sizeToPixels(math.max(_target ?? 0, size))
      : 0;

  void _standBeside(ScrollController side) {
    if (beside) return;
    final asked = _asked;
    // A sheet the reader has lowered since stays lowered.
    if (asked != null && isAttached && (_target ?? size) < asked - 0.01) {
      _asked = null;
    }
    _side = side;
    _target = _before = _raisedTo = null;
  }

  /// The height to open at, back over the foot; null for the sheet's own.
  double? _standOverFoot() {
    if (!beside) return null;
    _side = null;
    if (_asked == null) return null;
    _before = 0;
    return _raisedTo = _asked;
  }

  /// Raises the sheet to [to], a share of the map; a higher one stays.
  Future<void> raiseTo(double to, {required bool reduceMotion}) async {
    if (_side case final side?) {
      _asked = to;
      if (side.hasClients) side.jumpTo(0);
      return;
    }
    if (!isAttached) return;
    _asked = to;
    if ((_target ?? size) >= to) return;
    _before ??= size;
    _raisedTo = to;
    await _go(to, reduceMotion: reduceMotion);
  }

  /// Returns the sheet to where [raiseTo] found it.
  Future<void> settle({required bool reduceMotion}) async {
    final before = _before;
    final raised = _raisedTo;
    _before = null;
    _raisedTo = null;
    _asked = null;
    if (before == null || raised == null || !isAttached || beside) return;
    if (((_target ?? size) - raised).abs() > 0.01) return;
    await _go(before, reduceMotion: reduceMotion);
  }

  Future<void> _go(double to, {required bool reduceMotion}) async {
    _target = to;
    try {
      if (reduceMotion) {
        jumpTo(to);
      } else {
        await animateTo(to,
            duration: AppMotion.brief, curve: AppMotion.curveStandard);
      }
    } finally {
      if (_target == to) _target = null;
    }
  }
}

/// The map-first page (issue #1374 report 5, archetype F): a full-bleed map
/// with controls floating over it, and either a pinned panel below it or a
/// draggable sheet over its bottom.
///
/// The page owns every inset, so no screen places bottom content by hand
/// (decisions § 2485 for sheets): the floating column stands on the system
/// nav bar when nothing is below the map, on the [panel] when there is one,
/// and rides the [sheet]'s top edge as it is dragged. The [panel] and the
/// sheet's content end above the 3-button bar, and everything but the map
/// stays clear of a side nav bar or cutout in landscape (IK-10), while the
/// map itself runs edge to edge. A screen that hand-placed a
/// `Positioned(bottom: 0)` drew its stats under the bar (IK-5), and a
/// Scaffold FAB over a page with a footer covered the footer's button
/// (IK-3); here a map control can only go in [controls], which sits above
/// whatever the bottom holds.
///
/// With an [appBar] it is a pushed page with its own `Scaffold`. Without one
/// it is hosted (a hub tab's view), draws no `Scaffold` of its own, and the
/// host passes what of the bottom it covers as [bottomClearance] (the shell's
/// docked centre button). Inside a horizontally swiping host the map keeps
/// the drags that start on it, and the host swipes from everywhere else: the
/// map widget claims them (flutter_map's own horizontal drag recogniser, a
/// leaf of the hit test, wins the arena before the host's page view does).
class MapFirstPage extends StatefulWidget {
  const MapFirstPage({
    super.key,
    required this.map,
    this.appBar,
    this.header,
    this.topBar,
    this.overlays = const [],
    this.controls = const [],
    this.footer,
    this.attribution,
    this.panel,
    this.panelColor,
    this.sheet,
    this.bottomClearance = 0,
    this.bottomClearanceSpan,
    this.maxPanelFraction = 0.6,
  }) : assert(panel == null || sheet == null,
           'a map-first page has a pinned panel or a sheet, not both');

  /// The map, edge to edge under everything else.
  final Widget map;

  /// A pushed page's app bar. Null when hosted.
  final PreferredSizeWidget? appBar;

  /// Solid controls above the map (a hint, a search field, a slider).
  /// Scrolls when it outgrows its share of the page, as [panel] does.
  final Widget? header;

  /// A row of controls floating at the map's top edge, under [overlays]: a
  /// search field. Beside a sheet at the map's side the [controls] keep below
  /// it.
  final Widget? topBar;

  /// Laid over the top of the map, full width, later ones on top: a status
  /// pill, a search-results dropdown. Each brings its own padding.
  final List<Widget> overlays;

  /// The map's own buttons (Locate me, layers), stacked at the end edge
  /// above [footer].
  final List<Widget> controls;

  /// A full-width row floating at the map's bottom, under [controls]: a mode
  /// selector, a results pill, a selected item's card.
  final Widget? footer;

  /// The map's credit, closing the floating column so nothing covers it.
  final Widget? attribution;

  /// Pinned below the map, never over it: live stats, a count and its
  /// action. Scrolls when it outgrows its share of the page.
  final Widget? panel;

  /// The panel's surface. Defaults to `surfaceContainerHighest`.
  final Color? panelColor;

  final MapFirstSheet? sheet;

  /// Height the host covers at the bottom of a hosted page.
  final double bottomClearance;

  /// Where across the page that is (a docked button, not a whole bar), from
  /// its left edge. Beside a sheet the map is short, so only the credit keeps
  /// clear of it, at its side, and the controls stand on the bar.
  final ({double left, double right})? bottomClearanceSpan;

  /// The most of the page the [header] and the [panel] take together, so the
  /// map keeps the rest at any text size. With both, each gets half.
  final double maxPanelFraction;

  @override
  State<MapFirstPage> createState() => _MapFirstPageState();
}

/// The one seat a map page's floating controls take (issue #1631): [end]
/// in from the map's end edge, and [gap] above whatever is at the map's foot
/// (the resting sheet, a panel, the system bar), never mid-map. A map that
/// draws its own controls seats them here too, from [MapChromeInsets].
abstract final class MapControlSeat {
  static const double end = AppInsets.gutter;
  static const double gap = AppSpace.sm;
}

/// What a map's own floating chrome (its buttons, its credit) keeps clear
/// of: the system bars and the host's docked button the map is drawn under
/// with nothing of the page's over them, and on a page with a sheet the
/// sheet, up to the height the page's own controls ride to (above it the
/// sheet has the page, and covers the chrome as it hides those controls).
/// [MapFirstPage] provides it to its map, which runs edge to edge, or beside
/// a sheet at its side to just under that sheet's rounded corners; outside
/// one it is zero, and a host that covers the map's foot says so through the
/// map's own parameters.
class MapChromeInsets extends InheritedWidget {
  const MapChromeInsets({
    super.key,
    required this.insets,
    required super.child,
  });

  final EdgeInsets insets;

  static EdgeInsets of(BuildContext context) =>
      maybeOf(context) ?? EdgeInsets.zero;

  /// Null outside a [MapFirstPage].
  static EdgeInsets? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MapChromeInsets>()?.insets;

  @override
  bool updateShouldNotify(MapChromeInsets oldWidget) =>
      insets != oldWidget.insets;
}

/// Above this share of the map, the sheet has the page and the floating
/// controls step aside rather than ride into the top band.
const double _kControlsRideLimit = 0.6;

class _MapFirstPageState extends State<MapFirstPage> {
  late final ValueNotifier<double> _extent =
      ValueNotifier(widget.sheet?.initialSize ?? 0);

  @override
  void initState() {
    super.initState();
    assert(() {
      // After the frame: the page's heading may build after the map.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        assert(
            !mounted || !PageTitleScope.waitsForScroll(context),
            'A map never scrolls a page heading away: give the app bar a '
            'MapBarTitle, or pass HubTabBody(collapsesHubTitle: true).');
      });
      return true;
    }());
  }

  @override
  void didUpdateWidget(MapFirstPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sheet == null && widget.sheet != null) {
      _extent.value = widget.sheet!.initialSize;
      _sheetMoved = false;
    }
    // A lower limit moves the sheet without a notification of its own.
    final max = widget.sheet?.maxSize;
    if (max != null && _extent.value > max) _extent.value = max;
    if (_reopenAt case final at? when max != null && at > max) _reopenAt = max;
  }

  /// Whether the sheet has left its opening size; until then it follows the
  /// peek as that is measured.
  bool _sheetMoved = false;

  /// Whether the sheet stood beside the map at the last layout; back over the
  /// foot it is a new sheet, at its opening size.
  bool _beside = false;

  final ScrollController _sideScroll = ScrollController();

  /// Where a sheet back over the foot opens, when its controller was asked
  /// for a height while it stood beside the map.
  double? _reopenAt;

  double _topBarHeight = 0;

  void _place(MapFirstSheet? sheet, {required bool beside}) {
    if (_beside && !beside) _sheetMoved = false;
    _beside = beside;
    final controller = sheet?.controller;
    if (controller is! MapSheetController) return;
    if (beside) {
      controller._standBeside(_sideScroll);
      _reopenAt = null;
    } else if (controller.beside) {
      _reopenAt = controller._standOverFoot();
    }
  }

  /// The peek's height, as last laid out.
  double? _peekHeight;

  void _onPeekSize(Size size) {
    if (!mounted || size.height == _peekHeight) return;
    setState(() => _peekHeight = size.height);
  }

  void _onTopBarSize(Size size) {
    if (!mounted || size.height == _topBarHeight) return;
    setState(() => _topBarHeight = size.height);
  }

  /// The drag handle's band: its 4 dp bar and its margins.
  static const double _handleBand = 4 + 2 * AppSpace.smPlus;

  /// The collapsed size, as a share of a map [height] tall.
  double _restSize(BuildContext context, MapFirstSheet sheet, double height) {
    final peek = _peekHeight;
    if (peek == null || height <= 0) return sheet.minSize;
    final foot = systemBottomInset(context) + widget.bottomClearance;
    return ((_handleBand + peek + AppSpace.sm + foot) / height)
        .clamp(0.0, sheet.maxSize);
  }

  double _openSize(MapFirstSheet sheet, double rest) {
    if (_reopenAt case final at?) return math.max(at, rest);
    return sheet.initialSize <= sheet.minSize
        ? rest
        : math.max(sheet.initialSize, rest);
  }

  List<double>? _snaps;

  /// [MapFirstSheet.snapSizes] above [rest]. The same list while nothing
  /// changes: a new one makes the sheet settle again.
  List<double>? _snapsAbove(MapFirstSheet sheet, double rest) {
    final all = sheet.snapSizes;
    if (all == null || all.every((s) => s > rest)) return all;
    final kept = [for (final s in all) if (s > rest) s];
    return listEquals(kept, _snaps) ? _snaps : _snaps = kept;
  }

  @override
  void dispose() {
    final controller = widget.sheet?.controller;
    if (controller is MapSheetController && controller._side == _sideScroll) {
      controller._side = null;
    }
    _extent.dispose();
    _sideScroll.dispose();
    super.dispose();
  }

  static Widget _sides(Widget child) =>
      SafeArea(top: false, bottom: false, child: child);

  Widget _faded(bool show, Widget child) => IgnorePointer(
        ignoring: !show,
        child: AnimatedOpacity(
          opacity: show ? 1 : 0,
          duration: const Duration(milliseconds: 150),
          child: child,
        ),
      );

  /// One map control at the end edge, inside both gutters, so a long label
  /// wraps inside the map's width rather than running off its start edge.
  /// With [hug] it is no wider than the control, so columns can stand beside
  /// each other.
  static Widget _control(Widget control, {required bool hug}) => Padding(
        padding: const EdgeInsetsDirectional.only(
            start: AppInsets.gutter,
            end: MapControlSeat.end,
            bottom: MapControlSeat.gap),
        child: Align(
            alignment: AlignmentDirectional.centerEnd,
            widthFactor: hug ? 1 : null,
            child: control),
      );

  /// The floating column: the [MapFirstPage.controls], the footer, the
  /// credit. Given a height to fit in ([maxHeight], the map between what
  /// covers its top and the sheet), the controls show as many as fit, from
  /// the bottom up, so the one nearest the thumb (Near me) stays and none is
  /// drawn half under what covers the map; the rest return as the sheet is
  /// lowered. The footer and the credit always show. With no sheet over the
  /// foot ([columns]) nothing can be lowered, so the ones that do not fit
  /// stand in further columns instead; and with no sheet at all ([keepAll])
  /// one taller than the map is still drawn.
  Widget _floating({
    required bool showControls,
    bool columns = false,
    bool keepAll = false,
    double creditStart = 0,
  }) {
    final controls = widget.controls;
    final footer = widget.footer;
    final attribution = widget.attribution;
    final pinned = <Widget>[
      if (footer != null)
        _faded(
          showControls,
          Padding(
            padding: const EdgeInsets.fromLTRB(
                AppInsets.gutter, 0, AppInsets.gutter, AppSpace.sm),
            child: footer,
          ),
        ),
      if (attribution != null)
        Padding(
          padding: EdgeInsetsDirectional.only(start: creditStart),
          child: attribution,
        ),
    ];
    return _FitFromBottom(
      key: const ValueKey('map-first-controls'),
      pinned: pinned.length,
      columns: columns,
      keepAll: keepAll,
      textDirection: Directionality.of(context),
      children: [
        for (final c in controls)
          _faded(showControls, _control(c, hug: columns)),
        ...pinned,
      ],
    );
  }

  Widget _mapArea(BuildContext context) {
    final sheet = widget.sheet;
    // What lies over the map's top (a hub tab's control row, which slides
    // away over the map rather than resizing it). The map runs under it; the
    // sheet and the overlays keep below it, and the sheet is a fraction of
    // the height left, so the row moving never moves the sheet.
    final covered = MediaQuery.paddingOf(context).top;
    final system = MediaQuery.paddingOf(context);
    final ltr = Directionality.of(context) == TextDirection.ltr;
    return LayoutBuilder(builder: (context, box) {
      final height = box.maxHeight - covered;
      final side = MapFirstSheet.widthBeside(context, box, sheet?.sideWidth);
      final beside = side > 0;
      _place(sheet, beside: beside);
      final overFoot = sheet != null && !beside;
      final standsOnSystemBar = widget.panel == null && !overFoot;
      final chrome = EdgeInsets.only(
        left: beside && ltr ? side : system.left,
        right: beside && !ltr ? side : system.right,
        bottom: standsOnSystemBar ? system.bottom + widget.bottomClearance : 0,
      );
      // The map is laid out in the part beside the sheet, so its centre, its
      // bounds and its follow are those of the map in sight. It runs on under
      // the sheet's rounded corners, which would show the page behind it.
      final under = beside ? side - AppRadius.xl : 0.0;
      final mapInset = EdgeInsets.only(
          left: ltr ? under : 0, right: ltr ? 0 : under);
      final mapChrome = chrome - mapInset;
      final span = beside ? widget.bottomClearanceSpan : null;
      final creditStart = span == null
          ? 0.0
          : math.max(
              0.0,
              MapControlSeat.gap +
                  (ltr
                      ? span.right - chrome.left
                      : box.maxWidth - span.left - chrome.right));
      final rest = sheet == null ? 0.0 : _restSize(context, sheet, height);
      double extentNow(double extent) => sheet == null
          ? 0
          : _sheetMoved
              ? math.max(extent, rest)
              : _openSize(sheet, rest);
      return MediaQuery.removePadding(
        context: context,
        removeTop: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Only the map's chrome follows a drag: the map itself is passed
            // through, not rebuilt. One wrapper with and without a sheet, or
            // a sheet arriving late would throw the map away and build a new
            // one (Look around flashed when its courses landed).
            ValueListenableBuilder<double>(
              valueListenable: _extent,
              builder: (context, extent, map) => MapChromeInsets(
                insets: !overFoot
                    ? mapChrome
                    : mapChrome.copyWith(
                        bottom: math.min(
                                extentNow(extent), _kControlsRideLimit) *
                            height),
                child: map!,
              ),
              child: Padding(padding: mapInset, child: widget.map),
            ),
            if (!overFoot)
              Positioned(
                left: 0,
                right: 0,
                top: covered + _topBarHeight,
                bottom: 0,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Padding(
                    padding: span == null
                        ? chrome
                        : chrome.copyWith(bottom: system.bottom),
                    child: MediaQuery.removePadding(
                      context: context,
                      removeLeft: true,
                      removeRight: true,
                      removeBottom: standsOnSystemBar,
                      child: _floating(
                          showControls: true,
                          columns: true,
                          keepAll: !beside,
                          creditStart: creditStart),
                    ),
                  ),
                ),
              )
            else
              ValueListenableBuilder<double>(
                valueListenable: _extent,
                builder: (context, extent, child) => Positioned(
                  left: 0,
                  right: 0,
                  top: covered,
                  bottom: extentNow(extent) * height,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: _sides(_floating(
                        showControls:
                            extentNow(extent) <= _kControlsRideLimit)),
                  ),
                ),
              ),
            for (final overlay in [
              if (widget.topBar case final bar?)
                ReportSize(onSize: _onTopBarSize, child: bar),
              ...widget.overlays,
            ])
              Positioned(
                  top: covered,
                  left: beside && ltr ? side : 0,
                  right: beside && !ltr ? side : 0,
                  child: _sides(overlay)),
            if (sheet != null && beside)
              PositionedDirectional(
                top: covered,
                start: 0,
                bottom: 0,
                width: side,
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: true,
                  removeLeft: !ltr,
                  removeRight: ltr,
                  child: _sideSheet(context, sheet),
                ),
              )
            else if (sheet != null)
              Positioned(
                top: covered,
                left: 0,
                right: 0,
                bottom: 0,
                child: _sheet(context, sheet, rest),
              ),
          ],
        ),
      );
    });
  }

  /// The sheet's surface and its list. The list ends above the nav bar and
  /// the surface runs on under it, so no resting row is drawn under a 3-button
  /// bar (issue #1631 rule 1); a spacer at the list's end cleared the bar only
  /// once scrolled to the end.
  Widget _surface(
    BuildContext context,
    MapFirstSheet sheet, {
    required ShapeBorder shape,
    required Widget top,
    ScrollController? scroll,
  }) {
    final theme = Theme.of(context);
    return Material(
      color: theme.bottomSheetTheme.backgroundColor ?? theme.colorScheme.surface,
      elevation: 3,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.only(
            bottom: systemBottomInset(context) + widget.bottomClearance),
        child: NotificationListener<ScrollNotification>(
          onNotification: (n) => sheet.onScroll?.call(n) ?? false,
          child: CustomScrollView(
            controller: scroll,
            primary: false,
            slivers: [
              SliverToBoxAdapter(child: top),
              if (sheet.peek case final peek?)
                SliverSafeArea(
                  top: false,
                  bottom: false,
                  sliver: SliverToBoxAdapter(
                    child: ReportSize(onSize: _onPeekSize, child: peek),
                  ),
                ),
              for (final sliver in sheet.slivers)
                SliverSafeArea(top: false, bottom: false, sliver: sliver),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sideSheet(BuildContext context, MapFirstSheet sheet) => KeyedSubtree(
        key: const ValueKey('map-first-sheet'),
        child: _surface(
          context,
          sheet,
          scroll: _sideScroll,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadiusDirectional.horizontal(
                  end: Radius.circular(AppRadius.xl))),
          top: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sheet.sideHeader case final header?) _sides(header),
              const SizedBox(height: AppSpace.smPlus),
            ],
          ),
        ),
      );

  Widget _sheet(BuildContext context, MapFirstSheet sheet, double rest) {
    final theme = Theme.of(context);
    final sheetTheme = theme.bottomSheetTheme;
    return NotificationListener<DraggableScrollableNotification>(
      onNotification: (n) {
        // A rebuild, not only the notifier: a sheet back over the foot may
        // move to the very height the last one left in it.
        if (!_sheetMoved) setState(() => _sheetMoved = true);
        _extent.value = n.extent;
        return false;
      },
      child: DraggableScrollableSheet(
        key: const ValueKey('map-first-sheet'),
        controller: sheet.controller,
        initialChildSize: _openSize(sheet, rest),
        minChildSize: rest,
        maxChildSize: sheet.maxSize,
        snap: sheet.snapSizes != null,
        snapSizes: _snapsAbove(sheet, rest),
        builder: (context, scroll) => _surface(
          context,
          sheet,
          scroll: scroll,
          shape: sheetTheme.shape ??
              const RoundedRectangleBorder(
                  borderRadius: BorderRadius.vertical(
                      top: Radius.circular(AppRadius.xl))),
          top: ExcludeSemantics(
            child: Center(
              child: Container(
                width: 32,
                height: 4,
                margin: const EdgeInsets.symmetric(vertical: AppSpace.smPlus),
                decoration: BoxDecoration(
                  color: sheetTheme.dragHandleColor ??
                      theme.colorScheme.outline,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  double _bandMax(double pageHeight) =>
      pageHeight *
      widget.maxPanelFraction /
      (widget.header != null && widget.panel != null ? 2 : 1);

  Widget _header(Widget header, double pageHeight) => ConstrainedBox(
        key: const ValueKey('map-first-header'),
        constraints: BoxConstraints(maxHeight: _bandMax(pageHeight)),
        child: SingleChildScrollView(child: _sides(header)),
      );

  Widget _panel(BuildContext context, double pageHeight) {
    final theme = Theme.of(context);
    final foot = MediaQuery.paddingOf(context).bottom + widget.bottomClearance;
    return Material(
      key: const ValueKey('map-first-panel'),
      color: widget.panelColor ?? theme.colorScheme.surfaceContainerHighest,
      // The panel scrolls above the nav bar and its surface runs on under
      // it, as the sheet's does: a panel taller than its band (large text on
      // a small phone) rested with its lines under a 3-button bar (issue
      // #1631 rule 1).
      child: Padding(
        padding: EdgeInsets.only(bottom: foot),
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: math.max(0, _bandMax(pageHeight) - foot)),
          child: SingleChildScrollView(
            child: SafeArea(top: false, bottom: false, child: widget.panel!),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = LayoutBuilder(
      builder: (context, box) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.header case final header?)
            _header(header, box.maxHeight),
          Expanded(child: _mapArea(context)),
          if (widget.panel != null) _panel(context, box.maxHeight),
        ],
      ),
    );
    final appBar = widget.appBar;
    if (appBar == null) return body;
    return Scaffold(appBar: appBar, body: body);
  }
}

/// The floating column laid out from the bottom up at the full width: the
/// last [pinned] children (the footer, the credit) always, then as many of
/// the others (the controls) as fit the height left, nearest the thumb first.
/// A control that does not fit is neither painted, hit nor read, rather than
/// drawn half under what covers the map. Unbounded, every child shows. With
/// [columns] the others that do not fit go on in a further column toward the
/// start edge, while the width lasts; with [keepAll] one too tall for any
/// column is drawn all the same.
class _FitFromBottom extends MultiChildRenderObjectWidget {
  const _FitFromBottom({
    super.key,
    required this.pinned,
    required this.columns,
    required this.keepAll,
    required this.textDirection,
    required super.children,
  });

  final int pinned;
  final bool columns;
  final bool keepAll;
  final TextDirection textDirection;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFitFromBottom(
          pinned: pinned,
          columns: columns,
          keepAll: keepAll,
          textDirection: textDirection);

  @override
  void updateRenderObject(
          BuildContext context, _RenderFitFromBottom renderObject) =>
      renderObject
        ..pinned = pinned
        ..columns = columns
        ..keepAll = keepAll
        ..textDirection = textDirection;
}

class _FitParentData extends ContainerBoxParentData<RenderBox> {
  bool shown = true;
}

class _RenderFitFromBottom extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FitParentData> {
  _RenderFitFromBottom({
    required int pinned,
    required bool columns,
    required bool keepAll,
    required TextDirection textDirection,
  })  : _pinned = pinned,
        _columns = columns,
        _keepAll = keepAll,
        _textDirection = textDirection;

  int _pinned;
  set pinned(int value) {
    if (value == _pinned) return;
    _pinned = value;
    markNeedsLayout();
  }

  bool _columns;
  set columns(bool value) {
    if (value == _columns) return;
    _columns = value;
    markNeedsLayout();
  }

  bool _keepAll;
  set keepAll(bool value) {
    if (value == _keepAll) return;
    _keepAll = value;
    markNeedsLayout();
  }

  TextDirection _textDirection;
  set textDirection(TextDirection value) {
    if (value == _textDirection) return;
    _textDirection = value;
    markNeedsLayout();
  }

  /// A control's two side gutters ([_MapFirstPageState._control]); columns
  /// stand one [MapControlSeat.gap] apart instead.
  static const double _gutters = AppInsets.gutter + MapControlSeat.end;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitParentData) {
      child.parentData = _FitParentData();
    }
  }

  @override
  void performLayout() {
    final children = getChildrenAsList();
    final width = constraints.maxWidth;
    final each = BoxConstraints.tightFor(width: width);
    final controls = children.length - _pinned;
    var used = 0.0;
    for (final c in children.skip(controls)) {
      c.layout(each, parentUsesSize: true);
      used += c.size.height;
    }
    // From the foot up: how far each control's bottom is above it, and how
    // far its column is in from the end edge.
    final foot = used;
    final seats = List<Offset?>.filled(controls, null);
    var tallest = used;
    var inFromEnd = 0.0;
    var columnWidth = 0.0;
    var full = false;
    for (var i = controls - 1; i >= 0; i--) {
      final c = children[i];
      c.layout(_columns ? BoxConstraints(maxWidth: width) : each,
          parentUsesSize: true);
      if (full) continue;
      if (used + c.size.height > constraints.maxHeight &&
          !(_keepAll && used == foot)) {
        full = !_columns || used == foot;
        if (full) continue;
        inFromEnd += columnWidth - _gutters + MapControlSeat.gap;
        columnWidth = 0;
        used = foot;
      }
      full = inFromEnd + c.size.width > width;
      if (full) continue;
      seats[i] = Offset(inFromEnd, used);
      used += c.size.height;
      columnWidth = math.max(columnWidth, c.size.width);
      tallest = math.max(tallest, used);
    }
    final height = constraints.constrainHeight(tallest);
    for (final (i, c) in children.indexed.take(controls)) {
      final data = c.parentData! as _FitParentData;
      final seat = seats[i];
      data.shown = seat != null;
      if (seat == null) continue;
      data.offset = Offset(
          _textDirection == TextDirection.ltr
              ? width - seat.dx - c.size.width
              : seat.dx,
          height - seat.dy - c.size.height);
    }
    var y = height;
    for (var i = children.length - 1; i >= controls; i--) {
      final c = children[i];
      final data = c.parentData! as _FitParentData;
      y -= c.size.height;
      data.shown = true;
      data.offset = Offset(0, y);
    }
    size = Size(width, height);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final c in getChildrenAsList()) {
      final data = c.parentData! as _FitParentData;
      if (data.shown) context.paintChild(c, offset + data.offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final c in getChildrenAsList().reversed) {
      final data = c.parentData! as _FitParentData;
      if (!data.shown) continue;
      final hit = result.addWithPaintOffset(
        offset: data.offset,
        position: position,
        hitTest: (result, transformed) =>
            c.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    for (final c in getChildrenAsList()) {
      if ((c.parentData! as _FitParentData).shown) visitor(c);
    }
  }
}
