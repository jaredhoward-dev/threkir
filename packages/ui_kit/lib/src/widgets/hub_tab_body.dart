import 'dart:math' as math;

import 'package:flutter/foundation.dart' show clampDouble;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;

import '../motion.dart';
import 'app_menu.dart';
import 'filter_bar.dart';
import 'pushed_page.dart';
import 'report_size.dart';
import 'toolbar_actions.dart';

/// A page's one primary action, as a value its page template places: the
/// hub's extended FAB on a hub tab, the extended FAB on a pushed page. A
/// template takes at most one, which is what makes "one primary action per
/// page" a rule the type enforces rather than one each screen follows.
@immutable
class PrimaryAction {
  const PrimaryAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.fabKey,
  });

  final String label;
  final IconData icon;

  /// Null draws the action disabled.
  final VoidCallback? onPressed;
  final String? tooltip;

  /// The rendered button's key, for a test or a tour to find it by.
  final Key? fabKey;

  /// Whether [other] draws the same button; a new [onPressed] closure alone
  /// does not change what is on screen.
  bool looksLike(PrimaryAction? other) =>
      other != null &&
      other.label == label &&
      other.icon == icon &&
      other.tooltip == tooltip &&
      other.fabKey == fabKey &&
      (other.onPressed == null) == (onPressed == null);

  /// This action as an extended FAB. [onPressed] defaults to the action's own.
  /// With [extended] false only the icon shows, and the label becomes the
  /// tooltip, so the button keeps its name.
  Widget toFab({
    Object? heroTag,
    VoidCallback? onPressed,
    bool extended = true,
  }) =>
      FloatingActionButton.extended(
        key: fabKey,
        heroTag: heroTag,
        isExtended: extended,
        onPressed: this.onPressed == null ? null : (onPressed ?? this.onPressed),
        tooltip: tooltip ?? (extended ? null : label),
        icon: Icon(icon),
        label: Text(label),
      );
}

/// One entry in a tab's overflow menu: an action people take now and then,
/// which would otherwise hold the FAB or a slot in the control row. Even a
/// single one goes behind the ⋮, so every tab offers its occasional
/// actions in the same place (decisions § 2959).
@immutable
class HubMenuItem {
  const HubMenuItem({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.description,
    this.itemKey,
  });

  final String label;
  final IconData icon;
  final VoidCallback onSelected;

  /// What the entry does, in one line under its label in the menu.
  final String? description;

  /// The rendered entry's key, for a test to find it by.
  final Key? itemKey;

  bool looksLike(HubMenuItem other) =>
      other.label == label &&
      other.icon == icon &&
      other.description == description &&
      other.itemKey == itemKey;

  AppBarAction toAction() => AppBarAction(
        key: itemKey,
        icon: Icon(icon),
        label: label,
        description: description,
        onPressed: onSelected,
      );
}

/// One icon button a tab keeps in the hub's title row, before the ⋮: a state
/// the page must show without opening a menu (a run that has not uploaded),
/// or the page's help. Occasional actions are [HubMenuItem]s instead. Every
/// state of one is drawn in the same 48 dp seat, so the row never moves as
/// the state changes (decisions § 3337).
@immutable
class HubTitleAction {
  const HubTitleAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.badgeCount,
    this.badgeUrgent = false,
    this.busy = false,
    this.actionKey,
  });

  final IconData icon;

  /// The button's name: its tooltip and what a screen reader says.
  final String tooltip;

  /// Null draws the button disabled.
  final VoidCallback? onPressed;

  /// A count on the icon's corner, when set and above zero.
  final int? badgeCount;

  /// Draws the badge in the error colour: it needs a decision, not patience.
  final bool badgeUrgent;

  /// Draws a spinner in the seat instead of the button.
  final bool busy;

  /// The rendered button's key, for a test to find it by.
  final Key? actionKey;

  bool looksLike(HubTitleAction other) =>
      other.icon == icon &&
      other.tooltip == tooltip &&
      other.badgeCount == badgeCount &&
      other.badgeUrgent == badgeUrgent &&
      other.busy == busy &&
      other.actionKey == actionKey &&
      (other.onPressed == null) == (onPressed == null);

  /// This action in its seat. [onPressed] defaults to the action's own.
  Widget toButton(BuildContext context, {VoidCallback? onPressed}) {
    if (busy) {
      return Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: Semantics(
          container: true,
          excludeSemantics: true,
          label: tooltip,
          child: SizedBox.square(
            key: actionKey,
            dimension: kMinInteractiveDimension,
            child: const Center(
              child: SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
          ),
        ),
      );
    }
    final count = badgeCount ?? 0;
    return IconButton(
      key: actionKey,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: kMinInteractiveDimension,
        height: kMinInteractiveDimension,
      ),
      icon: count > 0 ? _badged(context, count) : Icon(icon),
      tooltip: tooltip,
      onPressed: this.onPressed == null ? null : (onPressed ?? this.onPressed),
    );
  }

  /// The icon with its count. Material hangs a badge off the icon's corner
  /// and lets it grow toward the end, which in the row's last seat is past
  /// the edge of the screen from two digits up. This one is pinned to the
  /// end of the button and grows toward the start, stops at "99+", and takes
  /// at most 1.3x of the text size: the exact count is in the button's name.
  /// What the text size adds to the badge's height moves the icon down, so
  /// the badge covers no more of it than at 1.0x.
  Widget _badged(BuildContext context, int count) {
    final style = Theme.of(context).textTheme.labelSmall;
    final scaler =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3);
    final line =
        scaler.scale(style?.fontSize ?? 11) * (style?.height ?? 16 / 11);
    final grown = math.max(0.0, line - 16);
    return SizedBox.square(
      dimension: kMinInteractiveDimension,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            top: 2 * grown,
            child: Center(child: Icon(icon)),
          ),
          PositionedDirectional(
            top: 0,
            end: 2,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              child: Badge.count(
                count: count,
                maxCount: 99,
                backgroundColor: badgeUrgent
                    ? Theme.of(context).colorScheme.error
                    : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _titleActionsLookAlike(
  List<HubTitleAction>? a,
  List<HubTitleAction>? b,
) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!a[i].looksLike(b[i])) return false;
  }
  return true;
}

bool _menusLookAlike(List<HubMenuItem>? a, List<HubMenuItem>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!a[i].looksLike(b[i])) return false;
  }
  return true;
}


/// A ⋮ button opening the entries [read] returns. It reads them again when
/// the menu opens and when an entry is picked, so a hub calls the newest
/// closures a body has published, not the ones it had when it last built.
Widget _menuButton(
  BuildContext context,
  List<HubMenuItem> Function() read, {
  String? tooltip,
}) =>
    AppMenuButton(
      key: const Key('hub-menu'),
      tooltip: tooltip,
      read: () => [for (final m in read()) m.toAction()],
    );

/// The primary actions a hub's tab bodies have published, by tab. The hub
/// listens and renders the active tab's as its one FAB.
class HubPrimaryActions extends ChangeNotifier {
  final Map<Object, PrimaryAction> _actions = {};

  /// A body withdraws after the frame it was disposed in, which can be after
  /// the hub that owns this store has gone too.
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  PrimaryAction? of(Object tab) => _actions[tab];

  final Map<Object, List<HubMenuItem>> _menus = {};

  /// The overflow menu [tab]'s body has published, empty when it has none.
  List<HubMenuItem> menuOf(Object tab) => _menus[tab] ?? const [];

  /// Stores [menu] for [tab], notifying only when the entries would look
  /// different, as [publish] does for the primary action.
  void publishMenu(Object tab, List<HubMenuItem> menu) {
    if (_disposed) return;
    final before = _menus[tab];
    if (menu.isEmpty) {
      if (_menus.remove(tab) != null) notifyListeners();
      return;
    }
    _menus[tab] = menu;
    if (!_menusLookAlike(menu, before)) notifyListeners();
  }

  final Map<Object, List<HubTitleAction>> _titleActions = {};

  /// The title-row buttons [tab]'s body has published, empty when it has
  /// none.
  List<HubTitleAction> titleActionsOf(Object tab) =>
      _titleActions[tab] ?? const [];

  /// Stores [actions] for [tab], notifying only when the buttons would look
  /// different, as [publishMenu] does.
  void publishTitleActions(Object tab, List<HubTitleAction> actions) {
    if (_disposed) return;
    final before = _titleActions[tab];
    if (actions.isEmpty) {
      if (_titleActions.remove(tab) != null) notifyListeners();
      return;
    }
    _titleActions[tab] = actions;
    if (!_titleActionsLookAlike(actions, before)) notifyListeners();
  }

  /// Tabs whose list is scrolling down, whose FAB shows its icon only.
  final Set<Object> _collapsed = {};

  /// Whether [tab]'s FAB is collapsed to its icon.
  bool isCollapsed(Object tab) => _collapsed.contains(tab);

  /// Collapses [tab]'s FAB while its list scrolls down and extends it again
  /// when the list scrolls up or comes to rest at either end. An extended FAB
  /// at 2x text spans most of a narrow phone, so over a list on the move it
  /// covered the trailing control of every card it passed (issue #1374,
  /// Routes → Mine: Build over the stars).
  void setCollapsed(Object tab, bool collapsed) {
    if (_disposed) return;
    final changed = collapsed ? _collapsed.add(tab) : _collapsed.remove(tab);
    if (changed) notifyListeners();
  }

  /// Bodies asking for the hub's compact bar, by tab.
  final Map<Object, Set<Object>> _compactTitle = {};

  /// Whether the body showing on [tab] asks the hub to collapse its title
  /// ([HubTabBody.collapsesHubTitle]).
  bool wantsCompactTitle(Object tab) => _compactTitle[tab]?.isNotEmpty ?? false;

  /// Records whether [owner], a body on [tab], asks for the compact bar.
  void setCompactTitle(Object tab, Object owner, bool wants) {
    if (_disposed) return;
    final before = wantsCompactTitle(tab);
    if (wants) {
      (_compactTitle[tab] ??= {}).add(owner);
    } else {
      final forTab = _compactTitle[tab];
      forTab?.remove(owner);
      if (forTab != null && forTab.isEmpty) _compactTitle.remove(tab);
    }
    if (wantsCompactTitle(tab) != before) notifyListeners();
  }

  /// Back handlers by tab, each keyed by the body that registered it, so a
  /// tab with several bodies (Routes' views) never has one clear another's.
  final Map<Object, Map<Object, VoidCallback>> _back = {};

  /// Registers (or with null, withdraws) [owner]'s Back handler for [tab]. A
  /// body registers one while it has something Back should undo first, such
  /// as a selection.
  void registerBack(Object tab, Object owner, VoidCallback? onBack) {
    if (onBack == null) {
      final forTab = _back[tab];
      forTab?.remove(owner);
      if (forTab != null && forTab.isEmpty) _back.remove(tab);
      return;
    }
    (_back[tab] ??= {})[owner] = onBack;
  }

  /// Gives Back to [tab]'s body, if it has something to undo. True when it
  /// was used, so the hub's host must not also navigate (issue #1374 NS-2,
  /// NS-3: Back in select mode cleared the selection AND left the tab).
  bool consumeBack(Object tab) {
    final handlers = _back[tab];
    if (handlers == null || handlers.isEmpty) return false;
    handlers.values.last();
    return true;
  }

  /// Stores [action] for [tab]. Notifies only when the button would look
  /// different, so a body that rebuilds with a fresh closure every frame does
  /// not rebuild the hub every frame; the stored action is still the latest,
  /// and [HubFab] calls it through [of].
  void publish(Object tab, PrimaryAction? action) {
    if (_disposed) return;
    final before = _actions[tab];
    if (action == null) {
      if (_actions.remove(tab) != null) notifyListeners();
      return;
    }
    _actions[tab] = action;
    if (!action.looksLike(before)) notifyListeners();
  }
}

/// Marks a hub's tab page so the [HubTabBody] inside it knows it is hosted:
/// it then draws no app bar of its own and hands its primary action to
/// [actions] under [tab].
class HubTabScope extends InheritedWidget {
  const HubTabScope({
    super.key,
    required this.tab,
    required this.actions,
    required super.child,
  });

  final Object tab;
  final HubPrimaryActions actions;

  static HubTabScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<HubTabScope>();

  @override
  bool updateShouldNotify(HubTabScope oldWidget) =>
      oldWidget.tab != tab || oldWidget.actions != actions;
}

/// The hub's FAB: the primary action [actions] holds for [tab], or nothing.
/// The hub's own `Scaffold` places it, so it sits where every page's FAB
/// sits.
class HubFab extends StatelessWidget {
  const HubFab({super.key, required this.actions, required this.tab});

  final HubPrimaryActions actions;
  final Object tab;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: actions,
        builder: (context, _) {
          final action = actions.of(tab);
          if (action == null) return const SizedBox.shrink();
          return action.toFab(
            heroTag: ValueKey(('hub-fab', tab)),
            onPressed: () => actions.of(tab)?.onPressed?.call(),
            extended: !actions.isCollapsed(tab),
          );
        },
      );
}

/// The hub's ⋮: the overflow menu [actions] holds for [tab], or nothing. The
/// hub puts it at the end of its title row, where a pushed page's app bar
/// keeps its own.
class HubMenu extends StatelessWidget {
  const HubMenu({
    super.key,
    required this.actions,
    required this.tab,
    this.tooltip,
  });

  final HubPrimaryActions actions;
  final Object tab;

  /// The button's name, so it can match the ⋮ another root page keeps in the
  /// same place. Defaults to Material's "Show menu".
  final String? tooltip;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: actions,
        builder: (context, _) {
          if (actions.menuOf(tab).isEmpty) return const SizedBox.shrink();
          return _menuButton(
            context,
            () => actions.menuOf(tab),
            tooltip: tooltip,
          );
        },
      );
}

/// The hub's title-row buttons: the ones [actions] holds for [tab], or
/// nothing. The hub puts them at the end of its title row, before its
/// [HubMenu], so a tab's page-level actions are in one place on every tab.
class HubTitleActions extends StatelessWidget {
  const HubTitleActions({super.key, required this.actions, required this.tab});

  final HubPrimaryActions actions;
  final Object tab;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: actions,
        builder: (context, _) {
          final shown = actions.titleActionsOf(tab);
          if (shown.isEmpty) return const SizedBox.shrink();
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, action) in shown.indexed)
                action.toButton(
                  context,
                  // The newest closure the body has published, not the one
                  // the hub last built with.
                  onPressed: () {
                    final now = actions.titleActionsOf(tab);
                    if (i < now.length) now[i].onPressed?.call();
                  },
                ),
            ],
          );
        },
      );
}

/// The bar that replaces a list's controls while rows are selected: close,
/// the count, and the actions on the selection.
@immutable
class HubSelection {
  const HubSelection({
    required this.title,
    required this.onClose,
    required this.closeTooltip,
    this.actions = const [],
  });

  final String title;

  /// Null disables close (a delete in flight).
  final VoidCallback? onClose;
  final String closeTooltip;
  final List<Widget> actions;
}

/// The body of a hub tab: its control row, an optional banner, and its
/// content, with no app bar and no title, because the hub's tab strip already
/// names it (issue #1374; the Social hub's contract since decisions § 54).
///
/// Inside a hub ([HubTabScope]) it hands [primary] to the hub, which shows it
/// as its one FAB, hands [menu] to the hub's ⋮ ([HubMenu]) and [titleActions]
/// to the hub's title row ([HubTitleActions]), puts [actions] at the end of
/// the control row, and wraps [body] in a pull-to-refresh when
/// [onRefresh] is given. Its control row slides up under the hub's strip
/// while the content scrolls down and comes back as soon as it scrolls up,
/// or comes to rest at its top, so a list on the move gets the height the
/// controls held; a map's sheet raised above where it opened (to read its
/// list) does the same, and lowered back to it brings the row back
/// (decisions § 2610). It stays while a control inside it has focus (a
/// search being typed), while rows are selected, and whenever the content
/// is too short to need the room. Mounted on its own (pushed where no hub is
/// listening, or in a test) it builds the page a pushed screen is: [title]
/// said in a heading above the controls, a small app bar that repeats it once
/// the heading has scrolled away and holds [titleActions] and then [menu] as
/// its ⋮, and [primary] as its FAB.
class HubTabBody extends StatefulWidget {
  const HubTabBody({
    super.key,
    required this.title,
    required this.body,
    this.filters,
    this.actions = const [],
    this.primary,
    this.menu = const [],
    this.titleActions = const [],
    this.banner,
    this.selection,
    this.onRefresh,
    this.collapsesHubTitle = false,
  });

  /// Shown only when mounted outside a hub.
  final String title;

  /// The content. Should scroll, so a pull can refresh it.
  final Widget body;

  /// The control row, usually a [FilterBar]. Pinned above [body].
  final Widget? filters;

  /// Controls on the content beside [filters] (a date range, a view
  /// switch). At most two or three icons. A page-level action is a
  /// [titleActions] entry or a [menu] row instead: with no [filters] these
  /// stand alone in a row of their own under the strip.
  final List<Widget> actions;

  final PrimaryAction? primary;

  /// Actions taken now and then: the hub's ⋮ at the end of its title row
  /// while this tab shows, or the app bar's ⋮ when mounted on its own.
  final List<HubMenuItem> menu;

  /// Icon buttons at the end of the hub's title row while this tab shows,
  /// before the ⋮, or in the app bar when mounted on its own.
  final List<HubTitleAction> titleActions;

  /// One line between the controls and the content: an offline notice, a
  /// stale-data warning, a summary.
  final Widget? banner;

  /// While set, replaces the control row (or, on its own, the app bar).
  final HubSelection? selection;

  final Future<void> Function()? onRefresh;

  /// For content that does not scroll the page (a map): while this body
  /// shows, the hub collapses its large title into the compact bar, which a
  /// map could never scroll away. At a large text size the title kept a
  /// sixth of a small phone from the map (decisions § 2610). Mounted on its
  /// own, the body has no heading either: the app bar says [title] from the
  /// start (decisions § 2997).
  final bool collapsesHubTitle;

  @override
  State<HubTabBody> createState() => _HubTabBodyState();

  /// The hosting body's control row, for a control that must keep it on
  /// screen (a search field with a live query), or null outside a hub tab.
  static HubControlsHold? controlsOf(BuildContext context) => context
      .getInheritedWidgetOfExactType<_HubControlsScope>()
      ?.state
      ._holdHandle;
}

/// Keeps a hub tab's control row on screen while a control asks
/// ([HubTabBody.controlsOf]). Changes apply after the frame, so a control
/// may ask from `initState` and let go from `dispose`.
class HubControlsHold {
  HubControlsHold._(this._state);

  final _HubTabBodyState _state;

  /// Holds the row for [owner] while [hold] is true.
  void hold(Object owner, bool hold) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_state.mounted) _state._hold(owner, hold);
    });
  }

  /// Gives Back to [owner] while [onBack] is set (a search opened from its
  /// icon closes before Back leaves the tab); null withdraws it.
  void registerBack(Object owner, VoidCallback? onBack) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_state.mounted) _state._setControlBack(owner, onBack);
    });
  }
}

class _HubControlsScope extends InheritedWidget {
  const _HubControlsScope({required this.state, required super.child});

  final _HubTabBodyState state;

  @override
  bool updateShouldNotify(_HubControlsScope oldWidget) => false;
}

class _HubTabBodyState extends State<HubTabBody>
    with SingleTickerProviderStateMixin {
  HubTabScope? _scope;

  /// What this body last handed the hub, so a withdrawal never removes an
  /// action a newer body for the same tab has published since.
  PrimaryAction? _published;

  /// The menu this body last handed the hub, for the same reason.
  List<HubMenuItem>? _publishedMenu;

  /// The title-row buttons this body last handed the hub, likewise.
  List<HubTitleAction>? _publishedTitleActions;

  /// Hosted, how much of the control row has slid away under the hub's
  /// strip: 0 shown, 1 gone. It follows the content's scroll, a pixel of
  /// scroll for a pixel of row, and settles at either end.
  double _hidden = 0;

  /// Settles [_hidden] at an end once a scroll stops part way.
  late final AnimationController _settle;

  @override
  void initState() {
    super.initState();
    _settle = AnimationController(vsync: this)
      ..addListener(() => _setHidden(_settle.value));
  }

  /// Controls in the row asking it to stay (a search with a live query).
  final Set<Object> _holds = {};

  /// Whether the scroll under way began with a finger (and runs on through
  /// its fling). A scroll the app makes (a jump to the end, a scroll to a
  /// result) leaves the row where it is.
  bool _userScroll = false;

  late final _holdHandle = HubControlsHold._(this);

  /// Whether a control in the row has focus, which keeps the row showing.
  bool _controlsFocused = false;

  /// Whether a raised map sheet, rather than a scroll, hid the row.
  bool _sheetRaised = false;

  final _controlsKey = GlobalKey();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = HubTabScope.maybeOf(context);
    if (!identical(scope, _scope) &&
        _scope != null &&
        (scope?.tab != _scope!.tab || scope?.actions != _scope!.actions)) {
      _withdraw(_scope!);
      _scope!.actions.registerBack(_scope!.tab, this, null);
      final old = _scope!;
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => old.actions.setCompactTitle(old.tab, this, false));
    }
    _scope = scope;
    if (scope != null) _registerBack(scope);
    _publish();
    _publishCompactTitle();
  }

  @override
  void didUpdateWidget(HubTabBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The selection bar stands in the row's place; once it closes the row
    // comes back where it was left, on screen.
    if (widget.selection != null) {
      _settle.stop();
      _hidden = 0;
    }
    if (_scope case final scope?) _registerBack(scope);
    _publish();
    _publishCompactTitle();
  }

  @override
  void dispose() {
    _settle.dispose();
    if (_scope case final scope?) {
      _withdraw(scope);
      scope.actions.registerBack(scope.tab, this, null);
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => scope.actions.setCompactTitle(scope.tab, this, false));
    }
    super.dispose();
  }

  /// Asks for the hub's compact bar while this body is the one showing: a
  /// tab's views share it under an `IndexedStack`, whose hidden children
  /// [Visibility.of] reports. After the frame, as the other publishes are, so
  /// the hub is never marked dirty while it builds.
  void _publishCompactTitle() {
    final scope = _scope;
    if (scope == null) return;
    final wants = widget.collapsesHubTitle && Visibility.of(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_scope, scope)) return;
      scope.actions.setCompactTitle(scope.tab, this, wants);
    });
  }

  /// While rows are selected, Back closes the selection (or, while a delete
  /// on it is in flight and close is off, does nothing) instead of leaving
  /// the tab. The hub's host asks through [HubPrimaryActions.consumeBack], so
  /// a body never needs a `PopScope` of its own, and a hidden tab's selection
  /// never answers a Back pressed somewhere else.
  ///
  /// Otherwise a control in the row with something open (a search opened
  /// from its icon) takes Back first, while this body is the view showing.
  void _registerBack(HubTabScope scope) {
    final VoidCallback? handler;
    if (widget.selection != null) {
      handler = () => widget.selection?.onClose?.call();
    } else if (_controlBacks.isNotEmpty && Visibility.of(context)) {
      handler = () => _controlBacks.values.last();
    } else {
      handler = null;
    }
    scope.actions.registerBack(scope.tab, this, handler);
  }

  /// Back handlers the row's controls have registered, by control.
  final Map<Object, VoidCallback> _controlBacks = {};

  void _setControlBack(Object owner, VoidCallback? onBack) {
    if (onBack == null) {
      _controlBacks.remove(owner);
    } else {
      _controlBacks[owner] = onBack;
    }
    if (_scope case final scope?) _registerBack(scope);
  }

  void _withdraw(HubTabScope scope) {
    final titleActions = _publishedTitleActions;
    if (titleActions != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(scope.actions.titleActionsOf(scope.tab), titleActions)) {
          scope.actions.publishTitleActions(scope.tab, const []);
        }
      });
    }
    final menu = _publishedMenu;
    if (menu != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (identical(scope.actions.menuOf(scope.tab), menu)) {
          scope.actions.publishMenu(scope.tab, const []);
        }
      });
    }
    final mine = _published;
    if (mine == null) return;
    // After the frame: a hub listening to the store must not be marked
    // dirty while it is itself being built or torn down.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (identical(scope.actions.of(scope.tab), mine)) {
        scope.actions.publish(scope.tab, null);
      }
    });
  }

  void _publish() {
    final scope = _scope;
    if (scope == null) return;
    _publishMenu(scope);
    _publishTitleActions(scope);
    final action = widget.selection == null ? widget.primary : null;
    final current = scope.actions.of(scope.tab);
    if (action != null && action.looksLike(current)) {
      // Same button: keep the newest closure without a rebuild.
      scope.actions.publish(scope.tab, _published = action);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_scope, scope)) return;
      final next = widget.selection == null ? widget.primary : null;
      if (next == null && !identical(scope.actions.of(scope.tab), _published)) {
        return;
      }
      scope.actions.publish(scope.tab, _published = next);
    });
  }

  /// What goes behind the hub's ⋮: nothing while rows are selected, as the
  /// primary action hides.
  List<HubMenuItem> get _hubMenu =>
      widget.selection == null ? widget.menu : const <HubMenuItem>[];

  /// The menu hides while rows are selected, as the primary action does.
  void _publishMenu(HubTabScope scope) {
    final menu = _hubMenu;
    if (_menusLookAlike(menu, scope.actions.menuOf(scope.tab))) {
      // Same entries: keep the newest closures without a rebuild.
      if (menu.isNotEmpty) {
        scope.actions.publishMenu(scope.tab, _publishedMenu = menu);
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_scope, scope)) return;
      final next = _hubMenu;
      if (next.isEmpty &&
          !identical(scope.actions.menuOf(scope.tab), _publishedMenu)) {
        return;
      }
      scope.actions.publishMenu(scope.tab, next);
      _publishedMenu = next.isEmpty ? null : next;
    });
  }

  /// What goes in the hub's title row: nothing while rows are selected, as
  /// the menu hides.
  List<HubTitleAction> get _hubTitleActions =>
      widget.selection == null ? widget.titleActions : const <HubTitleAction>[];

  void _publishTitleActions(HubTabScope scope) {
    final actions = _hubTitleActions;
    if (_titleActionsLookAlike(
        actions, scope.actions.titleActionsOf(scope.tab))) {
      // Same buttons: keep the newest closures without a rebuild.
      if (actions.isNotEmpty) {
        scope.actions
            .publishTitleActions(scope.tab, _publishedTitleActions = actions);
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !identical(_scope, scope)) return;
      final next = _hubTitleActions;
      if (next.isEmpty &&
          !identical(
              scope.actions.titleActionsOf(scope.tab), _publishedTitleActions)) {
        return;
      }
      scope.actions.publishTitleActions(scope.tab, next);
      _publishedTitleActions = next.isEmpty ? null : next;
    });
  }

  Widget _selectionRow(HubSelection s) => Material(
        color: Theme.of(context).colorScheme.secondaryContainer,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 4, 4),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.close),
                tooltip: s.closeTooltip,
                onPressed: s.onClose,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              ...s.actions,
            ],
          ),
        ),
      );

  Widget? _controlRow() {
    final filters = widget.filters;
    final actions = widget.actions;
    if (filters is FilterBar) return filters.withTrailing(actions);
    if (filters != null && actions.isEmpty) return filters;
    if (filters != null) {
      return Row(children: [Expanded(child: filters), ...actions]);
    }
    if (actions.isEmpty) return null;
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: actions,
      ),
    );
  }


  /// Always the same tree, refreshable or not, so a tab that turns its
  /// refresh on and off (a view switch) keeps the state under it.
  Widget _content() {
    final onRefresh = widget.onRefresh;
    return NotificationListener<DraggableScrollableNotification>(
      onNotification: _onSheet,
      child: NotificationListener<ScrollMetricsNotification>(
        onNotification: _onMetrics,
        child: NotificationListener<ScrollNotification>(
          onNotification: _onScroll,
          child: NotificationListener<UserScrollNotification>(
            onNotification: _onUserScroll,
            child: RefreshIndicator(
              onRefresh: onRefresh ?? () async {},
              notificationPredicate: onRefresh == null
                  ? (_) => false
                  : defaultScrollNotificationPredicate,
              child: widget.body,
            ),
          ),
        ),
      ),
    );
  }

  /// Hosted, tells the hub which way the list is moving, so its FAB shows
  /// its icon only while the list scrolls down
  /// ([HubPrimaryActions.setCollapsed]).
  bool _onUserScroll(UserScrollNotification n) {
    final scope = _scope;
    if (scope == null || n.metrics.axis != Axis.vertical) return false;
    switch (n.direction) {
      case ScrollDirection.reverse:
        scope.actions.setCollapsed(scope.tab, true);
      case ScrollDirection.forward:
        scope.actions.setCollapsed(scope.tab, false);
      case ScrollDirection.idle:
        if (n.metrics.atEdge) scope.actions.setCollapsed(scope.tab, false);
    }
    return false;
  }

  double get _rowHeight => _controlsKey.currentContext?.size?.height ?? 0;

  /// Whether the row may go: never while a control in it has focus or holds
  /// it (a live query), while rows are selected, or over content that would
  /// not scroll without it, since a list that fits once the row has gone
  /// could never be scrolled back to fetch it.
  bool _mayHide(ScrollMetrics metrics) {
    if (_controlsFocused || _holds.isNotEmpty || widget.selection != null) {
      return false;
    }
    final height = _rowHeight;
    return height > 0 &&
        metrics.maxScrollExtent - metrics.minScrollExtent > height;
  }

  /// The row moves with the content: each pixel the content scrolls down
  /// slides a pixel of row away, and each pixel up brings one back. While a
  /// finger drags, the scroll the row took is handed back to the list, so
  /// the row under the finger moves exactly as far as the finger did; the
  /// list neither jumps nor runs ahead as the row's height changes. When the
  /// scroll stops part way, the row settles at the nearer end, or shows if
  /// the content has come to rest at its top.
  bool _onScroll(ScrollNotification n) {
    if (_scope == null || n.depth != 0 || n.metrics.axis != Axis.vertical) {
      return false;
    }
    switch (n) {
      case ScrollStartNotification(:final dragDetails):
        _userScroll = dragDetails != null;
      case ScrollUpdateNotification(:final scrollDelta?) when _userScroll:
        _follow(n, scrollDelta, handBack: n.dragDetails != null);
      case OverscrollNotification(:final overscroll) when _userScroll:
        _follow(n, overscroll, handBack: false);
      case ScrollEndNotification():
        _userScroll = false;
        final atTop = n.metrics.pixels <= n.metrics.minScrollExtent;
        if (_hidden > 0 && _hidden < 1 || atTop && _hidden > 0) {
          _settleTo(!atTop && _hidden >= 0.5 && _mayHide(n.metrics) ? 1 : 0);
        }
      default:
    }
    return false;
  }

  void _follow(ScrollNotification n, double delta, {required bool handBack}) {
    if (delta == 0) return;
    if (delta > 0 && (_hidden >= 1 || !_mayHide(n.metrics))) return;
    if (delta < 0 && _hidden <= 0) return;
    final height = _rowHeight;
    if (height <= 0) return;
    _settle.stop();
    final before = _hidden * height;
    final after = clampDouble(before + delta, 0, height);
    final taken = after - before;
    if (taken == 0) return;
    _setHidden(after / height);
    // Over a map the row lies on the page rather than resizing it, so
    // there is nothing to hand back.
    if (handBack && !widget.collapsesHubTitle && !n.metrics.outOfRange) {
      final position = n.context == null
          ? null
          : Scrollable.maybeOf(n.context!)?.position;
      position?.correctPixels(position.pixels - taken);
    }
  }

  /// A map's sheet raised above its opening size is being read, so the row
  /// makes room for it; back at or under that size the map is the subject
  /// again and the row, with its search, returns.
  bool _onSheet(DraggableScrollableNotification n) {
    if (_scope == null) return false;
    final raised = n.extent > n.initialExtent + 0.01;
    if (raised == _sheetRaised) return false;
    _sheetRaised = raised;
    final allowed =
        !_controlsFocused && _holds.isEmpty && widget.selection == null;
    _settleTo(raised && allowed ? 1 : 0);
    return false;
  }

  /// A row hidden over content that has since stopped scrolling (a reload
  /// that came back shorter) comes back, since no scroll could return it.
  bool _onMetrics(ScrollMetricsNotification n) {
    final metrics = n.metrics;
    if (_hidden > 0 &&
        !_sheetRaised &&
        metrics.axis == Axis.vertical &&
        metrics.maxScrollExtent <= metrics.minScrollExtent) {
      _settleTo(0);
    }
    return false;
  }

  void _setHidden(double hidden) {
    if (hidden == _hidden || !mounted) return;
    setState(() => _hidden = hidden);
  }

  /// Moves the row to an end with a short ease, or at once with reduced
  /// motion.
  void _settleTo(double target) {
    if (!mounted) return;
    final duration = motionDuration(context, AppMotion.brief);
    if (duration == Duration.zero || _hidden == target) {
      _settle.stop();
      _setHidden(target);
      return;
    }
    _settle
      ..value = _hidden
      ..animateTo(target, duration: duration, curve: AppMotion.curveStandard);
  }

  /// A control asks the row to stay ([HubTabBody.holdControls]).
  void _hold(Object owner, bool hold) {
    final changed = hold ? _holds.add(owner) : _holds.remove(owner);
    if (changed && hold) _settleTo(0);
  }

  /// The overlay's height with the row fully shown, as last laid out.
  double _overlayHeight = 0;

  void _onOverlaySize(Size size) {
    final full = size.height + _hidden * _rowHeight;
    if ((full - _overlayHeight).abs() < 0.5 || !mounted) return;
    setState(() => _overlayHeight = full);
  }

  /// A map's page keeps one height while its row moves: the row and the
  /// banner lie over the top of the map, and the map's page is told how much
  /// they cover through the top of `MediaQuery.padding`, which
  /// [MapFirstPage] keeps its sheet and overlays below. Hiding the row then
  /// uncovers map rather than resizing the page the sheet is a fraction of,
  /// so the sheet's edge stays under the thumb (decisions § 2610).
  Widget _overlaid(Widget? controls) {
    final media = MediaQuery.of(context);
    return ClipRect(
      child: Stack(
        children: [
          Positioned.fill(
            child: MediaQuery(
              data: media.copyWith(
                  padding: media.padding.copyWith(top: _overlayHeight)),
              child: _content(),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: ReportSize(
              onSize: _onOverlaySize,
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [?controls, ?widget.banner],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The control row, sliding up under whatever is above it by [_hidden].
  /// Fully hidden, it is out of the pointer, focus and semantics trees, so a
  /// screen reader never lands on a control that is not on screen.
  Widget _hidingControls(Widget controls) {
    final gone = _hidden >= 1;
    return ClipRect(
      child: Align(
        key: const Key('hub-tab-controls'),
        alignment: AlignmentDirectional.bottomCenter,
        heightFactor: 1 - _hidden,
        child: ExcludeSemantics(
          excluding: gone,
          child: ExcludeFocus(
            excluding: gone,
            child: IgnorePointer(
              ignoring: gone,
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onFocusChange: (focused) {
                  _controlsFocused = focused;
                  if (focused) _settleTo(0);
                },
                child: KeyedSubtree(key: _controlsKey, child: controls),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final selection = widget.selection;
    if (_scope != null) {
      final controls = selection != null
          ? _selectionRow(selection)
          : switch (_controlRow()) {
              final row? => _hidingControls(row),
              null => null,
            };
      if (widget.collapsesHubTitle) {
        return _HubControlsScope(state: this, child: _overlaid(controls));
      }
      return _HubControlsScope(
        state: this,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?controls,
            ?widget.banner,
            Expanded(child: _content()),
          ],
        ),
      );
    }
    // On its own: the same controls and content under a heading and a small
    // app bar, so a tab reads the same pushed as hosted. While selecting, the app bar becomes
    // the selection bar, as a pushed list's does, and Back closes it first.
    return PopScope(
      canPop: selection == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) widget.selection?.onClose?.call();
      },
      // Pushed, the page says its title above its controls, where it wraps
      // (TO-12). The heading, the controls and the banner scroll away with
      // the list, so at large text they never leave it without room (or run
      // past the bottom of a small phone); the bar repeats the title once the
      // heading has gone.
      child: PageTitleScope(
        child: Scaffold(
          appBar: selection != null
              ? AppBar(
                  leading: IconButton(
                    icon: const Icon(Icons.close),
                    tooltip: selection.closeTooltip,
                    onPressed: selection.onClose,
                  ),
                  title: Text(selection.title),
                  actions: selection.actions,
                )
              : AppBar(
                  title: widget.collapsesHubTitle
                      ? MapBarTitle(widget.title)
                      : PageBarTitle(widget.title),
                  actions: [
                    for (final action in _hubTitleActions)
                      action.toButton(context),
                    if (_hubMenu.isNotEmpty)
                      _menuButton(context, () => widget.menu),
                  ],
                ),
          // A map never scrolls a heading away, so its name is the bar's
          // title and the map starts right under the bar (map-page rule 2).
          body: widget.collapsesHubTitle
              ? _overlaid(selection == null ? _controlRow() : null)
              // In a hub the shell keeps the sides clear of a landscape nav bar
              // or cutout; pushed on its own the page does it itself.
              : SafeArea(
                  top: false,
                  bottom: false,
                  child: PageBody(
                    child: NestedScrollView(
                      headerSliverBuilder: (context, _) => [
                        SliverToBoxAdapter(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              PageHeader(title: widget.title),
                              if (selection == null) ?_controlRow(),
                              ?widget.banner,
                            ],
                          ),
                        ),
                      ],
                      body: _content(),
                    ),
                  ),
                ),
          floatingActionButton:
              selection == null ? widget.primary?.toFab() : null,
        ),
      ),
    );
  }
}
