import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppInsets, AppSpace;

/// A detail page's one primary action, pinned under its scroll view as the
/// page's `bottomBar` so it is a tap away wherever the page is scrolled and
/// never floats over the page's map. The bar paints under the system
/// navigation bar and keeps [child] above it.
class PinnedActionBar extends StatelessWidget {
  const PinnedActionBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainerHigh,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: AppInsets.gutter, vertical: AppSpace.sm),
          child: child,
        ),
      ),
    );
  }
}
