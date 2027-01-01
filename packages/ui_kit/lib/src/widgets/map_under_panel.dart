import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'first_that_fits.dart';
import 'map_first_page.dart' show MapControlSeat;
import 'report_size.dart';

/// Where a [MapUnderPanel]'s map has room for its own chrome, measured from
/// what the page has laid over it.
@immutable
class MapPanelLayout {
  const MapPanelLayout({
    required this.foot,
    required this.end,
    required this.top,
    required this.lift,
    required this.base,
  });

  /// What covers the map's foot: the panel, or without one there (beside the
  /// map, or none at all) the system bar and the host's clearance.
  final double foot;

  /// The width of a panel standing at the map's end edge, 0 when it lies
  /// along the foot.
  final double end;

  /// The lower edge of what lies over the map's top: the page's top band, or
  /// the status bar when that is lower.
  final double top;

  /// The height of the page's cards over [foot], 0 without any.
  final double lift;

  /// What the control seat stands above [foot]: the credit and
  /// [MapControlSeat.gap].
  final double base;
}

/// A map that runs on under its panel, for a page whose map must not resize
/// or remount while the panel does (the recording page).
///
/// [MapFirstPage] pins its panel below the map; here the map keeps the whole
/// page, so the panel can come, go, collapse or move beside it while the same
/// map element follows the runner. The page hands over its parts and this
/// widget places and measures them: the [panel] along the foot, or at the end
/// edge where [panelWidth] says so, the [cards] over it above the credit, and
/// the [topBand]. No page works out an inset or a lift by hand.
///
/// Each slot is built in an element of its own, so one that throws is
/// replaced alone: a failed map or card leaves the panel and its buttons.
class MapUnderPanel extends StatefulWidget {
  const MapUnderPanel({
    super.key,
    required this.map,
    required this.seatBase,
    required this.seatRoom,
    this.panel,
    this.panelWidth,
    this.panelOverhang = 0,
    this.cards,
    this.leadCard,
    this.otherCards,
    this.topBand,
    this.warningBottom,
    this.guideBottom,
    this.heldBottom,
    this.overlay,
    this.bottomClearance = 0,
  });

  /// The map, edge to edge under everything else. Keeps its element across
  /// every change of the other slots.
  final Widget Function(BuildContext context, MapPanelLayout layout) map;

  /// The map's own answer to how far its controls stand above whatever covers
  /// its foot, on a map this wide: its credit's height and the seat's gap.
  final double Function(BuildContext context, double mapWidth) seatBase;

  /// The least of the page a panel along the foot leaves above itself, given
  /// the status bar's height: one row of the map's controls and its credit.
  final double Function(BuildContext context, double mapWidth, double top)
      seatRoom;

  /// Over the map's foot, as tall as its content up to [seatRoom]. It pads the
  /// system bar and the host's clearance itself, under its own surface.
  final Widget? panel;

  /// How wide the panel is beside the map, or 0 for along its foot.
  final double Function(BoxConstraints page)? panelWidth;

  /// The clear strip at the top of [panel], which a panel beside the map may
  /// stand under the status bar.
  final double panelOverhang;

  /// The page's own cards, over the panel and above the map's credit. They
  /// scroll when they are taller than the page leaves under the status bar.
  final Widget? cards;

  /// What of [cards] must be seen without scrolling, in its shortest form.
  /// It stands in for [cards], with [otherCards] to scroll to under it, where
  /// they and a row of the map's controls do not fit. A panel along the foot
  /// gives it room, down to [_panelShare] of the page; where that is not
  /// enough its text steps down, and below 1.0x the card shrinks, to what
  /// fits it whole.
  final Widget? leadCard;
  final Widget? otherCards;

  /// Over the map's top. It must return a [Positioned], and report its lower
  /// edge from the page's top through the callback (0 when it draws nothing).
  final Widget Function(BuildContext context, MapPanelLayout layout,
      ValueChanged<double> onBottom)? topBand;

  /// The lower edge, from the page's top, of a warning in [topBand] that
  /// outranks [cards], given the map's width and that of a panel beside it.
  /// Null while there is none. The cards stay under it, and are not drawn where
  /// [leadCard] does not fit whole there. A panel along the foot gives it
  /// room, down to [_panelShare] of the page.
  final double Function(BuildContext context, double mapWidth, double end)?
      warningBottom;

  /// The lower edge, from the page's top, of what in [topBand] the [cards]
  /// make way for by changing form, given the map's width and that of a panel
  /// beside it: [leadCard] stands in for them, its text stepped down to 1.0x
  /// at the least, where that keeps it under this edge. A panel along the foot
  /// gives that form room, down to [_panelShare] of the page. Where it still
  /// does not fit, the cards take the room. Null while there is none.
  final double? Function(BuildContext context, double mapWidth, double end)?
      guideBottom;

  /// Like [guideBottom], for what the [cards] may never cover: they stay under
  /// it, and [leadCard] shrinks to what is left.
  final double? Function(BuildContext context, double mapWidth, double end)?
      heldBottom;

  /// Fills the map that is left beside the panel, under the panel.
  final Widget? overlay;

  /// Height the host covers at the bottom of the page.
  final double bottomClearance;

  @override
  State<MapUnderPanel> createState() => _MapUnderPanelState();
}

class _MapUnderPanelState extends State<MapUnderPanel> {
  // Only until the panel's first layout reports in.
  double _panelHeight = 300;
  double _cardsHeight = 0;
  double _leadHeight = 0;
  double _leastLeadHeight = 0;
  double _bandBottom = 0;

  static const double _panelShare = 0.55;

  static const double _leadTextScale = 1.3;

  /// A row of the map's controls with the seat's gap under and over it.
  static const double _controlRow = 48 + 2 * MapControlSeat.gap;

  /// The parts' heights land a frame after the layout they come from; a
  /// change of a pixel or less would only trade one frame for another.
  void _adopt(double now, double before, ValueChanged<double> set) {
    if (!mounted || (now - before).abs() <= 1) return;
    setState(() => set(now));
  }

  /// The lead card at the reader's text size, then at smaller ones.
  List<Widget> _leadForms(Widget lead) => [
        ReportSize(
          onSize: (size) =>
              _adopt(size.height, _leadHeight, (v) => _leadHeight = v),
          child: lead,
        ),
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: _leadTextScale,
          child: lead,
        ),
        ReportSize(
          onSize: (size) => _adopt(
              size.height, _leastLeadHeight, (v) => _leastLeadHeight = v),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1,
            child: lead,
          ),
        ),
      ];

  @override
  Widget build(BuildContext context) {
    // A part that comes back must not place the others by its old height for
    // the frame before it reports a new one.
    if (widget.cards == null) _cardsHeight = 0;
    if (widget.leadCard == null) _leadHeight = _leastLeadHeight = 0;
    if (widget.topBand == null) _bandBottom = 0;
    final system = MediaQuery.paddingOf(context);
    return LayoutBuilder(builder: (context, page) {
      final panel = widget.panel;
      final end = panel == null ? 0.0 : widget.panelWidth?.call(page) ?? 0.0;
      final mapWidth = page.maxWidth - end;
      final layout = MapPanelLayout(
        foot: panel == null || end > 0
            ? system.bottom + widget.bottomClearance
            : _panelHeight,
        end: end,
        top: math.max(_bandBottom, system.top),
        lift: _cardsHeight,
        base: widget.seatBase(context, mapWidth),
      );
      final warning = widget.warningBottom?.call(context, mapWidth, end);
      double under(double edge) =>
          math.max(0.0, page.maxHeight - layout.foot - layout.base - edge);
      final held = math.max(
          system.top,
          warning ?? widget.heldBottom?.call(context, mapWidth, end) ?? 0);
      final guide = warning == null
          ? widget.guideBottom?.call(context, mapWidth, end) ?? 0
          : 0.0;
      final edge = _leastLeadHeight > 0 && _leastLeadHeight <= under(guide)
          ? math.max(held, guide)
          : held;
      final cardRoom = under(edge);
      final panelTop = page.maxHeight * (1 - _panelShare);
      double leadFoot(double edge, double lead) => edge + lead + layout.base;
      final guided = leadFoot(guide, _leastLeadHeight);
      return Stack(
        children: [
          Builder(
            key: const ValueKey('map-under-panel-map'),
            builder: (context) => widget.map(context, layout),
          ),
          if (widget.topBand case final band?)
            Builder(
              key: const ValueKey('map-under-panel-band'),
              builder: (context) => band(context, layout,
                  (bottom) => _adopt(bottom, _bandBottom, (v) => _bandBottom = v)),
            ),
          if (widget.cards case final cards?)
            Positioned(
              key: const ValueKey('map-under-panel-cards'),
              left: 12,
              right: 12 + end,
              bottom: layout.foot + layout.base,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: cardRoom),
                child: ReportSize(
                  onSize: (size) => _adopt(
                      size.height, _cardsHeight, (v) => _cardsHeight = v),
                  child: FirstThatFits(
                    spare: warning != null
                        ? _controlRow
                        : math.max(0, _controlRow - (edge - system.top)),
                    children: [
                      if (widget.leadCard != null) cards,
                      if (widget.leadCard case final lead? when warning != null)
                        FirstThatFits(
                          children: [
                            ..._leadForms(lead),
                            const SizedBox.shrink(),
                          ],
                        )
                      else
                        SingleChildScrollView(
                          primary: false,
                          // The map takes the touches beside a narrow card.
                          hitTestBehavior: HitTestBehavior.deferToChild,
                          child: switch (widget.leadCard) {
                            null => cards,
                            final lead => Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  ConstrainedBox(
                                    constraints:
                                        BoxConstraints(maxHeight: cardRoom),
                                    child: FirstThatFits(
                                      children: [
                                        ..._leadForms(lead),
                                        LayoutBuilder(
                                          builder: (context, slot) => FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: SizedBox(
                                              width: slot.maxWidth,
                                              child: MediaQuery
                                                  .withClampedTextScaling(
                                                maxScaleFactor: 1,
                                                child: lead,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  ?widget.otherCards,
                                ],
                              ),
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          if (widget.overlay case final overlay?)
            Positioned.fill(
              key: const ValueKey('map-under-panel-overlay'),
              right: end,
              child: overlay,
            ),
          if (panel != null)
            Positioned(
              key: const ValueKey('map-under-panel-panel'),
              left: end > 0 ? mapWidth : 0,
              right: 0,
              bottom: 0,
              top: end > 0
                  ? math.max(0, system.top - widget.panelOverhang)
                  : math.max(
                      widget.seatRoom(context, mapWidth, system.top),
                      _leadHeight == 0 && warning == null
                          ? 0
                          : math.min(
                              panelTop,
                              [
                                leadFoot(system.top + _controlRow, _leadHeight),
                                leadFoot(held, _leastLeadHeight),
                                if (guided <= panelTop) guided,
                              ].reduce(math.max)),
                    ),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: ReportSize(
                  onSize: (size) => _adopt(
                      size.height, _panelHeight, (v) => _panelHeight = v),
                  child: panel,
                ),
              ),
            ),
        ],
      );
    });
  }
}
