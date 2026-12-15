import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show AppInsets, AppSpace, ChoiceChipOption, ViewSwitch;

/// One entry in a [SurfacePeerStrip]. A null [onTap] marks the peer the user is
/// already on — it stays focusable and announces as selected rather than being
/// disabled, so a screen-reader user can still hear where they are.
class SurfacePeer {
  const SurfacePeer({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  bool get isCurrent => onTap == null;
}

/// The labelled in-body strip of sibling surfaces a screen sits beside — the
/// mobile mirror of the `/gym` header links.
///
/// Drawn as a [ViewSwitch], the one control that moves between views: a chip
/// filters and never navigates, and this strip was a row of chips that opened
/// pages. Where the peers are wider than the phone the switch scrolls with an
/// edge fade, which says there is more; it used to wrap because a scroller
/// with no fade hid the last peer (decisions § 1954, § 3001).
class SurfacePeerStrip extends StatelessWidget {
  const SurfacePeerStrip({
    super.key,
    required this.label,
    required this.peers,
  });

  /// Accessibility label for the strip as a whole.
  final String label;

  final List<SurfacePeer> peers;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: AppInsets.gutter, vertical: AppSpace.sm),
      child: peers.length < 2
          ? const SizedBox.shrink()
          : ViewSwitch<int>(
              label: label,
              options: [
                for (final (i, peer) in peers.indexed)
                  ChoiceChipOption(value: i, label: peer.label),
              ],
              selected: peers.indexWhere((p) => p.isCurrent),
              onChanged: (i) => peers[i].onTap?.call(),
            ),
    );
  }
}
