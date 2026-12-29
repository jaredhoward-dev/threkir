import 'auth_stream_error.dart' show appNavigatorKey;
import 'deleted_items.dart';
import 'l10n/gen/app_localizations.dart';
import 'widgets/top_banner.dart';

/// Says that an item the runner deleted is back, because it could not go to
/// Recently deleted as they were told. `wireStoreNotices` installs it as
/// `OfflineSyncStore.onDeleteNotKept`: the answer can arrive long after the
/// delete, so no screen can be relied on to be there.
void showDeleteNotKept(DeletedItemKind kind, String name) {
  final context = appNavigatorKey.currentContext;
  if (context == null) return;
  final l10n = AppLocalizations.of(context);
  final label = switch (kind) {
    DeletedItemKind.food => l10n.recentlyDeletedKindFood,
    DeletedItemKind.gymWorkout => l10n.recentlyDeletedKindWorkout,
    DeletedItemKind.gymRoutine => l10n.recentlyDeletedKindRoutine,
    DeletedItemKind.sessionPlan => l10n.recentlyDeletedKindSessionPlan,
    DeletedItemKind.run => l10n.recentlyDeletedKindRun,
    DeletedItemKind.savedMeal => l10n.recentlyDeletedKindSavedMeal,
    DeletedItemKind.recipe => l10n.recentlyDeletedKindRecipe,
  };
  showTopBanner(
    context,
    l10n.recentlyDeletedNotDeleted(name.isEmpty ? label : name),
    duration: kTopBannerMaxDuration,
  );
}
