import 'package:intl/intl.dart';

import 'l10n/gen/app_localizations.dart';

/// Strings the food forms use that the ARBs do not hold yet. A generated
/// getter of the same name wins over an extension's, so once the keys land
/// this file does nothing and can be deleted.
extension NutritionPendingStrings on AppLocalizations {
  String get nutritionAmountHint => '1 is what you logged. 2 is twice as much.';

  String get nutritionAmountLess => 'Less';

  String get nutritionAmountMore => 'More';

  String get nutritionItemNameRequired => 'Enter a name for the food.';

  String get nutritionRecentMoreHeading => 'More foods eaten recently';

  String nutritionSearchFound(int n) =>
      Intl.plural(n, one: '$n food found', other: '$n foods found');
}
