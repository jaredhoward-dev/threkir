import 'auth_stream_error.dart' show appNavigatorKey;
import 'l10n/gen/app_localizations.dart';
import 'local_routine_store.dart';
import 'widgets/top_banner.dart';

/// Says that the server kept a routine the runner deleted, which the store has
/// just put back. `wireStoreNotices` installs it as
/// [LocalRoutineStore.onDeleteRefused] because the refusal can arrive long after the delete was confirmed, from
/// whichever screen's sync got through, so no screen can be relied on to be
/// there. It names the routine for the same reason.
void showRoutineDeleteRefused(StoredRoutine routine) {
  final context = appNavigatorKey.currentContext;
  if (context == null) return;
  final l10n = AppLocalizations.of(context);
  final title = routine.title.trim();
  showTopBanner(
    context,
    '${title.isEmpty ? l10n.gymRoutineTitle : title} · ${l10n.gymRoutineDeleteFailed}',
    duration: kTopBannerMaxDuration,
  );
}
