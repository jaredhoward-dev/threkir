import 'package:flutter/material.dart';

import '../char_limit.dart';
import '../l10n/gen/app_localizations.dart';
import 'top_banner.dart';

/// The limit each capped field was last built with, so a save names its
/// fields and not their limits a second time.
final Expando<int> _limits = Expando<int>('charLimit');

/// Holds a field to [max] characters as the server counts them, in place of
/// `maxLength`: `buildCounter: charLimitCounter(_title, 120)`. Nothing is cut.
/// Past the limit the count turns to the error colour, and the save calls
/// [refuseTooLong]. With [onlyOver] the count shows only past the limit.
///
/// A decoration's `counterText` or `counter` would replace this one.
InputCounterWidgetBuilder charLimitCounter(
    TextEditingController controller, int max,
    {bool onlyOver = false}) {
  _limits[controller] = max;
  return (context, {required currentLength, required maxLength, required isFocused}) {
    final count = charCount(controller.text);
    final over = count > max;
    if (onlyOver && !over) return null;
    final theme = Theme.of(context);
    return Text(
      '$count/$max',
      semanticsLabel: over
          ? AppLocalizations.of(context).commonTextTooLong(count, max)
          : MaterialLocalizations.of(context)
              .remainingTextFieldCharacterCount(max - count),
      style: theme.textTheme.bodySmall?.copyWith(
        color: over
            ? theme.colorScheme.error
            : theme.colorScheme.onSurfaceVariant,
      ),
    );
  };
}

/// True, with a banner saying why, when any of [fields] is past the limit its
/// [charLimitCounter] set. A field that was never built has no limit here and
/// is left to the server.
bool refuseTooLong(BuildContext context, List<TextEditingController> fields) {
  for (final field in fields) {
    final max = _limits[field];
    if (max == null || withinChars(field.text, max)) continue;
    showTopBanner(
      context,
      AppLocalizations.of(context)
          .commonTextTooLong(charCount(field.text), max),
    );
    return true;
  }
  return false;
}
