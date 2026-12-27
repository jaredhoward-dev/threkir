import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

final Set<LogicalKeyboardKey> _activationKeys = {
  LogicalKeyboardKey.enter,
  LogicalKeyboardKey.numpadEnter,
  LogicalKeyboardKey.space,
  LogicalKeyboardKey.select,
  LogicalKeyboardKey.gameButtonA,
};

/// Makes a held key press the button inside once. Flutter's default shortcuts
/// activate on key repeats too, so on a button that moves a session to its next
/// step a held Enter would go on through steps nobody has seen (decisions
/// § 3466). Every other key, and a first press, goes through.
class HeldKeyGuard extends StatelessWidget {
  const HeldKeyGuard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        includeSemantics: false,
        onKeyEvent: (_, event) => event is KeyRepeatEvent &&
                _activationKeys.contains(event.logicalKey)
            ? KeyEventResult.handled
            : KeyEventResult.ignored,
        child: child,
      );
}
