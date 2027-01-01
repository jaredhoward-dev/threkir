import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Shows the first of [children] that is no taller than the room given, less
/// [spare]; the last one is shown when none is, held to the room. Order them
/// from the fullest form to the shortest.
///
/// Every child is laid out, so one not shown can still report its size. It is
/// not painted, hit or read by a screen reader.
class FirstThatFits extends MultiChildRenderObjectWidget {
  const FirstThatFits({super.key, this.spare = 0, required super.children});

  /// Height every form but the last has to leave free.
  final double spare;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFirstThatFits(spare);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderFirstThatFits).spare = spare;

  @override
  MultiChildRenderObjectElement createElement() => _FirstThatFitsElement(this);
}

class _FirstThatFitsElement extends MultiChildRenderObjectElement {
  _FirstThatFitsElement(super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    final shown = (renderObject as _RenderFirstThatFits)._shown;
    for (final child in children) {
      if (child.renderObject == shown) visitor(child);
    }
  }
}

class _FitParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderFirstThatFits extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _FitParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _FitParentData> {
  _RenderFirstThatFits(this._spare);

  RenderBox? _shown;

  double _spare;
  set spare(double value) {
    if (value == _spare) return;
    _spare = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _FitParentData) {
      child.parentData = _FitParentData();
    }
  }

  @override
  void performLayout() {
    final free =
        constraints.copyWith(minHeight: 0, maxHeight: double.infinity);
    _shown = null;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final last = child == lastChild;
      child.layout(last ? constraints.copyWith(minHeight: 0) : free,
          parentUsesSize: true);
      if (_shown == null &&
          (last || child.size.height <= constraints.maxHeight - _spare)) {
        _shown = child;
      }
    }
    size = constraints.constrain(_shown?.size ?? Size.zero);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_shown case final shown?) context.paintChild(shown, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      _shown?.hitTest(result, position: position) ?? false;

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_shown case final shown?) visitor(shown);
  }
}
