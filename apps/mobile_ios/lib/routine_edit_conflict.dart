import 'auth_stream_error.dart' show appNavigatorKey;
import 'l10n/gen/app_localizations.dart';
import 'local_routine_store.dart';
import 'widgets/top_banner.dart';

/// Says that the server refused an edit of a routine made on this phone.
/// `wireStoreNotices` installs it as [LocalRoutineStore.onEditConflict]: an edit made
/// offline is refused by whichever sync gets through, so no screen can be
/// relied on to be there. The routine's own page holds the choice.
void showRoutineEditConflict(StoredRoutine routine) {
  final context = appNavigatorKey.currentContext;
  if (context == null) return;
  final l10n = AppLocalizations.of(context);
  final title = routine.title.trim();
  showTopBanner(
    context,
    '${title.isEmpty ? l10n.gymRoutineTitle : title} · '
    '${routineConflictTitle(l10n, routine.conflict!)}',
    duration: kTopBannerMaxDuration,
  );
}

String routineConflictTitle(
  AppLocalizations l10n,
  RoutineEditConflict conflict,
) =>
    conflict.isGone
        ? l10n.gymRoutineEditorGoneTitle
        : l10n.gymRoutineEditorChangedTitle;
