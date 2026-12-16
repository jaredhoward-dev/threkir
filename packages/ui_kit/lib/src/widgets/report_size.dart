import 'package:flutter/rendering.dart' show RenderProxyBox;
import 'package:flutter/widgets.dart';

/// Reports its child's size after each layout that changes it.
class ReportSize extends SingleChildRenderObjectWidget {
  const ReportSize({super.key, required this.onSize, required super.child});

  final ValueChanged<Size> onSize;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderReportSize(onSize);

  @override
  void updateRenderObject(
          BuildContext context, RenderReportSize renderObject) =>
      renderObject.onSize = onSize;
}

class RenderReportSize extends RenderProxyBox {
  RenderReportSize(this.onSize);

  ValueChanged<Size> onSize;
  Size? _last;

  @override
  void performLayout() {
    super.performLayout();
    if (size == _last) return;
    _last = size;
    final report = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(report);
    });
  }
}
