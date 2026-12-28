import 'package:flutter/material.dart';

/// The pages under an [AppTabBar]: a [TabBarView] that still lands on the
/// right page when the set of tabs changes while it is moving to one.
///
/// `TabBarView` takes no new children until its own page animation ends
/// (flutter/flutter#31269), but takes a new controller at once. A set that
/// grew in that moment, as the Fitness hub's does when a sign-in brings gym
/// and food entries, sent it to a page the old children did not have, and it
/// stayed on the last one they did, under a strip that selected another.
/// Here a change in that moment starts the pager again on the controller's
/// tab; any other change goes to the pager as it is.
class AppTabBarView extends StatefulWidget {
  const AppTabBarView({
    super.key,
    required this.controller,
    required this.children,
  });

  final TabController controller;
  final List<Widget> children;

  @override
  State<AppTabBarView> createState() => _AppTabBarViewState();
}

class _AppTabBarViewState extends State<AppTabBarView> {
  Key _pager = const ValueKey('tab-pager');

  @override
  void didUpdateWidget(AppTabBarView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controller != oldWidget.controller &&
        oldWidget.controller.indexIsChanging) {
      // A storage key no page was saved under: a new pager would otherwise
      // open where the one before it was, not on the controller's tab.
      _pager = PageStorageKey<Object>(Object());
    }
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: _pager,
        child: TabBarView(
          controller: widget.controller,
          children: widget.children,
        ),
      );
}
