import '../lib/preferences.dart';

/// Puts [prefs] in the state of a runner who has told the idle Run page not
/// to remind them about battery optimisation, so the page has no warning
/// line above its map.
///
/// The page reports that limit on Android until it is dismissed, and
/// flutter_test reports android unless a test overrides it. "Allow all the
/// time" needs nothing here: these harnesses grant every permission. A test
/// that is ABOUT the line skips this and starts from empty prefs.
Future<void> markPreRunDialogsSeen(Preferences prefs) =>
    prefs.setPreRunLimitDismissed('batteryOptimisation', true);
