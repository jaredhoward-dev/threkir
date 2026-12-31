import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A lazy list whose rows can change above the reader without moving what
/// they are looking at.
///
/// When the rows before the first one on screen change (new posts arrive, a
/// notice appears, a post is gone, one of them changes height), the scroll offset is corrected by the
/// difference in the same layout, so that row stays where it was. With the
/// list at its top the new rows simply show there, unless a finger is on it.
///
/// Every row is named by [ids]. The first [heads] of them (a caption, a
/// notice) are never the row that is held: with one of those on screen the
/// list counts as being at its top.
class HeldSliverList extends SliverMultiBoxAdaptorWidget {
  HeldSliverList({
    super.key,
    required this.ids,
    required this.heads,
    required this.compact,
    required this.touched,
    required Widget Function(BuildContext context, int index) itemBuilder,
  }) : super(delegate: _delegate(ids, itemBuilder));

  final List<String> ids;
  final int heads;

  /// The rows drawn without a part that comes and goes. A row entering or
  /// leaving this set changes height.
  final Set<String> compact;

  /// The most rows built to find out how far a change moved the reader's row:
  /// more than a page of the feed, so after a refresh the answer is exact.
  /// Beyond it the rows further up count as tall as those measured, and the
  /// list settles the difference as it is scrolled towards its top. The
  /// reader's row stays put either way.
  static const maxMeasured = 30;

  /// Whether a finger is on the list now.
  final ValueGetter<bool> touched;

  static SliverChildDelegate _delegate(
      List<String> ids, Widget Function(BuildContext, int) itemBuilder) {
    final indexOf = {for (final (i, id) in ids.indexed) id: i};
    return SliverChildBuilderDelegate(
      (context, i) =>
          KeyedSubtree(key: ValueKey(ids[i]), child: itemBuilder(context, i)),
      childCount: ids.length,
      findChildIndexCallback: (key) => indexOf[(key as ValueKey<String>).value],
    );
  }

  @override
  SliverMultiBoxAdaptorElement createElement() => _HeldElement(this);

  @override
  RenderSliverMultiBoxAdaptor createRenderObject(BuildContext context) =>
      _RenderHeldSliverList(childManager: context as _HeldElement);
}

class _HeldElement extends SliverMultiBoxAdaptorElement {
  _HeldElement(HeldSliverList super.widget)
      : super(replaceMovedChildren: true);

  @override
  void update(covariant HeldSliverList newWidget) {
    final anchor = _anchor(widget as HeldSliverList, newWidget);
    super.update(newWidget);
    final box = anchor?.element.renderObject;
    if (anchor != null && box is RenderBox && box.attached) {
      (renderObject as _RenderHeldSliverList).hold(box, anchor.offset, anchor.changedFrom);
    }
  }

  /// The first row on screen that is in the new list too, when the rows
  /// before it have changed. A row cut off by the top edge that changes
  /// height itself is passed over, so that what is below it stays.
  ({Element element, double offset, int changedFrom})? _anchor(
      HeldSliverList old, HeldSliverList next) {
    final list = renderObject;
    if (list.geometry == null || list.firstChild == null) return null;
    final top = list.constraints.scrollOffset;
    final rows = <({Element element, int index, double offset})>[];
    visitChildren((element) {
      final box = element.renderObject;
      if (box is! RenderBox || !box.hasSize) return;
      final data = box.parentData! as SliverMultiBoxAdaptorParentData;
      final offset = data.layoutOffset;
      if (offset == null || data.keptAlive) return;
      if (offset + box.size.height <= top) return;
      rows.add((element: element, index: data.index!, offset: offset));
    });
    if (rows.isEmpty) return null;
    if (rows.first.index < old.heads && !old.touched()) return null;
    bool sameHeight(String id) =>
        old.compact.contains(id) == next.compact.contains(id);
    for (final row in rows) {
      if (row.index < old.heads) continue;
      final id = old.ids[row.index];
      final now = next.ids.indexOf(id);
      if (now < next.heads) continue;
      if (row.offset < top && !sameHeight(id) && row.element != rows.last.element) {
        continue;
      }
      var changed = 0;
      while (changed < now &&
          changed < row.index &&
          old.ids[changed] == next.ids[changed] &&
          sameHeight(old.ids[changed])) {
        changed++;
      }
      return changed == now && now == row.index
          ? null
          : (element: row.element, offset: row.offset, changedFrom: changed);
    }
    return null;
  }
}

class _RenderHeldSliverList extends RenderSliverList {
  _RenderHeldSliverList({required super.childManager});

  RenderBox? _held;
  double _heldOffset = 0;

  /// Rows before this one are what and where they were.
  int _changedFrom = 0;

  void hold(RenderBox box, double offset, int changedFrom) {
    _held = box;
    _heldOffset = offset;
    _changedFrom = changedFrom;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final held = _held;
    _held = null;
    if (held != null && held.parent == this) {
      final correction = _measureAbove(held);
      if (correction.abs() > precisionErrorTolerance) {
        geometry = SliverGeometry(scrollOffsetCorrection: correction);
        return;
      }
    }
    super.performLayout();
  }

  /// Lays out the rows above [held] that a change could have moved, which
  /// gives its new offset, and answers how far the list has to scroll for it
  /// to stay where it was.
  double _measureAbove(RenderBox held) {
    childManager.didStartLayout();
    childManager.setDidUnderflow(false);
    // Rows already built are kept, and their state with them, down to the
    // first gap a new row has to fill.
    var kept = held;
    for (var c = childBefore(held);
        c != null && indexOf(c) == indexOf(kept) - 1;
        c = childBefore(c)) {
      kept = c;
    }
    var stray = 0;
    for (var c = firstChild; c != kept; c = childAfter(c!)) {
      stray++;
    }
    if (stray > 0) collectGarbage(stray, 0);

    final base = indexOf(firstChild!);
    final known = base < _changedFrom ? childScrollOffset(firstChild!) : null;
    final rowConstraints = constraints.asBoxConstraints();
    for (var c = firstChild!; c != held; c = childAfter(c)!) {
      c.layout(rowConstraints, parentUsesSize: true);
    }
    if (known == null) {
      final stop = math.max(0, indexOf(held) - HeldSliverList.maxMeasured);
      while (indexOf(firstChild!) > stop) {
        if (insertAndLayoutLeadingChild(rowConstraints, parentUsesSize: true) ==
            null) {
          break;
        }
      }
    }
    final from = indexOf(firstChild!);
    var measured = 0.0;
    for (var c = firstChild!; c != held; c = childAfter(c)!) {
      measured += paintExtentOf(c);
    }
    var offset = known ??
        (from == 0 ? 0.0 : measured / (indexOf(held) - from) * from);
    for (var c = firstChild!; c != held; c = childAfter(c)!) {
      (c.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset = offset;
      offset += paintExtentOf(c);
    }
    (held.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset = offset;
    return math.max(offset - _heldOffset, -constraints.scrollOffset);
  }
}
