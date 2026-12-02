import 'package:flutter/widgets.dart';

/// A section of a scrolling page that builds a sliver rather than a box, so
/// a list that grows with the data inside it (a photo gallery) builds only
/// the rows near the viewport. [SectionScrollView] places it as it is.
abstract interface class SliverSection {}

/// A page of stacked sections that scrolls as one: `ListView(children: …)`
/// with the same padding and MediaQuery handling (both are
/// [BoxScrollView]s), except that a [SliverSection] joins the scroll as a
/// sliver.
///
/// A box child of a ListView is laid out whole, so a gallery of fifty
/// network photos built and decoded all fifty the moment it came near the
/// screen (decisions § 2697). Each run of box sections between two sliver
/// sections goes into one lazy [SliverList], as ListView's own children do.
class SectionScrollView extends BoxScrollView {
  const SectionScrollView({
    super.key,
    super.controller,
    super.physics,
    super.padding,
    required this.children,
  });

  final List<Widget> children;

  @override
  Widget buildChildLayout(BuildContext context) {
    final slivers = <Widget>[];
    var boxes = <Widget>[];
    void flushBoxes() {
      if (boxes.isEmpty) return;
      slivers.add(SliverList.list(children: boxes));
      boxes = <Widget>[];
    }

    for (final child in children) {
      if (child is SliverSection) {
        flushBoxes();
        slivers.add(child);
      } else {
        boxes.add(child);
      }
    }
    flushBoxes();
    return SliverMainAxisGroup(slivers: slivers);
  }
}
