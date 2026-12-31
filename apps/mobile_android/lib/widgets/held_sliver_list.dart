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
      (renderObject as _RenderHeldSliverList).hold(box, anchor.offset);
    }
  }

  /// The first row on screen that is in the new list too, when the rows
  /// before it have changed. A row cut off by the top edge that changes
  /// height itself is passed over, so that what is below it stays.
  ({Element element, double offset})? _anchor(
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
      final same = now == row.index &&
          Iterable<int>.generate(now).every(
              (i) => old.ids[i] == next.ids[i] && sameHeight(old.ids[i]));
      return same ? null : (element: row.element, offset: row.offset);
    }
    return null;
  }
}

class _RenderHeldSliverList extends RenderSliverList {
  _RenderHeldSliverList({required super.childManager});

  RenderBox? _held;
  double _heldOffset = 0;

  void hold(RenderBox box, double offset) {
    _held = box;
    _heldOffset = offset;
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

  /// Lays out every row above [held], which gives its real offset, and
  /// answers how far the list has to scroll for it to stay where it was.
  double _measureAbove(RenderBox held) {
    childManager.didStartLayout();
    childManager.setDidUnderflow(false);
    var before = 0;
    for (var c = firstChild; c != null && c != held; c = childAfter(c)) {
      before++;
    }
    if (before > 0) collectGarbage(before, 0);
    final rowConstraints = constraints.asBoxConstraints();
    while (indexOf(firstChild!) > 0) {
      if (insertAndLayoutLeadingChild(rowConstraints, parentUsesSize: true) ==
          null) {
        break;
      }
    }
    var offset = 0.0;
    for (var c = firstChild!; c != held; c = childAfter(c)!) {
      (c.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset = offset;
      offset += paintExtentOf(c);
    }
    (held.parentData! as SliverMultiBoxAdaptorParentData).layoutOffset = offset;
    return math.max(offset - _heldOffset, -constraints.scrollOffset);
  }
}
